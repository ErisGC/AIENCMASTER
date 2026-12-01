import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Recomendaciones del sitio (noviembre de 2026):
 * - Iglesias: "Sede de la AIENC" y ficha reducida (solo nombre y ciudad).
 * - Anuncios: cargo de quien firma.
 *
 * La sede se marca sola en la iglesia que comparte la dirección de la AIENC
 * (Calle 6D # 19-60, El Shaddai), solo si hay exactamente una que coincida.
 */
export class AddChurchFlagsAndSigner1794000000000 implements MigrationInterface {
  name = "AddChurchFlagsAndSigner1794000000000";

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `ALTER TABLE "churches" ADD COLUMN IF NOT EXISTS "isHeadquarters" boolean NOT NULL DEFAULT false`,
    );
    await queryRunner.query(
      `ALTER TABLE "churches" ADD COLUMN IF NOT EXISTS "limitedProfile" boolean NOT NULL DEFAULT false`,
    );
    await queryRunner.query(
      `ALTER TABLE "announcements" ADD COLUMN IF NOT EXISTS "authorPosition" text`,
    );
    await queryRunner.query(`
      WITH sede AS (
        SELECT id FROM "churches"
         WHERE "name" ILIKE '%shaddai%'
           AND "address" ILIKE '%6D%19-60%'
      )
      UPDATE "churches" SET "isHeadquarters" = true
       WHERE id IN (SELECT id FROM sede)
         AND (SELECT count(*) FROM sede) = 1
    `);
  }

  public async down(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(
      `ALTER TABLE "announcements" DROP COLUMN IF EXISTS "authorPosition"`,
    );
    await queryRunner.query(
      `ALTER TABLE "churches" DROP COLUMN IF EXISTS "limitedProfile"`,
    );
    await queryRunner.query(
      `ALTER TABLE "churches" DROP COLUMN IF EXISTS "isHeadquarters"`,
    );
  }
}
