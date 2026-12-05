import Image from 'next/image';
import Link from 'next/link';

import type { Church } from '@/app/lib/churches';

import { iniciales } from './ChurchCard';
import styles from './ChurchIcon.module.css';

/**
 * La iglesia vista como ícono: su foto de perfil (o sus iniciales, si no
 * tiene) y el nombre completo debajo. Las activas abren su página; las
 * inactivas solo se muestran, un poco apagadas.
 */
export function ChurchIcon({ church }: { church: Church }) {
  const foto = church.mainImageUrl && !church.limitedProfile ? church.mainImageUrl : null;

  const inner = (
    <>
      <span className={styles.icono}>
        {foto ? (
          <Image src={foto} alt="" fill className={styles.foto} sizes="112px" />
        ) : (
          <span className={styles.monograma} aria-hidden="true">
            {iniciales(church.name)}
          </span>
        )}
      </span>
      <span className={styles.nombre}>{church.name}</span>
      {!church.isActive && <span className={styles.estado}>Inactiva</span>}
    </>
  );

  if (church.isActive) {
    return (
      <Link
        href={`/churches/${church.id}`}
        className={`${styles.tile} ${styles.activa}`}
        aria-label={`Ver la página de ${church.name}`}
      >
        {inner}
      </Link>
    );
  }

  return (
    <div className={`${styles.tile} ${styles.inactiva}`} aria-label={`${church.name}, inactiva`}>
      {inner}
    </div>
  );
}
