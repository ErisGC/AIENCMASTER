import { NextResponse, type NextRequest } from 'next/server';

import { COOKIE_ZONA, SIN_ZONA, destinoSeguro } from '@/app/lib/zona-cookie';

/**
 * «Ver sin compartir»: abre los anuncios sin pedir la ubicación durante esta
 * sesión del navegador y devuelve a la página de donde vino. Es un enlace
 * normal, así que funciona aunque el navegador no ejecute JavaScript.
 *
 * La redirección es relativa a propósito: así se queda en el mismo dominio
 * por el que entró la persona (aienc.org o www.aienc.org), que es donde
 * quedó la cookie.
 */
export function GET(req: NextRequest) {
  const volver = destinoSeguro(req.nextUrl.searchParams.get('volver')) ?? '/announcements';
  const res = new NextResponse(null, {
    status: 303,
    headers: { Location: volver, 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' },
  });
  res.cookies.set(COOKIE_ZONA, SIN_ZONA, {
    path: '/',
    sameSite: 'lax',
    secure: req.headers.get('x-forwarded-proto') === 'https' || req.nextUrl.protocol === 'https:',
  });
  return res;
}
