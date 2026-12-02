import { createHash } from "node:crypto";

export const ADMIN_SESSION_COOKIE = "aienc_admin_session";
export const ADMIN_TRUSTED_DEVICE_COOKIE = "aienc_admin_device_trust";
export const ADMIN_SESSION_KIND = "AIENC_ADMIN_SESSION";

/**
 * Llave del dispositivo: cookie HttpOnly que prueba que quien inicia sesión
 * con un deviceId ya aprobado está de verdad en ese navegador. El deviceId lo
 * puede leer cualquier script de la página (localStorage y una cookie
 * visible), así que por sí solo no demuestra nada.
 *
 * El nombre lleva un resumen del deviceId porque un mismo navegador puede
 * usarlo más de una cuenta, cada una con su identidad: así el ingreso de una
 * no pisa la llave de la otra. Sobrevive al cierre de sesión (no se borra en
 * clearAuthCookies) para que volver a entrar en el mismo navegador siga
 * pidiendo solo la contraseña.
 */
export const ADMIN_DEVICE_KEY_COOKIE_PREFIX = "aienc_admin_dk_";
export const ADMIN_DEVICE_KEY_TTL_SECONDS = 365 * 24 * 60 * 60;

export function deviceKeyCookieName(deviceId: string) {
  const resumen = createHash("sha256")
    .update(`aienc-device-key:${deviceId}`)
    .digest("hex")
    .slice(0, 16);
  return `${ADMIN_DEVICE_KEY_COOKIE_PREFIX}${resumen}`;
}

/**
 * Código que acompaña al 409 cuando un navegador presenta un deviceId aprobado
 * sin su llave. El mensaje incluye "otra cuenta" a propósito: la web y la app
 * ya publicadas reaccionan a ese texto pidiendo una identidad nueva y
 * reintentando, que es exactamente el camino normal de "equipo nuevo".
 */
export const DEVICE_KEY_REQUIRED_CODE = "DEVICE_KEY_REQUIRED";
export const DEVICE_KEY_REQUIRED_MESSAGE =
  "Este navegador necesita una aprobación nueva: la identidad guardada no tiene su llave o pertenece a otra cuenta.";
