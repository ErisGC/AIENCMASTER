'use client';

import { useEffect } from 'react';

import { useVaiven } from '@/app/lib/preferencias';

/** Una ida y vuelta completa del fondo, en milisegundos. */
const PERIODO_MS = 30_000;
/** Solo se escribe el valor cuando cambia al menos esto: menos repintados. */
const PASO = 0.01;
/** Al apagarlo (o al salir al panel), vuelve a su tono en este tiempo. */
const REGRESO_MS = 900;

let regreso = 0;

function quitar(raiz: HTMLElement) {
  raiz.classList.remove('vaiven');
  raiz.style.removeProperty('--vaiven');
}

function valorActual(raiz: HTMLElement) {
  const v = Number.parseFloat(raiz.style.getPropertyValue('--vaiven'));
  return Number.isFinite(v) ? Math.min(Math.max(v, 0), 1) : 0;
}

/** Lleva el fondo de vuelta a su tono, suave, y luego suelta la clase. */
function regresar(raiz: HTMLElement) {
  cancelAnimationFrame(regreso);
  const desde = valorActual(raiz);
  if (desde <= 0) {
    quitar(raiz);
    return;
  }
  const inicio = performance.now();
  const paso = (ahora: number) => {
    const p = Math.min((ahora - inicio) / REGRESO_MS, 1);
    raiz.style.setProperty('--vaiven', (desde * (1 - p) ** 3).toFixed(3));
    if (p < 1) regreso = requestAnimationFrame(paso);
    else quitar(raiz);
  };
  regreso = requestAnimationFrame(paso);
}

/**
 * Vaivén de color del portal: el fondo de la página va y viene, despacio,
 * entre su tono y uno cercano al punto medio con el otro modo. Mueve la
 * variable --vaiven (0 a 1) del <html>; globals.css hace el resto, incluido
 * afirmar los textos que van sobre el fondo para que se sigan leyendo.
 *
 * Solo corre en el portal público (el panel no lo monta). Se apaga con clic
 * derecho en el botón de sol y luna, y queda guardado.
 */
export function VaivenDeColor() {
  const encendido = useVaiven();

  useEffect(() => {
    if (!encendido) return;
    const raiz = document.documentElement;
    cancelAnimationFrame(regreso);
    raiz.classList.add('vaiven');

    // Si venía regresando, sigue desde donde quedó en vez de saltar.
    let tiempo = (Math.acos(1 - 2 * valorActual(raiz)) * PERIODO_MS) / (2 * Math.PI);
    let anterior: number | null = null;
    let escrito = -1;
    let id = 0;

    const cuadro = (ahora: number) => {
      // Solo cuenta el tiempo con la pestaña a la vista: al volver sigue
      // donde iba, sin saltos.
      if (anterior !== null) tiempo += Math.min(ahora - anterior, 100);
      anterior = ahora;
      const v = (1 - Math.cos((2 * Math.PI * tiempo) / PERIODO_MS)) / 2;
      if (Math.abs(v - escrito) >= PASO) {
        raiz.style.setProperty('--vaiven', v.toFixed(3));
        escrito = v;
      }
      id = requestAnimationFrame(cuadro);
    };
    id = requestAnimationFrame(cuadro);

    return () => {
      cancelAnimationFrame(id);
      regresar(raiz);
    };
  }, [encendido]);

  return null;
}
