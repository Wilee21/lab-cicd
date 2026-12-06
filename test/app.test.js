// Pruebas de integración con el ejecutor nativo de Node.js (node:test), sin dependencias adicionales.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { crearApp } = require('../src/app');

let servidor;
let base;

before(async () => {
  servidor = crearApp().listen(0);
  await new Promise((r) => servidor.once('listening', r));
  base = `http://127.0.0.1:${servidor.address().port}`;
});

after(() => servidor.close());

test('GET / responde con la página de inicio', async () => {
  const res = await fetch(`${base}/`);
  assert.equal(res.status, 200);
  assert.match(await res.text(), /Catálogo de cursos/);
});

test('GET /health responde ok', async () => {
  const res = await fetch(`${base}/health`);
  assert.equal(res.status, 200);
  const cuerpo = await res.json();
  assert.equal(cuerpo.estado, 'ok');
  assert.ok(cuerpo.version, 'la respuesta incluye la versión');
  assert.ok(cuerpo.commit, 'la respuesta incluye el commit');
});

test('GET /api/cursos devuelve la lista de cursos', async () => {
  const cursos = await (await fetch(`${base}/api/cursos`)).json();
  assert.ok(Array.isArray(cursos));
  assert.ok(cursos.length > 0);
});

test('GET /api/cursos envía un ETag y responde 304 si el catálogo no cambió', async () => {
  const primera = await fetch(`${base}/api/cursos`);
  const etag = primera.headers.get('etag');
  assert.ok(etag, 'la respuesta incluye el ETag');
  const segunda = await fetch(`${base}/api/cursos`, { headers: { 'If-None-Match': etag, 'Cache-Control': 'max-age=0' } });
  assert.equal(segunda.status, 304);
});

// Presupuesto de latencia: detecta trabajo costoso en el camino de cada solicitud, que las pruebas funcionales
// no ven. Con el defecto de la versión 1.0.11, estas 50 solicitudes tardaban más de 8 s.
test('GET /api/cursos responde 50 solicitudes seguidas en menos de 1 s', async () => {
  const inicio = performance.now();
  for (let i = 0; i < 50; i += 1) {
    const res = await fetch(`${base}/api/cursos`);
    await res.arrayBuffer();
  }
  const total = performance.now() - inicio;
  assert.ok(total < 1000, `50 solicitudes tardaron ${Math.round(total)} ms`);
});

test('GET /api/cursos/:id devuelve un curso existente', async () => {
  const curso = await (await fetch(`${base}/api/cursos/1`)).json();
  assert.equal(curso.nombre, 'Fundamentos DevOps');
});

test('GET /api/cursos/:id responde 404 si el curso no existe', async () => {
  const res = await fetch(`${base}/api/cursos/999`);
  assert.equal(res.status, 404);
});

test('GET /metrics expone métricas de Prometheus con las solicitudes atendidas', async () => {
  await fetch(`${base}/api/cursos/2`);
  await fetch(`${base}/no-existe`);
  const res = await fetch(`${base}/metrics`);
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-type'), /text\/plain/);
  const texto = await res.text();
  // La ruta se registra con su plantilla (sin el identificador) y las rutas desconocidas se agrupan.
  assert.match(texto, /http_requests_total\{method="GET",route="\/api\/cursos\/:id",status="200",app="catalogo-cursos"\}/);
  assert.match(texto, /http_requests_total\{method="GET",route="sin_ruta",status="404",app="catalogo-cursos"\}/);
  assert.match(texto, /http_request_duration_seconds_bucket/);
  assert.match(texto, /catalogo_info\{version="[^"]+",commit="[^"]+",app="catalogo-cursos"\} 1/);
  assert.match(texto, /process_cpu_seconds_total/);
  assert.match(texto, /process_resident_memory_bytes/);
});

test('la ruta de error simulado solo existe si se habilita', async () => {
  assert.equal((await fetch(`${base}/api/simular-error`)).status, 404);

  const conFallas = crearApp({ simularFallas: true }).listen(0);
  await new Promise((r) => conFallas.once('listening', r));
  try {
    const res = await fetch(`http://127.0.0.1:${conFallas.address().port}/api/simular-error`);
    assert.equal(res.status, 500);
  } finally {
    conFallas.close();
  }
});

test('no expone la cabecera X-Powered-By', async () => {
  const res = await fetch(`${base}/health`);
  assert.equal(res.headers.get('x-powered-by'), null);
});
