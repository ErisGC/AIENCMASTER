import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Mensajería cifrada de punta a punta (fase 2). El servidor solo guarda:
 * - las claves PÚBLICAS de cada dispositivo (identidad, prefirmada y de un
 *   solo uso) para que otros puedan abrir conversación;
 * - los sobres cifrados hasta que el dispositivo destino los recibe (después
 *   se borra el contenido);
 * - quién está en cada chat y los estados de entrega y lectura.
 * Nunca el texto, ni las fotos o audios descifrados.
 */
export class AddChat1796000000000 implements MigrationInterface {
  name = "AddChat1796000000000";

  public async up(q: QueryRunner): Promise<void> {
    await q.query(
      `CREATE TYPE "chat_kind" AS ENUM ('DIRECT', 'GROUP', 'CHANNEL')`,
    );
    await q.query(`CREATE TYPE "chat_role" AS ENUM ('ADMIN', 'MEMBER')`);

    await q.query(`
      CREATE TABLE "member_devices" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "sessionId" uuid NOT NULL REFERENCES "member_sessions"("id") ON DELETE CASCADE,
        "identityKey" text NOT NULL,
        "signingKey" text NOT NULL,
        "signedPreKeyId" integer NOT NULL,
        "signedPreKey" text NOT NULL,
        "signedPreKeySignature" text NOT NULL,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        "lastSeenAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_devices" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE UNIQUE INDEX "UQ_member_devices_session" ON "member_devices" ("sessionId")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_devices_member" ON "member_devices" ("memberId")`,
    );

    await q.query(`
      CREATE TABLE "member_prekeys" (
        "deviceId" uuid NOT NULL REFERENCES "member_devices"("id") ON DELETE CASCADE,
        "keyId" integer NOT NULL,
        "publicKey" text NOT NULL,
        CONSTRAINT "PK_member_prekeys" PRIMARY KEY ("deviceId", "keyId")
      )
    `);

    await q.query(`
      CREATE TABLE "chats" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "kind" "chat_kind" NOT NULL,
        "title" text,
        "directKey" text,
        "createdById" uuid,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        "lastMessageAt" timestamptz,
        CONSTRAINT "PK_chats" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE UNIQUE INDEX "UQ_chats_direct" ON "chats" ("directKey") WHERE "directKey" IS NOT NULL`,
    );

    await q.query(`
      CREATE TABLE "chat_members" (
        "chatId" uuid NOT NULL REFERENCES "chats"("id") ON DELETE CASCADE,
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "role" "chat_role" NOT NULL DEFAULT 'MEMBER',
        "joinedAt" timestamptz NOT NULL DEFAULT now(),
        "muted" boolean NOT NULL DEFAULT false,
        CONSTRAINT "PK_chat_members" PRIMARY KEY ("chatId", "memberId")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_chat_members_member" ON "chat_members" ("memberId")`,
    );

    await q.query(`
      CREATE TABLE "chat_messages" (
        "id" uuid NOT NULL,
        "chatId" uuid NOT NULL REFERENCES "chats"("id") ON DELETE CASCADE,
        "senderId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "senderDeviceId" uuid NOT NULL,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_chat_messages" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_chat_messages_chat_created" ON "chat_messages" ("chatId", "createdAt")`,
    );

    await q.query(`
      CREATE TABLE "chat_envelopes" (
        "messageId" uuid NOT NULL REFERENCES "chat_messages"("id") ON DELETE CASCADE,
        "deviceId" uuid NOT NULL REFERENCES "member_devices"("id") ON DELETE CASCADE,
        "ciphertext" text,
        "deliveredAt" timestamptz,
        CONSTRAINT "PK_chat_envelopes" PRIMARY KEY ("messageId", "deviceId")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_chat_envelopes_pending" ON "chat_envelopes" ("deviceId") WHERE "deliveredAt" IS NULL`,
    );

    await q.query(`
      CREATE TABLE "chat_receipts" (
        "messageId" uuid NOT NULL REFERENCES "chat_messages"("id") ON DELETE CASCADE,
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "deliveredAt" timestamptz,
        "readAt" timestamptz,
        CONSTRAINT "PK_chat_receipts" PRIMARY KEY ("messageId", "memberId")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_chat_receipts_member_unread" ON "chat_receipts" ("memberId") WHERE "readAt" IS NULL`,
    );

    await q.query(`
      CREATE TABLE "chat_backups" (
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "blob" text NOT NULL,
        "version" integer NOT NULL DEFAULT 1,
        "updatedAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_chat_backups" PRIMARY KEY ("memberId")
      )
    `);
  }

  public async down(q: QueryRunner): Promise<void> {
    for (const t of [
      "chat_backups",
      "chat_receipts",
      "chat_envelopes",
      "chat_messages",
      "chat_members",
      "chats",
      "member_prekeys",
      "member_devices",
    ]) {
      await q.query(`DROP TABLE IF EXISTS "${t}"`);
    }
    await q.query(`DROP TYPE IF EXISTS "chat_role"`);
    await q.query(`DROP TYPE IF EXISTS "chat_kind"`);
  }
}
