'use client';

import { elegirVistaIglesias, useVistaIglesias } from '@/app/lib/preferencias';

import styles from './ChurchesPage.module.css';

function IconoTarjetas() {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinejoin="round">
      <rect x="3.5" y="4" width="7.5" height="16" rx="2" />
      <rect x="13" y="4" width="7.5" height="16" rx="2" />
    </svg>
  );
}

function IconoIconos() {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinejoin="round">
      <rect x="4" y="4" width="6" height="6" rx="1.6" />
      <rect x="14" y="4" width="6" height="6" rx="1.6" />
      <rect x="4" y="14" width="6" height="6" rx="1.6" />
      <rect x="14" y="14" width="6" height="6" rx="1.6" />
    </svg>
  );
}

/**
 * Elige cómo se ve el directorio: tarjetas (por defecto) o íconos. Queda
 * guardado en el navegador; el script del <head> lo aplica antes de pintar,
 * así que al volver no hay parpadeo de una vista a la otra.
 */
export function VistaSelector() {
  const vista = useVistaIglesias();

  return (
    <div className={styles.vistas} role="group" aria-label="Ver las iglesias como">
      <span className={styles.vistasEtiqueta}>Ver como</span>
      <button
        type="button"
        className={styles.vistaBoton}
        data-vista="tarjetas"
        aria-pressed={vista === 'tarjetas'}
        onClick={() => elegirVistaIglesias('tarjetas')}
      >
        <IconoTarjetas />
        Tarjetas
      </button>
      <button
        type="button"
        className={styles.vistaBoton}
        data-vista="iconos"
        aria-pressed={vista === 'iconos'}
        onClick={() => elegirVistaIglesias('iconos')}
      >
        <IconoIconos />
        Íconos
      </button>
    </div>
  );
}
