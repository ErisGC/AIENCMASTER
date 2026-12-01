import type { Metadata } from 'next';

import { requireActiveAdminSession } from '@/app/lib/server-admin-session';

import { DownloadClient } from './DownloadClient';
import styles from './page.module.css';

export const metadata: Metadata = {
  title: 'Descargar app AIENC',
  description:
    'Descarga de la aplicación de administración de la AIENC para Android.',
  // Solo para administradores: vive dentro del panel (pide sesión) y no se
  // enlaza desde el portal público ni interesa que aparezca en buscadores.
  robots: { index: false, follow: false },
};

export default async function DescargarPage() {
  // El panel no bloquea solo: cada página pide la sesión en el servidor.
  await requireActiveAdminSession();

  return (
    <main className={styles.page}>
      <section className={styles.card}>
        <p className={styles.eyebrow}>Aplicación para administradores</p>
        <h1 className={styles.title}>AIENC Admin</h1>
        <p className={styles.lead}>
          La aplicación para gestionar anuncios, iglesias, informes y estudios
          desde el teléfono. Es para uso de los administradores de la AIENC.
        </p>

        <DownloadClient />
      </section>
    </main>
  );
}
