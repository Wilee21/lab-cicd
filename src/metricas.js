// Métricas de la aplicación en formato Prometheus (expuestas en /metrics).
// - Métricas por defecto del proceso Node.js: CPU, memoria, event loop, recolector de basura.
// - Métricas HTTP propias: total de solicitudes y duración, por método, ruta y código de estado.
// La ruta se toma de la definición de Express (/api/cursos/:id) y no de la URL real, para que el número de
// series no crezca con cada identificador consultado (cardinalidad acotada).
const client = require('prom-client');

function crearMetricas({ version = 'local', commit = 'local' } = {}) {
  const registro = new client.Registry();
  registro.setDefaultLabels({ app: 'catalogo-cursos' });
  client.collectDefaultMetrics({ register: registro });

  // Información de la versión desplegada: permite ver en Grafana qué versión y commit están corriendo.
  const info = new client.Gauge({
    name: 'catalogo_info',
    help: 'Versión y commit de la aplicación en ejecución',
    labelNames: ['version', 'commit'],
    registers: [registro],
  });
  info.set({ version, commit }, 1);

  const solicitudes = new client.Counter({
    name: 'http_requests_total',
    help: 'Total de solicitudes HTTP atendidas',
    labelNames: ['method', 'route', 'status'],
    registers: [registro],
  });

  const duracion = new client.Histogram({
    name: 'http_request_duration_seconds',
    help: 'Duración de las solicitudes HTTP en segundos',
    labelNames: ['method', 'route', 'status'],
    buckets: [0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5],
    registers: [registro],
  });

  // Middleware: mide cada solicitud al terminar la respuesta.
  function medir(req, res, next) {
    const fin = duracion.startTimer();
    res.on('finish', () => {
      const etiquetas = {
        method: req.method,
        route: req.route ? req.baseUrl + req.route.path : 'sin_ruta',
        status: String(res.statusCode),
      };
      solicitudes.inc(etiquetas);
      fin(etiquetas);
    });
    next();
  }

  async function exponer(_req, res) {
    res.set('Content-Type', registro.contentType);
    res.send(await registro.metrics());
  }

  return { registro, medir, exponer };
}

module.exports = { crearMetricas };
