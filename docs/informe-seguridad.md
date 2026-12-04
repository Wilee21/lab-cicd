# Informe de seguridad (Unidad 3)

Resultados de las herramientas de seguridad integradas en los pipelines de GitHub Actions y Jenkins sobre la versión de la Unidad 3: la aplicación con métricas, los manifiestos de Kubernetes y la pila de monitoreo. Para cada hallazgo se indica qué se hizo y qué se recomienda.

Fecha del análisis: 4 de diciembre de 2026. Los reportes completos se guardan en cada ejecución como artefactos (`reportes/` en Jenkins y en GitHub Actions).

## 1. Herramientas y dónde se ejecutan

| Herramienta | Qué revisa | GitHub Actions | Jenkins | Frena el pipeline si… |
| --- | --- | --- | --- | --- |
| SonarQube Community (`ci/sonarqube.sh`) | Código fuente: bugs, vulnerabilidades, Security Hotspots, code smells, cobertura y duplicación | Job `calidad` | Etapa "Análisis estático (SonarQube)" | Supera los topes de `ci/topes-calidad.properties` (hoy, 0 en todo) |
| Snyk (opcional) | Dependencias de producción contra la base de vulnerabilidades de Snyk | Job `seguridad`, solo si existe el secreto `SNYK_TOKEN` | — | Hay vulnerabilidades altas o críticas |
| npm audit | Dependencias de producción (base de GitHub Advisory) | Job `seguridad` | Etapa "Dependencias (npm audit)" | Hay vulnerabilidades altas o críticas |
| Trivy `fs` (`ci/trivy.sh fs`) | `package-lock.json`, Dockerfile y **manifiestos de Kubernetes** (`k8s/`) | Job `seguridad` | Etapa "Dependencias y Dockerfile (Trivy)" | Hay hallazgos altos o críticos con corrección |
| Trivy `imagen` (`ci/trivy.sh imagen`) | Paquetes del sistema operativo y de Node.js dentro de la imagen final | Job `imagen` | Etapa "Escanear imagen (Trivy)" | Hay vulnerabilidades altas o críticas con corrección |
| Gitleaks (`ci/gitleaks.sh`) | Secretos en todo el historial de Git | Job `seguridad` | Etapa "Secretos (Gitleaks)" | Encuentra cualquier secreto |
| Pod Security Admission (Kubernetes) | Cada pod que se crea en `catalogo` y `monitoreo` | Job `kubernetes` | Etapa "Desplegar en Kubernetes" | El pod no cumple el perfil `restricted` (Kubernetes lo rechaza) |

**Sobre Snyk.** La guía pide SonarQube y/o Snyk. SonarQube es la herramienta principal porque corre completa en un contenedor temporal, sin cuentas ni costo, igual en Jenkins y en GitHub Actions. Snyk requiere una cuenta y un token. Por eso el paso de Snyk queda listo en el workflow, pero solo se ejecuta si el repositorio tiene el secreto `SNYK_TOKEN`. Su función, la revisión de dependencias, la cubren también npm audit y Trivy, que no requieren cuenta.

## 2. Resultados de SonarQube

Análisis del 4 de diciembre de 2026 sobre la rama de la Unidad 3 (80 líneas de código, incluida la nueva instrumentación de métricas `src/metricas.js`):

| Medida | Resultado | Tope |
| --- | --- | --- |
| Quality Gate | **Aprobado** | — |
| Bugs | 0 | 0 |
| Vulnerabilidades | 0 | 0 |
| Security Hotspots | 0 | 0 |
| Code smells | 0 | 0 |
| Duplicación | 0,0 % | — |
| Cobertura (líneas y ramas, según SonarQube) | 97,7 % | — |
| Cobertura de líneas (`node:test`) | 100 % | 100 % |

Las reglas de seguridad de SonarQube que aplican al cambio de esta unidad no reportan problemas. Esas reglas cubren encabezados que revelan la tecnología del servidor, expresiones regulares costosas y credenciales escritas en el código. Además, la aplicación desactiva la cabecera `X-Powered-By` de Express, y una prueba automática lo verifica.

