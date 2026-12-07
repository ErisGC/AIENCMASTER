import styles from './page.module.css';
import { requireActiveAdminSession, serverAdminFetch } from '@/app/lib/server-admin-session';
import type { Church } from '@/app/lib/admin-churches';
import { EditChurchClient } from './EditChurchClient';

export default async function AdminChurchEditPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const session = await requireActiveAdminSession();
  const { id } = await params;
  const church = await serverAdminFetch<Church>(`/admin/churches/${id}`);

  // Cada sección sale según el permiso que la API exige para ella. Antes la
  // página mostraba todo a cualquiera asignado a la iglesia, y un tesorero
  // veía cuatro "No tienes permisos" al intentar guardar.
  const account = session.account;
  const isRoot = account?.role === 'ROOT';
  const principal =
    isRoot && (session.device?.principal ?? session.device?.roleScope === 'ROOT_DEVICE');
  const gestorGlobal =
    isRoot || (account?.globalPermissions ?? []).includes('MANAGE_CHURCHES');
  const propios =
    account?.churchAssignments?.find((a) => a.churchId === id)?.permissions ?? [];
  const puede = (permiso: string) => isRoot || propios.includes(permiso);

  return (
    <main className={styles.page}>
      <EditChurchClient
        initialChurch={church}
        // Nombre, activa, sede y ficha reducida: quien gestiona todas.
        canToggle={gestorGlobal}
        // Crear y borrar iglesias: la cuenta principal desde su dispositivo.
        canDelete={!!principal}
        canEditInfo={gestorGlobal || puede('EDIT_CHURCH_INFO')}
        canDirectors={puede('MANAGE_DIRECTORS')}
        canAnnouncements={puede('MANAGE_CHURCH_ANNOUNCEMENTS')}
      />
    </main>
  );
}
