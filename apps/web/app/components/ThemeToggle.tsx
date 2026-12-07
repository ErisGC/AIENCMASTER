'use client';

import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';

import {
  alternarAmanecer,
  alternarVaiven,
  useAmanecer,
  useVaiven,
} from '@/app/lib/preferencias';
import { useIsClient } from '@/app/lib/useIsClient';
import { useTheme } from '@/app/lib/useTheme';
import styles from './ThemeToggle.module.css';

function SunIcon() {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round">
      <circle cx="12" cy="12" r="4" />
      <path d="M12 2.5v2.3" />
      <path d="M12 19.2v2.3" />
      <path d="m5.4 5.4 1.6 1.6" />
      <path d="m17 17 1.6 1.6" />
      <path d="M2.5 12h2.3" />
      <path d="M19.2 12h2.3" />
      <path d="m5.4 18.6 1.6-1.6" />
      <path d="M17 7l1.6-1.6" />
    </svg>
  );
}

function MoonIcon() {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinejoin="round">
      <path d="M19 13.2A7.6 7.6 0 0 1 10.8 5a8.2 8.2 0 1 0 8.2 8.2Z" />
    </svg>
  );
}

type Props = {
  /** Clase del contenedor que le da forma según dónde va (barra, panel...). */
  className?: string;
  /** Muestra el nombre del modo al lado del ícono. */
  withLabel?: boolean;
  /**
   * En el portal público el clic derecho (o dejarlo presionado, en pantallas
   * táctiles) enciende o apaga el vaivén de color del fondo.
   */
  conVaiven?: boolean;
  /** Lo mismo en el panel, pero con el amanecer de fondo. */
  conAmanecer?: boolean;
};

const FONDOS = {
  vaiven: {
    nombre: 'el vaivén de color',
    encendido: 'Vaivén de color encendido.',
    apagado: 'Vaivén de color apagado.',
    alternar: alternarVaiven,
  },
  amanecer: {
    nombre: 'el amanecer de fondo',
    encendido: 'Amanecer encendido.',
    apagado: 'Amanecer apagado.',
    alternar: alternarAmanecer,
  },
} as const;

/** Cuánto hay que sostener el dedo para que cuente como presión larga. */
const PRESION_LARGA_MS = 550;
/** Si el dedo se corre más que esto, era un desplazamiento y no una presión. */
const HOLGURA_PX = 10;

/**
 * Botón de sol y luna para alternar entre el modo claro (Nueva Jerusalén) y el
 * oscuro. Los dos íconos se pintan siempre y el CSS muestra el que toca según
 * el data-theme del documento, así no hay parpadeo al cargar.
 */
export function ThemeToggle({
  className,
  withLabel = false,
  conVaiven = false,
  conAmanecer = false,
}: Props) {
  const { theme, toggleTheme } = useTheme();
  const vaiven = useVaiven();
  const amanecer = useAmanecer();
  const fondo = conVaiven ? FONDOS.vaiven : conAmanecer ? FONDOS.amanecer : null;
  const fondoEncendido = conVaiven ? vaiven : amanecer;
  const esCliente = useIsClient();
  const [aviso, setAviso] = useState<string | null>(null);
  const [presionando, setPresionando] = useState(false);
  const reloj = useRef<number | undefined>(undefined);
  const espera = useRef<number | undefined>(undefined);
  const inicio = useRef<{ x: number; y: number } | null>(null);
  const ultimoToque = useRef(0);
  const saltarClic = useRef(false);
  const nextLabel = theme === 'light' ? 'Cambiar a modo oscuro' : 'Cambiar a modo claro';
  const titulo = fondo
    ? `${nextLabel}. Clic derecho o dejarlo presionado: ${fondoEncendido ? 'apagar' : 'encender'} ${fondo.nombre}`
    : nextLabel;

  useEffect(
    () => () => {
      window.clearTimeout(reloj.current);
      window.clearTimeout(espera.current);
    },
    [],
  );

  const alternar = (tactil: boolean) => {
    if (!fondo) return;
    const encendido = fondo.alternar();
    const comoVolver = tactil
      ? 'Deja presionado este botón para volver a encenderlo.'
      : 'Clic derecho en este botón para volver a encenderlo.';
    setAviso(encendido ? fondo.encendido : `${fondo.apagado} ${comoVolver}`);
    window.clearTimeout(reloj.current);
    reloj.current = window.setTimeout(() => setAviso(null), 3600);
  };

  const soltar = () => {
    window.clearTimeout(espera.current);
    inicio.current = null;
    setPresionando(false);
    // El clic que sigue a la presión larga llega enseguida; si no llega (hay
    // navegadores que no lo mandan), que no se coma el siguiente.
    if (saltarClic.current) {
      window.setTimeout(() => {
        saltarClic.current = false;
      }, 400);
    }
  };

  // En pantallas táctiles: dejar el dedo sobre el botón alterna el vaivén.
  const alPresionar = (e: React.PointerEvent) => {
    saltarClic.current = false;
    if (!fondo || e.pointerType === 'mouse') return;
    ultimoToque.current = performance.now();
    inicio.current = { x: e.clientX, y: e.clientY };
    setPresionando(true);
    window.clearTimeout(espera.current);
    espera.current = window.setTimeout(() => {
      inicio.current = null;
      setPresionando(false);
      // Al levantar el dedo llega un clic: ese no debe cambiar el modo.
      saltarClic.current = true;
      navigator.vibrate?.(12);
      alternar(true);
    }, PRESION_LARGA_MS);
  };

  const alMover = (e: React.PointerEvent) => {
    const p = inicio.current;
    if (p && Math.hypot(e.clientX - p.x, e.clientY - p.y) > HOLGURA_PX) soltar();
  };

  const alClic = () => {
    if (saltarClic.current) {
      saltarClic.current = false;
      return;
    }
    toggleTheme();
  };

  const alClicDerecho = (e: React.MouseEvent) => {
    if (!fondo) return;
    e.preventDefault();
    // En Android la presión larga también abre este menú: ya se atendió arriba.
    const tipo = (e.nativeEvent as Partial<PointerEvent>).pointerType;
    if (tipo === 'touch' || tipo === 'pen' || performance.now() - ultimoToque.current < 1500) {
      return;
    }
    alternar(false);
  };

  return (
    <>
    <button
      type="button"
      onClick={alClic}
      onContextMenu={alClicDerecho}
      onPointerDown={alPresionar}
      onPointerMove={alMover}
      onPointerUp={soltar}
      onPointerCancel={soltar}
      onPointerLeave={soltar}
      data-presionando={presionando ? 'si' : undefined}
      className={`${styles.toggle} ${fondo ? styles.conVaiven : ''} ${className ?? ''}`}
      aria-label={nextLabel}
      title={titulo}
    >
      <span className={styles.icons} aria-hidden>
        <span className={styles.moon}>
          <MoonIcon />
        </span>
        <span className={styles.sun}>
          <SunIcon />
        </span>
      </span>
      {withLabel && (
        <span className={styles.label}>
          <span className={styles.labelLight}>Modo oscuro</span>
          <span className={styles.labelDark}>Modo claro</span>
        </span>
      )}
    </button>
    {esCliente &&
      createPortal(
        <div className={styles.aviso} role="status" aria-live="polite" data-visible={aviso ? 'si' : 'no'}>
          {aviso}
        </div>,
        document.body,
      )}
    </>
  );
}
