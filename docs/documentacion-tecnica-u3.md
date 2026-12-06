# Documentación técnica: Unidad 3

Laboratorio técnico de la Unidad 3 de Fundamentos DevOps: pipeline CI/CD completo con prácticas de seguridad y monitoreo, sobre el mismo repositorio y la misma aplicación de la Unidad 2.

## 1. Objetivo y alcance

La Unidad 2 dejó la estructura de los pipelines: CI en GitHub Actions y CI/CD por rama en Jenkins, con calidad, seguridad, imagen Docker y publicación. Esta unidad completa las dos fases restantes del proyecto:

1. **Implementación real en Kubernetes:** la aplicación se construye y se despliega en un clúster, y los conectores de seguridad revisan también la infraestructura.
2. **Monitoreo:** métricas de la aplicación y del clúster en Prometheus, dashboard y alertas en Grafana.

| Requisito de la guía | Dónde está |
| --- | --- |
| Pipeline CI/CD funcional (GitHub Actions + Jenkins) | `.github/workflows/ci.yml` (CI y despliegue de punta a punta) y `Jenkinsfile` (CD con despliegue en Kubernetes) |
| SonarQube (análisis estático) | `ci/sonarqube.sh`, en ambos pipelines, con topes |
| Snyk (dependencias) | Paso opcional en `ci.yml` (requiere el secreto `SNYK_TOKEN`); la misma revisión la hacen npm audit y Trivy sin cuenta |
| Archivos de despliegue para Kubernetes | `k8s/app/` (Kustomize) |
| Configuración de seguridad y monitoreo | `k8s/monitoreo/`, contextos de seguridad, RBAC, Pod Security `restricted` |
| Dashboard activo con CPU, memoria, estado de pods | Grafana, dashboard "Catálogo de cursos · CI/CD y monitoreo" (sección 5) |
| Alertas básicas en Grafana | `k8s/monitoreo/grafana/alertas.yaml`: seis reglas |
| Informe de seguridad | [`docs/informe-seguridad.md`](informe-seguridad.md) |

## 2. Flujo CI/CD

```mermaid
flowchart LR
  dev[Commit / pull request] --> gh[GitHub]
  gh --> ga[GitHub Actions]
  ga --> c1[calidad: ESLint · pruebas · SonarQube]
  ga --> c2[seguridad: Gitleaks · npm audit · Snyk opcional · Trivy fs + k8s]
  c1 & c2 --> c3[imagen: build · Trivy imagen]
  c3 --> c4[kubernetes: k3s efímero · despliegue · verificación]
  gh -->|cada 5 min| jk[Jenkins multibranch]
  jk --> j1[costos · calidad y seguridad · pruebas · SonarQube]
  j1 --> j2[imagen · Trivy · prueba de humo]
  j2 -->|main| j3[publicar en registro local]
  j3 --> j4[desplegar en k3s · rollout gradual]
  j4 --> j5[verificar /health · /metrics · Prometheus · Grafana]
  j4 -.->|falla| rb[rollout undo]
  j4 -.-> mon[Prometheus → Grafana: dashboard y alertas]
```

**GitHub Actions** es la integración continua de cada push y pull request. El job nuevo `kubernetes` levanta en el ejecutor el mismo clúster k3s y registro que usa Jenkins (`jenkins/docker-compose.yml`). Con `k8s/levantar-local.sh` construye y publica la imagen, despliega el monitoreo y la aplicación y verifica que Prometheus recolecte las métricas de las réplicas nuevas. Así, un cambio que rompa los manifiestos o el despliegue se detecta antes de llegar a `main`.

**Jenkins** es la entrega continua. En `main`, después de publicar la imagen, ejecuta dos etapas nuevas:

1. **Desplegar en Kubernetes** (`ci/desplegar-k8s.sh`). Crea el Secret de Grafana si falta y aplica `k8s/monitoreo` y `k8s/app`. Para la aplicación usa una superposición de Kustomize que solo fija la imagen exacta de la ejecución (`1.0.<n>`), registra la causa del cambio en el historial del rollout y espera a que termine. El rollout es gradual: `maxSurge: 1` y `maxUnavailable: 0`, así que siempre hay dos réplicas atendiendo. Si no termina en 3 minutos, el `post { failure }` ejecuta `kubectl rollout undo` y vuelve a la versión anterior.
2. **Verificar despliegue y monitoreo** (`ci/verificar-despliegue.sh`). Comprueba cuatro cosas:
   - que el Service responde en `/health` con la versión desplegada;
   - que expone `/metrics`;
   - que Prometheus ya recolecta las 2 réplicas de esa versión (consulta `up` cruzada con `catalogo_info`);
   - que Grafana está en línea.

