#!/bin/sh
# Genera tráfico contra la aplicación desplegada para ver métricas en Grafana y, con errores, disparar la
# alerta "Tasa de errores 5xx mayor al 5 %".
# Uso: sh k8s/generar-trafico.sh [segundos=300] [porcentaje_errores=0] [url=http://localhost:30080]
# Ejemplo (demostración de la alerta): sh k8s/generar-trafico.sh 300 15
set -eu
DURACION="${1:-300}"
ERRORES="${2:-0}"
URL="${3:-http://localhost:30080}"
fin=$(( $(date +%s) + DURACION ))
n=0
while [ "$(date +%s)" -lt "$fin" ]; do
  n=$((n + 1))
  curl -s -o /dev/null "$URL/api/cursos"
  curl -s -o /dev/null "$URL/api/cursos/$(( n % 4 + 1 ))"
  curl -s -o /dev/null "$URL/health"
  if [ "$ERRORES" -gt 0 ] && [ $(( n % 100 )) -lt "$ERRORES" ]; then
    curl -s -o /dev/null "$URL/api/simular-error"
  fi
  sleep 0.2
done
echo "Tráfico generado durante $DURACION s (rondas: $n, errores: $ERRORES %)."
