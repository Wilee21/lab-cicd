// API de referencia: catálogo de cursos almacenado en memoria. Se omite la base de datos de forma deliberada,
// ya que el objeto del laboratorio son los pipelines de CI/CD, el despliegue y el monitoreo.
const { createHash } = require('node:crypto');
const express = require('express');
const { crearMetricas } = require('./metricas');

const cursos = [
  { id: 1, nombre: 'Fundamentos DevOps', creditos: 2 },
  { id: 2, nombre: 'Arquitectura de Software', creditos: 3 },
  { id: 3, nombre: 'Gerencia de Proyectos', creditos: 2 },
];

// ETag del catálogo: permite que la app móvil reutilice su caché (304 Not Modified) mientras el catálogo no
// cambie. Un ETag identifica una versión del contenido; no es un control de seguridad, así que basta un SHA-256.
// Se calcula una sola vez al iniciar: el catálogo no cambia en ejecución. Calcularlo en cada solicitud, con
// 150.000 rondas, bloqueó el hilo de Node.js en la versión 1.0.11 (incidente del 6 de diciembre de 2026).
function firmarCatalogo(datos) {
  return `"${createHash('sha256').update(JSON.stringify(datos)).digest('hex').slice(0, 32)}"`;
}

const ETAG_CATALOGO = firmarCatalogo(cursos);

// Opciones:
// - simularFallas: habilita GET /api/simular-error (responde 500). Solo para demostrar las alertas de
//   Grafana en el laboratorio; en el clúster se activa con la variable SIMULAR_FALLAS=true.
function crearApp({ simularFallas = process.env.SIMULAR_FALLAS === 'true' } = {}) {
  const version = process.env.APP_VERSION || 'local';
  const commit = process.env.GIT_COMMIT || 'local';
  const metricas = crearMetricas({ version, commit });

  const app = express();
  app.disable('x-powered-by');
  app.use(express.json());
  app.use(metricas.medir);

  app.get('/', (_req, res) => {
    res.send('<h1>Catálogo de cursos</h1><p>Consulta <a href="/api/cursos">/api/cursos</a>.</p>');
  });

  // Endpoint de salud: lo utilizan el HEALTHCHECK de Docker y las sondas de Kubernetes.
  // Trazabilidad: la versión y el commit los fija el pipeline al construir la imagen (Dockerfile).
  app.get('/health', (_req, res) => res.json({ estado: 'ok', version, commit }));

  // Métricas para Prometheus.
  app.get('/metrics', metricas.exponer);

  app.get('/api/cursos', (_req, res) => {
    res.set('ETag', ETAG_CATALOGO);
    res.json(cursos);
  });

  app.get('/api/cursos/:id', (req, res) => {
    const curso = cursos.find((c) => c.id === Number(req.params.id));
    if (!curso) return res.status(404).json({ error: 'Curso no encontrado' });
    return res.json(curso);
  });

  if (simularFallas) {
    app.get('/api/simular-error', (_req, res) => res.status(500).json({ error: 'Error simulado' }));
  }

  return app;
}

module.exports = { crearApp };