El parámetro `APROBAR_DESPLIEGUE` añade una aprobación manual antes de desplegar. Es la aprobación de paso a producción de la arquitectura de la Actividad 2. En el ambiente de laboratorio el despliegue es automático.

Jenkins no instala kubectl. Igual que con Node.js, lo ejecuta en un contenedor (`ci/en-kubectl.sh`, imagen `rancher/kubectl`) que comparte la red de Jenkins, donde el clúster se llama `k3s-practica`, y lee el kubeconfig que k3s deja en un volumen.

## 3. Herramientas y justificación

| Herramienta | Uso | Por qué |
| --- | --- | --- |
| **k3s** (en Docker) | Clúster de Kubernetes de un nodo | Kubernetes certificado (CNCF), liviano y completo (incluye el servidor de métricas). Corre como un contenedor más del `docker-compose.yml` de Jenkins, sin instalar nada en el equipo. El mismo archivo sirve para Jenkins, GitHub Actions y la docente. Sin costo, a diferencia de GKE, EKS o AKS. |
| **Kustomize** (integrado en kubectl) | Manifiestos base y superposición por versión | Evita plantillas y herramientas extra (Helm). La versión de cada despliegue queda explícita y el resto de los manifiestos es el mismo que está en Git. |
| **Registro local** (`registry:2`) | Imágenes que despliega el clúster | k3s las descarga por la red interna de Compose; no hace falta cuenta en Docker Hub. |
| **Prometheus** | Recolección de métricas cada 15 s | Estándar de facto en Kubernetes. El descubrimiento por anotaciones hace que cada réplica nueva se monitoree sin cambiar la configuración. |
| **prom-client** | Métricas de la aplicación en `/metrics` | Biblioteca oficial para Node.js. Expone métricas del proceso (CPU, memoria, event loop) y las de negocio (solicitudes, latencia y versión). |
| **kube-state-metrics** | Estado de pods y deployments | Kubernetes no expone esos estados como métricas por sí solo (fases, reinicios, réplicas disponibles). |
| **cAdvisor** (en el kubelet) | CPU y memoria por contenedor | Ya viene en cada nodo; solo requiere el permiso de lectura `nodes/metrics`. |
| **Grafana** | Dashboard y alertas | Fuente de datos, dashboard y reglas de alerta aprovisionados como código desde ConfigMaps. Un despliegue nuevo los recrea idénticos: no hay configuración manual que se pierda. |
| **SonarQube, Trivy, npm audit, Gitleaks y Snyk (opcional)** | Seguridad | Detalle y resultados en el [informe de seguridad](informe-seguridad.md). Trivy amplía su alcance en esta unidad a los manifiestos de Kubernetes. |

## 4. Despliegue en Kubernetes

| Objeto | Configuración relevante |
| --- | --- |
| Namespace `catalogo` | Pod Security Admission `enforce: restricted`: Kubernetes rechaza cualquier pod inseguro. |
| Deployment `catalogo-cursos` | 2 réplicas, rollout gradual sin indisponibilidad, `readinessProbe` y `livenessProbe` en `/health`, requests y límites de CPU y memoria, anotaciones de Prometheus, usuario 10001 sin root, raíz de solo lectura, sin capacidades, seccomp `RuntimeDefault`, sin token de ServiceAccount. |
| Service `catalogo-cursos` | NodePort 30080, publicado por k3s solo en `127.0.0.1`. |
| Namespace `monitoreo` | Prometheus, kube-state-metrics y Grafana, también bajo el perfil `restricted`. |

Cada despliegue queda registrado y se puede revertir:

```text
$ kubectl -n catalogo rollout history deployment/catalogo-cursos
REVISION  CHANGE-CAUSE
1         main #4: 1.0.4 (…)
2         main #5: 1.0.5 (…)
```

### Primera aproximación: Kubernetes de Docker Desktop

La primera aproximación al despliegue en Kubernetes la preparó Nicolas Lozano Gil sobre el clúster integrado en Docker Desktop, con los manifiestos de la aplicación, valores de Helm para `kube-prometheus-stack` y un dashboard de Grafana. Esos archivos se conservan en [`k8s/docker-desktop/`](../k8s/docker-desktop/README.md). La aplicación se desplegó en ese clúster (nodo kind `desktop-control-plane`) con la misma imagen y respondió correctamente en `/health` y `/api/cursos`, aunque hubo que cargar la imagen directamente en el nodo, porque Docker Desktop no la comparte con Kubernetes de forma automática (`ErrImageNeverPull`). El monitoreo con Helm no se completó en ese entorno: el nodo falló al descargar las imágenes de los registros (`short read: unexpected EOF`).

