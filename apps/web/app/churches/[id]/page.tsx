import Link from 'next/link';
import Image from 'next/image';
import { notFound } from 'next/navigation';
import { cache } from 'react';
import { NuevoBadge } from '@/app/components/NuevoBadge';
import { PuertaUbicacion } from '@/app/components/PuertaUbicacion';
import { anunciosVisibles } from '@/app/lib/zona';
import { getPublicChurchById } from '@/app/lib/churches';
import {
  getPublicChurchAnnouncements,
  type ChurchAnnouncementSummary,
} from '@/app/lib/admin-church-announcements';
import {
  getPublicChurchStudies,
  type ChurchStudy,
} from '@/app/lib/church-studies';
import {
  etiquetaTipo,
  formatDiaCorto,
  formatRango,
  getPublicChurchEvents,
  type PublicEvent,
} from '@/app/lib/events';
import { ChurchMap } from './ChurchMap';
import { DirectorsSection } from './DirectorsSection';
import styles from './page.module.css';

type ChurchPageProps = {
  params: Promise<{ id: string }>;
};

const loadChurch = cache(async (id: string) => {
  try {
    return await getPublicChurchById(id);
  } catch (error) {
    if (error instanceof Error && error.message.includes('API error 404')) {
      notFound();
    }

    throw error;
  }
});

export async function generateMetadata({ params }: ChurchPageProps) {
  const { id } = await params;
  try {
    const c = await loadChurch(id);
    return {
      title: `${c.name} — Iglesias AIENC`,
      description: `Iglesia ${c.name}${c.city ? ` en ${c.city}` : ''}: dirección y ubicación, cuerpo directivo, anuncios, estudios y próximos eventos.`,
    };
  } catch {
    return { title: 'Iglesia — AIENC' };
  }
}

async function safeLoadAnnouncements(
  id: string,
): Promise<ChurchAnnouncementSummary[]> {
  try {
    return await getPublicChurchAnnouncements(id);
  } catch {
    return [];
  }
}

async function safeLoadEvents(id: string): Promise<PublicEvent[]> {
  try {
    return await getPublicChurchEvents(id);
  } catch {
    return [];
  }
}

async function safeLoadStudies(id: string): Promise<ChurchStudy[]> {
  try {
    return await getPublicChurchStudies(id);
  } catch {
    return [];
  }
}

