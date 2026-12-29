// Envío de avisos con cola y proveedor simulados: no sale ningún correo.
//   node --experimental-strip-types --test supabase/tests/functions/send_notices.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { handle, compose, buildRequest } from '../../functions/send-notices/notices.ts';

const notice = (over = {}) => ({ venue_id: 'v1', kind: 'd3', email: 'local@example.invalid',
  venue_name: 'Bar Ñusta', ends_at: '2027-01-06T02:30:00Z', gate: true, ...over });
const config = (over = {}) => ({ secret: 's3creto', provider: 'resend', apiKey: 'clave-de-prueba',
  from: 'avisos@example.invalid', ...over });
const post = (secret = 's3creto') => new Request('http://x', { method: 'POST', headers: { 'x-notices-secret': secret } });

function fakes(notices, respond = () => new Response('{}', { status: 200 })) {
  const pending = [...notices], finished = [], calls = [];
  let claims = 0;
  return { finished, calls, claims: () => claims,
    queue: { claim: async () => { claims++; return pending.shift() ?? null; },
             finish: async (n, error) => { finished.push([n.venue_id, error]); } },
    fetcher: async (url, init) => { calls.push({ url, ...init, body: JSON.parse(init.body) }); return respond(calls.length); } };
}
const run = async (f, c = config(), req = post()) => {
  const res = await handle(req, c, f.queue, f.fetcher);
  return [res.status, await res.json()];
};

test('sin secreto correcto no toca la cola', async () => {
  const f = fakes([notice()]);
  assert.equal((await run(f, config(), post('otro')))[0], 401);
  assert.equal((await run(f, config(), new Request('http://x', { method: 'POST' })))[0], 401);
  assert.equal((await run(f, config({ secret: '' }), post('')))[0], 401);
  assert.equal((await run(f, config(), new Request('http://x')))[0], 405);
  assert.equal(f.claims(), 0);
});

test('sin proveedor configurado los avisos quedan pendientes', async () => {
  const f = fakes([notice()]);
  for (const c of [{ provider: '' }, { provider: 'otro' }, { apiKey: '' }, { from: '' }]) {
    assert.equal((await run(f, config(c)))[0], 503);
  }
  assert.equal(f.claims(), 0);
});

test('envía todo lo pendiente y lo anota', async () => {
  const f = fakes([notice(), notice({ venue_id: 'v2', kind: 'expired' })]);
  assert.deepEqual(await run(f), [200, { sent: 2, failed: 0 }]);
  assert.deepEqual(f.finished, [['v1', null], ['v2', null]]);
});

test('un destinatario rechazado no frena a los demás', async () => {
  const f = fakes([notice(), notice({ venue_id: 'v2' })],
    (n) => new Response('{"message":"detalle privado"}', { status: n === 1 ? 422 : 200 }));
  assert.deepEqual(await run(f), [200, { sent: 1, failed: 1 }]);
  assert.deepEqual(f.finished, [['v1', 'resend: HTTP 422'], ['v2', null]]);
});

test('clave inválida, límite o caída del proveedor detienen la corrida', async () => {
  for (const status of [401, 403, 429, 500]) {
    const f = fakes([notice(), notice({ venue_id: 'v2' })], () => new Response('{}', { status }));
    assert.deepEqual(await run(f), [200, { sent: 0, failed: 1 }]);
    assert.equal(f.claims(), 1);
  }
  const f = fakes([notice(), notice()], () => { throw new Error('red'); });
  assert.deepEqual(await run(f), [200, { sent: 0, failed: 1 }]);
  assert.deepEqual(f.finished, [['v1', 'resend: sin respuesta']]);
});

test('como máximo 10 por corrida', async () => {
  const f = fakes(Array.from({ length: 12 }, () => notice()));
  assert.deepEqual(await run(f), [200, { sent: 10, failed: 0 }]);
});

test('un error de la base se informa sin detalles', async () => {
  const f = fakes([]);
  f.queue.claim = async () => { throw new Error('detalle interno'); };
  const [status, body] = await run(f);
  assert.equal(status, 500);
  assert.ok(!JSON.stringify(body).includes('interno'));
});

test('texto: fecha en hora de Bolivia y sin prometer bloqueos que no existen', () => {
  const m = compose(notice(), {});
  assert.equal(m.subject, 'Tu prueba de CHECK termina el 5 de enero');
  assert.match(m.text, /La prueba gratuita de Bar Ñusta en CHECK termina el 5 de enero a las 22:30 \(hora de Bolivia\)/);
  assert.match(m.text, /no podrás publicar/);
  assert.match(m.text, /contacta al equipo/);
  assert.doesNotMatch(compose(notice({ gate: false }), {}).text, /publicar/);
  const ended = compose(notice({ kind: 'expired' }), { replyTo: 'a@example.invalid', appUrl: 'https://app.example' });
  assert.equal(ended.subject, 'Tu prueba de CHECK terminó');
  assert.match(ended.text, /terminó el 5 de enero[\s\S]*Ya no puedes publicar[\s\S]*responde a este correo[\s\S]*https:\/\/app\.example/);
});

test('el nombre del local no puede inyectar HTML', () => {
  const { html } = compose(notice({ venue_name: '<img src=x onerror="a">' }), {});
  assert.ok(!html.includes('<img'));
  assert.ok(html.includes('&lt;img'));
});

test('formato de cada proveedor', () => {
  const r = buildRequest(notice(), config({ replyTo: 'hola@example.invalid' }));
  assert.equal(r.url, 'https://api.resend.com/emails');
  assert.equal(r.headers.Authorization, 'Bearer clave-de-prueba');
  assert.equal(r.headers['Idempotency-Key'], 'trial-v1-d3');
  assert.deepEqual([r.body.from, r.body.to, r.body.reply_to],
    ['CHECK <avisos@example.invalid>', ['local@example.invalid'], 'hola@example.invalid']);
  const b = buildRequest(notice(), config({ provider: 'brevo', replyTo: 'hola@example.invalid' }));
  assert.equal(b.url, 'https://api.brevo.com/v3/smtp/email');
  assert.equal(b.headers['api-key'], 'clave-de-prueba');
  assert.deepEqual([b.body.sender, b.body.to, b.body.replyTo, b.body.headers],
    [{ name: 'CHECK', email: 'avisos@example.invalid' }, [{ email: 'local@example.invalid' }],
     { email: 'hola@example.invalid' }, { IdempotencyKey: 'trial-v1-d3' }]);
  assert.ok(b.body.textContent && b.body.htmlContent && b.body.subject);
});