La eficacia de SonarQube ya se demostró en la Unidad 2 con el pull request #6 (rama `demo/vulnerabilidad-intencional`, que no se fusiona). Ese cambio agrega a propósito una contraseña escrita en el código y una dependencia vulnerable. SonarQube reporta la contraseña como vulnerabilidad (regla S2068) y el pipeline bloquea el cambio. Detalle en la [documentación técnica de la Unidad 2](documentacion-tecnica.md#7-demostración-el-pipeline-detecta-una-vulnerabilidad-intencional).

## 3. Hallazgos de Trivy y cómo se resolvieron

Al agregar Kubernetes y el monitoreo, Trivy encontró problemas reales en la primera versión de los manifiestos y en la imagen. Los de severidad alta habrían frenado el pipeline. Se corrigieron antes de integrar el cambio.

### 3.1 Corregidos

| Id | Severidad | Hallazgo | Corrección |
| --- | --- | --- | --- |
| KSV-0047 | **Alta** | El rol de Prometheus incluía `nodes/proxy`. Ese permiso permite enviar solicitudes arbitrarias al kubelet de cada nodo (por ejemplo, ejecutar comandos en contenedores) y es una vía conocida de escalamiento de privilegios. | Se quitó `nodes/proxy` (y los recursos que no se usaban). Prometheus lee `/metrics/cadvisor` directamente del kubelet con el permiso de solo lectura `nodes/metrics`. |
| KSV-0014 | **Alta** | El contenedor de Grafana tenía el sistema de archivos raíz escribible. Grafana 13 actualiza al arrancar los plugins que trae incluidos y por eso necesitaba escribir en `/usr/share/grafana`. | Se desactivó la instalación de plugins al arrancar (`GF_PLUGINS_PREINSTALL_DISABLED=true`). Grafana usa los plugins de la imagen y el sistema de archivos raíz queda de solo lectura, como en los demás contenedores. También deja de descargar código de Internet en tiempo de ejecución. |
| Imagen (Alpine) | **Alta** (7 paquetes) | La imagen base `node:24-alpine` traía paquetes de Alpine (BusyBox, `ssl_client` y otros) con vulnerabilidades ya corregidas en el repositorio de Alpine, entre ellas CVE-2026-140044. | La etapa final del Dockerfile ejecuta `apk upgrade --no-cache`: la imagen recibe los parches publicados después de la imagen base. Trivy queda en 0. |
| KSV-0020 / KSV-0021 | Baja | La aplicación (UID 1000) y Grafana (UID 472) usaban UID y GID por debajo de 10000, que pueden coincidir con usuarios del nodo. | UID y GID 10001 para la aplicación y 10472 para Grafana. Prometheus y kube-state-metrics usan `nobody` (65534). |
| KSV-0110 | Baja | Los archivos de `k8s/` no declaran `metadata.namespace`. | No es un problema real: Kustomize asigna el namespace (`catalogo` o `monitoreo`) al renderizar. Se confirma escaneando los manifiestos renderizados (`kubectl kustomize`), donde el hallazgo desaparece. |

Resultado después de las correcciones: Trivy `fs` y Trivy `imagen` en **0 hallazgos altos o críticos**, y los manifiestos renderizados sin hallazgos altos ni críticos (Trivy 0.77.0, 216 controles).

### 3.2 Aceptados, con recomendación

| Id | Severidad | Hallazgo | Por qué se acepta en el laboratorio | Recomendación |
| --- | --- | --- | --- | --- |
| KSV-0125 | Media | Las imágenes provienen de registros que Trivy no considera de confianza por defecto: `docker.io` (Prometheus y Grafana), `registry.k8s.io` (kube-state-metrics) y el registro local. | Son las imágenes oficiales de cada proyecto, con versión fija. | Fijar cada imagen por digest (`@sha256:…`), copiarlas a un registro interno y aplicar una política de admisión (por ejemplo, Kyverno o ValidatingAdmissionPolicy) que solo permita ese registro. |
| KSV-0013 | Media | La base `k8s/app` usa la etiqueta `latest` por defecto. | El pipeline nunca despliega `latest`: `ci/desplegar-k8s.sh` fija la imagen exacta (`1.0.<n>`) de cada ejecución. `latest` solo existe para un `kubectl apply -k` manual. | Desplegar por digest. |
| — | Informativo | Prometheus omite la verificación TLS al leer el kubelet (`insecure_skip_verify`). | Es tráfico interno del clúster de un solo nodo. El kubelet sigue autenticando y autorizando la solicitud con el token de la ServiceAccount. El certificado del kubelet de k3s lo firma una CA del nodo que no se entrega a los pods. | En un clúster productivo, entregar a Prometheus la CA de los kubelets o usar certificados de kubelet firmados por la CA del clúster (`serverTLSBootstrap`). |

