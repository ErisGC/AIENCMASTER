'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';

import { abrirAnuncios } from '@/app/lib/zona-cookie';

import { contarPagina, esNavegadorDeAdministrador } from './Medidor';
import { type Motivo, permiso, puedeUbicar, ubicar } from './ubicacion';
import styles from './PuertaUbicacion.module.css';

/**
 * Lo que se ve antes de los anuncios mientras la persona no ha compartido su
 * zona ni ha elegido «Ver sin compartir». La zona se pide pero no se exige:
 * las directrices oficiales deben poder leerlas todos (Decreto 1377 de 2013,
 * art. 4). Si el navegador ya tiene el permiso, se ubica sin preguntar y el
 * anuncio se abre solo.
 *
 * «Ver sin compartir» es un enlace normal a /ver-sin-compartir, que deja una
 * cookie de sesión y vuelve aquí: funciona aunque no haya JavaScript.
 */

type Fase = 'revisando' | 'pregunta' | 'buscando' | 'fallo' | Motivo;

const TITULOS = {
  anuncio: 'Antes de abrir este anuncio',
  anuncios: 'Antes de ver los anuncios',
  iglesia: 'Antes de ver los anuncios de esta iglesia',
};

const MOTIVOS: Record<Motivo, string> = {
  negada:
    'No compartiste tu zona. Puedes ver los anuncios igual, o compartirla cuando quieras.',
  bloqueada:
    'Tu navegador tiene la ubicación bloqueada para este sitio. Puedes ver los anuncios igual; si quieres compartir tu zona, toca el candado o el ícono junto a la dirección de la página, entra a los permisos y permite la ubicación.',
  'sin-soporte':
    'Este navegador no permite compartir la ubicación. Puedes ver los anuncios igual.',
};

export function PuertaUbicacion({ que }: { que: keyof typeof TITULOS }) {
  const router = useRouter();
  const pathname = usePathname() ?? '/announcements';
  const [fase, setFase] = useState<Fase>('revisando');
  const enLinea = que === 'iglesia';
  const verSinCompartir = `/ver-sin-compartir?volver=${encodeURIComponent(pathname)}`;

  const intentar = useCallback(async () => {
    setFase('buscando');
    const r = await ubicar();
    if (r === 'ok') {
      contarPagina(pathname);
      router.refresh();
    } else if (r === 'negada') {
      // Cerrar el cuadro del navegador no es lo mismo que bloquear el sitio.
      setFase((await permiso()) === 'denied' ? 'bloqueada' : 'negada');
    } else {
      setFase('fallo');
    }
  }, [pathname, router]);

  useEffect(() => {
    let vivo = true;
    void (async () => {
      // El equipo de un administrador no se cuenta ni se ubica.
      if (esNavegadorDeAdministrador()) {
        abrirAnuncios();
        router.refresh();
        return;
      }
      if (!puedeUbicar()) return setFase('sin-soporte');
      const estado = await permiso();
      if (!vivo) return;
      if (estado === 'denied') return setFase('bloqueada');
      if (estado === 'granted') return intentar();
      setFase('pregunta');
    })();
    return () => {
      vivo = false;
    };
    // Solo al llegar a la página.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const sinCompartir = (
    <a href={verSinCompartir} className={styles.no} rel="nofollow" data-ver-sin-compartir>
      Ver sin compartir
    </a>
  );

  const motivo = fase === 'negada' || fase === 'bloqueada' || fase === 'sin-soporte' ? fase : null;

  const contenido = (
    <div className={enLinea ? styles.seccion : styles.tarjeta} data-puerta-zona>
      <span className={styles.icono} aria-hidden>
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8">
          <path d="M12 21s-6.5-5.6-6.5-11a6.5 6.5 0 0 1 13 0c0 5.4-6.5 11-6.5 11Z" />
          <circle cx="12" cy="10" r="2.4" />
        </svg>
      </span>

      <h2 className={styles.titulo}>{TITULOS[que]}</h2>

      {motivo ? (
        <>
          <p className={styles.texto}>{MOTIVOS[motivo]}</p>
          <div className={styles.acciones}>
            {motivo !== 'sin-soporte' && (
              <button type="button" className={styles.si} onClick={() => void intentar()}>
                {motivo === 'bloqueada' ? 'Ya la permití, intentar de nuevo' : 'Compartir mi zona'}
              </button>
            )}
            {sinCompartir}
          </div>
        </>
      ) : (
        <>
          <p className={styles.texto}>
            Nos ayudas mucho si compartes desde qué zona nos visitas: así sabemos a dónde llegan los
            anuncios. Guardamos únicamente la zona aproximada (unos 10 km a la redonda), nunca tu
            ubicación exacta, tu nombre ni tu dirección. Es voluntario: también puedes verlos sin
            compartirla.{' '}
            <Link href="/politica-de-datos#estadisticas" className={styles.enlace}>
              Política de datos
            </Link>
          </p>

          {fase === 'fallo' && (
            <p className={styles.error} role="alert">
              No pudimos saber tu ubicación. Revisa que la ubicación del teléfono esté encendida e
              inténtalo de nuevo, o mira los anuncios sin compartirla.
            </p>
          )}

          {(fase === 'revisando' || fase === 'buscando') && (
            <p className={styles.espera} role="status">
              {fase === 'buscando' ? 'Buscando tu zona…' : 'Un momento…'}
            </p>
          )}

          <div className={styles.acciones}>
            {(fase === 'pregunta' || fase === 'fallo') && (
              <button type="button" className={styles.si} onClick={() => void intentar()}>
                {fase === 'fallo' ? 'Intentar de nuevo' : 'Compartir mi zona'}
              </button>
            )}
            {sinCompartir}
          </div>
        </>
      )}
    </div>
  );

  return enLinea ? contenido : <main className={styles.pagina}>{contenido}</main>;
}
