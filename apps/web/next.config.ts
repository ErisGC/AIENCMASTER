import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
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
      },
    ],
  },
};

export default nextConfig;
