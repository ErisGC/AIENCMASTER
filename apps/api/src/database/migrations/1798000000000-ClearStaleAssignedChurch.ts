import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Limpia el campo antiguo `admin_accounts.assignedChurchId` cuando ya no hay
 * una asignación real (admin_church_assignments) para esa cuenta e iglesia.
 *
 * Hasta ahora, retirar a un administrador de una iglesia borraba la
 * asignación pero dejaba este campo apuntando a ella, y un servicio que corría
 * en cada arranque ("migrador legacy") veía el campo suelto y le volvía a
 * crear la asignación con TODOS los permisos de iglesia. Ese servicio ya no
 * existe; esta migración deja los datos guardados coherentes para que ningún
 * puntero viejo vuelva a dar acceso.
 *
 * Los permisos nunca se leen de este campo (solo de las asignaciones), así que
 * limpiarlo no quita acceso a nadie.
 *
 * El acceso que el migrador YA haya restaurado no se puede distinguir aquí de
 * uno concedido a propósito: eso hay que revisarlo a mano (ver el informe de
 * seguridad y la consulta de auditoría que lo acompaña).
 */
export class ClearStaleAssignedChurch1798000000000 implements MigrationInterface {
  name = "ClearStaleAssignedChurch1798000000000";

  public async up(queryRunner: QueryRunner): Promise<void> {
    // Si la cuenta conserva otras iglesias, el puntero pasa a la más antigua de
    // ellas; si no le queda ninguna, queda en NULL.
    await queryRunner.query(`
      UPDATE "admin_accounts" a
         SET "assignedChurchId" = (
               SELECT x."churchId"
                 FROM "admin_church_assignments" x
                WHERE x."adminAccountId" = a."id"
                ORDER BY x."createdAt" ASC, x."id" ASC
                LIMIT 1
             )
       WHERE a."assignedChurchId" IS NOT NULL
         AND NOT EXISTS (
               SELECT 1
                 FROM "admin_church_assignments" x
                WHERE x."adminAccountId" = a."id"
                  AND x."churchId" = a."assignedChurchId"
             )
    `);
  }

  public async down(): Promise<void> {
    // No hay vuelta atrás con sentido: restaurar los punteros viejos solo
    // serviría para volver a abrir la puerta que esta migración cierra.
  }
}
