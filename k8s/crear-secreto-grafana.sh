#!/bin/sh
# Crea el Secret grafana-admin (usuario admin y contraseña aleatoria) si todavía no existe.
# La contraseña nunca se guarda en Git ni en los registros del pipeline. Para consultarla:
#   kubectl -n monitoreo get secret grafana-admin -o jsonpath="{.data.clave}" | base64 -d
# Uso: sh k8s/crear-secreto-grafana.sh   (requiere kubectl con acceso al clúster; lo usa el Jenkinsfile)
set -eu
KUBECTL="${KUBECTL:-kubectl}"
$KUBECTL get namespace monitoreo >/dev/null 2>&1 || $KUBECTL create namespace monitoreo
if $KUBECTL -n monitoreo get secret grafana-admin >/dev/null 2>&1; then
  echo "Secret grafana-admin: ya existe, no se modifica."
  exit 0
fi
clave="$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)"
$KUBECTL -n monitoreo create secret generic grafana-admin \
  --from-literal=usuario=admin --from-literal=clave="$clave" >/dev/null
echo "Secret grafana-admin: creado (usuario admin, contraseña aleatoria)."