export default async function ChurchDetailPage({ params }: ChurchPageProps) {
  const { id } = await params;
  const [church, announcements, studies, events, verAnuncios] = await Promise.all([
    loadChurch(id),
    safeLoadAnnouncements(id),
    safeLoadStudies(id),
    safeLoadEvents(id),
    anunciosVisibles(),
  ]);
  const proximosEventos = events.slice(0, 8);

  const mapsHref =
    church.mapsUrl ??
    (church.mapsLat != null && church.mapsLng != null
      ? `https://www.google.com/maps?q=${church.mapsLat},${church.mapsLng}`
      : null);

  const dateFormatter = new Intl.DateTimeFormat('es-CO', {
    year: 'numeric',
    month: 'long',
    day: 'numeric',
  });

  const directors = church.directors ?? [];

  // Ficha reducida (iglesia en proceso ante la Junta o la Asamblea): solo el
  // nombre y la ciudad, con los canales oficiales de la AIENC como contacto.
  if (church.limitedProfile) {
    return (
      <main className={styles.page}>
        <div className={styles.shell}>
          <Link href="/churches" className={styles.backLink}>
            Volver a iglesias
          </Link>

          <section className={styles.hero}>
            <div className={styles.heroFallback} aria-hidden="true" />
            <div className={styles.heroOverlay} />
            <div className={styles.heroInner}>
              <div className={styles.avatar}>
                <div className={styles.avatarFallback} aria-hidden="true" />
              </div>
              <div className={styles.heroText}>
                <p className={styles.eyebrow}>Iglesia asociada</p>
                <h1 className={styles.title}>{church.name}</h1>
                <p className={styles.subtitle}>{church.city}</p>
              </div>
            </div>
          </section>

          <section className={styles.card}>
            <h2 className={styles.cardTitle}>Contacto</h2>
            <p className={styles.reducidaTexto}>
              Para comunicarse con esta iglesia, escriba a los canales oficiales
              de la AIENC: el correo{' '}
              <a href="mailto:aienc.iglesias@gmail.com">aienc.iglesias@gmail.com</a>{' '}
              o el teléfono <a href="tel:+573008025144">300 802 5144</a> (llamadas
              y WhatsApp).
            </p>
            <Link href="/quienes-somos#canales-oficiales" className={styles.reducidaEnlace}>
              Ver los canales oficiales
            </Link>
          </section>
        </div>
      </main>
    );
  }

  return (
    <main className={styles.page}>
      <div className={styles.shell}>
        <Link href="/churches" className={styles.backLink}>
          Volver a iglesias
        </Link>

        <section className={styles.hero}>
          {church.coverImageUrl ? (
            <Image
              src={church.coverImageUrl}
              alt={`Portada de ${church.name}`}
              fill
              className={styles.heroImg}
              sizes="100vw"
              priority
            />
          ) : (
            <div className={styles.heroFallback} aria-hidden="true" />
          )}

          <div className={styles.heroOverlay} />

          <div className={styles.heroInner}>
            <div className={styles.avatar}>
              {church.mainImageUrl ? (
                <Image
                  src={church.mainImageUrl}
                  alt={church.name}
                  fill
                  className={styles.avatarImg}
                  sizes="112px"
                />
              ) : (
                <div className={styles.avatarFallback} aria-hidden="true" />
              )}
            </div>

            <div className={styles.heroText}>
              <p className={styles.eyebrow}>Iglesia asociada</p>
              <h1 className={styles.title}>{church.name}</h1>
              {church.isHeadquarters && (
                <span className={styles.sedeBadge}>Sede de la AIENC</span>
              )}
              <p className={styles.subtitle}>{church.city}</p>

              <div className={styles.heroMeta}>
                {church.address && <span>{church.address}</span>}
              </div>

              {mapsHref && (
                <a
                  href={mapsHref}
                  target="_blank"
                  rel="noreferrer"
                  className={styles.mapsLink}
                >
                  Ver ubicación en Maps
                </a>
              )}
            </div>
          </div>
        </section>

        <div className={styles.grid}>
          <section className={styles.card}>
            <h2 className={styles.cardTitle}>Información general</h2>

            <dl className={styles.details}>
              <div className={styles.detailRow}>
                <dt>Ciudad</dt>
                <dd>{church.city}</dd>
              </div>

              {church.address && (
                <div className={styles.detailRow}>
                  <dt>Dirección</dt>
                  <dd>{church.address}</dd>
                </div>
              )}

              {/* Los representantes se muestran como tarjetas más abajo. */}
            </dl>
          </section>

          <ChurchMap
            lat={church.mapsLat ?? null}
            lng={church.mapsLng ?? null}
            mapsHref={mapsHref}
            name={church.name}
          />
        </div>

        <DirectorsSection directors={directors} />

        {proximosEventos.length > 0 && (
          <section className={styles.eventsSection}>
            <header className={styles.eventsHead}>
              <h2 className={styles.cardTitle}>Próximos eventos</h2>
              <Link href={`/events?churchId=${church.id}`} className={styles.eventsLink}>
                Ver el calendario completo
              </Link>
            </header>
            <ul className={styles.eventsList}>
              {proximosEventos.map((e) => (
                <li
                  key={e.id}
                  className={`${styles.eventCard} ${e.scope === 'GLOBAL' ? styles.eventGlobal : styles.eventLocal}`}
                >
                  <span className={styles.eventDate}>{formatDiaCorto(e.startsAt)}</span>
                  <div className={styles.eventBody}>
                    <span className={styles.eventTitle}>{e.title}</span>
                    <span className={styles.eventMeta}>
                      {formatRango(e.startsAt, e.endsAt)} · {etiquetaTipo(e)}
                      {e.scope === 'GLOBAL' && ' · Toda la Asociación'}
                      {e.location ? ` · ${e.location}` : ''}
                    </span>
                  </div>
                </li>
              ))}
            </ul>
          </section>
        )}

        {announcements.length > 0 && (
          <section className={styles.announcementsSection}>
            <header className={styles.announcementsHead}>
              <h2 className={styles.cardTitle}>Anuncios de la iglesia</h2>
              <span className={styles.announcementsCount}>
                {announcements.length}{' '}
                {announcements.length === 1 ? 'publicación' : 'publicaciones'}
              </span>
            </header>

            {!verAnuncios ? (
              <PuertaUbicacion que="iglesia" />
            ) : (
              <ul className={styles.announcementsList}>
                {announcements.map((a) => (
                  <li
                    key={a.id}
                    id={`anuncio-${a.id}`}
                    className={styles.announcementCard}
                  >
                    <div className={styles.announcementMeta}>
                      <span className={styles.announcementAuthor}>
                        {a.author}
                      </span>
                      <span className={styles.announcementDate}>
                        {dateFormatter.format(new Date(a.createdAt))}
                      </span>
                      <NuevoBadge fecha={a.createdAt} />
                    </div>
                    <h3 className={styles.announcementTitle}>{a.title}</h3>
                    <p className={styles.announcementDesc}>{a.description}</p>
                    {a.attachments && a.attachments.length > 0 && (
                      <div className={styles.announcementAttachments}>
                        {a.attachments.map((att) => (
                          <a
                            key={att.id}
                            data-contar="descarga_iglesia"
                            data-objetivo={church.id}
                            href={att.url}
                            target="_blank"
                            rel="noreferrer"
                            className={styles.announcementAttachLink}
                          >
                            {att.name || att.format.toUpperCase()}
                          </a>
                        ))}
                      </div>
                    )}
                  </li>
                ))}
              </ul>
            )}
          </section>
        )}

        {studies.length > 0 && (
          <section className={styles.studiesSection}>
            <header className={styles.studiesHead}>
              <h2 className={styles.cardTitle}>Estudios y mensajes</h2>
              <span className={styles.studiesCount}>
                {studies.length} {studies.length === 1 ? 'audio' : 'audios'}
              </span>
            </header>

            <ul className={styles.studiesList}>
              {studies.map((s) => (
                <li key={s.id} className={styles.studyCard}>
                  <div className={styles.studyMeta}>
                    <span className={styles.studyTeacher}>{s.teacherName}</span>
                    <span className={styles.studyDate}>
                      {dateFormatter.format(new Date(s.createdAt))}
                    </span>
                  </div>
                  <h3 className={styles.studyTopic}>{s.topic}</h3>
                  <audio
                    className={styles.studyAudio}
                    controls
                    preload="none"
                    data-contar="estudio"
                    data-objetivo={s.id}
                    src={s.audioUrl}
                  >
                    Tu navegador no soporta la reproducción de audio.
                  </audio>
                  {s.outline && (
                    <details className={styles.studyOutline}>
                      <summary>Ver bosquejo</summary>
                      <p>{s.outline}</p>
                    </details>
                  )}
                </li>
              ))}
            </ul>
          </section>
        )}
      </div>
    </main>
  );
}
