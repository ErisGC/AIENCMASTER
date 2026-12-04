import Link from 'next/link';
import Image from 'next/image';

import styles from './SiteFooter.module.css';

/**
 * Footer institucional tipo directorio. Sólo presentacional: enlaces internos
 * y los datos de contacto oficiales, los mismos de /quienes-somos (si cambian,
 * se cambian en los dos lugares).
 */
export function SiteFooter() {
  // Se calcula, no se escribe: el año fijo dejaba el pie desactualizado.
  const year = new Date().getFullYear();

  return (
    <footer className={styles.footer}>
      <div className={styles.inner}>
        <div className={styles.brandCol}>
          <div className={styles.brandRow}>
            <span className={styles.logo}>
              <Image
                src="/Logoaienc.png"
                alt="AIENC"
                width={40}
                height={40}
                style={{ objectFit: 'contain' }}
              />
            </span>
            <span className={styles.brandName}>AIENC</span>
          </div>
          <p className={styles.brandText}>
            Iglesia Asociación de Iglesias Evangélicas del Norte de Colombia –
            AIENC. Portal institucional con anuncios e información oficial.
          </p>
        </div>

        <nav className={styles.col} aria-label="Páginas">
          <h4 className={styles.colTitle}>Páginas</h4>
          <Link href="/" className={styles.link}>
            Inicio
          </Link>
          <Link href="/announcements" className={styles.link}>
            Anuncios
          </Link>
          <Link href="/events" className={styles.link}>
            Eventos
          </Link>
          <Link href="/churches" className={styles.link}>
            Iglesias
          </Link>
          <Link href="/quienes-somos" className={styles.link}>
            Quiénes somos
          </Link>
        </nav>

        <div className={styles.col}>
          <h4 className={styles.colTitle}>Contacto</h4>
          <span className={styles.line}>Calle 6D # 19-60, barrio Los Músicos</span>
          <span className={styles.line}>Valledupar, Cesar — Colombia</span>
          <a href="mailto:aienc.iglesias@gmail.com" className={styles.link}>
            aienc.iglesias@gmail.com
          </a>
          <a href="tel:+573008025144" className={styles.link}>
            300 802 5144 (llamadas y WhatsApp)
          </a>
          <Link href="/quienes-somos#canales-oficiales" className={styles.link}>
            Canales oficiales
          </Link>
        </div>

        <div className={styles.col}>
          <h4 className={styles.colTitle}>Institucional</h4>
          <span className={styles.line}>NIT 900.418.642-9</span>
          <span className={styles.line}>
            Personería jurídica especial: Resolución No. 6252 del 20 de
            diciembre de 2010, Ministerio del Interior
          </span>
          <Link href="/quienes-somos#estatutos" className={styles.link}>
            Estatutos
          </Link>
          <Link href="/politica-de-datos" className={styles.link}>
            Política de tratamiento de datos
          </Link>
        </div>
      </div>

      <div className={styles.bottom}>
        <p className={styles.copy}>
          © {year} AIENC. Información oficial y verificada.{' '}
          <span className={styles.aviso}>
            Contamos las visitas de forma anónima para saber qué se consulta;
            no usamos cookies de publicidad. Más en la{' '}
            <Link href="/politica-de-datos#estadisticas">política de datos</Link>.
          </span>
        </p>
      </div>
    </footer>
  );
}
