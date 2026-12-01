import {
  CanActivate,
  ConflictException,
  createParamDecorator,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  NotFoundException,
  SetMetadata,
  UnauthorizedException,
} from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import { InjectDataSource, InjectRepository } from "@nestjs/typeorm";
import * as bcrypt from "bcryptjs";
import type { FastifyRequest } from "fastify";
import { DataSource, IsNull, MoreThan, Repository } from "typeorm";

import { Church } from "../churches/church.entity";
import { ChatHub } from "./chat.service";
import { filas } from "./members.db";
import {
  Member,
  MemberJoinCode,
  MemberSession,
  MemberStatus,
} from "./members.entities";
import {
  newSessionToken,
  normalizeEmail,
  normalizeJoinCode,
  sha256,
} from "./members.rules";

/* ───────────────────────── Tipos de la petición ───────────────────────── */

export interface MemberContext {
  member: Member;
  session: MemberSession;
}

export type MemberRequest = FastifyRequest & { memberAuth?: MemberContext };

/** Contexto del hermano autenticado (lo pone MemberAuthGuard). */
export const CurrentMember = createParamDecorator(
  (_data: unknown, ctx: ExecutionContext): MemberContext => {
    const req = ctx.switchToHttp().getRequest<MemberRequest>();
    return req.memberAuth!;
  },
);

const ALLOW_PENDING = "member:allowPending";

/**
 * Rutas que también puede usar quien todavía espera la aprobación de su
 * iglesia (ver su estado, cerrar sesión, borrar la cuenta).
 */
export const AllowPendingMember = () => SetMetadata(ALLOW_PENDING, true);

/* ───────────────────────── Sesiones ───────────────────────── */

const DURACION_SESION_MS = 120 * 24 * 60 * 60 * 1000;
/** No se escribe en cada petición: basta con renovar una vez cada tanto. */
const RENOVAR_CADA_MS = 6 * 60 * 60 * 1000;
const COSTO_BCRYPT = 12;

let relleno: Promise<string> | null = null;
/** Hash cualquiera con el mismo costo, para comparar cuando la cuenta no existe. */
function hashDeRelleno() {
  relleno ??= bcrypt.hash(newSessionToken(), COSTO_BCRYPT);
  return relleno;
}

export interface DeviceInfo {
  deviceName?: string;
  platform?: string;
}

export interface IssuedSession {
  token: string;
  member: Member;
}

@Injectable()
export class MemberAuthService {
  constructor(
    @InjectRepository(Member) private readonly members: Repository<Member>,
    @InjectRepository(MemberSession)
    private readonly sessions: Repository<MemberSession>,
    @InjectRepository(MemberJoinCode)
    private readonly codes: Repository<MemberJoinCode>,
    @InjectRepository(Church) private readonly churches: Repository<Church>,
    @InjectDataSource() private readonly db: DataSource,
    private readonly hub: ChatHub,
  ) {}

  hashPassword(password: string) {
    return bcrypt.hash(password, COSTO_BCRYPT);
  }

  async register(input: {
    displayName: string;
    email: string;
    password: string;
    phone?: string | null;
    churchId?: string | null;
    code?: string | null;
    device: DeviceInfo;
  }): Promise<IssuedSession & { joinedWithCode: boolean }> {
    const email = normalizeEmail(input.email);
    if (await this.members.exist({ where: { email } })) {
      throw new ConflictException(
        "Ya hay una cuenta con ese correo. Si es tuya, entra con tu contraseña.",
      );
    }

    let churchId: string | null = null;
    let code: MemberJoinCode | null = null;
    if (input.code) {
      code = await this.validCode(input.code);
      churchId = code.churchId;
    } else if (input.churchId) {
      const church = await this.churches.findOne({
        where: { id: input.churchId, isActive: true },
      });
      if (!church) {
        throw new ForbiddenException("Esa iglesia no está disponible.");
      }
      churchId = church.id;
    } else {
      throw new ForbiddenException(
        "Elige tu iglesia o escribe el código que te dio tu pastor.",
      );
    }

    const member = this.members.create({
      displayName: input.displayName,
      email,
      phone: input.phone?.trim() || null,
      passwordHash: await this.hashPassword(input.password),
      churchId,
      status: code ? MemberStatus.ACTIVE : MemberStatus.PENDING,
      adultConfirmedAt: new Date(),
      joinCodeId: code?.id ?? null,
      decidedAt: code ? new Date() : null,
      privacy: {},
      notificationPrefs: {},
    });

    if (code) {
      // El cupo se descuenta en la misma operación para que dos registros
      // simultáneos no se pasen del límite.
      const res = await this.codes
        .createQueryBuilder()
        .update()
        .set({ uses: () => `"uses" + 1` })
        .where(`id = :id AND "uses" < "maxUses"`, { id: code.id })
        .execute();
      if (!res.affected) {
        throw new ForbiddenException(
          "Ese código ya se usó todas las veces permitidas.",
        );
      }
    }

    const saved = await this.members.save(member);
    const token = await this.openSession(saved, input.device);
    return { token, member: saved, joinedWithCode: Boolean(code) };
  }

