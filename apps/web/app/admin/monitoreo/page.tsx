import { requireRootSecuritySession } from '@/app/lib/server-admin-session';

import { MonitoreoClient } from './MonitoreoClient';

export const metadata = { title: 'Monitoreo · Panel AIENC' };

/** Solo la cuenta principal, desde un dispositivo principal. */
export default async function AdminMonitoreoPage() {
  await requireRootSecuritySession();
  return <MonitoreoClient />;
}
