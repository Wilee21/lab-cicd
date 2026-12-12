# Catálogo de cursos: laboratorio de CI/CD

Aplicación web de referencia (Node.js y Express) desarrollada para implementar prácticas de integración y entrega continua en el curso Fundamentos DevOps. El alcance funcional de la aplicación se limita deliberadamente, ya que el objeto del laboratorio son los pipelines.

- **Integración continua con GitHub Actions** (`.github/workflows/ci.yml`): se ejecuta en cada push y en cada pull request.
- **CI/CD por rama con Jenkins** (`Jenkinsfile`, job multibranch): revisión de costos, calidad y seguridad en paralelo, pruebas con cobertura mínima, construcción de la imagen, prueba de humo y, en `main`, publicación en un registro de imágenes.
- **Pruebas en vivo cada noche** (`ci/PruebasEnVivo.Jenkinsfile`): prueban la última imagen publicada.
- **Jenkins como código** (`jenkins/`): Docker y Jenkins Configuration as Code (JCasC), con secretos fuera del repositorio y avisos de Windows.
- **Despliegue continuo en Kubernetes** (`k8s/app`, Unidad 3): en `main`, Jenkins despliega la versión publicada en un clúster k3s local con actualización gradual, verificación y *rollback* automático. GitHub Actions repite el mismo despliegue de punta a punta en cada cambio.
- **Monitoreo** (`k8s/monitoreo`, Unidad 3): Prometheus, kube-state-metrics y Grafana con un dashboard y seis reglas de alerta aprovisionados como código. La aplicación expone sus métricas en `/metrics`.
- **Informe de seguridad** ([`docs/informe-seguridad.md`](docs/informe-seguridad.md)): resultados de SonarQube, Trivy, npm audit y Gitleaks, hallazgos corregidos y recomendaciones.

## Contexto en el proyecto del curso

El proyecto de Fundamentos DevOps tiene tres fases, y este repositorio cubre las tres: (1) la estructura de los pipelines de CI/CD (Unidad 2), (2) el despliegue real de la aplicación en Kubernetes con conectores de seguridad y (3) el monitoreo de la aplicación desplegada (Unidad 3). La fase de la Unidad 3 se documenta en la [documentación técnica de la Unidad 3](docs/documentacion-tecnica-u3.md).

La implementación parte de la arquitectura de herramientas DevOps diseñada en la Actividad 2 del curso (trabajo grupal) para la aplicación móvil de una plataforma educativa. Esa propuesta identificó cinco brechas en el ciclo de entrega y definió una arquitectura basada en Jenkins con JCasC, topes de calidad, controles de seguridad (OWASP Dependency-Check y Gitleaks), credenciales gestionadas fuera del repositorio, pruebas nocturnas, monitoreo y trazabilidad entre commit, compilación y versión. Dado que el proyecto del curso requiere una aplicación web desplegable en Kubernetes, este repositorio aplica esos mismos mecanismos sobre un servicio web de referencia del mismo dominio, sin código ni datos de la organización.

![Arquitectura de herramientas DevOps propuesta en la Actividad 2](docs/arquitectura-actividad2.png)

