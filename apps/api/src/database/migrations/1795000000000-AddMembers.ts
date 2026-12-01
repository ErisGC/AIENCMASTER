import { MigrationInterface, QueryRunner } from "typeorm";

/**
 * Modo feligrés (fases 1 y 3): cuentas de hermanos, sesiones de la app,
 * códigos para unirse a una iglesia, muro y oración, denuncias, bloqueos y
 * notificaciones. Ver docs/feligreses/DISENO.md.
 *
 * Además, el permiso nuevo MANAGE_MEMBERS (aprobar hermanos, moderar) se da
 * a quienes ya editan la información de su iglesia, es decir, a los pastores.
 */
export class AddMembers1795000000000 implements MigrationInterface {
  name = "AddMembers1795000000000";

  public async up(q: QueryRunner): Promise<void> {
    await q.query(
      `CREATE TYPE "member_status" AS ENUM ('PENDING', 'ACTIVE', 'SUSPENDED', 'REJECTED')`,
    );
    await q.query(
      `CREATE TYPE "member_post_kind" AS ENUM ('POST', 'PRAYER', 'UPDATE')`,
    );
    await q.query(
      `CREATE TYPE "member_post_visibility" AS ENUM ('CHURCH', 'ASSOCIATION', 'PASTORS')`,
    );
    await q.query(
      `CREATE TYPE "member_urgent_status" AS ENUM ('NONE', 'REQUESTED', 'APPROVED', 'REJECTED')`,
    );
    await q.query(
      `CREATE TYPE "member_report_target" AS ENUM ('POST', 'COMMENT', 'MEMBER', 'MESSAGE')`,
    );
    await q.query(
      `CREATE TYPE "member_report_status" AS ENUM ('OPEN', 'RESOLVED', 'DISMISSED')`,
    );

    await q.query(`
      CREATE TABLE "members" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "churchId" uuid NOT NULL REFERENCES "churches"("id") ON DELETE RESTRICT,
        "displayName" text NOT NULL,
        "email" text NOT NULL,
        "phone" text,
        "passwordHash" text NOT NULL,
        "mustChangePassword" boolean NOT NULL DEFAULT false,
        "status" "member_status" NOT NULL,
        "bio" text,
        "photoUrl" text,
        "photoPublicId" text,
        "birthday" date,
        "privacy" jsonb NOT NULL DEFAULT '{}'::jsonb,
        "notificationPrefs" jsonb NOT NULL DEFAULT '{}'::jsonb,
        "adultConfirmedAt" timestamptz NOT NULL,
        "joinCodeId" uuid,
        "decidedByAdminAccountId" uuid,
        "decidedAt" timestamptz,
        "lastSeenAt" timestamptz,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        "updatedAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_members" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE UNIQUE INDEX "UQ_members_email" ON "members" ("email")`,
    );
    await q.query(
      `CREATE INDEX "IDX_members_church_status" ON "members" ("churchId", "status")`,
    );

    await q.query(`
      CREATE TABLE "member_sessions" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "tokenHash" text NOT NULL,
        "deviceName" text NOT NULL DEFAULT '',
        "platform" text NOT NULL DEFAULT '',
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        "lastUsedAt" timestamptz NOT NULL,
        "expiresAt" timestamptz NOT NULL,
        "revokedAt" timestamptz,
        CONSTRAINT "PK_member_sessions" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE UNIQUE INDEX "UQ_member_sessions_token" ON "member_sessions" ("tokenHash")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_sessions_member" ON "member_sessions" ("memberId")`,
    );

    await q.query(`
      CREATE TABLE "member_join_codes" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "churchId" uuid NOT NULL REFERENCES "churches"("id") ON DELETE CASCADE,
        "codeHash" text NOT NULL,
        "hint" text NOT NULL,
        "label" text NOT NULL DEFAULT '',
        "maxUses" integer NOT NULL,
        "uses" integer NOT NULL DEFAULT 0,
        "expiresAt" timestamptz NOT NULL,
        "createdByAdminAccountId" uuid NOT NULL,
        "revokedAt" timestamptz,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_join_codes" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE UNIQUE INDEX "UQ_member_join_codes_hash" ON "member_join_codes" ("codeHash")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_join_codes_church" ON "member_join_codes" ("churchId")`,
    );

    await q.query(`
      CREATE TABLE "member_notifications" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "category" text NOT NULL,
        "title" text NOT NULL,
        "body" text NOT NULL,
        "data" jsonb NOT NULL DEFAULT '{}'::jsonb,
        "readAt" timestamptz,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_notifications" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_member_notifications_member_created" ON "member_notifications" ("memberId", "createdAt")`,
    );

    await q.query(`
      CREATE TABLE "member_push_tokens" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "sessionId" uuid NOT NULL REFERENCES "member_sessions"("id") ON DELETE CASCADE,
        "token" text NOT NULL,
        "platform" text NOT NULL DEFAULT '',
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        "lastSeenAt" timestamptz NOT NULL,
        CONSTRAINT "PK_member_push_tokens" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE UNIQUE INDEX "UQ_member_push_tokens_token" ON "member_push_tokens" ("token")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_push_tokens_member" ON "member_push_tokens" ("memberId")`,
    );

    await q.query(`
      CREATE TABLE "member_posts" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "authorId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "churchId" uuid NOT NULL REFERENCES "churches"("id") ON DELETE CASCADE,
        "kind" "member_post_kind" NOT NULL,
        "parentId" uuid REFERENCES "member_posts"("id") ON DELETE CASCADE,
        "body" text NOT NULL,
        "visibility" "member_post_visibility" NOT NULL,
        "media" jsonb NOT NULL DEFAULT '[]'::jsonb,
        "urgentStatus" "member_urgent_status" NOT NULL DEFAULT 'NONE',
        "urgentDecidedByAdminAccountId" uuid,
        "urgentDecidedAt" timestamptz,
        "prayerCount" integer NOT NULL DEFAULT 0,
        "amenCount" integer NOT NULL DEFAULT 0,
        "commentCount" integer NOT NULL DEFAULT 0,
        "updateCount" integer NOT NULL DEFAULT 0,
        "hiddenAt" timestamptz,
        "hiddenReason" text,
        "deletedAt" timestamptz,
        "editedAt" timestamptz,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_posts" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_member_posts_created" ON "member_posts" ("createdAt")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_posts_church_created" ON "member_posts" ("churchId", "createdAt")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_posts_parent" ON "member_posts" ("parentId")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_posts_author" ON "member_posts" ("authorId")`,
    );
    await q.query(
      `CREATE INDEX "IDX_member_posts_urgent" ON "member_posts" ("urgentStatus") WHERE "urgentStatus" IN ('REQUESTED', 'APPROVED')`,
    );

    for (const tabla of ["member_post_prayers", "member_post_reactions"]) {
      await q.query(`
        CREATE TABLE "${tabla}" (
          "postId" uuid NOT NULL REFERENCES "member_posts"("id") ON DELETE CASCADE,
          "memberId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
          "createdAt" timestamptz NOT NULL DEFAULT now(),
          CONSTRAINT "PK_${tabla}" PRIMARY KEY ("postId", "memberId")
        )
      `);
    }

    await q.query(`
      CREATE TABLE "member_comments" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "postId" uuid NOT NULL REFERENCES "member_posts"("id") ON DELETE CASCADE,
        "authorId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "body" text NOT NULL,
        "hiddenAt" timestamptz,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_comments" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_member_comments_post_created" ON "member_comments" ("postId", "createdAt")`,
    );

    await q.query(`
      CREATE TABLE "member_reports" (
        "id" uuid NOT NULL DEFAULT uuid_generate_v4(),
        "reporterId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "targetType" "member_report_target" NOT NULL,
        "targetId" uuid NOT NULL,
        "churchId" uuid NOT NULL,
        "reason" text NOT NULL,
        "details" text NOT NULL DEFAULT '',
        "evidence" text,
        "status" "member_report_status" NOT NULL DEFAULT 'OPEN',
        "resolvedByAdminAccountId" uuid,
        "resolution" text,
        "resolvedAt" timestamptz,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_reports" PRIMARY KEY ("id")
      )
    `);
    await q.query(
      `CREATE INDEX "IDX_member_reports_status_created" ON "member_reports" ("status", "createdAt")`,
    );

    await q.query(`
      CREATE TABLE "member_blocks" (
        "blockerId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "blockedId" uuid NOT NULL REFERENCES "members"("id") ON DELETE CASCADE,
        "createdAt" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_member_blocks" PRIMARY KEY ("blockerId", "blockedId")
      )
    `);

    // Los pastores (quienes editan la información de su iglesia) pasan a
    // poder aprobar hermanos y moderar.
    await q.query(`
      UPDATE "admin_church_assignments"
         SET "permissions" = "permissions" || '["MANAGE_MEMBERS"]'::jsonb
       WHERE "permissions" ? 'EDIT_CHURCH_INFO'
         AND NOT "permissions" ? 'MANAGE_MEMBERS'
    `);
  }

  public async down(q: QueryRunner): Promise<void> {
    await q.query(`
      UPDATE "admin_church_assignments"
         SET "permissions" = "permissions" - 'MANAGE_MEMBERS'
    `);
    for (const tabla of [
      "member_blocks",
      "member_reports",
      "member_comments",
      "member_post_reactions",
      "member_post_prayers",
      "member_posts",
      "member_push_tokens",
      "member_notifications",
      "member_join_codes",
      "member_sessions",
      "members",
    ]) {
      await q.query(`DROP TABLE IF EXISTS "${tabla}"`);
    }
    for (const tipo of [
      "member_report_status",
      "member_report_target",
      "member_urgent_status",
      "member_post_visibility",
      "member_post_kind",
      "member_status",
    ]) {
      await q.query(`DROP TYPE IF EXISTS "${tipo}"`);
    }
  }
}
