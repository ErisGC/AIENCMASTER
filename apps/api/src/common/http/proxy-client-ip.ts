import { createHmac, timingSafeEqual } from "node:crypto";
import { isIP } from "node:net";

import type { FastifyInstance, FastifyRequest } from "fastify";

/**
 * IP real de quien navega cuando la petición llega por el proxy de la web.
 *
 * La web llama a la API desde una función de Vercel (`/api-proxy`). Railway
 * ve la IP de salida de Vercel, compartida por todos los visitantes, así que
 * los frenos por IP (inicio de sesión, recuperación, soporte), la auditoría y
 * la IP que el principal ve al aprobar un dispositivo eran los de Vercel: un
 * atacante podía bloquear el acceso de todos los administradores de la web.
 *
 * El proxy manda la IP que Vercel le entrega en su borde, firmada:
 *
 *   x-aienc-ip: <ip>.<ts>.<firma>
 *   firma = base64url(HMAC-SHA256(PROXY_IP_SECRET, "<ip>.<ts>")), ts en segundos
 *
 * Si la firma es válida, no tiene más de 60 s y la IP es sintácticamente
 * válida, se reescribe la cabecera `x-forwarded-for` que lee el cálculo de
 * `trustProxy`; así `request.ip` (y `ips`) dan esa IP en todos los módulos sin
 * tocar cada sitio que la usa. En cualquier otro caso la cabecera se borra y
 * nada cambia: nadie puede elegir su IP mandándola por su cuenta.
 *
 * Sin `PROXY_IP_SECRET` en la API la cabecera se borra siempre y el
 * comportamiento es exactamente el de antes.
 */
export const CABECERA_IP_PROXY = "x-aienc-ip";
export const VENTANA_IP_PROXY_SEGUNDOS = 60;
/** Un secreto corto se puede adivinar por fuerza bruta: se exige longitud. */
export const LARGO_MINIMO_SECRETO = 32;

export function firmarIpDelProxy(
  secreto: string,
  ip: string,
  ts: number,
): string {
  const firma = createHmac("sha256", secreto)
    .update(`${ip}.${ts}`)
    .digest("base64url");
  return `${ip}.${ts}.${firma}`;
}

/**
 * Comprueba la cabecera y devuelve la IP, o null si no vale. La IP puede ser
 * IPv4 (con puntos), así que se separa desde el final.
 */
export function verificarIpDelProxy(
  valor: unknown,
  secreto: string,
  ahoraSegundos = Math.floor(Date.now() / 1000),
): string | null {
  if (typeof valor !== "string" || valor.length > 200) return null;
  const ultimo = valor.lastIndexOf(".");
  if (ultimo <= 0) return null;
  const penultimo = valor.lastIndexOf(".", ultimo - 1);
  if (penultimo <= 0) return null;

  const ip = valor.slice(0, penultimo);
  const tsTexto = valor.slice(penultimo + 1, ultimo);
  const firma = valor.slice(ultimo + 1);

  // 32 bytes en base64url son 43 caracteres (se tolera el relleno "=").
  if (!/^\d{1,12}$/.test(tsTexto) || !/^[A-Za-z0-9_-]{43}=?$/.test(firma)) {
    return null;
  }
  const ts = Number(tsTexto);
  if (Math.abs(ahoraSegundos - ts) > VENTANA_IP_PROXY_SEGUNDOS) return null;
  if (isIP(ip) === 0) return null;

  const esperada = createHmac("sha256", secreto)
    .update(`${ip}.${tsTexto}`)
    .digest();
  const recibida = Buffer.from(firma, "base64url");
  if (recibida.length !== esperada.length) return null;
  return timingSafeEqual(recibida, esperada) ? ip : null;
}

/** Secreto utilizable, o null si falta o es demasiado corto. */
export function secretoIpDelProxy(valor: string | undefined): string | null {
  const s = (valor ?? "").trim();
  return s.length >= LARGO_MINIMO_SECRETO ? s : null;
}

/** Aplica la cabecera a una petición; exportado para las pruebas. */
export function aplicarIpDelProxy(
  request: Pick<FastifyRequest, "raw">,
  secreto: string | null,
): void {
  const cabeceras = request.raw.headers;
  const valor = cabeceras[CABECERA_IP_PROXY];
  if (valor === undefined) return;
  // Se borra SIEMPRE: ningún módulo debe poder leerla después.
  delete cabeceras[CABECERA_IP_PROXY];
  if (!secreto) return;
  const ip = verificarIpDelProxy(valor, secreto);
  if (!ip) return;
  // Con trustProxy: 1 la IP del cliente es la última de x-forwarded-for
  // (la que añade el único proxy de confianza). Dejar sólo la IP firmada hace
  // que `request.ip` la devuelva, sin depender del orden de la cadena.
  cabeceras["x-forwarded-for"] = ip;
}

/**
 * Registra el gancho al principio del ciclo de cada petición, antes de que
 * ningún guardia, freno o auditoría lea `request.ip`.
 */
export function registrarIpDelProxy(
  app: Pick<FastifyInstance, "addHook">,
  secretoCrudo: string | undefined,
  avisar?: (mensaje: string) => void,
): void {
  const secreto = secretoIpDelProxy(secretoCrudo);
  if (secretoCrudo && !secreto) {
    avisar?.(
      `PROXY_IP_SECRET tiene menos de ${LARGO_MINIMO_SECRETO} caracteres: se ignora y la cabecera ${CABECERA_IP_PROXY} se descarta.`,
    );
  }
  app.addHook("onRequest", (request, _reply, done) => {
    aplicarIpDelProxy(request, secreto);
    done();
  });
}
