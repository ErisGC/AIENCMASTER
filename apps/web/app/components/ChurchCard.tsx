import Link from 'next/link';
import Image from 'next/image';

import type { Church } from '@/app/lib/churches';

import styles from './ChurchCard.module.css';

const PALABRAS_SUELTAS = new Set(['iglesia', 'de', 'del', 'la', 'el', 'los', 'las', 'y']);

/** Iniciales para la tarjeta sin foto: "Iglesia Monte Sión" → "MS". */
export function iniciales(nombre: string) {
  const palabras = nombre
    .split(/\s+/)
    .filter((p) => p && !PALABRAS_SUELTAS.has(p.toLowerCase()));
  const base = palabras.length > 0 ? palabras : nombre.split(/\s+/);
  return base
    .slice(0, 2)
    .map((p) => p.charAt(0).toUpperCase())
    .join('');
}

export function ChurchCard({ church }: { church: Church }) {
  const inner = (
    <>
      <div className={styles.media}>
        {church.mainImageUrl && !church.limitedProfile ? (
          <Image
            src={church.mainImageUrl}
            alt={church.name}
            fill
            className={styles.image}
            sizes="(max-width: 640px) 100vw, (max-width: 980px) 50vw, 33vw"
          />
        ) : (
          <div className={styles.placeholder} aria-hidden="true">
            <span className={styles.monogram}>{iniciales(church.name)}</span>
          </div>
        )}

        <div className={styles.overlay} />

        <div className={styles.mediaTop}>
          <span
            className={`${styles.statusBadge} ${
              church.isActive ? styles.statusActive : styles.statusInactive
            }`}
          >
            {church.isActive ? 'Activa' : 'Inactiva'}
          </span>
          {church.city && <span className={styles.cityBadge}>{church.city}</span>}
        </div>
      </div>

      <div className={styles.body}>
        <div className={styles.copy}>
          <h3 className={styles.name}>{church.name}</h3>
          {church.isHeadquarters && <span className={styles.sede}>Sede de la AIENC</span>}
          <p className={styles.address}>
            {church.limitedProfile
              ? 'Contacto por los canales oficiales de la AIENC.'
              : (church.address ?? 'Sin dirección pública registrada.')}
          </p>
        </div>

        <div className={styles.footer}>
          <span className={styles.meta}>{church.city}</span>

          {church.isActive ? (
            <span className={styles.cta} aria-hidden="true">
              Ver página
            </span>
          ) : (
            <span className={styles.disabledCta} aria-hidden="true">
              Sin página pública
            </span>
          )}
        </div>
      </div>
    </>
  );

  if (church.isActive) {
    return (
      <Link
        href={`/churches/${church.id}`}
        className={`${styles.card} ${styles.cardActive}`}
        aria-label={`Ver la página de ${church.name}`}
      >
        {inner}
      </Link>
    );
  }

  return (
    <div className={`${styles.card} ${styles.cardInactive}`} aria-label={church.name}>
      {inner}
    </div>
  );
}
