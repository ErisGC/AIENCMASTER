import { adminFetch } from './api';
import { manejarSesionExpirada } from './admin-session-expired';

/**
 * Monitoreo de administradores para la cuenta principal (API
 * admin/monitoring). Formato completo en docs/PANEL_AMANECER_Y_MONITOREO.md.
 */

export type CategoriaMonitoreo =
  | 'acceso'
  | 'fallido'
  | 'anuncios'
  | 'eventos'
  | 'informes'
  | 'iglesias'
  | 'cuentas'
  | 'portal'
  | 'perfil'
  | 'otros';

export const CATEGORIAS_MONITOREO: Array<{ clave: CategoriaMonitoreo; etiqueta: string; color: string }> = [
  { clave: 'anuncios', etiqueta: 'Anuncios', color: 'var(--gem-sapphire)' },
  { clave: 'eventos', etiqueta: 'Eventos', color: 'var(--gem-emerald)' },
  { clave: 'informes', etiqueta: 'Informes', color: 'var(--gem-topaz)' },
  { clave: 'iglesias', etiqueta: 'Iglesias', color: 'var(--gem-amethyst)' },
  { clave: 'cuentas', etiqueta: 'Cuentas y permisos', color: '#5B8DB8' },
  { clave: 'portal', etiqueta: 'Portal', color: '#4FA3A0' },
  { clave: 'perfil', etiqueta: 'Perfil', color: '#9AA7B8' },
  { clave: 'acceso', etiqueta: 'Accesos', color: '#7C93C3' },
  { clave: 'fallido', etiqueta: 'Intentos fallidos', color: 'var(--gem-ruby)' },
  { clave: 'otros', etiqueta: 'Otros', color: '#A0A4AC' },
];

export function colorCategoria(clave: string) {
  return CATEGORIAS_MONITOREO.find((c) => c.clave === clave)?.color ?? '#A0A4AC';
}

export type EstadoAdmin = 'en_linea' | 'reciente' | 'inactivo' | 'desactivado';
export type NivelAlerta = 'alta' | 'media' | 'baja';

export interface TotalesMonitoreo {
  acciones: number;
  cambios: number;
  ingresos: number;
  fallidos: number;
}

export interface DiaMonitoreo extends TotalesMonitoreo {
  dia: string;
  total: number;
}

export interface AdminMonitoreado {
  id: string;
  username: string;
  displayName: string;
  role: 'ROOT' | 'ADMIN';
  isActive: boolean;
  profilePhotoUrl: string | null;
  creado: string;
  ultimoIngreso: string | null;
  ultimaActividad: string | null;
  estado: EstadoAdmin;
  iglesias: Array<{ id: string; name: string }>;
  permisos: { globales: string[]; porIglesia: number };
  dispositivos: { total: number; activos: number; web: number; app: number };
  totales: TotalesMonitoreo;
  porCategoria: Partial<Record<CategoriaMonitoreo, number>>;
  serie: number[];
  ultimaAccion: {
    actionType: string;
    etiqueta: string;
    descripcion: string;
    categoria: CategoriaMonitoreo;
    createdAt: string;
  } | null;
  ips: number;
}

export interface AlertaMonitoreo {
  id: string;
  nivel: NivelAlerta;
  tipo: string;
  titulo: string;
  detalle: string;
  adminId: string | null;
  adminNombre: string | null;
  createdAt: string;
}

export interface VistaGeneralMonitoreo {
  desde: string;
  hasta: string;
  generado: string;
  dias: string[];
  categorias: Array<{ clave: CategoriaMonitoreo; etiqueta: string; total: number }>;
  totales: TotalesMonitoreo & { adminsConActividad: number; enLinea: number; alertas: number };
  serie: DiaMonitoreo[];
  mapaCalor: number[][];
  admins: AdminMonitoreado[];
  alertas: AlertaMonitoreo[];
}

export interface DetalleMonitoreo {
  admin: AdminMonitoreado;
  dias: string[];
  desde: string;
  hasta: string;
  serie: DiaMonitoreo[];
  mapaCalor: number[][];
  porCategoria: Array<{ clave: CategoriaMonitoreo; etiqueta: string; total: number }>;
  acciones: Array<{ actionType: string; etiqueta: string; total: number }>;
  iglesias: Array<{ id: string; name: string; total: number }>;
  dispositivos: Array<{
    id: string;
    nombre: string;
    tipo: 'WEB' | 'APP';
    estado: string;
    navegador: string | null;
    ip: string | null;
    ultimaVez: string | null;
    creado: string;
    enLinea: boolean;
  }>;
  ips: Array<{ ip: string; veces: number; ultimaVez: string }>;
  horario: {
    primeraHora: string | null;
    ultimaHora: string | null;
    horaPico: number | null;
    diasActivos: number;
  };
  alertas: AlertaMonitoreo[];
}

export interface RenglonMonitoreo {
  id: string;
  createdAt: string;
  actionType: string;
  etiqueta: string;
  categoria: CategoriaMonitoreo;
  descripcion: string;
  targetType: string | null;
  targetId: string | null;
  iglesia: { id: string; name: string } | null;
  actor: { id: string; displayName: string; username: string; role: string } | null;
  dispositivo: { id: string; nombre: string; tipo: 'WEB' | 'APP' } | null;
  ip: string | null;
  navegador: string | null;
  alerta: boolean;
}

export interface PaginaMonitoreo {
  items: RenglonMonitoreo[];
  siguiente: string | null;
}

export interface FiltroLinea {
  from: string;
  to: string;
  actor?: string;
  categoria?: string;
  q?: string;
  soloAlertas?: boolean;
  antes?: string | null;
  limite?: number;
}

async function pedir<T>(path: string): Promise<T> {
  let res: Response;
  try {
    res = await adminFetch(path, { credentials: 'include', cache: 'no-store' });
  } catch {
    throw new Error('No se pudo contactar el servidor. Revisa tu conexión.');
  }
  if (!res.ok) {
    if (res.status === 401) manejarSesionExpirada(path);
    throw new Error(
      res.status === 403
        ? 'El monitoreo solo se ve desde un dispositivo de la cuenta principal.'
        : res.status === 404
          ? 'No encontramos esa cuenta.'
          : 'No se pudo cargar el monitoreo.',
    );
  }
  return (await res.json()) as T;
}

export function adminGetMonitoreo(from: string, to: string) {
  return pedir<VistaGeneralMonitoreo>(`/admin/monitoring/overview?from=${from}&to=${to}`);
}

export function adminGetMonitoreoCuenta(id: string, from: string, to: string) {
  return pedir<DetalleMonitoreo>(
    `/admin/monitoring/accounts/${encodeURIComponent(id)}?from=${from}&to=${to}`,
  );
}

export function adminGetLineaDeTiempo(f: FiltroLinea) {
  const p = new URLSearchParams({ from: f.from, to: f.to });
  if (f.actor) p.set('actor', f.actor);
  if (f.categoria) p.set('categoria', f.categoria);
  if (f.q?.trim()) p.set('q', f.q.trim());
  if (f.soloAlertas) p.set('soloAlertas', '1');
  if (f.antes) p.set('antes', f.antes);
  if (f.limite) p.set('limite', String(f.limite));
  return pedir<PaginaMonitoreo>(`/admin/monitoring/timeline?${p.toString()}`);
}