## 4. Otros resultados

- **npm audit** (dependencias de producción): 0 vulnerabilidades. La única dependencia nueva de la unidad es `prom-client` 15.1.3, fijada a versión exacta.
- **Gitleaks**: 0 secretos en el historial. La contraseña de Grafana no está en el repositorio: `k8s/crear-secreto-grafana.sh` la genera al azar dentro del clúster (Secret `grafana-admin`), y el kubeconfig de k3s está excluido por `.gitignore`.
- **Pod Security Admission**: los 5 deployments (aplicación ×2 réplicas, Prometheus, kube-state-metrics y Grafana) se crean sin advertencias bajo el perfil `restricted`.

## 5. Medidas de seguridad de la plataforma

| Área | Medida |
| --- | --- |
| Contenedores | Sin root, UID mayor que 10000, sistema de archivos raíz de solo lectura, sin capacidades de Linux (`drop: ALL`), sin escalamiento de privilegios, seccomp `RuntimeDefault` y límites de CPU y memoria. |
| Kubernetes | Perfil `restricted` de Pod Security en ambos namespaces. Sin token de ServiceAccount en los pods que no lo usan (aplicación y Grafana). RBAC de solo lectura para Prometheus y kube-state-metrics. |
| Red | Todos los puertos (API de Kubernetes, aplicación, Grafana y Prometheus) se publican solo en `127.0.0.1`. La revisión de costos frena cualquier puerto publicado en todas las interfaces y cualquier Service `LoadBalancer`. |
| Grafana | Administrador con contraseña aleatoria en un Secret. Acceso anónimo solo con rol Viewer (lectura), para consultar el dashboard. Sin plugins descargados en tiempo de ejecución. |
| Aplicación | La ruta `/api/simular-error` (para demostrar las alertas) solo existe si `SIMULAR_FALLAS=true`; no está en la imagen por defecto. Las métricas usan la plantilla de la ruta (`/api/cursos/:id`) y no la URL real, lo que evita que un atacante multiplique las series de Prometheus con URL inventadas. |
| Despliegue | Actualización gradual sin pérdida de servicio (`maxUnavailable: 0`), verificación después de desplegar y `rollout undo` automático si la versión nueva no queda lista. |

## 6. Recomendaciones de mejora (priorizadas)

1. **Firmar y verificar las imágenes** (Cosign) y desplegar por digest. Así se garantiza que en el clúster solo corre lo que construyó el pipeline (cadena de suministro).
2. **Registro interno y política de admisión** (KSV-0125): copiar las imágenes de terceros a un registro propio y rechazar cualquier otra fuente.
3. **NetworkPolicies:** hoy cualquier pod puede hablar con cualquier otro. Conviene permitir solo Prometheus → aplicación (`/metrics`), Grafana → Prometheus y el tráfico de entrada al Service de la aplicación.
4. **Activar Snyk** con una cuenta gratuita (secreto `SNYK_TOKEN`) para tener una segunda base de vulnerabilidades, y su monitoreo continuo de dependencias, que avisa de vulnerabilidades nuevas aunque no haya cambios en el código.
5. **Notificaciones y respuesta:** conectar las alertas de Grafana a un canal del equipo y documentar un procedimiento de respuesta por alerta (las anotaciones de cada regla ya indican la primera acción).
6. **Escaneo continuo del clúster:** ejecutar Trivy (o el Trivy Operator) periódicamente sobre las imágenes en ejecución, no solo al construir, porque aparecen CVE nuevas sobre imágenes ya desplegadas (como pasó con BusyBox en esta unidad).
