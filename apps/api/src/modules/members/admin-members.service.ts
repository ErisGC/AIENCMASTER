import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { InjectDataSource, InjectRepository } from "@nestjs/typeorm";
import { DataSource, Repository } from "typeorm";

import type { AuthenticatedAdminContext } from "../admin-security/admin-security.types";
import {
  ChurchPermission,
  GlobalPermission,
} from "../admin-security/permissions/permission.enums";
import { PermissionsService } from "../admin-security/permissions/permissions.service";
import { DURACION_CLAVE_TEMPORAL_MS, MemberAuthService } from "./member-auth";
import { MemberNotificationsService } from "./member-notifications.service";
import {
  Member,
  MemberComment,
  MemberJoinCode,
  MemberPost,
  MemberReport,
  MemberStatus,
  PostKind,
  PostVisibility,
  ReportStatus,
  ReportTarget,
  UrgentStatus,
} from "./members.entities";
import { filas } from "./members.db";
import {
  newJoinCode,
  newTemporaryPassword,
  normalizeEmail,
  sha256,
  summaryOf,
} from "./members.rules";

type Fila = Record<string, unknown>;

/**
 * Lo que hacen los administradores con los hermanos: invitar (solo la
 * Secretaría General), suspender y reactivar, restablecer contraseñas,
 * aprobar oraciones urgentes y moderar. Cada quien solo
 * sobre las iglesias en las que tiene el permiso "Gestionar hermanos" (la
 * cuenta principal, sobre todas).
 */
@Injectable()
export class AdminMembersService {
  constructor(
    @InjectRepository(Member) private readonly members: Repository<Member>,
    @InjectRepository(MemberJoinCode)
    private readonly codes: Repository<MemberJoinCode>,
    @InjectRepository(MemberPost)
    private readonly posts: Repository<MemberPost>,
    @InjectRepository(MemberComment)
    private readonly comments: Repository<MemberComment>,
    @InjectRepository(MemberReport)
    private readonly reports: Repository<MemberReport>,
    @InjectDataSource() private readonly db: DataSource,
    private readonly permissions: PermissionsService,
    private readonly auth: MemberAuthService,
    private readonly notifications: MemberNotificationsService,
  ) {}

  /** Iglesias que puede gestionar (null = todas). */
  scope(actor: AuthenticatedAdminContext) {
    return this.permissions.churchIdsWithPermission(
      actor.account,
      ChurchPermission.MANAGE_MEMBERS,
    );
  }

  private async assertChurch(
    actor: AuthenticatedAdminContext,
    churchId: string,
  ) {
    const s = await this.scope(actor);
    if (s !== null && !s.includes(churchId)) {
      throw new ForbiddenException(
        "No tienes permiso para gestionar los hermanos de esa iglesia.",
      );
    }
  }

  /** Condición SQL de alcance sobre una columna de iglesia. */
  private async scopeSql(
    actor: AuthenticatedAdminContext,
    columna: string,
    params: unknown[],
  ) {
    const s = await this.scope(actor);
    if (s === null) return "TRUE";
    if (s.length === 0) return "FALSE";
    params.push(s);
    return `${columna} = ANY($${params.length}::uuid[])`;
  }

  /* ───────────────────────── Resumen ───────────────────────── */

  async summary(actor: AuthenticatedAdminContext) {
    const p: unknown[] = [];
    const m = await this.scopeSql(actor, `"churchId"`, p);
    const [r] = await filas<{
      pending: number;
      urgent: number;
      reports: number;
      active: number;
    }>(
      this.db,
      `SELECT
         (SELECT count(*)::int FROM members WHERE status = 'PENDING' AND ${m}) AS pending,
         (SELECT count(*)::int FROM member_posts WHERE "urgentStatus" = 'REQUESTED' AND "deletedAt" IS NULL AND ${m}) AS urgent,
         (SELECT count(*)::int FROM member_reports WHERE status = 'OPEN' AND ${m}) AS reports,
         (SELECT count(*)::int FROM members WHERE status = 'ACTIVE' AND ${m}) AS active`,
      p,
    );
    return r;
  }

  /* ───────────────────────── Hermanos ───────────────────────── */