En la práctica, esa opción no permitía el despliegue continuo:

| | Kubernetes de Docker Desktop | k3s (solución principal) |
| --- | --- | --- |
| Cómo se levanta | Se activa a mano en la aplicación de escritorio. | Es un contenedor más del `docker-compose.yml` de Jenkins. |
| Jenkins | No despliega en él. | Despliega cada cambio de `main`, con verificación y *rollback*. |
| GitHub Actions | No existe en los ejecutores. | Recrea el mismo clúster en cada ejecución. |
| Imágenes | Hay que cargar cada imagen en el nodo. | Toma la imagen del registro donde la publica el pipeline. |
| Monitoreo | Configurado, sin validar en vivo. | Validado (Prometheus, kube-state-metrics y Grafana). |
| Costo | Gratuito (Docker Desktop es gratuito para uso educativo y personal). | Gratuito, de código abierto. |

Ambas opciones son locales y sin costo; la alternativa con costo habría sido un Kubernetes administrado en la nube (GKE, EKS o AKS), que se descartó. La variante de Docker Desktop se mantiene como validación de portabilidad: muestra que la aplicación no depende de un clúster en particular.

## 5. Monitoreo

**Métricas recolectadas.**

| Fuente | Métricas principales |
| --- | --- |
| Aplicación (`/metrics`) | `http_requests_total{method,route,status}`, `http_request_duration_seconds` (histograma), `catalogo_info{version,commit}`, `process_cpu_seconds_total`, `process_resident_memory_bytes`, `nodejs_heap_size_used_bytes`, `nodejs_eventloop_lag_*` |
| kube-state-metrics | `kube_pod_status_phase`, `kube_pod_container_status_restarts_total`, `kube_deployment_status_replicas_available`, `kube_pod_container_resource_limits` |
| cAdvisor | `container_cpu_usage_seconds_total`, `container_memory_working_set_bytes` |

La ruta se registra con su plantilla (`/api/cursos/:id`) y no con la URL real. Así el número de series queda acotado y alguien que pida URL inventadas no puede saturar Prometheus.

**Dashboard.** Tiene cuatro secciones:

1. Disponibilidad y versión: réplicas respondiendo y disponibles, versión desplegada, solicitudes por segundo, porcentaje de errores 5xx y latencia p95.
2. Recursos: CPU y memoria por pod con su límite, y memoria del proceso Node.js.
3. Kubernetes: tabla de pods con fase y reinicios, pods por fase y reinicios en la última hora.
4. Estado de las alertas.

El panel de versión enlaza el monitoreo con la trazabilidad de la Actividad 2: ante un aumento de errores se ve de inmediato qué versión y qué commit están corriendo.

**Alertas.** Seis reglas aprovisionadas (detalle en el README):

- sin réplicas respondiendo;
- réplicas no disponibles;
- errores 5xx por encima del 5 %;
- reinicios frecuentes;
- latencia p95 mayor a 0,5 s;
- memoria por encima del 80 % del límite.

Cada regla incluye en su descripción la primera acción a tomar. Para demostrarlas, `k8s/generar-trafico.sh 300 50` genera tráfico con un 50 % de errores contra `/api/simular-error`, una ruta que solo existe con `SIMULAR_FALLAS=true`. La regla "Tasa de errores 5xx mayor al 5 %" pasa de *Normal* a *Pendiente* y, un minuto después, a *Disparada*. Cuando el tráfico vuelve a la normalidad, se resuelve sola.

**Un hallazgo del propio monitoreo.** Durante las pruebas, Grafana fue terminado por Kubernetes por falta de memoria (`OOMKilled`) al abrir la vista de alertas con un límite de 384 MiB. `kubectl describe pod` mostró el motivo, el límite se subió a 768 MiB y quedó documentado en el manifiesto. Es justamente el tipo de problema que la alerta de memoria y los paneles de reinicios permiten ver a tiempo en la aplicación.

## 6. Cambios frente a la arquitectura de la Actividad 2 y su justificación

