import type { NextConfig } from 'next';

/**
 * Nube de Cloudinary de la organización: la misma CLOUDINARY_CLOUD_NAME que usa
 * la API para subir. Solo las imágenes de esa nube pasan por el optimizador de
 * imágenes de Next (/_next/image); sin esto, cualquiera podía usarlo para
 * transformar imágenes de cualquier cuenta de Cloudinary a costa de la cuota
 * del proyecto. Si se cambia de nube, hay que poner la variable en Vercel.
 */
const CLOUDINARY_CLOUD_NAME = (process.env.CLOUDINARY_CLOUD_NAME ?? 'dsxe4hm0t').trim();
if (!/^[A-Za-z0-9_-]{1,64}$/.test(CLOUDINARY_CLOUD_NAME)) {
  throw new Error('CLOUDINARY_CLOUD_NAME no es un nombre de nube válido.');
}

/**
 * Cabeceras de seguridad para todas las respuestas (páginas, /api-proxy y
 * archivos estáticos). La Content-Security-Policy completa, con nonce, la
 * pone proxy.ts en cada página; aquí va la parte que no depende del nonce,
 * para que también cubra lo que no pasa por proxy.ts.
 */
const SECURITY_HEADERS = [
  // Nadie puede meter la web en un iframe (clickjacking del panel).
  { key: 'X-Frame-Options', value: 'DENY' },
  {
    key: 'Content-Security-Policy',
    value: "frame-ancestors 'none'; object-src 'none'; base-uri 'self'; form-action 'self'",
  },
  { key: 'X-Content-Type-Options', value: 'nosniff' },
  // No usar no-referrer: el anti-CSRF del proxy se apoya en Origin/Referer.
  { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
  {
    // geolocation: la puerta de ubicación y el mapa al crear o editar iglesia.
    // microphone: las notas de voz del chat de soporte.
    key: 'Permissions-Policy',
    value: [
      'accelerometer=()',
      'bluetooth=()',
      'browsing-topics=()',
      'camera=()',
      'display-capture=()',
      'geolocation=(self)',
      'gyroscope=()',
      'hid=()',
      'magnetometer=()',
      'microphone=(self)',
      'midi=()',
      'payment=()',
      'serial=()',
      'usb=()',
    ].join(', '),
  },
  { key: 'Strict-Transport-Security', value: 'max-age=63072000; includeSubDomains' },
];

const nextConfig: NextConfig = {
  poweredByHeader: false,
  async headers() {
    return [{ source: '/:path*', headers: SECURITY_HEADERS }];
  },
  async redirects() {
    return [
      // La descarga de la app pasó al panel (solo administradores).
      { source: '/descargar', destination: '/admin/descargar', permanent: true },
      // "Información" ahora es "Quiénes somos".
      { source: '/info', destination: '/quienes-somos', permanent: true },
    ];
  },
  images: {
    remotePatterns: [
      {
        protocol: 'https',
        hostname: 'res.cloudinary.com',
        port: '',
        pathname: `/${CLOUDINARY_CLOUD_NAME}/image/upload/**`,
        // Sin parámetros: las URL que guarda la API no los llevan.
        search: '',
      },
    ],
    // Solo el logo pasa por el optimizador desde la propia web.
    localPatterns: [{ pathname: '/Logoaienc.png', search: '' }],
  },
};

export default nextConfig;