  async list(
    actor: AuthenticatedAdminContext,
    opts: { status?: MemberStatus; churchId?: string; q?: string },
  ) {
    const p: unknown[] = [];
    let where = await this.scopeSql(actor, `m."churchId"`, p);
    if (opts.status) {
      p.push(opts.status);
      where += ` AND m.status = $${p.length}`;
    }
    if (opts.churchId) {
      p.push(opts.churchId);
      where += ` AND m."churchId" = $${p.length}`;
    }
    if (opts.q?.trim()) {
      p.push(`%${opts.q.trim().toLowerCase()}%`);
      where += ` AND (lower(m."displayName") LIKE $${p.length} OR m.email LIKE $${p.length})`;
    }
    const rows: Array<Record<string, unknown>> = await filas<Fila>(
      this.db,
      `SELECT m.id, m."displayName", m.email, m.phone, m.status, m."photoUrl", m."churchId",
              c.name AS "churchName", m."createdAt", m."lastSeenAt", m."decidedAt",
              (m."joinCodeId" IS NOT NULL) AS "joinedWithCode"
         FROM members m JOIN churches c ON c.id = m."churchId"
        WHERE ${where}
        ORDER BY (m.status = 'PENDING') DESC, m."createdAt" DESC
        LIMIT 500`,
      p,
    );
    return rows;
  }

  private async memberInScope(actor: AuthenticatedAdminContext, id: string) {
    const m = await this.members.findOne({ where: { id } });
    if (!m) throw new NotFoundException("Ese hermano no existe.");
    await this.assertChurch(actor, m.churchId);
    return m;
  }

  async decide(
    actor: AuthenticatedAdminContext,
    id: string,
    action: "approve" | "reject" | "suspend" | "reactivate",
  ) {
    const m = await this.memberInScope(actor, id);
    const permitido: Record<typeof action, MemberStatus[]> = {
      approve: [MemberStatus.PENDING],
      reject: [MemberStatus.PENDING],
      suspend: [MemberStatus.ACTIVE],
      reactivate: [MemberStatus.SUSPENDED, MemberStatus.REJECTED],
    };
    if (!permitido[action].includes(m.status)) {
      throw new BadRequestException(
        "Esa acción no aplica al estado actual del hermano.",
      );
    }
    const nuevo = {
      approve: MemberStatus.ACTIVE,
      reject: MemberStatus.REJECTED,
      suspend: MemberStatus.SUSPENDED,
      reactivate: MemberStatus.ACTIVE,
    }[action];
    await this.members.update(id, {
      status: nuevo,
      decidedByAdminAccountId: actor.account.id,
      decidedAt: new Date(),
    });
    if (nuevo !== MemberStatus.ACTIVE) await this.auth.revokeAll(id);
    if (action === "approve" || action === "reactivate") {
      this.notifications.notify(
        { memberIds: [id] },
        {
          category: "ACCOUNT",
          title: "Bienvenido",
          body: "Tu iglesia aprobó tu cuenta. Ya puedes ver y compartir con los hermanos.",
          data: { route: "home" },
        },
      );
    }
    return { id, status: nuevo };
  }

  /**
   * Contraseña temporal para quien la olvidó (se muestra una vez al
   * administrador). Vence en 72 horas si no se usa, y con ella solo se puede
   * crear la contraseña nueva (MemberAuthGuard): ni chat, ni respaldo, ni
   * muro. La persona recibe un aviso en su bandeja.
   */
  async resetPassword(actor: AuthenticatedAdminContext, id: string) {
    const m = await this.memberInScope(actor, id);
    const temporal = newTemporaryPassword();
    await this.members.update(id, {
      passwordHash: await this.auth.hashPassword(temporal),
      mustChangePassword: true,
      tempPasswordExpiresAt: new Date(Date.now() + DURACION_CLAVE_TEMPORAL_MS),
    });
    await this.auth.revokeAll(id);
    const iglesia = await this.nombreDeIglesia(m.churchId);
    // El push no llega (se acaban de cerrar sus sesiones): queda en la
    // bandeja y lo ve al entrar.
    this.notifications.notify(
      { memberIds: [id] },
      {
        category: "ACCOUNT",
        title: "Tu contraseña se restableció",
        body: `${iglesia ? `Un pastor de ${iglesia}` : "Un pastor de tu iglesia"} te dio una contraseña temporal. Si no la pediste, avísale de inmediato.`,
        data: { route: "sessions" },
      },
    );
    return { temporaryPassword: temporal };
  }