| Propuesta de la Actividad 2 | Implementación en la Unidad 3 | Justificación |
| --- | --- | --- |
| Monitoreo y observabilidad (fase 3 del plan) | Prometheus, kube-state-metrics y Grafana con alertas, como código | Herramientas pedidas por el curso, gratuitas y nativas de Kubernetes. |
| Paso a producción con aprobación | Despliegue automático en el ambiente de laboratorio; aprobación opcional con `APROBAR_DESPLIEGUE` | Con un solo ambiente, la aprobación frenaría la entrega continua sin aportar control. Se conserva para cuando exista un ambiente productivo separado. |
| OWASP Dependency-Check | npm audit, Trivy y Snyk (opcional) | Ya justificado en la Unidad 2: Trivy cubre dependencias, imagen y ahora manifiestos con una sola herramienta. |
| Despliegue en la nube | k3s local en Docker | El laboratorio puede ser local (indicación de la docente). Así se evita cualquier costo, y GitHub Actions reproduce el mismo clúster en cada cambio. |

## 7. Reflexión sobre la eficiencia operativa

La eficiencia operativa que se buscaba en la Actividad 2 no viene de una herramienta en particular. Viene de que el camino desde un commit hasta un servicio observado en producción sea **corto, repetible y seguro de revertir**. Con lo implementado:

- **Menos trabajo manual y menos variación.** Desplegar ya no es una tarea: es una consecuencia de fusionar en `main`. El clúster, los manifiestos, la fuente de datos, el dashboard y las alertas están en Git. Recrear el entorno completo toma un comando (`k8s/levantar-local.sh`) y da el mismo resultado en el equipo del estudiante, en Jenkins y en GitHub Actions. Esto ataca directamente la brecha de "configuración manual de Jenkins y del entorno" que identificó la Actividad 2.
- **Fallar antes es más barato.** Trivy encontró al agregar Kubernetes dos configuraciones de severidad alta (el permiso `nodes/proxy` y Grafana con escritura en la raíz) y siete CVE nuevas de la imagen base. Ninguna llegó al clúster, porque el pipeline las bloquea. Corregirlas costó minutos; detectarlas después de un incidente habría costado mucho más. El job `kubernetes` de GitHub Actions aplica la misma idea al despliegue: un manifiesto roto se ve en el pull request, no en `main`.
- **Cambios pequeños y reversibles.** El rollout gradual, la verificación posterior y el `rollout undo` automático bajan el riesgo de cada despliegue. Con menos riesgo por despliegue, se puede desplegar más seguido, que es la relación que describen Kim et al. (2022) entre frecuencia de despliegue y estabilidad.
- **Del "funciona" al "sabemos que funciona".** Antes, la prueba de humo decía que una imagen arrancaba. Ahora el pipeline confirma que Prometheus ve las réplicas nuevas, y el dashboard muestra en todo momento la versión en ejecución, el tráfico, los errores, la latencia y el consumo frente a los límites. Esto cierra el ciclo DevOps (operar → monitorear → planear): el caso del OOMKilled de Grafana se diagnosticó con los datos y se corrigió en el manifiesto, con su explicación.
- **Lo que falta para que sea eficiente en un equipo real.** Hoy las alertas no notifican a nadie: hay que mirar Grafana. Los datos de monitoreo no persisten entre reinicios y hay un solo ambiente. Las mejoras siguientes, en orden de valor, son:
  1. conectar las alertas a un canal del equipo con un procedimiento de respuesta por alerta;
  2. separar UAT de producción, usando la aprobación ya prevista;
  3. persistir Prometheus y Grafana;
  4. desplegar imágenes firmadas y fijadas por digest.

  El informe de seguridad detalla las recomendaciones de seguridad.

## 8. Cómo verificarlo

```bash
sh k8s/levantar-local.sh          # clúster, imagen, despliegue y verificación
sh k8s/generar-trafico.sh 300 50  # tráfico con errores: dispara la alerta de 5xx
```

Después: aplicación en <http://localhost:30080>, Grafana en <http://localhost:30300> (consulta sin iniciar sesión) y Prometheus en <http://localhost:30900/targets>.

## Referencias

- Kim, G., Humble, J., Debois, P., Willis, J., & Forsgren, N. (2022). *The DevOps handbook* (2.ª ed.). IT Revolution Press.
- Humble, J., & Farley, D. (2010). *Continuous delivery: Reliable software releases through build, test, and deployment automation*. Addison-Wesley Professional.
- Kubernetes. (2026). *Pod Security Standards*. https://kubernetes.io/docs/concepts/security/pod-security-standards/
- Prometheus. (2026). *Configuration*. https://prometheus.io/docs/prometheus/latest/configuration/configuration/
- Grafana Labs. (2026). *Provision Grafana*. https://grafana.com/docs/grafana/latest/administration/provisioning/
- Kvapil, A. (2024, 5 de abril). *DIY: Create your own cloud with Kubernetes (Part 1)*. Kubernetes Blog. https://kubernetes.io/blog/2024/04/05/diy-create-your-own-cloud-with-kubernetes-part-1/
