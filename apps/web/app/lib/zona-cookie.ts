/**
 * Cookie que abre los anuncios. El servidor la lee para decidir si muestra el
 * anuncio o la pantalla que pide la zona. Tiene dos valores posibles:
 *
 * - la hora en que la persona compartió su zona: dura dos días y se renueva
 *   cada vez que se vuelve a ubicar (una vez al día con el permiso vigente);
 * - `sin`: eligió «Ver sin compartir». Dura lo que dure la sesión del
 *   navegador, así que en la próxima visita se le vuelve a preguntar.
 *
 * La zona se pide pero no se exige: las directrices oficiales deben poder
 * leerlas todos (Decreto 1377 de 2013, art. 4).
 */
export const COOKIE_ZONA = 'aienc_zona';
export const SIN_ZONA = 'sin';

const DURA_S = 2 * 24 * 60 * 60;

function segura() {
  return location.protocol === 'https:' ? '; Secure' : '';
}

export function abrirAnuncios() {
  document.cookie = `${COOKIE_ZONA}=${Date.now()}; Max-Age=${DURA_S}; Path=/; SameSite=Lax${segura()}`;
}

export function cerrarAnuncios() {
  document.cookie = `${COOKIE_ZONA}=; Max-Age=0; Path=/; SameSite=Lax`;
}

function valor(): string | null {
  const c = document.cookie.split(/;\s*/).find((x) => x.startsWith(`${COOKIE_ZONA}=`));
  return c ? c.slice(COOKIE_ZONA.length + 1) : null;
}

/** Si puede ver los anuncios, haya compartido la zona o no. */
export function anunciosAbiertos(): boolean {
  const v = valor();
  return v === SIN_ZONA || Boolean(v && /^\d{10,16}$/.test(v));
}

/** Si compartió su zona (no basta con haber elegido «Ver sin compartir»). */
export function zonaYaCompartida(): boolean {
  const v = valor();
  return Boolean(v && /^\d{10,16}$/.test(v));
}

/**
 * Páginas a las que se puede volver después de compartir la zona o de elegir
 * «Ver sin compartir»: solo anuncios e iglesias del propio portal.
 */
export function destinoSeguro(ruta: string | null): string | null {
  if (!ruta || !ruta.startsWith('/') || ruta.startsWith('//')) return null;
  return /^\/(announcements|churches)(\/[\w-]*)?$/.test(ruta) ? ruta : null;
}
