#!/bin/sh
# shellcheck disable=SC3028  # HOSTNAME lo define Docker en el contenedor de Jenkins
# Ejecuta kubectl contra el clúster k3s del laboratorio, en un contenedor (rancher/kubectl).
# Igual que ci/en-node.sh, Jenkins no instala herramientas: usa el motor Docker del equipo anfitrión.
#   --volumes-from        el contenedor ve el workspace y el kubeconfig que k3s deja en /var/k3s
#   --network container:  comparte la red de Jenkins, donde el clúster se llama k3s-practica
# Uso:  sh ci/en-kubectl.sh -n catalogo get pods
set -eu

IMAGEN_KUBECTL="${IMAGEN_KUBECTL:-rancher/kubectl:v1.36.2}"
KUBECONFIG_K3S="${KUBECONFIG_K3S:-/var/k3s/kubeconfig.yaml}"
SERVIDOR_K3S="${SERVIDOR_K3S:-https://k3s-practica:6443}"
# Dentro de un contenedor, HOSTNAME es su id: lo usan --volumes-from y --network.
CONTENEDOR="${HOSTNAME:-$(hostname)}"

exec docker run --rm -i \
  --volumes-from "$CONTENEDOR" \
  --network "container:$CONTENEDOR" \
  -w "$PWD" \
  -u "$(id -u):$(id -g)" \
  -e HOME=/tmp \
  "$IMAGEN_KUBECTL" --kubeconfig "$KUBECONFIG_K3S" --server "$SERVIDOR_K3S" "$@"
