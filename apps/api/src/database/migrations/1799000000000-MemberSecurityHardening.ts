import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Endurecimiento del modo feligrés:
 * - member_rate_limits: conteo de intentos (contraseñas, ingreso, registro,
 *   respaldo, archivos del chat) que sobrevive a reinicios y despliegues. La
 *   llave es un hash: no se guardan correos ni IPs en claro.
 * - members."tempPasswordExpiresAt": la contraseña temporal que entrega un
 *   pastor vence si no se usa.
 * - chat_media: quién subió cada archivo cifrado del chat (para cuotas y para
 *   borrarlos al cerrar la cuenta o cuando envejecen).
 * - Las actualizaciones de una petición ya borrada quedan borradas también
 *   (antes seguían en el muro con el comienzo del motivo borrado).
 */
export class MemberSecurityHardening1799000000000 implements MigrationInterface {
  name = "MemberSecurityHardening1799000000000";

  public async up(q: QueryRunner): Promise<void> {
    await q.query(`
      CREATE TABLE "member_rate_limits" (
        "key" text NOT NULL,
        "hits" integer NOT NULL DEFAULT 0,
        "windowStartedAt" timestamptz NOT NULL DEFAULT now(),
        "blockedUntil" timestamptz,
        "expiresAt" timestamptz NOT NULL,
        "updatedAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_rate_limits" PRIMARY KEY ("key")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_member_rate_limits_expires" ON "member_rate_limits" ("expiresAt")`,
    );

    await q.query(
      `ALTER TABLE "members" ADD COLUMN "tempPasswordExpiresAt" timestamptz`,
    );
    // Las temporales que ya estaban entregadas también vencen.
    await q.query(`
      UPDATE "members" SET "tempPasswordExpiresAt" = now() + interval '72 hours'
       WHERE "mustChangePassword" = true AND "tempPasswordExpiresAt" IS NULL
    `);

    await q.query(`
      CREATE TABLE "chat_media" (
        "id" uuid NOT NULL,
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "publicId" text NOT NULL,
        "bytes" integer NOT NULL,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_chat_media" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_chat_media_member_created" ON "chat_media" ("memberId", "createdAt")`,
    );
    await q.query(
      `CREATE INDEX "IDX_chat_media_created" ON "chat_media" ("createdAt")`,
    );

    await q.query(`
      UPDATE "member_posts" c SET "deletedAt" = p."deletedAt"
        FROM "member_posts" p
       WHERE c."parentId" = p.id AND p."deletedAt" IS NOT NULL AND c."deletedAt" IS NULL
    `);
  }

  public async down(q: QueryRunner): Promise<void> {
    await q.query(`DROP TABLE IF EXISTS "chat_media"`);
    await q.query(
      `ALTER TABLE "members" DROP COLUMN IF EXISTS "tempPasswordExpiresAt"`,
    );
    await q.query(`DROP TABLE IF EXISTS "member_rate_limits"`);
  }
}