  /** Código vigente o error claro. */
  async validCode(raw: string): Promise<MemberJoinCode> {
    const normal = normalizeJoinCode(raw);
    const code = normal
      ? await this.codes.findOne({ where: { codeHash: sha256(normal) } })
      : null;
    if (!code || code.revokedAt) {
      throw new ForbiddenException(
        "Ese código no es válido. Revísalo con tu pastor.",
      );
    }
    if (code.expiresAt.getTime() < Date.now()) {
      throw new ForbiddenException(
        "Ese código ya venció. Pide uno nuevo a tu pastor.",
      );
    }
    if (code.uses >= code.maxUses) {
      throw new ForbiddenException(
        "Ese código ya se usó todas las veces permitidas.",
      );
    }
    const church = await this.churches.findOne({
      where: { id: code.churchId, isActive: true },
    });
    if (!church) {
      throw new ForbiddenException(
        "La iglesia de ese código no está disponible.",
      );
    }
    return code;
  }

  async login(
    emailRaw: string,
    password: string,
    device: DeviceInfo,
  ): Promise<IssuedSession> {
    const email = normalizeEmail(emailRaw);
    const member = await this.members.findOne({ where: { email } });
    // Se compara igual aunque no exista la cuenta, para no delatar qué
    // correos están registrados por el tiempo de respuesta.
    const hash = member?.passwordHash ?? (await hashDeRelleno());
    const ok = await bcrypt.compare(password, hash);
    if (!member || !ok) {
      throw new UnauthorizedException("Correo o contraseña incorrectos.");
    }
    if (member.status === MemberStatus.REJECTED) {
      throw new ForbiddenException(
        "Tu iglesia no aprobó la solicitud. Si crees que es un error, habla con tu pastor.",
      );
    }
    if (member.status === MemberStatus.SUSPENDED) {
      throw new ForbiddenException(
        "Tu cuenta está suspendida. Habla con el pastor de tu iglesia.",
      );
    }
    const token = await this.openSession(member, device);
    return { token, member };
  }

  private async openSession(
    member: Member,
    device: DeviceInfo,
  ): Promise<string> {
    const token = newSessionToken();
    const ahora = new Date();
    await this.sessions.save(
      this.sessions.create({
        memberId: member.id,
        tokenHash: sha256(token),
        deviceName: (device.deviceName ?? "").slice(0, 80),
        platform: (device.platform ?? "").slice(0, 20),
        lastUsedAt: ahora,
        expiresAt: new Date(ahora.getTime() + DURACION_SESION_MS),
        revokedAt: null,
      }),
    );
    return token;
  }

  /** Sesión vigente para el token (o null). Renueva su vencimiento de vez en cuando. */
  async resolve(token: string): Promise<MemberContext | null> {
    if (!token || token.length < 20 || token.length > 200) return null;
    const session = await this.sessions.findOne({
      where: {
        tokenHash: sha256(token),
        revokedAt: IsNull(),
        expiresAt: MoreThan(new Date()),
      },
    });
    if (!session) return null;
    const member = await this.members.findOne({
      where: { id: session.memberId },
    });
    if (!member) return null;

    const ahora = Date.now();
    if (ahora - session.lastUsedAt.getTime() > RENOVAR_CADA_MS) {
      session.lastUsedAt = new Date(ahora);
      session.expiresAt = new Date(ahora + DURACION_SESION_MS);
      await this.sessions.update(session.id, {
        lastUsedAt: session.lastUsedAt,
        expiresAt: session.expiresAt,
      });
      await this.members.update(member.id, { lastSeenAt: new Date(ahora) });
    }
    return { member, session };
  }

  async logout(sessionId: string) {
    await this.db.query(
      `UPDATE member_sessions SET "revokedAt" = now() WHERE id = $1 AND "revokedAt" IS NULL`,
      [sessionId],
    );
    await this.cerrarSesiones([sessionId]);
  }

  /**
   * Cierra todas las sesiones de la persona (menos la indicada). Devuelve
   * cuántas seguían vigentes; las vencidas también se marcan, para limpiar
   * sus tokens de push.
   */
  async revokeAll(memberId: string, exceptSessionId?: string) {
    const cerradas = await filas<{ id: string; vigente: boolean }>(
      this.db,
      `UPDATE member_sessions SET "revokedAt" = now()
        WHERE "memberId" = $1 AND "revokedAt" IS NULL AND ($2::uuid IS NULL OR id <> $2::uuid)
        RETURNING id, "expiresAt" > now() AS vigente`,
      [memberId, exceptSessionId ?? null],
    );
    await this.cerrarSesiones(cerradas.map((c) => c.id));
    return cerradas.filter((c) => c.vigente).length;
  }

