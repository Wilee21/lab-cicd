#!/bin/sh
# Entrega continua en Kubernetes (etapa "Desplegar en Kubernetes" del Jenkinsfile).
#   1. Crea el Secret de Grafana si falta y aplica el monitoreo (k8s/monitoreo).
#   2. Aplica la aplicación (k8s/app) con la imagen recién publicada: una superposición (.despliegue/) cambia
#      solo la imagen del contenedor; el resto son los manifiestos versionados.
#   3. Espera a que el rollout termine. Si no termina, el Jenkinsfile ejecuta el rollback.
# Variables: IMAGEN y VERSION (obligatorias), BRANCH_NAME, BUILD_NUMBER, SHA7 (para el historial).
# KUBECTL permite usar el kubectl local en lugar del contenedor (por defecto: sh ci/en-kubectl.sh).
# Uso manual:  KUBECTL=kubectl IMAGEN=localhost:5000/wilee21/catalogo-cursos VERSION=1.0.5 sh ci/desplegar-k8s.sh
set -eu
: "${IMAGEN:?falta IMAGEN}" "${VERSION:?falta VERSION}"
KUBECTL="${KUBECTL:-sh ci/en-kubectl.sh}"
export KUBECTL

mkdir -p .despliegue reportes
cat > .despliegue/kustomization.yaml <<YAML
# Generado por ci/desplegar-k8s.sh: misma base k8s/app, con la imagen de esta ejecución.
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ../k8s/app
patches:
  - target:
      kind: Deployment
      name: catalogo-cursos
    patch: |-
      - op: replace
        path: /spec/template/spec/containers/0/image
        value: "$IMAGEN:$VERSION"
YAML
cat .despliegue/kustomization.yaml

sh k8s/crear-secreto-grafana.sh
$KUBECTL apply -k k8s/monitoreo
$KUBECTL apply -k .despliegue
$KUBECTL -n catalogo annotate deployment/catalogo-cursos --overwrite \
  kubernetes.io/change-cause="${BRANCH_NAME:-manual} #${BUILD_NUMBER:-0}: $VERSION (${SHA7:-sin-commit})"

$KUBECTL -n catalogo rollout status deployment/catalogo-cursos --timeout=180s
$KUBECTL -n monitoreo rollout status deployment/prometheus --timeout=180s
$KUBECTL -n monitoreo rollout status deployment/kube-state-metrics --timeout=180s
$KUBECTL -n monitoreo rollout status deployment/grafana --timeout=180s

$KUBECTL -n catalogo rollout history deployment/catalogo-cursos | tail -n 6
{
  $KUBECTL get deployments,pods,services -n catalogo -o wide
  echo
  $KUBECTL get deployments,pods,services -n monitoreo -o wide
} > reportes/kubernetes.txt
cat reportes/kubernetes.txt
