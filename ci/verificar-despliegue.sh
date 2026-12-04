#!/bin/sh
# Prueba de humo del despliegue (etapa "Verificar despliegue y monitoreo" del Jenkinsfile):
#   - la aplicación responde en el clúster con la versión recién desplegada;
#   - expone sus métricas;
#   - Prometheus ya recolecta las métricas de las 2 réplicas de esa versión;
#   - Grafana está en línea.
# Variables: VERSION (obligatoria). APP_URL, PROMETHEUS_URL y GRAFANA_URL tienen valores para Jenkins
# (red de Docker Compose); desde el equipo:  APP_URL=http://localhost:30080 PROMETHEUS_URL=http://localhost:30900
#   GRAFANA_URL=http://localhost:30300 VERSION=1.0.5 sh ci/verificar-despliegue.sh
set -eu
: "${VERSION:?falta VERSION}"
APP_URL="${APP_URL:-http://k3s-practica:30080}"
PROMETHEUS_URL="${PROMETHEUS_URL:-http://k3s-practica:30900}"
GRAFANA_URL="${GRAFANA_URL:-http://k3s-practica:30300}"
REPLICAS="${REPLICAS:-2}"
mkdir -p reportes

esperada="\"version\":\"$VERSION\""
for _ in $(seq 1 30); do
  if curl -fsS "$APP_URL/health" > reportes/despliegue-health.json 2>/dev/null \
     && grep -q "$esperada" reportes/despliegue-health.json; then
    break
  fi
  sleep 2
done
cat reportes/despliegue-health.json; echo
grep -q "$esperada" reportes/despliegue-health.json || { echo "La aplicación no responde con la versión $VERSION."; exit 1; }

curl -fsS "$APP_URL/metrics" | grep -q '^http_requests_total' || { echo "La aplicación no expone /metrics."; exit 1; }

# Prometheus recolecta cada 15 s: se esperan hasta 2 minutos a que vea las réplicas de la versión nueva.
consulta="count(up{job=\"catalogo-cursos\"} == 1 and on(pod) catalogo_info{version=\"$VERSION\"})"
vistas=0
for _ in $(seq 1 24); do
  curl -fsS -G "$PROMETHEUS_URL/api/v1/query" --data-urlencode "query=$consulta" > reportes/prometheus-replicas.json
  vistas=$(sed -n 's/.*"value":\[[^,]*,"\([0-9]*\)"\].*/\1/p' reportes/prometheus-replicas.json)
  [ "${vistas:-0}" -ge "$REPLICAS" ] && break
  sleep 5
done
echo "Prometheus: ${vistas:-0} de $REPLICAS réplicas de la versión $VERSION con métricas."
[ "${vistas:-0}" -ge "$REPLICAS" ] || exit 1

curl -fsS "$GRAFANA_URL/api/health" > reportes/grafana-health.json
cat reportes/grafana-health.json; echo
echo "Despliegue verificado: versión $VERSION en $REPLICAS réplicas, monitoreadas por Prometheus y Grafana."
