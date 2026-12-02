import { createHmac } from 'node:crypto';
import { isIP } from 'node:net';

/**
 * IP real del visitante para la API, firmada.
 *
 * Las llamadas de la web a la API salen de una función de Vercel, así que la
 * API ve la IP de salida de Vercel y no la del visitante: los límites por IP
 * quedan compartidos entre todos y la auditoría pierde el dato. Para que la
 * API vea la IP de verdad, la web la manda en la cabecera
 *
 *   x-aienc-ip: <ip>.<ts>.<firma>
 *
 * con ts en segundos Unix y firma = base64url(HMAC-SHA256(PROXY_IP_SECRET,
 * "<ip>.<ts>")). La API solo la acepta si la firma cuadra con el mismo secreto
 * y el ts es reciente; si no, usa su req.ip de siempre.
 *
 * Supuesto sobre de dónde sale la IP: solo se envía cuando la web corre en
 * Vercel (VERCEL=1). Vercel reescribe en su borde x-forwarded-for y x-real-ip
 * con la IP que abrió la conexión y no deja pasar los valores que mande el
 * cliente. Fuera de Vercel (next start, otro hosting) esas cabeceras las
 * escribe quien llama, así que no se confía en ellas y no se envía nada.
 */

export const CLIENT_IP_HEADER = 'x-aienc-ip';

type HeaderSource = { get(name: string): string | null };
type Env = Record<string, string | undefined>;

/** Deja una IP en forma canónica o devuelve null si no es una IP válida. */
export function normalizeIp(raw: string | null | undefined): string | null {
  if (typeof raw !== 'string') return null;
  let ip = raw.trim();
  if (ip.length === 0 || ip.length > 64) return null;
  if (ip.startsWith('[') && ip.endsWith(']')) ip = ip.slice(1, -1);
  ip = ip.toLowerCase();
  // IPv4 escrita como IPv6 (::ffff:1.2.3.4): se deja como IPv4.
  const mapped = /^::ffff:(\d{1,3}(?:\.\d{1,3}){3})$/.exec(ip);
  if (mapped) ip = mapped[1];
  return isIP(ip) === 0 ? null : ip;
}

/** IP del visitante según la plataforma, o null si no hay una confiable. */
export function platformClientIp(
  headers: HeaderSource,
  env: Env = process.env,
): string | null {
  if (env.VERCEL !== '1') return null;
  const forwarded = headers.get('x-forwarded-for')?.split(',')[0];
  return normalizeIp(forwarded) ?? normalizeIp(headers.get('x-real-ip'));
}

export function signClientIp(ip: string, secret: string, unixSeconds: number): string {
  const ts = String(Math.floor(unixSeconds));
  const sig = createHmac('sha256', secret).update(`${ip}.${ts}`).digest('base64url');
  return `${ip}.${ts}.${sig}`;
}

/**
 * Valor de x-aienc-ip para esta petición, o null si no se debe enviar (falta
 * PROXY_IP_SECRET, no estamos en Vercel o la IP no es válida).
 */
export function signedClientIpHeader(
  headers: HeaderSource,
  env: Env = process.env,
  nowMs: number = Date.now(),
): string | null {
  const secret = env.PROXY_IP_SECRET;
  if (!secret || secret.trim().length === 0) return null;
  const ip = platformClientIp(headers, env);
  if (!ip) return null;
  return signClientIp(ip, secret, nowMs / 1000);
}
