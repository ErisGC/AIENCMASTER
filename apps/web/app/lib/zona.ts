import { cookies, headers } from 'next/headers';

import { COOKIE_ZONA, SIN_ZONA } from './zona-cookie';

/**
 * Lectores automáticos que no comparten ubicación ni guardan cookies
 * (buscadores y vistas previas de enlaces). Ven el mismo anuncio que una
 * persona que elige «Ver sin compartir».
 */
const LECTORES =
  /googlebot|google-inspectiontool|bingbot|duckduckbot|yandex|baiduspider|applebot|facebookexternalhit|facebot|whatsapp|telegrambot|twitterbot|linkedinbot|slackbot|discordbot/i;

/**
 * Si se muestran los anuncios: la persona compartió su zona, eligió «Ver sin
 * compartir» o es un buscador. Si no, se le muestra la pantalla que pide la
 * zona, que también ofrece verlos sin compartirla.
 */
export async function anunciosVisibles(): Promise<boolean> {
  const valor = (await cookies()).get(COOKIE_ZONA)?.value;
  if (valor === SIN_ZONA || (valor && /^\d{10,16}$/.test(valor))) return true;
  return LECTORES.test((await headers()).get('user-agent') ?? '');
}
