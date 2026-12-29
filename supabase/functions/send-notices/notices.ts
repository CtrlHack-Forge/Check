// Lógica del envío, sin dependencias de Deno para poder probarla con Node
// (supabase/tests/functions/send_notices.test.mjs).

export type Notice = {
  venue_id: string; kind: string; email: string; venue_name: string; ends_at: string;
  /** Si es false, la plataforma todavía no bloquea a los locales sin plan. */
  gate: boolean;
};
export type Config = {
  secret: string; provider: string; apiKey: string; from: string; replyTo?: string; appUrl?: string;
};
export type Queue = {
  claim(): Promise<Notice | null>;
  finish(notice: Notice, error: string | null): Promise<void>;
};

const MAX_PER_RUN = 10;
const TIMEOUT_MS = 10_000;

const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

const boliviaDate = (iso: string, options: Intl.DateTimeFormatOptions) =>
  new Intl.DateTimeFormat('es', { timeZone: 'America/La_Paz', ...options }).format(new Date(iso));

/** Usa la fecha y no «faltan N días»: sigue siendo cierta si el envío se atrasa. */
export function compose(n: Notice, config: Pick<Config, 'appUrl' | 'replyTo'>) {
  const day = boliviaDate(n.ends_at, { day: 'numeric', month: 'long' });
  const time = boliviaDate(n.ends_at, { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
  const ended = n.kind === 'expired';
  const paragraphs = [
    'Hola:',
    `La prueba gratuita de ${n.venue_name} en CHECK ${ended ? 'terminó' : 'termina'} el ${day} a las ${time} (hora de Bolivia).`,
  ];
  if (n.gate) {
    paragraphs.push(ended
      ? 'Ya no puedes publicar eventos ni vender entradas nuevas. Tus datos se conservan, y puedes resolver los pagos pendientes y controlar el ingreso.'
      : 'Después de esa fecha no podrás publicar eventos ni vender entradas nuevas. Tus datos se conservan.');
  }
  paragraphs.push('Para seguir con un plan (Starter, Pro o Premium), '
    + (config.replyTo ? 'responde a este correo.' : 'contacta al equipo de CHECK.')
    + ' El plan se activa cuando verificamos tu pago.');
  const link = config.appUrl ? `Abrir CHECK: ${config.appUrl}` : null;
  return {
    subject: ended ? 'Tu prueba de CHECK terminó' : `Tu prueba de CHECK termina el ${day}`,
    text: [...paragraphs, ...(link ? [link] : [])].join('\n\n'),
    html: '<div style="font-family:Arial,sans-serif;font-size:16px;line-height:1.5;color:#111">'
      + paragraphs.map((p) => `<p>${escapeHtml(p)}</p>`).join('')
      + (config.appUrl ? `<p><a href="${escapeHtml(config.appUrl)}">Abrir CHECK</a></p>` : '')
      + '</div>',
  };
}

export function buildRequest(n: Notice, config: Config): { url: string; headers: Record<string, string>; body: unknown } {
  const { subject, text, html } = compose(n, config);
  // Mismo aviso, misma clave: evita un duplicado si el envío salió pero no se pudo anotar.
  const key = `trial-${n.venue_id}-${n.kind}`;
  if (config.provider === 'resend') {
    return {
      url: 'https://api.resend.com/emails',
      headers: { Authorization: `Bearer ${config.apiKey}`, 'Idempotency-Key': key },
      body: { from: `CHECK <${config.from}>`, to: [n.email], subject, text, html,
        ...(config.replyTo ? { reply_to: config.replyTo } : {}) },
    };
  }
  return {
    url: 'https://api.brevo.com/v3/smtp/email',
    headers: { 'api-key': config.apiKey },
    body: { sender: { name: 'CHECK', email: config.from }, to: [{ email: n.email }], subject,
      textContent: text, htmlContent: html, headers: { IdempotencyKey: key },
      ...(config.replyTo ? { replyTo: { email: config.replyTo } } : {}) },
  };
}

/** Devuelve el error, o null si el proveedor aceptó el correo. `stop`: el problema no es de este aviso. */
async function send(n: Notice, config: Config, fetcher: typeof fetch): Promise<{ error: string | null; stop: boolean }> {
  const { url, headers, body } = buildRequest(n, config);
  try {
    const res = await fetcher(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...headers },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    await res.body?.cancel();
    if (res.ok) return { error: null, stop: false };
    // El local puede leer su fila: se guarda solo el código, no la respuesta del proveedor.
    return { error: `${config.provider}: HTTP ${res.status}`, stop: [401, 403, 429].includes(res.status) || res.status >= 500 };
  } catch {
    return { error: `${config.provider}: sin respuesta`, stop: true };
  }
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

const digest = async (s: string) =>
  Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))).join();

export async function handle(req: Request, config: Config, queue: Queue, fetcher: typeof fetch = fetch): Promise<Response> {
  if (req.method !== 'POST') return json({ error: 'Método no permitido' }, 405);
  // Se comparan las huellas para que el tiempo de respuesta no dé pistas del secreto.
  if (!config.secret || await digest(req.headers.get('x-notices-secret') ?? '') !== await digest(config.secret)) {
    return json({ error: 'No autorizado' }, 401);
  }
  // Sin proveedor no se toca la cola: los avisos quedan pendientes.
  if (!['resend', 'brevo'].includes(config.provider) || !config.apiKey || !config.from) {
    return json({ error: 'Falta configurar el proveedor de correo' }, 503);
  }

  let sent = 0, failed = 0;
  try {
    while (sent + failed < MAX_PER_RUN) {
      const notice = await queue.claim();
      if (!notice) break;
      const { error, stop } = await send(notice, config, fetcher);
      await queue.finish(notice, error);
      if (error) failed++; else sent++;
      if (stop) break;
    }
  } catch (e) {
    console.error('send-notices:', e instanceof Error ? e.message : 'error de la base');
    return json({ error: 'No se pudo leer o actualizar la cola', sent, failed }, 500);
  }
  return json({ sent, failed });
}
