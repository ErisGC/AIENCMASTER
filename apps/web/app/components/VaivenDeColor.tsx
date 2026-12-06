import styles from './VaivenDeColor.module.css';

/*
 * Vaivén de color del portal: un mar detrás de la página. Tres olas corren por
 * la parte de abajo, cada una a su ritmo y en su sentido, se mecen y suben con
 * la marea, mientras el cielo va y viene entre el tono del modo y un color
 * vivo (cielo y amatista, río y oro) que cambia de una pasada a la otra.
 *
 * Todo se mueve con animaciones de CSS sobre transform y opacity, que el
 * navegador resuelve aparte del resto de la página: por eso va fluido y no
 * repinta el contenido. El CSS lo muestra solo con data-vaiven="on" en el
 * <html> (lo pone el script del <head> antes de pintar), y con este elemento
 * presente globals.css afirma los textos para que se sigan leyendo encima.
 * Se apaga con clic derecho (o dejando presionado) el botón de sol y luna.
 */

/** Ancho de la franja de cada ola: dos vueltas completas del dibujo. */
const ANCHO = 2880;
/** Alto del dibujo; el SVG se estira al alto del mar sin guardar proporción. */
const ALTO = 320;
const VUELTA = ANCHO / 2;

type Onda = { veces: number; alto: number; fase: number };

/**
 * Perfil de una ola como suma de senos. Cada onda da un número entero de
 * vueltas en media franja, así el dibujo se repite exacto y la ola puede
 * correr sin fin sin que se note la costura.
 */
function perfil(base: number, ondas: Onda[]) {
  const puntos: string[] = [];
  for (let x = 0; x <= ANCHO; x += 12) {
    let y = base;
    for (const o of ondas) y += o.alto * Math.sin((2 * Math.PI * o.veces * x) / VUELTA + o.fase);
    puntos.push(`${x},${y.toFixed(1)}`);
  }
  return `M${puntos.join(' L')}`;
}

const OLAS = [
  { clase: styles.olaFondo, cresta: perfil(84, [
    { veces: 1, alto: 30, fase: 0 },
    { veces: 2, alto: 12, fase: 1.3 },
    { veces: 3, alto: 5, fase: 0.4 },
  ]) },
  { clase: styles.olaMedia, cresta: perfil(150, [
    { veces: 2, alto: 20, fase: 2.1 },
    { veces: 3, alto: 9, fase: 0.2 },
    { veces: 5, alto: 4, fase: 1.7 },
  ]) },
  { clase: styles.olaFrente, cresta: perfil(212, [
    { veces: 2, alto: 16, fase: 4.0 },
    { veces: 4, alto: 8, fase: 2.6 },
    { veces: 7, alto: 3, fase: 0.9 },
  ]) },
];

export function VaivenDeColor() {
  return (
    <div className={styles.mar} data-vaiven-mar="" aria-hidden="true">
      <div className={styles.cielo}>
        <div className={styles.cieloAmatista} />
        <div className={styles.cieloRio} />
      </div>

      <div className={styles.marea}>
        {OLAS.map(({ clase, cresta }, i) => (
          <div key={i} className={`${styles.ola} ${clase}`}>
            <svg
              className={styles.franja}
              viewBox={`0 0 ${ANCHO} ${ALTO}`}
              preserveAspectRatio="none"
              focusable="false"
            >
              <defs>
                <linearGradient id={`vaiven-ola-${i}`} x1="0" y1="0" x2="0" y2="1">
                  <stop offset="0" className={styles.tonoArriba} />
                  <stop offset="1" className={styles.tonoAbajo} />
                </linearGradient>
              </defs>
              <path d={`${cresta} L${ANCHO},${ALTO} L0,${ALTO} Z`} fill={`url(#vaiven-ola-${i})`} />
              <path d={cresta} className={styles.espuma} vectorEffect="non-scaling-stroke" />
            </svg>
          </div>
        ))}
      </div>
    </div>
  );
}