  private async nombreDeIglesia(churchId: string, soloActiva = false) {
    const [c] = await filas<{ name: string }>(
      this.db,
      soloActiva
        ? `SELECT name FROM churches WHERE id = $1 AND "isActive"`
        : `SELECT name FROM churches WHERE id = $1`,
      [churchId],
    );
    return c?.name ?? null;
  }

  /* ───────────────────────── Invitaciones ───────────────────────── */

  /**
   * Las invitaciones las envía la Secretaría General: la cuenta principal o
   * quien tenga el permiso «Invitar al área de miembros». Las iglesias mandan
   * su lista de miembros activos; aquí no se crean cuentas por iglesia.
   */
  private assertPuedeInvitar(actor: AuthenticatedAdminContext) {
    if (
      !this.permissions.hasGlobalPermission(
        actor.account,
        GlobalPermission.INVITE_MEMBERS,
      )
    ) {
      throw new ForbiddenException(
        "Las invitaciones las envía la Secretaría General (permiso «Invitar al área de miembros»).",
      );
    }
  }

  async listInvitations(actor: AuthenticatedAdminContext, churchId?: string) {
    this.assertPuedeInvitar(actor);
    const p: unknown[] = [];
    let where = `k.email IS NOT NULL`;
    if (churchId) {
      p.push(churchId);
      where += ` AND k."churchId" = $${p.length}`;
    }
    return filas<Fila>(
      this.db,
      `SELECT k.id, k."churchId", c.name AS "churchName", k."displayName", k.email, k.hint,
              k."expiresAt", k."revokedAt", k."createdAt",
              CASE WHEN k.uses >= k."maxUses" THEN 'USADA'
                   WHEN k."revokedAt" IS NOT NULL THEN 'REVOCADA'
                   WHEN k."expiresAt" <= now() THEN 'VENCIDA'
                   ELSE 'ACTIVA' END AS estado
         FROM member_join_codes k JOIN churches c ON c.id = k."churchId"
        WHERE ${where} ORDER BY k."createdAt" DESC LIMIT 300`,
      p,
    );
  }

  async createInvitation(
    actor: AuthenticatedAdminContext,
    input: {
      churchId: string;
      displayName: string;
      email: string;
      expiresInDays: number;
    },
  ) {
    this.assertPuedeInvitar(actor);
    const iglesia = await this.nombreDeIglesia(input.churchId, true);
    if (!iglesia) {
      throw new BadRequestException("Esa iglesia no existe o no está activa.");
    }
    const email = normalizeEmail(input.email);
    if (await this.members.exist({ where: { email } })) {
      throw new ConflictException(
        "Ya hay una cuenta con ese correo. Si olvidó la contraseña, restablézcala desde la lista de hermanos.",
      );
    }
    // Una sola invitación viva por correo: la nueva reemplaza a la anterior.
    await this.db.query(
      `UPDATE member_join_codes SET "revokedAt" = now()
        WHERE email = $1 AND "revokedAt" IS NULL AND uses < "maxUses"`,
      [email],
    );
    const code = newJoinCode();
    const saved = await this.codes.save(
      this.codes.create({
        churchId: input.churchId,
        codeHash: sha256(code),
        hint: code.slice(-4),
        label: "",
        displayName: input.displayName.trim(),
        email,
        maxUses: 1,
        expiresAt: new Date(
          Date.now() + input.expiresInDays * 24 * 60 * 60 * 1000,
        ),
        createdByAdminAccountId: actor.account.id,
        revokedAt: null,
      }),
    );
    // El código completo solo sale aquí: después no se puede volver a ver.
    return {
      id: saved.id,
      code,
      expiresAt: saved.expiresAt,
      displayName: saved.displayName,
      email,
      churchName: iglesia,
    };
  }

  async revokeInvitation(actor: AuthenticatedAdminContext, id: string) {
    this.assertPuedeInvitar(actor);
    const k = await this.codes.findOne({ where: { id } });
    if (!k) throw new NotFoundException("Esa invitación no existe.");
    await this.codes.update(id, { revokedAt: new Date() });
  }

  /* ───────────────────────── Oración urgente ───────────────────────── */

