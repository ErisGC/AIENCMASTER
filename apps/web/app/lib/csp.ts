/**
 * Content-Security-Policy de las páginas de la web. La arma proxy.ts en cada
 * petición con un nonce nuevo. Módulo sin dependencias de Next para poder
 * probarlo aparte.
 *
 * Inventario de lo que cargan las páginas (revisado contra el código):
 * - Scripts: solo los de la propia web. Los inline (los de Next y los dos del
 *   layout) llevan el nonce; no hay scripts de terceros.
 * - Estilos: hojas propias más atributos style que pone React y <style> que
 *   inyectan Leaflet y react-easy-crop. Los atributos no admiten nonce, así
 *   que style-src necesita 'unsafe-inline' (y por eso no lleva nonce: con
 *   nonce el navegador ignoraría 'unsafe-inline').
 * - Imágenes: propias (/_next/image, logo, iconos de Leaflet), Cloudinary
 *   (fotos, fondos, miniaturas de PDF), teselas de OpenStreetMap (mapa de
 *   zonas en tile.openstreetmap.org y selector de ubicación en
 *   {a,b,c}.tile.openstreetmap.org), data: (vistas previas con FileReader) y
 *   blob: (recortes).
 * - Audio y video: Cloudinary (estudios, anuncios, notas de voz del soporte).
 * - Iframes: solo el mapa incrustado de www.openstreetmap.org.
 * - Conexiones: la propia web (/api-proxy) y la API directa (subidas grandes
 *   con permiso, adjuntos del soporte y el medidor de visitas).
 * - Fuentes: next/font las sirve desde la propia web.
 */

export interface CspOptions {
  nonce: string;
  /** next dev: React necesita eval para sus trazas. */
  dev: boolean;
  /** La página se sirvió por HTTPS: se pide subir a HTTPS lo que no lo sea. */
  https: boolean;
  /** Origen de la API directa (NEXT_PUBLIC_API_URL), o null si no hay. */
  apiOrigin: string | null;
}

export const CLOUDINARY_ORIGIN = 'https://res.cloudinary.com';

/** Origen (esquema + host + puerto) de una URL, o null si no es http(s). */
export function originOf(url: string | null | undefined): string | null {
  if (!url) return null;
  try {
    const u = new URL(url.trim());
    if (u.protocol !== 'https:' && u.protocol !== 'http:') return null;
    return u.origin;
  } catch {
    return null;
  }
}

export function buildContentSecurityPolicy(opts: CspOptions): string {
  const connect = ["'self'"];
  if (opts.apiOrigin) connect.push(opts.apiOrigin);

  const directives: string[] = [
    "default-src 'self'",
    `script-src 'self' 'nonce-${opts.nonce}'${opts.dev ? " 'unsafe-eval'" : ''}`,
    "style-src 'self' 'unsafe-inline'",
    `img-src 'self' data: blob: ${CLOUDINARY_ORIGIN} https://tile.openstreetmap.org https://*.tile.openstreetmap.org`,
    `media-src 'self' blob: ${CLOUDINARY_ORIGIN}`,
    "font-src 'self'",
    `connect-src ${connect.join(' ')}`,
    'frame-src https://www.openstreetmap.org',
    "worker-src 'self'",
    "manifest-src 'self'",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ];
  if (opts.https) directives.push('upgrade-insecure-requests');
  return directives.join('; ');
}
