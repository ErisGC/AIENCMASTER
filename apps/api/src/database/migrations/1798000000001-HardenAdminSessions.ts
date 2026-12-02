import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Endurecimiento del acceso administrativo:
 *
 * - admin_devices."deviceKeyHash": llave del dispositivo (cookie HttpOnly). Un
 *   navegador aprobado solo vuelve a entrar con la contraseña si la presenta;
 *   el deviceId solo es una etiqueta legible por scripts. Los dispositivos
 *   existentes quedan en NULL y reciben su llave en el siguiente ingreso.
 * - admin_accounts."credentialsResetAt": último cambio de contraseña hecho por
 *   la principal o recuperación de acceso. Los bloqueos por solicitudes
 *   rechazadas solo cuentan lo ocurrido después.
 * - admin_upload_ticket_uses: usos de los permisos de subida directa, para que
 *   "un solo uso" sobreviva a reinicios y a más de una instancia.
 */
export class HardenAdminSessions1798000000001 implements MigrationInterface {
  name = "HardenAdminSessions1798000000001";

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `ALTER TABLE "admin_devices" ADD COLUMN IF NOT EXISTS "deviceKeyHash" text`,
    );
    await queryRunner.query(
      `ALTER TABLE "admin_accounts" ADD COLUMN IF NOT EXISTS "credentialsResetAt" TIMESTAMP WITH TIME ZONE`,
    );
    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "admin_upload_ticket_uses" (
        "jti" text NOT NULL,
        "uses" integer NOT NULL DEFAULT 1,
        "expiresAt" TIMESTAMP WITH TIME ZONE NOT NULL,
        CONSTRAINT "PK_admin_upload_ticket_uses" PRIMARY KEY ("jti")
      )
    `);
    await queryRunner.query(
      `CREATE INDEX IF NOT EXISTS "IDX_admin_upload_ticket_uses_expires" ON "admin_upload_ticket_uses" ("expiresAt")`,
    );
  }

  public async down(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `DROP INDEX IF EXISTS "IDX_admin_upload_ticket_uses_expires"`,
    );
    await queryRunner.query(`DROP TABLE IF EXISTS "admin_upload_ticket_uses"`);
    await queryRunner.query(
      `ALTER TABLE "admin_accounts" DROP COLUMN IF EXISTS "credentialsResetAt"`,
    );
    await queryRunner.query(
      `ALTER TABLE "admin_devices" DROP COLUMN IF EXISTS "deviceKeyHash"`,
    );
  }
}