La correspondencia entre cada componente de la propuesta y su implementación se encuentra en la [documentación técnica](docs/documentacion-tecnica.md#22-correspondencia-con-el-laboratorio).

## Flujo de CI/CD

```mermaid
flowchart LR
  dev[Desarrollador] -->|push / pull request| gh[GitHub]
  gh --> ci[GitHub Actions<br/>calidad: ESLint · pruebas · SonarQube<br/>seguridad: Gitleaks · npm audit · Trivy<br/>imagen: build · Trivy]
  gh -->|revisa ramas cada 5 min| jk[Jenkins multibranch]
  jk --> q[Calidad y seguridad<br/>ESLint · Gitleaks · npm audit · Trivy]
  q --> t[Pruebas y cobertura<br/>con topes]
  t --> s[SonarQube<br/>con topes]
  s --> b[Imagen Docker<br/>versión · rama-commit-ejecución]
  b --> tv[Trivy sobre la imagen]
  tv --> h[Prueba de humo]
  h -->|solo main| p[Publicación<br/>Docker Hub o localhost:5000]
  p --> d[Despliegue en Kubernetes k3s<br/>rollout gradual · rollback]
  d --> vd[Verificación<br/>/health · /metrics · Prometheus]
  d -.-> m[Prometheus · kube-state-metrics<br/>Grafana: dashboard y alertas]
  p -.->|cada noche| v[Pruebas en vivo]
```

| Stage de Jenkins | Descripción | Frena la ejecución si… |
| --- | --- | --- |
| Revisar costos | `ci/revisar-costos.sh`: plugins aprobados, sin agentes en la nube, Jenkins solo en `127.0.0.1`, imágenes base esperadas. | Aparece algo que pueda generar costos o exponer Jenkins. |
| Instalar dependencias | `npm ci` en un contenedor de Node.js 24 (`ci/en-node.sh`). | Falla la instalación. |
| ESLint | Reporte JSON convertido al formato de Warnings Next Generation (`ci/eslint-a-issues.js`). | Hay más avisos que el tope o **un solo aviso nuevo** frente a `main`. |
| Secretos (Gitleaks) | Revisa todo el historial de Git (`ci/gitleaks.sh`). | Encuentra cualquier secreto. |
| Dependencias (npm audit) | Dependencias de producción. | Hay vulnerabilidades altas o críticas. |
| Dependencias y Dockerfile (Trivy) | `ci/trivy.sh fs`: `package-lock.json` y configuración del Dockerfile. | Hay vulnerabilidades altas o críticas con corrección. |
| Pruebas y cobertura | `node:test` con reportes JUnit y LCOV; `ci/revisar-cobertura.js` compara con el tope. | Falla una prueba o la cobertura baja del mínimo. |
| Análisis estático (SonarQube) | `ci/sonarqube.sh` levanta un SonarQube Community temporal y analiza el código con la cobertura; `ci/revisar-sonarqube.js` aplica los topes. | Hay bugs, vulnerabilidades, Security Hotspots o code smells por encima del tope. |
| Construir imagen Docker | Imagen con versión, commit y etiquetas OCI. | Falla la construcción. |
| Escanear imagen (Trivy) | `ci/trivy.sh imagen` sobre la imagen recién construida. | Hay vulnerabilidades altas o críticas con corrección. |
| Prueba de humo | Arranca la imagen y verifica `/health` (versión y commit) y `/api/cursos`. | La imagen no responde como se espera. |
| Publicar imagen en el registro | Solo `main`: `1.0.<n>`, `<rama>-<commit>-<n>` y `latest`. | Falla la publicación. |
| Desplegar en Kubernetes | Solo `main`: `ci/desplegar-k8s.sh` aplica `k8s/monitoreo` y `k8s/app` con la imagen recién publicada y espera el rollout. Con el parámetro `APROBAR_DESPLIEGUE` pide antes una aprobación (`input`). | El rollout no termina en 3 minutos; en ese caso se ejecuta `rollout undo` (vuelve a la versión anterior). |
| Verificar despliegue y monitoreo | Solo `main`: `ci/verificar-despliegue.sh` comprueba en el clúster `/health` (versión), `/metrics`, que Prometheus recolecte las 2 réplicas nuevas y que Grafana esté en línea. | Alguna verificación falla. |

## Topes de calidad

Los topes están en [`ci/topes-calidad.properties`](ci/topes-calidad.properties) y los aplican tanto Jenkins como GitHub Actions. Funcionan como un **trinquete**: la ejecución falla si un número empeora; cuando un cambio lo mejora, en el mismo commit se ajusta el tope al valor nuevo para que no vuelva a empeorar. Un tope solo se relaja por acuerdo del equipo.

| Revisión | Tope actual | La ejecución falla con |
| --- | --- | --- |
| Avisos de ESLint | 0 | 1 aviso o más, o cualquier aviso nuevo frente a `main` |
| Cobertura de líneas de `src/` | 100 % | menos del 100 % |
| Secretos (Gitleaks) | 0 | cualquier hallazgo |
| SonarQube: bugs, vulnerabilidades, Security Hotspots y code smells | 0 cada uno | 1 o más |
| Trivy y `npm audit`: vulnerabilidades altas o críticas | 0 | cualquier hallazgo con corrección disponible |

Además de los totales, cada rama se compara con la última ejecución de `main` (`discoverReferenceBuild`): un aviso cuenta como **nuevo** si su línea es nueva o cambió. Así nadie hereda avisos anteriores, pero tampoco puede sumar otros.

## Página Resumen y trazabilidad

Cada ejecución de Jenkins publica la pestaña **Resumen** (`ci/resumen/generar.js`): el veredicto como titular ("Se puede integrar a main", "Imagen publicada en el registro" o "Falló por N motivos"), la lista de qué arreglar (avisos uno por uno, pruebas fallidas, cobertura y secretos) y la tabla de calidad frente a los topes. La lista de ejecuciones muestra una línea por ejecución, por ejemplo `4284927 · Imagen publicada en el registro · 5 pruebas · 100,0 %`.

La trazabilidad entre commit, compilación y versión se mantiene en tres lugares: las etiquetas de la imagen (`1.0.<n>` y `<rama>-<commit>-<n>`), las etiquetas OCI (`org.opencontainers.image.revision` y `version`, visibles con `docker inspect`) y el endpoint `/health`, que responde con la versión y el commit de la imagen en ejecución.

## Pruebas en vivo (cada noche)

El job `pruebas-en-vivo` se ejecuta cada noche (`H 2 * * *`) y a demanda. No prueba el código del repositorio, sino la **imagen ya publicada**: la descarga del registro, la arranca y ejecuta contra ella las pruebas de `test/en-vivo/` (disponibilidad y versión, contenido del catálogo y respuesta 404). Detecta problemas que solo aparecen en el artefacto final, como una imagen incompleta o un error al arrancar.

## Estructura del repositorio

| Ruta | Contenido |
| --- | --- |
| `src/` | Código fuente de la API (Express). |
| `test/` | Pruebas de integración de los endpoints; `test/en-vivo/`, pruebas contra el servicio desplegado. |
| `.github/workflows/ci.yml` | Pipeline de integración continua (GitHub Actions). |
| `.github/` | Dependabot, plantilla de historia de usuario con criterios de aceptación y plantilla de pull request. |
| `Jenkinsfile` | Pipeline de CI/CD por rama (Jenkins multibranch). |
| `ci/` | Scripts de los pipelines: revisión de costos, topes, Gitleaks, SonarQube, Trivy, cobertura, página Resumen y pruebas en vivo. |
| `sonar-project.properties` | Configuración del análisis de SonarQube (fuentes, pruebas y cobertura). |
| `Dockerfile` | Imagen multietapa: etapa `test` para validación y etapa `runtime` para la imagen final. |
| `jenkins/` | Jenkins como código (imagen, plugins, JCasC, Docker Compose con el clúster k3s y el registro), secretos y avisos de Windows. |
| `k8s/app/` | Manifiestos de la aplicación (Kustomize): namespace con Pod Security `restricted`, Deployment con 2 réplicas, sondas, límites y anotaciones de Prometheus, y Service NodePort. |
| `k8s/monitoreo/` | Prometheus (configuración y RBAC), kube-state-metrics y Grafana con fuente de datos, dashboard y alertas aprovisionados. |
| `k8s/docker-desktop/` | Variante local para el Kubernetes de Docker Desktop (aporte de Nicolás Lozano Gil): manifiestos, valores de Helm para `kube-prometheus-stack`, dashboard de Grafana y evidencia de la prueba. Los pipelines no la usan; ver su [README](k8s/docker-desktop/README.md). |
| `k8s/*.sh` | `levantar-local.sh` (todo el entorno sin Jenkins), `crear-secreto-grafana.sh` y `generar-trafico.sh`. |
| `docs/` | Documentación técnica y evidencias de ejecución. |

## Ejecución local de la aplicación

Requiere Node.js 24.

```bash
npm ci
npm test                 # pruebas
npm run test:cobertura   # pruebas con reportes JUnit y LCOV en reportes/
npm run lint             # análisis estático
npm start                # http://localhost:3000
```

Con Docker:

```bash
docker build -t catalogo-cursos .
docker run -p 3000:3000 catalogo-cursos
```

## Despliegue local de Jenkins

**Requisitos:** Windows con Docker Desktop en ejecución. La cuenta de Docker Hub es opcional, ya que `docker-compose.yml` incluye un registro local (`registry:2`) en el puerto 5000.

1. Crear `jenkins/.env` a partir de `jenkins/.env.example`. Este archivo solo contiene configuración no sensible (registro, usuario, repositorio y puerto) y está excluido del control de versiones.
   - `REGISTRY_HOST=localhost:5000`: publica en el registro local, sin credenciales.
   - `REGISTRY_HOST=docker.io`: publica en Docker Hub con `DOCKERHUB_USER` y el token guardado como secreto.
2. Guardar los secretos (ver "Secretos"), desde la raíz del repositorio:

   ```powershell
   powershell -ExecutionPolicy Bypass -File jenkins\secretos\guardar-secretos.ps1
   ```

3. Iniciar Jenkins y el registro:

   ```powershell
   powershell -ExecutionPolicy Bypass -File jenkins\arrancar-jenkins.ps1 -Build
   ```

4. Ingresar a <http://localhost:8080> (o al puerto de `JENKINS_PORT`) con el usuario `admin`. La contraseña se copia al portapapeles con `jenkins\secretos\copiar-secreto.ps1 JENKINS_ADMIN_PASSWORD`.
5. Jenkins crea solo el job multibranch `catalogo-cursos` (revisa las ramas cada cinco minutos) y el job `pruebas-en-vivo`. Si un job nuevo de `casc.yaml` no aparece tras el primer arranque, basta con `docker restart jenkins-practica`.

Las imágenes publicadas en el registro local pueden consultarse en <http://localhost:5000/v2/_catalog>. Para detener el entorno: `docker stop jenkins-practica registro-practica` (Docker Compose exige los secretos incluso para detenerlo, por eso se usan los nombres de los contenedores); para volver a iniciarlo, `arrancar-jenkins.ps1`.

## Kubernetes y monitoreo (Unidad 3)

El clúster es **k3s dentro de Docker** (servicio `k3s` de `jenkins/docker-compose.yml`): no se instala nada en el equipo y es el mismo clúster en Jenkins, en GitHub Actions y en cualquier equipo con Docker. Todos los puertos se publican solo en `127.0.0.1`.

| Servicio | URL | Origen |
| --- | --- | --- |
| Aplicación | <http://localhost:30080> | `k8s/app` (namespace `catalogo`) |
| Grafana | <http://localhost:30300> | `k8s/monitoreo/grafana` (namespace `monitoreo`) |
| Prometheus | <http://localhost:30900> | `k8s/monitoreo/prometheus` |
| API de Kubernetes | `https://localhost:6443` | kubeconfig en `jenkins/k3s/kubeconfig.yaml` (lo copia `levantar-local.sh`) |

**Levantar todo sin Jenkins** (requiere Docker y kubectl), desde la raíz del repositorio en Git Bash, WSL, Linux o macOS:

```bash
sh k8s/levantar-local.sh
```

El script inicia k3s y el registro, construye y publica la imagen, despliega monitoreo y aplicación y verifica el resultado. **Con Jenkins**, `jenkins\arrancar-jenkins.ps1` inicia también el clúster, y cada ejecución de `main` despliega la versión nueva.

**Monitoreo.**

- Prometheus descubre solo los pods con la anotación `prometheus.io/scrape: "true"`. Recolecta cada 15 s la aplicación, kube-state-metrics (estado de pods y deployments) y cAdvisor del kubelet (CPU y memoria de cada contenedor).
- La aplicación expone las métricas por defecto de Node.js y tres métricas propias:
  - `http_requests_total`: solicitudes por método, ruta y código de estado.
  - `http_request_duration_seconds`: histograma de latencia.
  - `catalogo_info`: versión y commit desplegados.
- El dashboard **"Catálogo de cursos · CI/CD y monitoreo"** es la página de inicio de Grafana y se puede consultar sin iniciar sesión (rol Viewer). Muestra:
  - réplicas respondiendo y disponibles;
  - versión desplegada;
  - solicitudes por segundo, errores 5xx y latencia p50/p95/p99;
  - CPU y memoria por pod frente a su límite;
  - memoria del proceso Node.js;
  - estado y reinicios de los pods;
  - estado de las alertas.
- Reglas de alerta (`k8s/monitoreo/grafana/alertas.yaml`), evaluadas cada 30 s:

| Alerta | Condición | Severidad |
| --- | --- | --- |
| Aplicación sin réplicas respondiendo | Ningún pod responde en `/metrics` durante 1 min (también si no hay datos) | crítica |
| Réplicas no disponibles | El deployment tiene réplicas no listas durante 2 min | alta |
| Tasa de errores 5xx mayor al 5 % | Más del 5 % de respuestas 5xx en 5 min, sostenido 1 min | alta |
| Reinicios frecuentes de contenedores | Más de 2 reinicios en 15 min | alta |
| Latencia p95 mayor a 0,5 s | Sostenida 5 min | media |
| Memoria por encima del 80 % del límite | Sostenida 5 min | media |

- Para ver el monitoreo en acción: `sh k8s/generar-trafico.sh 300 50` genera tráfico durante 5 minutos con un 50 % de errores (ruta `/api/simular-error`, habilitada solo en el laboratorio con `SIMULAR_FALLAS=true`) y dispara la alerta de errores 5xx.
- Usuario administrador de Grafana: `admin`. La contraseña es aleatoria y está solo en el Secret `grafana-admin`:

  ```bash
  kubectl -n monitoreo get secret grafana-admin -o jsonpath="{.data.clave}" | base64 -d
  ```

- Comandos útiles:
  - `kubectl -n catalogo get pods`
  - `kubectl -n catalogo rollout history deployment/catalogo-cursos`
  - `kubectl -n catalogo rollout undo deployment/catalogo-cursos`
  - Detener el entorno: `docker stop k3s-practica registro-practica`

## Secretos

Las contraseñas de los usuarios `admin` y `lector` y el token de Docker Hub (`JENKINS_ADMIN_PASSWORD`, `JENKINS_LECTOR_PASSWORD` y `DOCKERHUB_TOKEN`) **no se guardan en archivos**: están en el **Administrador de credenciales de Windows** como credenciales genéricas `LabCICD/<NOMBRE>`, cifradas por Windows con DPAPI, de modo que solo la misma cuenta de Windows, en el mismo equipo, puede leerlas.

- `guardar-secretos.ps1` mueve los valores que aún estén en `.env`, genera al azar las contraseñas que falten y solicita el token de Docker Hub sin mostrarlo cuando se usa `docker.io`. Para cambiar uno: `-Cambiar DOCKERHUB_TOKEN`.
- `arrancar-jenkins.ps1` entrega los secretos a `docker compose` solo en memoria; dentro de Jenkins, el token queda como credencial cifrada y se usa con `withCredentials`, por lo que aparece enmascarado en los registros.
- El usuario `lector` tiene solo permisos de lectura (`matrix-auth`): lo usan los avisos de Windows, de modo que su contraseña no permite modificar nada.

## Avisos de Windows

La tarea programada **"Lab CICD avisos"** (`jenkins\avisos\instalar-avisos.ps1`) ejecuta cada minuto `avisar.ps1`, que consulta la API de Jenkins con el usuario `lector` y muestra una notificación de Windows solo cuando algo cambia: una rama o las pruebas en vivo fallan (con los motivos de la página Resumen) o vuelven a pasar. Las ejecuciones que siguen en verde no generan avisos.

- Probar un aviso: `powershell -ExecutionPolicy Bypass -File jenkins\avisos\avisar.ps1 -Probar main`.
- Registro: `%LOCALAPPDATA%\lab-cicd\avisos.log`.
- Quitar la tarea: `Unregister-ScheduledTask -TaskName 'Lab CICD avisos' -Confirm:$false`.

## Seguridad

- El repositorio no contiene secretos, y Gitleaks lo verifica en cada ejecución sobre todo el historial.
- Las dependencias se revisan con `npm audit` y Trivy en cada ejecución, y Dependabot propone sus actualizaciones cada semana.
- SonarQube revisa el código en cada ejecución, incluidas reglas de seguridad como credenciales escritas en el código.
- Trivy escanea también la imagen final. La imagen no incluye `npm`, `npx` ni `corepack`, que solo se usan al instalar: el `npm` de la imagen base traía 6 vulnerabilidades altas que Trivy detectó.
- El pull request #6 (`demo/vulnerabilidad-intencional`, no se fusiona) introduce a propósito una dependencia vulnerable y una contraseña escrita en el código para demostrar que el pipeline las detecta y bloquea el cambio. Detalle en la [documentación técnica](docs/documentacion-tecnica.md#7-demostración-el-pipeline-detecta-una-vulnerabilidad-intencional).
- Jenkins y el registro solo se publican en `127.0.0.1`, sin acceso anónimo y con permisos por usuario.
- La imagen final se ejecuta con el usuario `node` y no con root, y aplica los parches de Alpine al construirse (`apk upgrade`).
- En Kubernetes, los namespaces `catalogo` y `monitoreo` exigen el perfil **restricted** de Pod Security. Todos los contenedores cumplen lo siguiente:
  - corren sin root y con UID mayor que 10000 (o `nobody`);
  - tienen el sistema de archivos raíz de solo lectura;
  - no tienen capacidades de Linux ni escalamiento de privilegios;
  - usan seccomp `RuntimeDefault`;
  - tienen límites de CPU y memoria.

  Prometheus y kube-state-metrics tienen solo permisos de lectura (RBAC), y Prometheus no usa `nodes/proxy`.
- Trivy revisa los manifiestos de `k8s/` en cada ejecución. Los hallazgos de la Unidad 3, lo que se corrigió y las recomendaciones están en el [informe de seguridad](docs/informe-seguridad.md).
- Jenkins accede al motor Docker del equipo anfitrión (socket montado) para construir imágenes y ejecutar las herramientas. Esta configuración es adecuada para un laboratorio local; en un entorno productivo se recomienda utilizar agentes de compilación dedicados.

## Costos

Regla del laboratorio: **todo gratuito y local**. Jenkins, sus plugins, las imágenes oficiales, Gitleaks, SonarQube Community Build, Trivy y el registro local son de código abierto, y GitHub Actions es gratuito para repositorios públicos con los ejecutores estándar. La primera etapa de ambos pipelines (`ci/revisar-costos.sh`) frena cualquier cambio que agregue un plugin no aprobado, un agente o servicio en la nube, un ejecutor de GitHub de pago o que exponga Jenkins fuera del equipo. Docker Desktop es gratuito para uso personal, educativo y de organizaciones pequeñas.

## Mejoras siguientes

1. **Notificación de alertas:** conectar Grafana a un canal (correo, Teams o Slack); hoy las alertas se ven en Grafana.
2. **Ambientes:** separar un namespace de pruebas (UAT) del de producción, con la aprobación manual (`APROBAR_DESPLIEGUE`) solo para producción.
3. **Persistencia del monitoreo:** volúmenes persistentes para Prometheus y Grafana; hoy los datos duran lo que el pod.
4. **Imágenes por digest y registro interno:** fijar las imágenes por digest y copiarlas a un registro propio (hallazgo KSV-0125 del informe de seguridad).

## Evidencias

La documentación técnica se encuentra en [`docs/documentacion-tecnica.md`](docs/documentacion-tecnica.md) (Unidad 2) y [`docs/documentacion-tecnica-u3.md`](docs/documentacion-tecnica-u3.md) (Unidad 3). Las capturas de ejecución están en [`docs/capturas/`](docs/capturas/).

**Unidad 3: CD en Jenkins sobre `main`, con despliegue en Kubernetes y verificación**

![Etapas del pipeline de Jenkins con el despliegue en Kubernetes](docs/capturas/u3-jenkins.png)

**Unidad 3: GitHub Actions con el job de despliegue de punta a punta en Kubernetes**

![Ejecución de GitHub Actions con el job kubernetes](docs/capturas/u3-github-actions.png)

**Unidad 3: dashboard de Grafana con la aplicación desplegada en Kubernetes**

![Dashboard de Grafana](docs/capturas/u3-grafana-dashboard.png)

**Unidad 3: alerta de errores 5xx disparada**

![Alerta disparada en Grafana](docs/capturas/u3-grafana-alerta.png)

**Unidad 3: Prometheus recolectando la aplicación, kube-state-metrics y cAdvisor**

![Targets de Prometheus](docs/capturas/u3-prometheus-targets.png)

**Pipeline en Jenkins (`main`)**

![Vista de stages del pipeline en Jenkins](docs/capturas/jenkins.png)

**Página Resumen: ejecución exitosa y ejecución detenida por los topes de calidad**

![Página Resumen de una ejecución exitosa](docs/capturas/resumen-exito.png)

![Página Resumen de una ejecución que falla por los topes](docs/capturas/resumen-fallo.png)

**Integración continua en GitHub Actions**

![Ejecución del pipeline de CI en GitHub Actions](docs/capturas/github-actions.png)

**SonarQube y Trivy en el pipeline**

![Resultado de SonarQube frente a los topes](docs/capturas/sonarqube.png)

![Escaneo de la imagen con Trivy](docs/capturas/trivy-imagen.png)

**Demostración: el pipeline bloquea una vulnerabilidad intencional (pull request #6)**

![Pull request de demostración bloqueado por el pipeline](docs/capturas/demo-pr-bloqueado.png)

![SonarQube detecta la contraseña escrita en el código](docs/capturas/demo-sonarqube.png)

![Trivy detecta las vulnerabilidades de lodash 4.17.15](docs/capturas/demo-trivy.png)

---

Última actualización: diciembre de 2026.
