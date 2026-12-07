'use client';

import { useSyncExternalStore } from 'react';

import {
  AMANECER_STORAGE_KEY,
  VAIVEN_STORAGE_KEY,
  VISTA_IGLESIAS_STORAGE_KEY,
  type VistaIglesias,
} from './theme-init';

/*
 * Preferencias del portal que viven como atributos del <html> (el script del
 * <head> los pone antes de pintar) y se guardan en el navegador. Leerlas del
 * atributo hace que todas las instancias coincidan sin pasar estado de mano en
 * mano, igual que la tonalidad.
 */

function guardar(clave: string, valor: string) {
  try {
    localStorage.setItem(clave, valor);
  } catch {
    /* modo privado o almacenamiento bloqueado: vale para esta visita */
  }
}

function suscribir(atributo: string, clave: string, aplicar: (valor: string) => void) {
  return (avisar: () => void) => {
    const observador = new MutationObserver(avisar);
    observador.observe(document.documentElement, {
      attributes: true,
      attributeFilter: [atributo],
    });
    // Si se cambia en otra pestaña, esta también se pone al día.
    const alGuardar = (e: StorageEvent) => {
      if (e.key === clave && e.newValue) aplicar(e.newValue);
    };
    window.addEventListener('storage', alGuardar);
    return () => {
      observador.disconnect();
      window.removeEventListener('storage', alGuardar);
    };
  };
}

/* ─────────── Vaivén de color ─────────── */

function aplicarVaiven(valor: string) {
  document.documentElement.setAttribute('data-vaiven', valor === 'on' ? 'on' : 'off');
}

const suscribirVaiven = suscribir('data-vaiven', VAIVEN_STORAGE_KEY, aplicarVaiven);

export function vaivenEncendido() {
  return document.documentElement.getAttribute('data-vaiven') === 'on';
}

/** Enciende o apaga el vaivén y lo recuerda. Devuelve el estado nuevo. */
export function alternarVaiven() {
  const encender = !vaivenEncendido();
  aplicarVaiven(encender ? 'on' : 'off');
  guardar(VAIVEN_STORAGE_KEY, encender ? 'on' : 'off');
  return encender;
}

export function useVaiven() {
  return useSyncExternalStore(suscribirVaiven, vaivenEncendido, () => false);
}

/* ─────────── Amanecer del panel ─────────── */

function aplicarAmanecer(valor: string) {
  document.documentElement.setAttribute('data-amanecer', valor === 'on' ? 'on' : 'off');
}

const suscribirAmanecer = suscribir('data-amanecer', AMANECER_STORAGE_KEY, aplicarAmanecer);

export function amanecerEncendido() {
  return document.documentElement.getAttribute('data-amanecer') === 'on';
}

/** Enciende o apaga el amanecer del panel y lo recuerda. Devuelve el estado nuevo. */
export function alternarAmanecer() {
  const encender = !amanecerEncendido();
  aplicarAmanecer(encender ? 'on' : 'off');
  guardar(AMANECER_STORAGE_KEY, encender ? 'on' : 'off');
  return encender;
}

export function useAmanecer() {
  return useSyncExternalStore(suscribirAmanecer, amanecerEncendido, () => false);
}

/* ─────────── Vista del directorio de iglesias ─────────── */

function aplicarVista(valor: string) {
  document.documentElement.setAttribute(
    'data-vista-iglesias',
    valor === 'iconos' ? 'iconos' : 'tarjetas',
  );
}

const suscribirVista = suscribir(
  'data-vista-iglesias',
  VISTA_IGLESIAS_STORAGE_KEY,
  aplicarVista,
);

function leerVista(): VistaIglesias {
  return document.documentElement.getAttribute('data-vista-iglesias') === 'iconos'
    ? 'iconos'
    : 'tarjetas';
}

export function elegirVistaIglesias(vista: VistaIglesias) {
  aplicarVista(vista);
  guardar(VISTA_IGLESIAS_STORAGE_KEY, vista);
}

export function useVistaIglesias() {
  return useSyncExternalStore<VistaIglesias>(suscribirVista, leerVista, () => 'tarjetas');
}
