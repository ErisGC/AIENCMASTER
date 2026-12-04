import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Área de miembros por etapas (propuesta del 3 de diciembre de 2026):
 *
 * - `member_area_settings`: la etapa vigente, que arranca en 1. La cambia la
 *   cuenta principal cuando la Junta decide abrir la siguiente.
 * - Invitaciones personales: cada código queda ligado a una persona (nombre
 *   y correo). Los códigos de iglesia de varios usos que hubiera se revocan:
 *   ya no se entra con ellos.
 * - Datos mínimos: se quita el cumpleaños (no hace falta para el área) y se
 *   guarda cuándo y qué versión de la autorización de datos aceptó cada uno.
 * - El directorio es voluntario: quien no eligió aparecer deja de salir.
 */
export class AreaDeMiembrosPorEtapas1800000000000 implements MigrationInterface {
  name = "AreaDeMiembrosPorEtapas1800000000000";

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "member_area_settings" (
        "id" smallint PRIMARY KEY,
        "stage" smallint NOT NULL DEFAULT 1,
        "note" text NOT NULL DEFAULT '',
        "changedAt" timestamptz,
        "changedByAdminAccountId" uuid,
        CONSTRAINT "CHK_member_area_settings_id" CHECK ("id" = 1),
        CONSTRAINT "CHK_member_area_settings_stage" CHECK ("stage" BETWEEN 1 AND 4)
      )`);
    await queryRunner.query(
      `INSERT INTO "member_area_settings" ("id", "stage") VALUES (1, 1) ON CONFLICT ("id") DO NOTHING`,
    );

    await queryRunner.query(
      `ALTER TABLE "member_join_codes" ADD COLUMN IF NOT EXISTS "displayName" text`,
    );
    await queryRunner.query(
      `ALTER TABLE "member_join_codes" ADD COLUMN IF NOT EXISTS "email" text`,
    );
    await queryRunner.query(
      `CREATE INDEX IF NOT EXISTS "IDX_member_join_codes_email" ON "member_join_codes" ("email")`,
    );
    await queryRunner.query(
      `UPDATE "member_join_codes" SET "revokedAt" = now()
        WHERE "email" IS NULL AND "revokedAt" IS NULL`,
    );

    await queryRunner.query(
      `ALTER TABLE "members" ADD COLUMN IF NOT EXISTS "dataConsentAt" timestamptz`,
    );
    await queryRunner.query(
      `ALTER TABLE "members" ADD COLUMN IF NOT EXISTS "dataConsentVersion" text`,
    );
    await queryRunner.query(`ALTER TABLE "members" DROP COLUMN IF EXISTS "birthday"`);
    await queryRunner.query(
      `UPDATE "members" SET "privacy" = "privacy" - 'birthday' WHERE "privacy" ? 'birthday'`,
    );
  }

  public async down(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(`ALTER TABLE "members" ADD COLUMN IF NOT EXISTS "birthday" date`);
    await queryRunner.query(`ALTER TABLE "members" DROP COLUMN IF EXISTS "dataConsentVersion"`);
    await queryRunner.query(`ALTER TABLE "members" DROP COLUMN IF EXISTS "dataConsentAt"`);
    await queryRunner.query(`DROP INDEX IF EXISTS "IDX_member_join_codes_email"`);
    await queryRunner.query(`ALTER TABLE "member_join_codes" DROP COLUMN IF EXISTS "email"`);
    await queryRunner.query(`ALTER TABLE "member_join_codes" DROP COLUMN IF EXISTS "displayName"`);
    await queryRunner.query(`DROP TABLE IF EXISTS "member_area_settings"`);
  }
}
