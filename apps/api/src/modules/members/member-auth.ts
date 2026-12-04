import {
  BadRequestException,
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
import type { FastifyRequest } from "fastify";
import { DataSource, IsNull, MoreThan, Repository } from "typeorm";

import { Church } from "../churches/church.entity";
import { ChatHub } from "./chat.service";
import { cifrarClave, compararClave } from "./member-passwords";
import { esDuplicado, filas, filasEn } from "./members.db";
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
  VERSION_AUTORIZACION,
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
const ALLOW_MUST_CHANGE = "member:allowMustChangePassword";

/**
 * Rutas que también puede usar quien todavía espera la aprobación de su
 * iglesia (ver su estado, cerrar sesión, borrar la cuenta).
 */
export const AllowPendingMember = () => SetMetadata(ALLOW_PENDING, true);

/**
 * Rutas que se pueden usar con la contraseña temporal que dio un pastor,
 * antes de crear la propia: ver mi cuenta, cambiar la contraseña y salir.
 * Todo lo demás (chat, respaldo, muro…) espera al cambio.
 */
export const AllowMustChangePassword = () =>
  SetMetadata(ALLOW_MUST_CHANGE, true);

/* ───────────────────────── Sesiones ───────────────────────── */

const DURACION_SESION_MS = 120 * 24 * 60 * 60 * 1000;
/**
 * Vida máxima de una sesión aunque se use todos los días. Sin esto, un token
 * copiado una vez servía para siempre (cada uso lo renovaba 120 días más).
 */
export const VIDA_MAXIMA_SESION_MS = 365 * 24 * 60 * 60 * 1000;
/** No se escribe en cada petición: basta con renovar una vez cada tanto. */
const RENOVAR_CADA_MS = 6 * 60 * 60 * 1000;
/** Teléfonos abiertos a la vez por persona; al pasarse se cierra el más viejo. */
export const MAX_SESIONES_ABIERTAS = 20;
/** Lo que dura la contraseña temporal que entrega un pastor sin usarse. */
export const DURACION_CLAVE_TEMPORAL_MS = 72 * 60 * 60 * 1000;

const NO_SE_PUDO_REGISTRAR =
  "No pudimos crear la cuenta con esos datos. Si ya tienes una cuenta, entra con tu contraseña o pide que la restablezcan.";
const INVITACION_NO_VALIDA =
  "Esa invitación no es válida. Revísala con la Secretaría General de la AIENC.";
const CLAVE_TEMPORAL_VENCIDA =
  "Esa contraseña temporal venció. Pide una nueva a tu pastor.";

let relleno: Promise<string> | null = null;
/** Hash cualquiera con el mismo costo, para comparar cuando la cuenta no existe. */
function hashDeRelleno() {
  relleno ??= cifrarClave(newSessionToken()).catch((e: unknown) => {
    relleno = null;
    throw e;
  });
  return relleno;
}

/** ¿La contraseña temporal de esta cuenta ya venció? */
export function claveTemporalVencida(
  m: Pick<Member, "mustChangePassword" | "tempPasswordExpiresAt">,
  ahora = Date.now(),
): boolean {
  return (
    m.mustChangePassword &&
    m.tempPasswordExpiresAt !== null &&
    m.tempPasswordExpiresAt !== undefined &&
    new Date(m.tempPasswordExpiresAt).getTime() <= ahora
  );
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
    return cifrarClave(password);
  }

  /**
   * Registro, solo con invitación personal (propuesta del área de miembros
   * por etapas): la invitación trae la iglesia y el correo de la persona, y
   * solo ese correo puede usarla. Quien entra autoriza el tratamiento de sus
   * datos y queda constancia de cuándo y de qué versión del texto.
   *
   * No dice si un correo ya tiene cuenta:
   * - La invitación se revisa primero; sin eso no se mira el correo
   *   (antes cualquiera preguntaba gratis si un correo existía).
   * - Si el correo ya existe y la contraseña es la de esa cuenta, es su
   *   dueño: entra a su cuenta, como en el ingreso, sin crear otra.
   * - Si no coincide, responde 409 con un mensaje que no confirma nada.
   *   Cada camino hace un solo bcrypt, así el tiempo tampoco lo delata.
   */
  async register(input: {
    displayName: string;
    email: string;
    password: string;
    phone?: string | null;
    code: string;
    device: DeviceInfo;
  }): Promise<IssuedSession & { joinedWithCode: boolean; reingreso: boolean }> {
    const email = normalizeEmail(input.email);

    if (!input.code) {
      throw new ForbiddenException(
        "La entrada al área de miembros es solo por invitación. Pídela a tu iglesia.",
      );
    }
    const code = await this.validCode(input.code);
    if (code.email !== email) {
      throw new ForbiddenException(
        "Esta invitación es para otro correo. Escribe el correo al que te llegó.",
      );
    }
    const churchId = code.churchId;

    const existente = await this.members.findOne({ where: { email } });
    if (existente) {
      if (!(await compararClave(input.password, existente.passwordHash))) {
        throw new ConflictException(NO_SE_PUDO_REGISTRAR);
      }
      this.asegurarQuePuedeEntrar(existente);
      const token = await this.openSession(existente, input.device);
      return {
        token,
        member: existente,
        joinedWithCode: false,
        reingreso: true,
      };
    }

    const member = this.members.create({
      displayName: input.displayName,
      email,
      phone: input.phone?.trim() || null,
      passwordHash: await cifrarClave(input.password),
      churchId,
      status: MemberStatus.ACTIVE,
      adultConfirmedAt: new Date(),
      dataConsentAt: new Date(),
      dataConsentVersion: VERSION_AUTORIZACION,
      joinCodeId: code.id,
      decidedAt: new Date(),
      privacy: {},
      notificationPrefs: {},
    });

    let saved: Member;
    try {
      // El cupo del código y la cuenta van juntos: si la cuenta no se puede
      // guardar (dos registros con el mismo correo a la vez), el uso del
      // código no se pierde.
      saved = await this.db.transaction(async (t) => {
        const usado = await filasEn<{ id: string }>(
          t,
          `UPDATE member_join_codes SET uses = uses + 1
            WHERE id = $1 AND uses < "maxUses" RETURNING id`,
          [code.id],
        );
        if (usado.length === 0) {
          throw new ForbiddenException("Esa invitación ya se usó.");
        }
        return t.save(Member, member);
      });
    } catch (e) {
      // Otro registro con el mismo correo ganó la carrera.
      if (esDuplicado(e)) throw new ConflictException(NO_SE_PUDO_REGISTRAR);
      throw e;
    }
    const token = await this.openSession(saved, input.device);
    return {
      token,
      member: saved,
      joinedWithCode: true,
      reingreso: false,
    };
  }

  /**
   * Invitación vigente o error claro. Los códigos de iglesia de antes (sin
   * correo) ya no sirven para entrar.
   */
  async validCode(raw: string): Promise<MemberJoinCode & { email: string }> {
    const normal = normalizeJoinCode(raw);
    const code = normal
      ? await this.codes.findOne({ where: { codeHash: sha256(normal) } })
      : null;
    if (!code || code.revokedAt || !code.email) {
      throw new ForbiddenException(INVITACION_NO_VALIDA);
    }
    if (code.expiresAt.getTime() < Date.now()) {
      throw new ForbiddenException(
        "Esa invitación ya venció. Pide una nueva a la Secretaría General de la AIENC.",
      );
    }
    if (code.uses >= code.maxUses) {
      throw new ForbiddenException("Esa invitación ya se usó.");
    }
    const church = await this.churches.findOne({
      where: { id: code.churchId, isActive: true },
    });
    if (!church) {
      throw new ForbiddenException(
        "La iglesia de esa invitación no está disponible.",
      );
    }
    return code as MemberJoinCode & { email: string };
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
    const ok = await compararClave(password, hash);
    if (!member || !ok) {
      throw new UnauthorizedException("Correo o contraseña incorrectos.");
    }
    this.asegurarQuePuedeEntrar(member);
    const token = await this.openSession(member, device);
    return { token, member };
  }

  /** Con la contraseña ya revisada: ¿esta cuenta puede abrir una sesión? */
  private asegurarQuePuedeEntrar(member: Member) {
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
    if (claveTemporalVencida(member)) {
      throw new ForbiddenException({
        code: "MEMBER_TEMP_PASSWORD_EXPIRED",
        message: CLAVE_TEMPORAL_VENCIDA,
      });
    }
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
    // Tope de teléfonos abiertos: cada sesión puede tener su dispositivo del
    // chat, su canal en tiempo real y sus preclaves. Se cierran las más viejas.
    const sobrantes = await filas<{ id: string }>(
      this.db,
      `UPDATE member_sessions SET "revokedAt" = now()
        WHERE id IN (
          SELECT id FROM member_sessions
           WHERE "memberId" = $1 AND "revokedAt" IS NULL AND "expiresAt" > now()
           ORDER BY "createdAt" DESC OFFSET $2)
        RETURNING id`,
      [member.id, MAX_SESIONES_ABIERTAS],
    );
    await this.cerrarSesiones(sobrantes.map((s) => s.id));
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

    const ahora = Date.now();
    const nacida = new Date(session.createdAt).getTime();
    const tope = nacida + VIDA_MAXIMA_SESION_MS;
    if (ahora >= tope) {
      // Pasó su vida máxima: hay que volver a entrar con la contraseña.
      await this.db.query(
        `UPDATE member_sessions SET "revokedAt" = now() WHERE id = $1 AND "revokedAt" IS NULL`,
        [session.id],
      );
      await this.cerrarSesiones([session.id]);
      return null;
    }

    const member = await this.members.findOne({
      where: { id: session.memberId },
    });
    if (!member) return null;

    if (ahora - session.lastUsedAt.getTime() > RENOVAR_CADA_MS) {
      session.lastUsedAt = new Date(ahora);
      // Nunca más allá de la vida máxima: otras consultas confían en expiresAt.
      session.expiresAt = new Date(Math.min(ahora + DURACION_SESION_MS, tope));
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
    if (!(await compararClave(current, member.passwordHash))) {
      throw new ForbiddenException("La contraseña actual no es correcta.");
    }
    if (claveTemporalVencida(member)) {
      throw new ForbiddenException({
        code: "MEMBER_TEMP_PASSWORD_EXPIRED",
        message: CLAVE_TEMPORAL_VENCIDA,
      });
    }
    // Repetir la temporal como "nueva" dejaba viva la clave que conoce el pastor.
    if (current === next) {
      throw new BadRequestException(
        "La nueva contraseña debe ser distinta de la actual.",
      );
    }
    await this.members.update(member.id, {
      passwordHash: await cifrarClave(next),
      mustChangePassword: false,
      tempPasswordExpiresAt: null,
    });
    // Las demás sesiones se cierran: si alguien más la sabía, queda afuera.
    await this.revokeAll(member.id, sessionId);
  }

  async verifyPassword(member: Member, password: string) {
    if (!(await compararClave(password, member.passwordHash))) {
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

    const permitido = (clave: string) =>
      this.reflector.getAllAndOverride<boolean>(clave, [
        context.getHandler(),
        context.getClass(),
      ]);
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
    if (status === MemberStatus.PENDING && !permitido(ALLOW_PENDING)) {
      throw new ForbiddenException({
        code: "MEMBER_PENDING",
        message: "Tu iglesia todavía no aprueba tu solicitud.",
      });
    }
    if (ctx.member.mustChangePassword) {
      // La contraseña temporal venció sin cambiarse: hay que pedir otra.
      if (claveTemporalVencida(ctx.member)) {
        throw new UnauthorizedException({
          code: "MEMBER_SESSION_INVALID",
          message: CLAVE_TEMPORAL_VENCIDA,
        });
      }
      if (!permitido(ALLOW_MUST_CHANGE)) {
        throw new ForbiddenException({
          code: "MEMBER_MUST_CHANGE_PASSWORD",
          message: "Crea tu nueva contraseña para seguir.",
        });
      }
    }
    req.memberAuth = ctx;
    return true;
  }
}
