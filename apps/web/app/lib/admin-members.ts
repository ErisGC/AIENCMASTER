import { adminFetch } from './api';
import { manejarSesionExpirada } from './admin-session-expired';

/** Administración de hermanos (modo feligrés de la app). */

export type MemberStatus = 'PENDING' | 'ACTIVE' | 'SUSPENDED' | 'REJECTED';

export interface AdminMember {
  id: string;
  displayName: string;
  email: string;
  phone: string | null;
  status: MemberStatus;
  photoUrl: string | null;
  churchId: string;
  churchName: string;
  createdAt: string;
  lastSeenAt: string | null;
  joinedWithCode: boolean;
}

export interface MembersSummary {
  pending: number;
  urgent: number;
  reports: number;
  active: number;
}

/** Invitación personal al área de miembros (la emite la Secretaría General). */
export interface MemberInvitation {
  id: string;
  churchId: string;
  churchName: string;
  displayName: string;
  email: string;
  hint: string;
  expiresAt: string;
  revokedAt: string | null;
  createdAt: string;
  estado: 'ACTIVA' | 'USADA' | 'VENCIDA' | 'REVOCADA';
}

export interface NewInvitation {
  id: string;
  code: string;
  expiresAt: string;
  displayName: string;
  email: string;
  churchName: string;
}

export type FuncionArea =
  | 'directorio'
  | 'denunciasYBloqueos'
  | 'muroYOracion'
  | 'gruposDelChat'
  | 'mensajesPrivados';

export interface EstadoAreaPanel {
  etapa: 1 | 2 | 3 | 4;
  nota: string;
  cambiadaEn: string | null;
  funciones: Record<FuncionArea, boolean>;
  etapas: Array<{ etapa: number; nombre: string; funciones: FuncionArea[] }>;
}

export interface AdminPost {
  id: string;
  kind: 'POST' | 'PRAYER' | 'UPDATE';
  body: string;
  visibility: 'CHURCH' | 'ASSOCIATION' | 'PASTORS';
  urgentStatus: string;
  createdAt: string;
  hiddenAt: string | null;
  prayerCount: number;
  churchName: string;
  authorId: string;
  authorName: string;
  authorPhoto: string | null;
}

export interface MemberReportRow {
  id: string;
  targetType: 'POST' | 'COMMENT' | 'MEMBER' | 'MESSAGE';
  targetId: string;
  reason: string;
  details: string;
  evidence: string | null;
  status: string;
  createdAt: string;
  churchName: string;
  reporterName: string;
  target: { body?: string; authorName?: string; hiddenAt?: string | null } | null;
}

async function req<T>(path: string, init?: RequestInit): Promise<T> {
  const conCuerpo = init?.body !== undefined && init?.body !== null;
  const res = await adminFetch(path, {
    ...init,
    headers: conCuerpo ? { 'Content-Type': 'application/json' } : undefined,
    credentials: 'include',
    cache: 'no-store',
  });
  if (!res.ok) {
    if (res.status === 401) manejarSesionExpirada(path);
    let mensaje = 'No se pudo completar. Intenta de nuevo.';
    try {
      const j = (await res.json()) as { message?: unknown };
      const m = Array.isArray(j.message) ? j.message[0] : j.message;
      if (typeof m === 'string' && /[áéíóúñ]|^[A-ZÁÉÍÓÚ][a-záéíóúñ ]+/.test(m)) mensaje = m;
    } catch {
      /* sin cuerpo */
    }
    if (res.status === 403 && mensaje.startsWith('No se pudo')) {
      mensaje = 'No tienes permiso para gestionar los hermanos de esa iglesia.';
    }
    throw new Error(mensaje);
  }
  if (res.status === 204) return undefined as T;
  return (await res.json()) as T;
}

export const membersApi = {
  summary: () => req<MembersSummary>('/admin/members/summary'),
  list: (status?: MemberStatus, q?: string) => {
    const p = new URLSearchParams();
    if (status) p.set('status', status);
    if (q) p.set('q', q);
    const qs = p.toString();
    return req<AdminMember[]>(`/admin/members${qs ? `?${qs}` : ''}`);
  },
  decide: (id: string, action: 'approve' | 'reject' | 'suspend' | 'reactivate') =>
    req<{ id: string; status: MemberStatus }>(`/admin/members/${id}/decision`, {
      method: 'POST',
      body: JSON.stringify({ action }),
    }),
  resetPassword: (id: string) =>
    req<{ temporaryPassword: string }>(`/admin/members/${id}/reset-password`, { method: 'POST' }),
  invitations: () => req<MemberInvitation[]>('/admin/members/invitations'),
  createInvitation: (input: {
    churchId: string;
    displayName: string;
    email: string;
    expiresInDays: number;
  }) =>
    req<NewInvitation>('/admin/members/invitations', {
      method: 'POST',
      body: JSON.stringify(input),
    }),
  revokeInvitation: (id: string) =>
    req<void>(`/admin/members/invitations/${id}`, { method: 'DELETE' }),
  area: () => req<EstadoAreaPanel>('/admin/members/area'),
  setArea: (stage: number, note: string) =>
    req<EstadoAreaPanel>('/admin/members/area', {
      method: 'PUT',
      body: JSON.stringify({ stage, note }),
    }),
  urgent: () => req<AdminPost[]>('/admin/members/urgent'),
  decideUrgent: (id: string, approve: boolean) =>
    req<unknown>(`/admin/members/posts/${id}/urgent`, { method: 'POST', body: JSON.stringify({ approve }) }),
  confidential: () => req<AdminPost[]>('/admin/members/confidential'),
  reports: () => req<MemberReportRow[]>('/admin/members/reports'),
  resolveReport: (id: string, action: 'DISMISS' | 'HIDE' | 'SUSPEND', note?: string) =>
    req<void>(`/admin/members/reports/${id}/resolve`, {
      method: 'POST',
      body: JSON.stringify({ action, note }),
    }),
};
