/*
 * Constantes de la tonalidad que necesitan tanto el layout (servidor) como el
 * hook useTheme (cliente). Viven aquí, sin 'use client', porque un componente
 * de servidor no puede leer valores exportados desde un módulo de cliente.
 */

export type Theme = 'light' | 'dark';

/** Una sola preferencia para el portal y el panel. */
export const THEME_STORAGE_KEY = 'aienc-theme';
/** Clave anterior (solo portal). Se lee para no perder la elección guardada. */
export const LEGACY_THEME_STORAGE_KEY = 'theme:public';

export const THEME_COLOR: Record<Theme, string> = {
  light: '#F5F9FD',
  dark: '#08121F',
};

/**
 * Vaivén de color del fondo en el portal (el mar con olas). Se apaga o se
 * enciende con clic derecho en el botón de sol y luna, o dejándolo presionado
 * en pantallas táctiles; si no hay nada guardado, arranca encendido salvo que
 * el sistema pida reducir el movimiento.
 */
export const VAIVEN_STORAGE_KEY = 'aienc-vaiven';

/**
 * Amanecer de fondo del panel de administración (alba, salida del sol y
 * mañana). Mismo criterio que el vaivén: arranca encendido salvo que el
 * sistema pida reducir el movimiento, y se apaga desde el botón de sol y luna
 * o desde la fila "Amanecer de fondo" de la barra lateral.
 */
export const AMANECER_STORAGE_KEY = 'aienc-amanecer';

/** Cómo se ve el directorio de iglesias: tarjetas (por defecto) o íconos. */
export const VISTA_IGLESIAS_STORAGE_KEY = 'aienc-vista-iglesias';
export type VistaIglesias = 'tarjetas' | 'iconos';

/**
 * Corre en el <head> antes de pintar: aplica la tonalidad guardada para que la
 * página no parpadee con la otra al cargar (si no hay nada guardado, claro), y
 * deja en el documento las otras preferencias (vaivén, amanecer del panel y
 * vista de iglesias) para que el CSS las tome desde el primer cuadro.
 */
export const THEME_INIT_SCRIPT = `(function(){var d=document.documentElement;function g(k){try{return localStorage.getItem(k);}catch(e){return null;}}var t='light';var s=g('${THEME_STORAGE_KEY}');if(s!=='light'&&s!=='dark'){s=g('${LEGACY_THEME_STORAGE_KEY}');}if(s==='dark'||s==='light'){t=s;}d.setAttribute('data-theme',t);var v=g('${VAIVEN_STORAGE_KEY}');var r=!!(window.matchMedia&&window.matchMedia('(prefers-reduced-motion: reduce)').matches);d.setAttribute('data-vaiven',v==='on'||(v!=='off'&&!r)?'on':'off');var a=g('${AMANECER_STORAGE_KEY}');d.setAttribute('data-amanecer',a==='on'||(a!=='off'&&!r)?'on':'off');d.setAttribute('data-vista-iglesias',g('${VISTA_IGLESIAS_STORAGE_KEY}')==='iconos'?'iconos':'tarjetas');function m(){var e=document.querySelector('meta[name="theme-color"]');if(e){e.setAttribute('content',d.getAttribute('data-theme')==='dark'?'${THEME_COLOR.dark}':'${THEME_COLOR.light}');}}m();document.addEventListener('DOMContentLoaded',m);})();`;
