#!/bin/sh
# Levanta el entorno de la Unidad 3 sin Jenkins, en cualquier equipo con Docker (y kubectl):
#   1. clúster k3s y registro local (los mismos servicios de jenkins/docker-compose.yml);
#   2. construye la imagen de la aplicación y la publica en el registro local;
#   3. despliega monitoreo y aplicación con ci/desplegar-k8s.sh y los verifica con ci/verificar-despliegue.sh.
# Es el mismo procedimiento que ejecutan la etapa de CD de Jenkins y el job "kubernetes" de GitHub Actions.
# Uso, desde la raíz del repositorio:  sh k8s/levantar-local.sh [versión]
# Al terminar:  aplicación http://localhost:30080 · Grafana http://localhost:30300 · Prometheus http://localhost:30900
set -eu

VERSION="${1:-${VERSION:-local-$(date +%Y%m%d%H%M)}}"
IMAGEN="${IMAGEN:-localhost:5000/local/catalogo-cursos}"
KUBECONFIG="${KUBECONFIG_LOCAL:-$PWD/jenkins/k3s/kubeconfig.yaml}"
export VERSION IMAGEN KUBECONFIG
export KUBECTL=kubectl

echo "== 1. Clúster k3s y registro local"
# Solo se inician k3s y el registro; Jenkins no. Docker Compose exige sus contraseñas para leer el archivo,
# pero aquí no se usan.
(cd jenkins && JENKINS_ADMIN_PASSWORD=sin-uso JENKINS_LECTOR_PASSWORD=sin-uso \
  docker compose up -d --no-deps k3s registry)
for _ in $(seq 1 60); do
  docker exec k3s-practica test -s /output/kubeconfig.yaml 2>/dev/null && break
  sleep 2
done
docker cp k3s-practica:/output/kubeconfig.yaml "$KUBECONFIG"
for _ in $(seq 1 60); do
  kubectl get nodes 2>/dev/null | grep -q ' Ready' && break
  sleep 2
done
kubectl get nodes -o wide

echo "== 2. Imagen $IMAGEN:$VERSION"
docker build --target runtime --build-arg APP_VERSION="$VERSION" \
  --build-arg GIT_COMMIT="$(git rev-parse HEAD 2>/dev/null || echo local)" -t "$IMAGEN:$VERSION" .
docker push "$IMAGEN:$VERSION"

echo "== 3. Despliegue y verificación"
BRANCH_NAME="${BRANCH_NAME:-local}" BUILD_NUMBER="${BUILD_NUMBER:-0}" \
  SHA7="$(git rev-parse --short HEAD 2>/dev/null || echo local)" sh ci/desplegar-k8s.sh
APP_URL=http://localhost:30080 PROMETHEUS_URL=http://localhost:30900 GRAFANA_URL=http://localhost:30300 \
  sh ci/verificar-despliegue.sh

echo
echo "Aplicación:  http://localhost:30080"
echo "Grafana:     http://localhost:30300   (consulta sin iniciar sesión; admin: ver README, \"Monitoreo\")"
echo "Prometheus:  http://localhost:30900"
echo "kubectl:     export KUBECONFIG=\"$KUBECONFIG\""
