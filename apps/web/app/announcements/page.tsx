import type { Metadata } from 'next';
import { PuertaUbicacion } from '@/app/components/PuertaUbicacion';
import { Announcement, getAnnouncementsPage } from '@/app/lib/announcements';
import { anunciosVisibles } from '@/app/lib/zona';

import { AnnouncementsList } from './AnnouncementsList';
import styles from './page.module.css';

export const metadata: Metadata = {
  title: 'Anuncios — AIENC',
  description: 'Comunicados y publicaciones oficiales de la Iglesia Asociación de Iglesias Evangélicas del Norte de Colombia.',
};

const PAGE_SIZE = 9;

async function getInitialAnnouncements(): Promise<Announcement[]> {
  try {
    return await getAnnouncementsPage(PAGE_SIZE, 0);
  } catch {
    return [];
  }
}

export default async function AnnouncementsPage() {
  // Sin la zona compartida no se manda ningún anuncio al navegador.
  if (!(await anunciosVisibles())) return <PuertaUbicacion que="anuncios" />;

  const initialAnnouncements = await getInitialAnnouncements();

  return (
    <main className={styles.page}>
      <section className={styles.hero} data-reveal>
        <div className={styles.heroCopy}>
          <span className={styles.eyebrow}>Actualidad institucional</span>
          <h1 className={styles.title}>Anuncios y publicaciones</h1>
          <p className={styles.subtitle}>
            Los comunicados oficiales de la Asociación. Busca por título o
            filtra por fecha para encontrar lo que necesitas.
          </p>
        </div>

        <div className={styles.heroCard}>
          <span className={styles.heroCardLabel}>Comunicados</span>
          <strong className={styles.heroCardValue}>
            {initialAnnouncements.length < PAGE_SIZE
              ? initialAnnouncements.length
              : `${PAGE_SIZE}+`}
          </strong>
          <p className={styles.heroCardText}>
            Los más recientes aparecen primero. Abre cualquiera para leerlo
            completo y ver sus adjuntos.
          </p>
        </div>
      </section>

      <AnnouncementsList
        initialItems={initialAnnouncements}
        pageSize={PAGE_SIZE}
      />
    </main>
  );
}
