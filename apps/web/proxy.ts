import { NextResponse, type NextRequest } from 'next/server';

import { buildContentSecurityPolicy, originOf } from './app/lib/csp';

/**
 * Content-Security-Policy con nonce para cada página.
 *
 * Next lee el nonce de la cabecera Content-Security-Policy de la petición y lo
 * pone en sus propios scripts; el layout lo toma de x-nonce para los suyos.
 * Por eso todas las páginas se renderizan por petición (el layout lee
 * headers()).
 *
 * CSP_REPORT_ONLY=1 en el entorno manda la política como Report-Only (el
 * navegador solo avisa en la consola): sirve de válvula si algo legítimo
 * quedara bloqueado en producción, sin tocar código.
 *
 * El resto de cabeceras de seguridad (X-Frame-Options, HSTS, nosniff...) van
 * en next.config.ts para todas las respuestas, incluidas las que no pasan por
 * aquí.
 */
export function proxy(request: NextRequest) {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  const nonce = btoa(String.fromCharCode(...bytes));

  const csp = buildContentSecurityPolicy({
    nonce,
    dev: process.env.NODE_ENV === 'development',
    https: request.nextUrl.protocol === 'https:',
    apiOrigin: originOf(process.env.NEXT_PUBLIC_API_URL ?? 'http://localhost:3001'),
  });

  const requestHeaders = new Headers(request.headers);
  requestHeaders.set('x-nonce', nonce);
  requestHeaders.set('content-security-policy', csp);

  const response = NextResponse.next({ request: { headers: requestHeaders } });
  const reportOnly = process.env.CSP_REPORT_ONLY === '1';
  response.headers.set(
    reportOnly ? 'Content-Security-Policy-Report-Only' : 'Content-Security-Policy',
    csp,
  );
  return response;
}

export const config = {
  matcher: [
    {
      // Todo menos el proxy de la API, los archivos estáticos y las imágenes
      // (no son documentos HTML; sus cabeceras salen de next.config.ts).
      source:
        '/((?!api-proxy/|_next/static/|_next/image|favicon\\.ico|icon\\.png|apple-icon\\.png|leaflet/|Logoaienc\\.png).*)',
      // Las precargas de next/link no devuelven HTML.
      missing: [
        { type: 'header', key: 'next-router-prefetch' },
        { type: 'header', key: 'purpose', value: 'prefetch' },
      ],
    },
  ],
};
