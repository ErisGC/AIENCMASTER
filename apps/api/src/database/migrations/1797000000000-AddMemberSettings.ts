import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Ajustes nuevos del modo feligrés:
 * - silenciar a una persona en el muro (member_mutes), aparte del bloqueo:
 *   no corta el chat ni oculta su perfil, solo saca sus publicaciones del
 *   muro y de la franja de urgentes;
 * - en cada chat, silencio con vencimiento ("mutedUntil", null = siempre),
 *   fijado ("pinnedAt") y archivado ("archivedAt").
 *
 * Además limpia los tokens de push de sesiones que ya estaban cerradas: hasta
 * ahora cerrar las demás sesiones (cambio de contraseña, contraseña temporal,
 * suspensión) no los borraba y esos teléfonos seguían recibiendo avisos.
 */
export class AddMemberSettings1797000000000 implements MigrationInterface {
  name = "AddMemberSettings1797000000000";

  public async up(q: QueryRunner): Promise<void> {
    await q.query(`
      CREATE TABLE "member_mutes" (
        "muterId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "mutedId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_mutes" PRIMARY KEY ("muterId", "mutedId")
      )
    `);
    // Para que borrar una cuenta no recorra toda la tabla buscando a quién silenciaron.
    await q.query(
      `CREATE INDEX "IDX_member_mutes_muted" ON "member_mutes" ("mutedId")`,
    );

    await q.query(`
      ALTER TABLE "chat_members"
        ADD COLUMN "mutedUntil" timestamptz,
        ADD COLUMN "pinnedAt" timestamptz,
        ADD COLUMN "archivedAt" timestamptz
    `);

    await q.query(`
      DELETE FROM "member_push_tokens" t
       USING "member_sessions" s
       WHERE s."id" = t."sessionId" AND s."revokedAt" IS NOT NULL
    `);
  }

  public async down(q: QueryRunner): Promise<void> {
    await q.query(`
      ALTER TABLE "chat_members"
        DROP COLUMN IF EXISTS "archivedAt",
        DROP COLUMN IF EXISTS "pinnedAt",
        DROP COLUMN IF EXISTS "mutedUntil"
    `);
    await q.query(`DROP TABLE IF EXISTS "member_mutes"`);
  }
}
