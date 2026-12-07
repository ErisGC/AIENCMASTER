import styles from './Amanecer.module.css';

/*
 * Amanecer de fondo del panel. Detrás de todo corre un ciclo lento de 48 s:
 * el cielo pasa del alba a la salida del sol y de ahí a una mañana clara, y
 * vuelve. El sol sube por detrás de dos cordilleras (evocan la Sierra Nevada,
 * con nieve en las cimas), con su resplandor y unos rayos que giran muy
 * despacio; tres nubes finas cruzan de lado a lado.
 *
 * Todo se mueve con animaciones de CSS sobre transform y opacity, así el
 * navegador lo resuelve aparte y no repinta el contenido. Solo se ve con
 * data-amanecer="on" en el <html> (lo pone el script del <head> antes de
 * pintar); con este elemento presente, globals.css afirma los textos y vuelve
 * de vidrio las tarjetas. Los tiempos y colores están en
 * docs/PANEL_AMANECER_Y_MONITOREO.md, que comparte con la app.
 */

/** El dibujo de las cordilleras: 1600 de ancho por 400 de alto, estirado. */
const ANCHO = 1600;
const ALTO = 400;

/**
 * Cordillera lejana: picos con aristas, más altos a la izquierda (donde queda
 * la nieve) y con un collado hacia el 72 % del ancho, que es por donde sale
 * el sol.
 */
const LEJANA: Array<[number, number]> = [
  [0, 120], [60, 104], [120, 112], [190, 78], [240, 92], [300, 50], [345, 70],
  [390, 34], [430, 58], [470, 44], [520, 80], [580, 72], [640, 100], [700, 90],
  [760, 112], [830, 96], [900, 118], [960, 108], [1030, 130], [1090, 140],
  [1152, 150], [1210, 138], [1270, 118], [1330, 124], [1390, 98], [1450, 108],
  [1510, 86], [1560, 96], [1600, 92],
];

function lineaLejana() {
  return `M${LEJANA.map(([x, y]) => `${x},${y}`).join(' L')}`;
}

/**
 * Cordillera cercana: lomas, suma de tres senos. El dibujo se estira mucho a
 * lo ancho, por eso las lomas van altas: con menos relieve parecía un piso.
 */
function lineaCercana() {
  const puntos: string[] = [];
  for (let x = 0; x <= ANCHO; x += 16) {
    const t = (2 * Math.PI * x) / ANCHO;
    const y =
      206 + 30 * Math.sin(t * 1.3 + 0.6) + 15 * Math.sin(t * 3.1 + 2) + 6 * Math.sin(t * 7 + 1);
    puntos.push(`${x},${y.toFixed(1)}`);
  }
  return `M${puntos.join(' L')}`;
}

const CRESTA_LEJANA = lineaLejana();
const CRESTA_CERCANA = lineaCercana();
const CERRAR = ` L${ANCHO},${ALTO} L0,${ALTO} Z`;

export function Amanecer() {
  return (
    <div className={styles.amanecer} data-amanecer-cielo="" aria-hidden="true">
      <div className={styles.cieloAlba} />
      <div className={styles.cieloSalida} />
      <div className={styles.cieloManana} />

      <div className={styles.astro}>
        <div className={styles.halo} />
        <div className={styles.rayos}>
          <div className={styles.rayosGiro} />
        </div>
        <div className={styles.sol} />
      </div>

      <div className={`${styles.nube} ${styles.nubeAlta}`} />
      <div className={`${styles.nube} ${styles.nubeMedia}`} />
      <div className={`${styles.nube} ${styles.nubeBaja}`} />

      <svg
        className={styles.cordillera}
        viewBox={`0 0 ${ANCHO} ${ALTO}`}
        preserveAspectRatio="none"
        focusable="false"
      >
        <defs>
          <clipPath id="amanecer-lejana">
            <path d={CRESTA_LEJANA + CERRAR} />
          </clipPath>
          <linearGradient id="amanecer-nieve" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" className={styles.nieveArriba} />
            <stop offset="1" className={styles.nieveAbajo} />
          </linearGradient>
          <linearGradient id="amanecer-cercana" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0.35" className={styles.cercanaArriba} />
            <stop offset="1" className={styles.cercanaAbajo} />
          </linearGradient>
          <linearGradient id="amanecer-bruma" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" className={styles.brumaArriba} />
            <stop offset="1" className={styles.brumaAbajo} />
          </linearGradient>
        </defs>
        <path d={CRESTA_LEJANA + CERRAR} className={styles.lejana} />
        {/* Nieve: solo donde la cordillera pasa por encima de esta franja. */}
        <rect
          x="0"
          y="0"
          width={ANCHO}
          height="78"
          fill="url(#amanecer-nieve)"
          clipPath="url(#amanecer-lejana)"
        />
        <rect x="0" y="110" width={ANCHO} height="120" fill="url(#amanecer-bruma)" />
        <path d={CRESTA_CERCANA + CERRAR} fill="url(#amanecer-cercana)" />
      </svg>
    </div>
  );
}