  /**
   * Lo que antes quedaba vivo al cerrar una sesión: sus tokens de push (el
   * teléfono seguía recibiendo avisos) y su canal de chat en tiempo real.
   */
  private async cerrarSesiones(ids: string[]) {
    if (ids.length === 0) return;
    await this.db.query(
      `DELETE FROM member_push_tokens WHERE "sessionId" = ANY($1::uuid[])`,
      [ids],
    );
    const dispositivos = await filas<{ id: string }>(
      this.db,
      `SELECT id FROM member_devices WHERE "sessionId" = ANY($1::uuid[])`,
      [ids],
    );
    for (const d of dispositivos) this.hub.desconectar(d.id);
  }

  /** Mis sesiones abiertas (teléfonos donde entré), la más nueva primero. */
  async listSessions(memberId: string, currentSessionId: string) {
    const rows = await filas<{
      id: string;
      deviceName: string;
      platform: string;
      createdAt: Date;
      lastUsedAt: Date;
    }>(
      this.db,
      // lastUsedAt de la sesión solo se renueva cada 6 horas; el canal del
      // chat marca el dispositivo cada vez que se conecta, que es más fino.
      `SELECT s.id, s."deviceName", s.platform, s."createdAt",
              GREATEST(s."lastUsedAt", d."lastSeenAt") AS "lastUsedAt"
         FROM member_sessions s LEFT JOIN member_devices d ON d."sessionId" = s.id
        WHERE s."memberId" = $1 AND s."revokedAt" IS NULL AND s."expiresAt" > now()
        ORDER BY s."createdAt" DESC
        LIMIT 100`,
      [memberId],
    );
    const ahora = new Date();
    return rows.map((r) => {
      const current = r.id === currentSessionId;
      return {
        id: r.id,
        deviceName: r.deviceName,
        platform: r.platform || null,
        createdAt: r.createdAt,
        // Este teléfono se está usando justo ahora.
        lastUsedAt: current ? ahora : r.lastUsedAt,
        current,
      };
    });
  }

  /**
   * Cierra una sesión mía. Repetirlo no falla (la app puede reintentar) y la
   * de otra persona responde 404, como si no existiera.
   */
  async revokeSession(memberId: string, sessionId: string) {
    const [s] = await filas<{ id: string }>(
      this.db,
      `SELECT id FROM member_sessions WHERE id = $1 AND "memberId" = $2`,
      [sessionId, memberId],
    );
    if (!s) throw new NotFoundException("No encontramos esa sesión.");
    await this.db.query(
      `UPDATE member_sessions SET "revokedAt" = now() WHERE id = $1 AND "revokedAt" IS NULL`,
      [s.id],
    );
    await this.cerrarSesiones([s.id]);
  }

  async changePassword(
    member: Member,
    current: string,
    next: string,
    sessionId: string,
  ) {
    if (!(await bcrypt.compare(current, member.passwordHash))) {
      throw new ForbiddenException("La contraseña actual no es correcta.");
    }
    await this.members.update(member.id, {
      passwordHash: await this.hashPassword(next),
      mustChangePassword: false,
    });
    // Las demás sesiones se cierran: si alguien más la sabía, queda afuera.
    await this.revokeAll(member.id, sessionId);
  }

  async verifyPassword(member: Member, password: string) {
    if (!(await bcrypt.compare(password, member.passwordHash))) {
      throw new ForbiddenException("La contraseña no es correcta.");
    }
  }
}

/* ───────────────────────── Guardia ───────────────────────── */

@Injectable()
export class MemberAuthGuard implements CanActivate {
  constructor(
    private readonly auth: MemberAuthService,
    private readonly reflector: Reflector,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest<MemberRequest>();
    const header = req.headers.authorization ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
    const ctx = await this.auth.resolve(token);
    if (!ctx) {
      throw new UnauthorizedException({
        code: "MEMBER_SESSION_INVALID",
        message: "Tu sesión terminó. Vuelve a entrar.",
      });
    }

    const allowPending = this.reflector.getAllAndOverride<boolean>(
      ALLOW_PENDING,
      [context.getHandler(), context.getClass()],
    );
    const { status } = ctx.member;
    if (status === MemberStatus.SUSPENDED || status === MemberStatus.REJECTED) {
      throw new ForbiddenException({
        code: `MEMBER_${status}`,
        message:
          status === MemberStatus.SUSPENDED
            ? "Tu cuenta está suspendida. Habla con el pastor de tu iglesia."
            : "Tu iglesia no aprobó la solicitud.",
      });
    }
    if (status === MemberStatus.PENDING && !allowPending) {
      throw new ForbiddenException({
        code: "MEMBER_PENDING",
        message: "Tu iglesia todavía no aprueba tu solicitud.",
      });
    }
    req.memberAuth = ctx;
    return true;
  }
}