  private async postsSql(actor: AuthenticatedAdminContext, extra: string) {
    const p: unknown[] = [];
    const where = await this.scopeSql(actor, `p."churchId"`, p);
    return filas<Fila>(
      this.db,
      `SELECT p.id, p.kind, p.body, p.visibility, p."urgentStatus", p."createdAt", p."hiddenAt",
              p."prayerCount", p.media, p."churchId", c.name AS "churchName",
              a.id AS "authorId", a."displayName" AS "authorName", a."photoUrl" AS "authorPhoto"
         FROM member_posts p JOIN members a ON a.id = p."authorId"
         JOIN churches c ON c.id = p."churchId"
        WHERE p."deletedAt" IS NULL AND ${where} AND ${extra}
        ORDER BY p."createdAt" DESC LIMIT 200`,
      p,
    );
  }

  urgentRequests(actor: AuthenticatedAdminContext) {
    return this.postsSql(actor, `p."urgentStatus" = 'REQUESTED'`);
  }

  /** Peticiones "solo para los pastores" de sus iglesias. */
  confidential(actor: AuthenticatedAdminContext) {
    return this.postsSql(
      actor,
      `p.visibility = 'PASTORS' AND p.kind IN ('PRAYER', 'UPDATE', 'POST')`,
    );
  }

  async decideUrgent(
    actor: AuthenticatedAdminContext,
    postId: string,
    approve: boolean,
  ) {
    const post = await this.posts.findOne({ where: { id: postId } });
    if (!post || post.deletedAt)
      throw new NotFoundException("Esa petición ya no existe.");
    await this.assertChurch(actor, post.churchId);
    if (
      post.kind !== PostKind.PRAYER ||
      post.urgentStatus !== UrgentStatus.REQUESTED
    ) {
      throw new BadRequestException(
        "Esa petición no está esperando aprobación de urgencia.",
      );
    }
    await this.posts.update(postId, {
      urgentStatus: approve ? UrgentStatus.APPROVED : UrgentStatus.REJECTED,
      urgentDecidedByAdminAccountId: actor.account.id,
      urgentDecidedAt: new Date(),
    });
    const autor = await this.members.findOne({ where: { id: post.authorId } });
    if (approve && autor) {
      this.notifications.notify(
        post.visibility === PostVisibility.ASSOCIATION
          ? { everyone: true }
          : { churchId: post.churchId },
        {
          category: "PRAYER_URGENT",
          title: "Oración urgente",
          body: `${autor.displayName}: ${summaryOf(post.body, 120)}`,
          data: { route: "post", id: post.id },
          urgent: true,
        },
        autor.id,
      );
    }
    if (autor) {
      this.notifications.notify(
        { memberIds: [autor.id] },
        {
          category: "ACCOUNT",
          title: approve
            ? "Tu petición es urgente"
            : "Tu petición sigue publicada",
          body: approve
            ? "El pastor la marcó como urgente y se avisó a los hermanos."
            : "No se marcó como urgente, pero los hermanos la siguen viendo y orando.",
          data: { route: "post", id: post.id },
        },
      );
    }
    return {
      id: postId,
      urgentStatus: approve ? UrgentStatus.APPROVED : UrgentStatus.REJECTED,
    };
  }

  /* ───────────────────────── Moderación ───────────────────────── */

  async listReports(
    actor: AuthenticatedAdminContext,
    status: ReportStatus = ReportStatus.OPEN,
  ) {
    const p: unknown[] = [];
    const where = await this.scopeSql(actor, `r."churchId"`, p);
    p.push(status);
    const rows = await filas<
      Fila & { targetType: ReportTarget; targetId: string }
    >(
      this.db,
      `SELECT r.id, r."targetType", r."targetId", r.reason, r.details, r.evidence, r.status,
                r."createdAt", r.resolution, r."churchId", c.name AS "churchName",
                rep."displayName" AS "reporterName"
           FROM member_reports r JOIN members rep ON rep.id = r."reporterId"
           JOIN churches c ON c.id = r."churchId"
          WHERE ${where} AND r.status = $${p.length}
          ORDER BY r."createdAt" DESC LIMIT 200`,
      p,
    );
    // Lo denunciado, para decidir sin salir de la lista.
    for (const r of rows) {
      r.target = await this.describeTarget(r.targetType, r.targetId);
    }
    return rows;
  }

