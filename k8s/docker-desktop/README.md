# Variante local en Docker Desktop (aporte de Nicolás Lozano Gil)

Esta carpeta contiene la primera aproximación al despliegue de la Unidad 3, sobre el Kubernetes que trae Docker Desktop. La preparó y la validó Nicolás Lozano Gil. La solución principal es la versión con k3s y Kustomize (`k8s/app` y `k8s/monitoreo`), porque es la que permite el despliegue continuo: Jenkins y GitHub Actions la levantan y despliegan en cada cambio. Esta variante se ejecuta a mano, los pipelines no la usan y se conserva como validación de portabilidad. Los motivos se explican en la [documentación técnica U3](../../docs/documentacion-tecnica-u3.md#primera-aproximación-kubernetes-de-docker-desktop).

| Ruta | Contenido |
| --- | --- |
| `app/` | Namespace `lab-cicd`, Deployment (1 réplica, usuario no root, sistema de archivos de solo lectura, sondas `/health` y límites de recursos) y Service ClusterIP. |
| `monitoreo/values.yaml` | Valores de Helm para `kube-prometheus-stack` con un perfil local: sin Alertmanager ni node-exporter, cAdvisor y kube-state-metrics activos y la regla `CatalogoCursosReplicasInsuficientes`. |
| `monitoreo/grafana-dashboard.json` | Dashboard "DevOps U3 · Catálogo de cursos": CPU, memoria, fase y disponibilidad de los pods. |
| `evidencia/validacion-docker-desktop.txt` | Salida de la prueba del 5 de diciembre de 2026. |

Requisitos: Docker Desktop con contenedores Linux y Kubernetes habilitado, `kubectl` y Helm. Todos los comandos usan solo el contexto local `docker-desktop` y se ejecutan desde la raíz del repositorio.

## Estado de la prueba local

El 5 de diciembre se construyó `catalogo-cursos:lab-u3` con el Dockerfile del repositorio, se cargó la imagen en el nodo kind de Docker Desktop y se verificó el despliegue. El pod quedó listo y el Service respondió en `/health` con `estado=ok` y `version=lab-u3` ([evidencia](evidencia/validacion-docker-desktop.txt)).

La prueba cubrió solo la aplicación. Grafana y Prometheus quedaron configurados como archivos, pero sus métricas en vivo no se probaron en esta variante. Las capturas de Grafana del repositorio corresponden a la versión del equipo con k3s.

Esa misma noche se repitió la prueba en otro equipo (Docker Desktop con Kubernetes en modo kind, v1.36.1). La aplicación quedó lista y respondió en `/health` y `/api/cursos`, pero solo después de cargar la imagen en el nodo (ver [Cargar la imagen en el nodo](#cargar-la-imagen-en-el-nodo)). La instalación de `kube-prometheus-stack` no se completó: el nodo falló al descargar las imágenes de los registros (`short read: unexpected EOF`), aunque Docker en el mismo equipo sí las descargaba. El monitoreo queda validado en la versión k3s, que es la principal.

## Catálogo

```powershell
kubectl --context docker-desktop get nodes
docker build --target runtime --build-arg APP_VERSION=lab-u3 -t catalogo-cursos:lab-u3 .
kubectl --context docker-desktop apply -f k8s/docker-desktop/app/namespace.yaml
kubectl --context docker-desktop apply -f k8s/docker-desktop/app/deployment.yaml -f k8s/docker-desktop/app/service.yaml
kubectl --context docker-desktop -n lab-cicd rollout status deployment/catalogo-cursos --timeout=120s
kubectl --context docker-desktop -n lab-cicd port-forward svc/catalogo-cursos 8081:3000
```

En otra terminal: `curl.exe -fsS http://127.0.0.1:8081/health` y `curl.exe -fsS http://127.0.0.1:8081/api/cursos`.

El manifiesto usa `imagePullPolicy: Never`, así que el nodo debe tener la imagen. Si aparece `ErrImageNeverPull`, el nodo no la ve: en Docker Desktop con kind, usa el almacén de imágenes containerd (comprueba si la imagen ya quedó accesible o vuelve a construirla en el almacén correcto). Si el equipo decide usar la imagen que publica Jenkins, ajusta el manifiesto a ese registro con una etiqueta inmutable y usa `IfNotPresent`. No subas credenciales al repositorio.

### Cargar la imagen en el nodo

El nodo de Docker Desktop no aparece en `docker ps`, así que la imagen se carga desde un pod de depuración con acceso al nodo (en Git Bash, exporta antes `MSYS_NO_PATHCONV=1`):

```bash
docker save catalogo-cursos:lab-u3 -o img.tar
kubectl --context docker-desktop debug node/desktop-control-plane --profile=sysadmin --image=busybox:1.37 -- sleep 1800
# Con el nombre del pod que imprime el comando anterior:
kubectl --context docker-desktop cp img.tar default/<pod>:/host/tmp/img.tar
kubectl --context docker-desktop exec <pod> -- chroot /host ctr -n k8s.io images import /tmp/img.tar
kubectl --context docker-desktop exec <pod> -- chroot /host rm /tmp/img.tar
kubectl --context docker-desktop delete pod <pod>
kubectl --context docker-desktop -n lab-cicd rollout restart deployment/catalogo-cursos
```

## Monitoreo

```powershell
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm upgrade --install lab-monitor prometheus-community/kube-prometheus-stack --version 94.4.0 --kube-context docker-desktop -n lab-monitoring --create-namespace -f k8s/docker-desktop/monitoreo/values.yaml --wait --timeout 8m
kubectl --context docker-desktop -n lab-monitoring create configmap lab-cicd-dashboard --from-file=devops-u3-catalogo.json=k8s/docker-desktop/monitoreo/grafana-dashboard.json --dry-run=client -o yaml | kubectl --context docker-desktop apply -f -
kubectl --context docker-desktop -n lab-monitoring label configmap lab-cicd-dashboard grafana_dashboard=1 --overwrite
kubectl --context docker-desktop -n lab-monitoring port-forward svc/lab-monitor-grafana 3001:80
```

Grafana queda en <http://127.0.0.1:3001/d/devops-u3-catalogo> con el usuario `admin`. La contraseña generada se consulta en una terminal privada, nunca en el informe ni en las capturas:

```powershell
$b64 = kubectl --context docker-desktop -n lab-monitoring get secret lab-monitor-grafana -o 'jsonpath={.data.admin-password}'
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
```

## Validación y evidencia

1. Guarda la salida de `kubectl --context docker-desktop -n lab-cicd get pods,svc` y la respuesta de `/health`.
2. En Grafana, selecciona los últimos 15 minutos y espera varias recolecciones (la tasa de CPU necesita al menos dos muestras).
3. Confirma CPU, memoria, fase Running y 1 pod listo. Si no aparecen datos, revisa en Prometheus los targets de kubelet/cAdvisor y kube-state-metrics. No reemplaces la evidencia por un mockup.
4. Guarda la captura de Grafana (y, si sirve, la del pod listo) en `docs/capturas/`. El enlace a localhost solo funciona en el equipo del laboratorio.
5. No compartas credenciales ni capturas con datos de otros proyectos.

## Alerta local

Prometheus evalúa `CatalogoCursosReplicasInsuficientes` cuando hay menos réplicas disponibles que las deseadas durante 2 minutos. La alerta aparece en Status > Rules de Prometheus y su salud debe ser OK. No envía correos ni notificaciones externas. Una alerta inactiva con salud OK demuestra que se evalúa, no que se haya disparado.

## Diferencias con la versión del equipo

| | Versión del equipo (`k8s/app`, `k8s/monitoreo`) | Esta variante |
| --- | --- | --- |
| Clúster | k3s en Docker Compose | Kubernetes de Docker Desktop (kind) |
| Instalación | Kustomize, desde Jenkins y GitHub Actions | `kubectl apply` y Helm, a mano |
| Monitoreo | Prometheus, kube-state-metrics y Grafana como manifiestos propios | `kube-prometheus-stack` con valores locales |
| Namespaces | `catalogo` y `monitoreo` | `lab-cicd` y `lab-monitoring` |
| Réplicas y Service | 2 réplicas, NodePort | 1 réplica, ClusterIP con port-forward |