  /**
   * Lo denunciado y su autor, con la iglesia del autor (`authorChurchId`):
   * un comentario puede ser de alguien de otra iglesia, a quien este pastor
   * no puede suspender.
   */
  private async describeTarget(type: ReportTarget, id: string) {
    if (type === ReportTarget.POST) {
      const [p] = await filas<Fila>(
        this.db,
        `SELECT p.body, p."hiddenAt", m.id AS "authorId", m."displayName" AS "authorName",
                m."churchId" AS "authorChurchId"
           FROM member_posts p JOIN members m ON m.id = p."authorId" WHERE p.id = $1`,
        [id],
      );
      return p ?? null;
    }
    if (type === ReportTarget.COMMENT) {
      const [k] = await filas<Fila>(
        this.db,
        `SELECT k.body, k."hiddenAt", m.id AS "authorId", m."displayName" AS "authorName",
                m."churchId" AS "authorChurchId"
           FROM member_comments k JOIN members m ON m.id = k."authorId" WHERE k.id = $1`,
        [id],
      );
      return k ?? null;
    }
    const [m] = await filas<Fila>(
      this.db,
      `SELECT id AS "authorId", "displayName" AS "authorName", status,
              "churchId" AS "authorChurchId"
         FROM members WHERE id = $1`,
      [id],
    );
    return m ?? null;
  }

  async resolveReport(
    actor: AuthenticatedAdminContext,
    id: string,
    action: "DISMISS" | "HIDE" | "SUSPEND",
    note?: string,
  ) {
    const r = await this.reports.findOne({ where: { id } });
    if (!r) throw new NotFoundException("Esa denuncia no existe.");
    await this.assertChurch(actor, r.churchId);

    // Suspender toca a una persona, no al contenido: se revisa la iglesia de
    // esa persona antes de cambiar nada. Un comentario en una publicación de
    // mi iglesia puede ser de alguien de otra, y antes el pastor de la
    // primera podía dejarlo por fuera de todos sus teléfonos.
    let autor: Member | null = null;
    if (action === "SUSPEND") {
      const autorId = await this.authorOf(r.targetType, r.targetId);
      autor = autorId
        ? await this.members.findOne({ where: { id: autorId } })
        : null;
      if (autor) {
        const s = await this.scope(actor);
        if (s !== null && !s.includes(autor.churchId)) {
          throw new ForbiddenException(
            "Esa persona es de otra iglesia: solo su pastor puede suspenderla. Puedes ocultar el comentario.",
          );
        }
      }
    }

    if (action === "HIDE") {
      if (r.targetType === ReportTarget.POST) {
        await this.posts.update(r.targetId, {
          hiddenAt: new Date(),
          hiddenReason: note?.trim() || "Ocultado por moderación.",
        });
      } else if (r.targetType === ReportTarget.COMMENT) {
        await this.comments.update(r.targetId, { hiddenAt: new Date() });
      } else {
        throw new BadRequestException(
          "Solo se pueden ocultar publicaciones o comentarios.",
        );
      }
    }
    // Solo una cuenta activa pasa a suspendida (igual que decide()): una
    // pendiente o rechazada no cambia de estado por una denuncia.
    if (action === "SUSPEND" && autor?.status === MemberStatus.ACTIVE) {
      await this.members.update(autor.id, {
        status: MemberStatus.SUSPENDED,
        decidedByAdminAccountId: actor.account.id,
        decidedAt: new Date(),
      });
      await this.auth.revokeAll(autor.id);
    }
    await this.reports.update(id, {
      status:
        action === "DISMISS" ? ReportStatus.DISMISSED : ReportStatus.RESOLVED,
      resolvedByAdminAccountId: actor.account.id,
      resolution: [action, note?.trim()].filter(Boolean).join(": "),
      resolvedAt: new Date(),
    });
  }

  private async authorOf(
    type: ReportTarget,
    id: string,
  ): Promise<string | null> {
    if (type === ReportTarget.POST) {
      return (await this.posts.findOne({ where: { id } }))?.authorId ?? null;
    }
    if (type === ReportTarget.COMMENT) {
      return (await this.comments.findOne({ where: { id } }))?.authorId ?? null;
    }
    return id;
  }

  async setPostHidden(
    actor: AuthenticatedAdminContext,
    postId: string,
    hidden: boolean,
    reason?: string,
  ) {
    const post = await this.posts.findOne({ where: { id: postId } });
    if (!post) throw new NotFoundException("Esa publicación no existe.");
    await this.assertChurch(actor, post.churchId);
    await this.posts.update(postId, {
      hiddenAt: hidden ? new Date() : null,
      hiddenReason: hidden
        ? reason?.trim() || "Ocultado por moderación."
        : null,
    });
  }
}
