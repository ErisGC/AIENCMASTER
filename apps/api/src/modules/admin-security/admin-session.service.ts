import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  Logger,
  OnModuleInit,
  Optional,
  UnauthorizedException,
} from "@nestjs/common";
import { JwtService } from "@nestjs/jwt";
import { compare, hash } from "bcryptjs";
import type { FastifyReply } from "fastify";
import {
  createHash,
  randomBytes,
  randomUUID,
  timingSafeEqual,
} from "node:crypto";
import { InjectRepository } from "@nestjs/typeorm";
import { Repository } from "typeorm";

import { AdminAccount } from "./admin-account.entity";
import { AdminAccessRequest } from "./admin-access-request.entity";
import { AdminDevice } from "./admin_device.entity";
import { AdminUploadTicketUse } from "./admin-upload-ticket-use.entity";
import {
  ADMIN_DEVICE_KEY_TTL_SECONDS,
  ADMIN_SESSION_COOKIE,
  ADMIN_SESSION_KIND,
  ADMIN_TRUSTED_DEVICE_COOKIE,
  deviceKeyCookieName,
} from "./admin-security.constants";
import {
  AdminRequest,
  AdminSessionPayload,
  AdminSessionResponse,
  AdminSessionState,
  AuthenticatedAdminContext,
} from "./admin-security.types";
import { rutaDeSubidaDirecta } from "./direct-upload-routes";
import { isEphemeralClosed, isPrincipalDevice } from "./linked-devices.rules";
import { AdminAccessRequestStatus } from "./enums/admin-access-request-status.enum";
import { AdminDeviceScope } from "./enums/admin-device-scope.enum";
import { AdminDeviceStatus } from "./enums/admin-device-status.enum";
import { AdminRole } from "./enums/admin-role.enum";
import { GlobalPermission } from "./permissions/permission.enums";
import { esEntornoDeDesarrollo } from "./dev-environment";

/** Resultado de revisar la llave del dispositivo al iniciar sesión. */
export type DeviceKeyCheck = "ok" | "legacy" | "missing";

type UploadTicketPayload = {
  sub: string;
  dev: string;
  tv: number;
  scope: string;
  jti?: string;
  th?: string;
  exp?: number;
};

/** Duración máxima de los permisos de subida directa. */
const MAX_REPORT_TICKET_TTL_SECONDS = 600;
const MAX_ROUTE_TICKET_TTL_SECONDS = 300;
/**
 * Un permiso de documentos de informe sirve para dos envíos: la web manda los
 * archivos de a cinco y un informe admite diez. Los de ruta, para uno.
 */
const REPORT_TICKET_MAX_USES = 2;
const ROUTE_TICKET_MAX_USES = 1;

@Injectable()
export class AdminSessionService implements OnModuleInit {
  private readonly logger = new Logger(AdminSessionService.name);

  constructor(
    private readonly jwtService: JwtService,
    @InjectRepository(AdminAccount)
    private readonly accountRepo: Repository<AdminAccount>,
    @InjectRepository(AdminDevice)
    private readonly deviceRepo: Repository<AdminDevice>,
    @InjectRepository(AdminAccessRequest)
    private readonly accessRequestRepo: Repository<AdminAccessRequest>,
    @Optional()
    @InjectRepository(AdminUploadTicketUse)
    private readonly ticketUseRepo?: Repository<AdminUploadTicketUse>,
  ) {}

  onModuleInit() {
    // El hash de relleno se calcula al arrancar para que el primer intento
    // con un usuario inexistente no tarde el doble que uno real.
    void this.getDummyPasswordHash();
  }

  private requireStringEnv(name: string) {
    const value = process.env[name]?.trim();
    if (!value) {
      throw new Error(`Missing required environment variable ${name}`);
    }

    return value;
  }

  private requirePositiveIntegerEnv(name: string) {
    const raw = this.requireStringEnv(name);
    const parsed = Number(raw);

    if (!Number.isInteger(parsed) || parsed <= 0) {
      throw new Error(
        `Environment variable ${name} must be a positive integer.`,
      );
    }

    return parsed;
  }

  /**
   * Entero positivo opcional: si falta o no es válido se usa el valor por
   * defecto (nunca "sin límite").
   */
  private optionalPositiveIntegerEnv(name: string, fallback: number) {
    const raw = process.env[name]?.trim();
    if (!raw) return fallback;
    const parsed = Number(raw);
    return Number.isInteger(parsed) && parsed > 0 ? parsed : fallback;
  }

  private requireBooleanEnv(name: string) {
    const raw = this.requireStringEnv(name);
    if (raw !== "true" && raw !== "false") {
      throw new Error(
        `Environment variable ${name} must be either "true" or "false".`,
      );
    }

    return raw === "true";
  }

  get sessionSecret() {
    return this.requireStringEnv("ADMIN_SESSION_SECRET");
  }

  get sessionTtlSeconds() {
    return this.requirePositiveIntegerEnv("ADMIN_SESSION_TTL_SECONDS");
  }

  get pendingSessionTtlSeconds() {
    return this.requirePositiveIntegerEnv("ADMIN_PENDING_SESSION_TTL_SECONDS");
  }

  get trustedDeviceTtlSeconds() {
    return this.requirePositiveIntegerEnv("ADMIN_TRUSTED_DEVICE_TTL_SECONDS");
  }

  get accessRequestTtlSeconds() {
    return this.requirePositiveIntegerEnv("ADMIN_ACCESS_REQUEST_TTL_SECONDS");
  }

  get accessRequestRetryCooldownSeconds() {
    return this.requirePositiveIntegerEnv(
      "ADMIN_ACCESS_REQUEST_RETRY_COOLDOWN_SECONDS",
    );
  }

  /**
   * Vida de una solicitud que se aprueba desde la app con el número: corta,
   * porque la persona la está mirando en ese momento. Las que aprueba la
   * principal desde el panel conservan ADMIN_ACCESS_REQUEST_TTL_SECONDS.
   */
  get appAccessRequestTtlSeconds() {
    return this.optionalPositiveIntegerEnv(
      "ADMIN_APP_ACCESS_REQUEST_TTL_SECONDS",
      5 * 60,
    );
  }

  /**
   * Vida máxima de una sesión desde que se escribió la contraseña. La
   * renovación deslizante no la extiende: pasado este tiempo hay que volver a
   * entrar con la contraseña (el dispositivo sigue aprobado). Un día más que
   * el aviso de 14 días de la app, para que normalmente lo pida ella primero.
   */
  get sessionMaxAgeSeconds() {
    return this.optionalPositiveIntegerEnv(
      "ADMIN_SESSION_MAX_AGE_SECONDS",
      15 * 24 * 60 * 60,
    );
  }

  /**
   * Inactividad máxima de una sesión de navegador: el panel abierto avisa cada
   * minuto, así que esto solo alcanza a navegadores que nadie está usando.
   * La app tiene su propio bloqueo y no entra en esta regla.
   */
  get webIdleTimeoutSeconds() {
    return this.optionalPositiveIntegerEnv(
      "ADMIN_SESSION_IDLE_SECONDS",
      24 * 60 * 60,
    );
  }

  isBootstrapEnabled() {
    return this.requireBooleanEnv("ADMIN_BOOTSTRAP_ENABLED");
  }

  isRootRecoveryEnabled() {
    return this.requireBooleanEnv("ADMIN_ROOT_RECOVERY_ENABLED");
  }

  async hashPassword(password: string) {
    return hash(password, 12);
  }

  verifyPassword(password: string, passwordHash: string) {
    return compare(password, passwordHash);
  }

  private dummyPasswordHash: Promise<string> | null = null;

  /** Hash desechable con el mismo costo que las cuentas reales. */
  private getDummyPasswordHash() {
    this.dummyPasswordHash ??= this.hashPassword(
      randomBytes(32).toString("hex"),
    );
    return this.dummyPasswordHash;
  }

  /**
   * Gasta el mismo tiempo de bcrypt que una contraseña real cuando la cuenta
   * no existe, para que el tiempo de respuesta no revele qué usuarios hay.
   * Siempre devuelve false.
   */
  async verifyPasswordAgainstDummy(password: string): Promise<false> {
    await compare(password, await this.getDummyPasswordHash());
    return false;
  }

  /** Compara dos resúmenes en tiempo constante. */
  private hashesMatch(a: string, b: string) {
    const x = Buffer.from(a, "utf8");
    const y = Buffer.from(b, "utf8");
    return x.length === y.length && timingSafeEqual(x, y);
  }

  /**
   * ¿La petición trae el token de confianza vigente de ese dispositivo? Es la
   * prueba de que viene de la sesión real y no de una cookie de sesión vieja
   * o robada sin su pareja.
   */
  matchesTrustedDevice(
    req: AdminRequest,
    device: Pick<AdminDevice, "trustedTokenHash">,
  ) {
    const token = req.cookies?.[ADMIN_TRUSTED_DEVICE_COOKIE];
    if (!token || !device.trustedTokenHash) return false;
    return this.hashesMatch(
      this.hashTrustedToken(token),
      device.trustedTokenHash,
    );
  }

  /* ── Llave del dispositivo ────────────────────────────────────────────── */

  createDeviceKey() {
    return randomBytes(32).toString("base64url");
  }

  hashDeviceKey(key: string) {
    return createHash("sha256").update(`device-key:${key}`).digest("hex");
  }

  setDeviceKeyCookie(reply: FastifyReply, device: AdminDevice, key: string) {
    reply.setCookie(
      deviceKeyCookieName(device.deviceId),
      key,
      this.getCookieOptions(ADMIN_DEVICE_KEY_TTL_SECONDS),
    );
  }

  /**
   * Revisa la llave del navegador al iniciar sesión con un deviceId aprobado:
   *  - "ok": la cookie coincide con la guardada;
   *  - "legacy": el dispositivo es anterior a la llave (no tiene ninguna);
   *  - "missing": falta o no coincide (otro equipo usando ese deviceId).
   */
  checkDeviceKey(
    req: AdminRequest,
    device: Pick<AdminDevice, "deviceId" | "deviceKeyHash">,
  ): DeviceKeyCheck {
    if (!device.deviceKeyHash) return "legacy";
    const key = req.cookies?.[deviceKeyCookieName(device.deviceId)];
    if (!key) return "missing";
    return this.hashesMatch(this.hashDeviceKey(key), device.deviceKeyHash)
      ? "ok"
      : "missing";
  }

  hashTrustedToken(token: string) {
    return createHash("sha256").update(token).digest("hex");
  }

  createTrustedToken() {
    return randomBytes(48).toString("base64url");
  }

  getPendingRequestExpiryDate(
    requestedAt: Date,
    approvalChannel?: string | null,
  ) {
    const ttl =
      approvalChannel === "APP"
        ? this.appAccessRequestTtlSeconds
        : this.accessRequestTtlSeconds;
    return new Date(requestedAt.getTime() + ttl * 1000);
  }

  isPendingRequestExpired(
    request: Pick<AdminAccessRequest, "requestedAt"> &
      Partial<Pick<AdminAccessRequest, "approvalChannel">>,
  ) {
    return (
      this.getPendingRequestExpiryDate(
        request.requestedAt,
        request.approvalChannel,
      ).getTime() <= Date.now()
    );
  }

  getRetryAvailableAtFromRequest(
    request: Pick<AdminAccessRequest, "resolvedAt">,
  ) {
    if (!request.resolvedAt) return null;

    return new Date(
      request.resolvedAt.getTime() +
        this.accessRequestRetryCooldownSeconds * 1000,
    );
  }

  isRetryBlockedByRequest(request: Pick<AdminAccessRequest, "resolvedAt">) {
    const retryAvailableAt = this.getRetryAvailableAtFromRequest(request);
    return retryAvailableAt !== null && retryAvailableAt.getTime() > Date.now();
  }

  isRetryBlockedByRevocation(device: Pick<AdminDevice, "revokedAt">) {
    if (!device.revokedAt) return false;

    return (
      device.revokedAt.getTime() +
        this.accessRequestRetryCooldownSeconds * 1000 >
      Date.now()
    );
  }

  buildSessionPayload(input: {
    accountId: string;
    deviceId: string;
    role: AdminRole;
    tokenVersion: number;
    state: AdminSessionState;
    requestId?: string;
    authAt?: number;
  }): AdminSessionPayload {
    return {
      kind: ADMIN_SESSION_KIND,
      accountId: input.accountId,
      deviceId: input.deviceId,
      role: input.role,
      tokenVersion: input.tokenVersion,
      state: input.state,
      requestId: input.requestId,
      ...(input.authAt !== undefined ? { authAt: input.authAt } : {}),
    };
  }

  /** ¿La sesión pasó su vida máxima desde que se escribió la contraseña? */
  isSessionTooOld(payload: Pick<AdminSessionPayload, "authAt">) {
    if (typeof payload.authAt !== "number") return false;
    const ahora = Math.floor(Date.now() / 1000);
    return ahora - payload.authAt > this.sessionMaxAgeSeconds;
  }

  /** Navegador sin actividad por más tiempo del permitido. */
  isIdle(device: Pick<AdminDevice, "clientKind" | "lastSeenAt">) {
    if (device.clientKind === "APP" || !device.lastSeenAt) return false;
    return (
      Date.now() - device.lastSeenAt.getTime() >
      this.webIdleTimeoutSeconds * 1000
    );
  }

  async signSession(payload: AdminSessionPayload, ttlSeconds: number) {
    return this.jwtService.signAsync(payload, {
      secret: this.sessionSecret,
      expiresIn: ttlSeconds,
    });
  }

  async readSession(req: AdminRequest): Promise<AdminSessionPayload | null> {
    const raw = req.cookies?.[ADMIN_SESSION_COOKIE];
    if (!raw) return null;

    try {
      const payload = await this.jwtService.verifyAsync<AdminSessionPayload>(
        raw,
        {
          secret: this.sessionSecret,
        },
      );

      if (payload.kind !== ADMIN_SESSION_KIND) return null;
      return payload;
    } catch {
      return null;
    }
  }

  getRequestIp(req: AdminRequest) {
    // Usamos req.ip, que Fastify resuelve de forma confiable desde la cadena
    // X-Forwarded-For SOLO con trustProxy configurado (ver main.ts). Parsear
    // el header a mano permitía a un cliente falsear su IP y envenenar el
    // rastro de auditoría / la huella de dispositivo (mismo criterio que el
    // rate limiting, admin-auth.service getRateLimitIp).
    return req.ip ?? null;
  }

  getRequestUserAgent(req: AdminRequest) {
    const userAgent = req.headers["user-agent"];
    return typeof userAgent === "string" ? userAgent : "";
  }

  getCookieOptions(maxAgeSeconds: number) {
    // En producción la API y la web están en dominios distintos
    // (ej. *.railway.app + *.vercel.app), por lo que las cookies
    // necesitan SameSite=None + Secure para enviarse cross-site.
    //
    // Falla cerrado: solo un NODE_ENV explícitamente de desarrollo o pruebas
    // relaja las cookies (http://localhost). Un NODE_ENV ausente o mal
    // escrito ya no les quita el Secure.
    const relajado = esEntornoDeDesarrollo();
    const sameSite: "none" | "lax" = relajado ? "lax" : "none";
    return {
      path: "/",
      httpOnly: true,
      sameSite,
      secure: !relajado,
      maxAge: maxAgeSeconds,
    };
  }

  setSessionCookie(reply: FastifyReply, token: string, ttlSeconds: number) {
    reply.setCookie(
      ADMIN_SESSION_COOKIE,
      token,
      this.getCookieOptions(ttlSeconds),
    );
  }

  setTrustedDeviceCookie(reply: FastifyReply, token: string) {
    reply.setCookie(
      ADMIN_TRUSTED_DEVICE_COOKIE,
      token,
      this.getCookieOptions(this.trustedDeviceTtlSeconds),
    );
  }

  /**
   * Borra la sesión y el token de confianza. La llave del dispositivo se
   * conserva a propósito: volver a entrar en este navegador sigue pidiendo
   * solo la contraseña.
   */
  clearAuthCookies(reply: FastifyReply) {
    const relajado = esEntornoDeDesarrollo();
    const sameSite: "none" | "lax" = relajado ? "lax" : "none";
    const opts = {
      path: "/",
      sameSite,
      secure: !relajado,
    };
    reply.clearCookie(ADMIN_SESSION_COOKIE, opts);
    reply.clearCookie(ADMIN_TRUSTED_DEVICE_COOKIE, opts);
  }

  async issueStateSession(
    reply: FastifyReply,
    account: AdminAccount,
    state: Exclude<AdminSessionState, "ACTIVE">,
    deviceId: string,
    requestId?: string,
  ) {
    const payload = this.buildSessionPayload({
      accountId: account.id,
      deviceId,
      role: account.role,
      tokenVersion: account.tokenVersion,
      state,
      requestId,
    });

    const token = await this.signSession(
      payload,
      this.pendingSessionTtlSeconds,
    );
    this.setSessionCookie(reply, token, this.pendingSessionTtlSeconds);
    reply.clearCookie(ADMIN_TRUSTED_DEVICE_COOKIE, { path: "/" });
  }

  async issuePendingSession(
    reply: FastifyReply,
    account: AdminAccount,
    request: AdminAccessRequest,
  ) {
    await this.issueStateSession(
      reply,
      account,
      "PENDING",
      request.deviceId,
      request.id,
    );
  }

  async issueRejectedSession(
    reply: FastifyReply,
    account: AdminAccount,
    deviceId: string,
    requestId?: string,
  ) {
    await this.issueStateSession(
      reply,
      account,
      "REJECTED",
      deviceId,
      requestId,
    );
  }

  async issueRevokedSession(
    reply: FastifyReply,
    account: AdminAccount,
    deviceId: string,
    requestId?: string,
  ) {
    await this.issueStateSession(
      reply,
      account,
      "REVOKED",
      deviceId,
      requestId,
    );
  }

  async issueInactiveAccountSession(
    reply: FastifyReply,
    account: AdminAccount,
    deviceId: string,
    requestId?: string,
  ) {
    await this.issueStateSession(
      reply,
      account,
      "INACTIVE_ACCOUNT",
      deviceId,
      requestId,
    );
  }

  async prepareTrustedDevice(
    device: AdminDevice,
    repository: Repository<AdminDevice> = this.deviceRepo,
  ) {
    const trustedToken = this.createTrustedToken();
    device.trustedTokenHash = this.hashTrustedToken(trustedToken);
    device.lastSeenAt = new Date();
    await repository.save(device);
    return trustedToken;
  }

  /**
   * Token de confianza y llave del dispositivo nuevos, guardados juntos. La
   * llave rota en cada ingreso con contraseña (y en la aprobación), no en la
   * renovación deslizante.
   */
  async prepareDeviceCredentials(
    device: AdminDevice,
    repository: Repository<AdminDevice> = this.deviceRepo,
  ) {
    const deviceKey = this.createDeviceKey();
    device.deviceKeyHash = this.hashDeviceKey(deviceKey);
    const trustedToken = await this.prepareTrustedDevice(device, repository);
    return { trustedToken, deviceKey };
  }

  async writeActiveSessionCookies(
    reply: FastifyReply,
    account: AdminAccount,
    device: AdminDevice,
    trustedToken: string,
    opciones: { authAt?: number; deviceKey?: string } = {},
  ) {
    const ahora = Math.floor(Date.now() / 1000);
    const authAt = opciones.authAt ?? ahora;
    const payload = this.buildSessionPayload({
      accountId: account.id,
      deviceId: device.deviceId,
      role: account.role,
      tokenVersion: account.tokenVersion,
      state: "ACTIVE",
      authAt,
    });

    // La cookie y el JWT no viven más allá de la vida máxima de la sesión.
    const ttl = Math.max(
      1,
      Math.min(
        this.sessionTtlSeconds,
        authAt + this.sessionMaxAgeSeconds - ahora,
      ),
    );
    const token = await this.signSession(payload, ttl);
    this.setSessionCookie(reply, token, ttl);
    this.setTrustedDeviceCookie(reply, trustedToken);
    if (opciones.deviceKey) {
      this.setDeviceKeyCookie(reply, device, opciones.deviceKey);
    }
  }

  async issueActiveSession(
    reply: FastifyReply,
    account: AdminAccount,
    device: AdminDevice,
    repository: Repository<AdminDevice> = this.deviceRepo,
  ) {
    const { trustedToken, deviceKey } = await this.prepareDeviceCredentials(
      device,
      repository,
    );
    await this.writeActiveSessionCookies(reply, account, device, trustedToken, {
      deviceKey,
    });
    return trustedToken;
  }

  async clearDeviceTrust(
    device: AdminDevice,
    repository: Repository<AdminDevice> = this.deviceRepo,
  ) {
    device.trustedTokenHash = null;
    await repository.save(device);
  }

  /**
   * Cuenta tal como la ven la web y la app en la respuesta de sesión.
   *
   * Incluye los permisos efectivos: sin ellos, un admin que no sea el
   * principal no puede saber a qué iglesias pertenece y el selector de
   * iglesia activa se queda vacío (con lo que no puede registrar informes
   * ni publicar anuncios locales). El ROOT no tiene asignaciones porque
   * opera sobre todas, y por eso sus permisos globales se devuelven
   * completos en vez de leerse de la columna.
   *
   * Las relaciones se cargan sólo donde esta respuesta se usa para decidir
   * el alcance del admin (estado de sesión y login). Si llegan sin cargar
   * —flujos de arranque y recuperación del principal, donde no aplican— se
   * devuelve la lista vacía en lugar de fallar.
   */
  serializeAccount(account: AdminAccount) {
    return {
      id: account.id,
      username: account.username,
      displayName: account.displayName,
      role: account.role,
      isActive: account.isActive,
      globalPermissions:
        account.role === AdminRole.ROOT
          ? Object.values(GlobalPermission)
          : (account.globalPermissions ?? []),
      churchAssignments:
        account.churchAssignments?.map((assignment) => ({
          id: assignment.id,
          churchId: assignment.churchId,
          churchName: assignment.church?.name ?? null,
          permissions: assignment.permissions ?? [],
        })) ?? [],
      lastLoginAt: account.lastLoginAt?.toISOString() ?? null,
    };
  }

  serializeDevice(device: AdminDevice, account?: AdminAccount) {
    return {
      id: device.id,
      deviceId: device.deviceId,
      deviceName: device.deviceName,
      roleScope: device.roleScope,
      status: device.status,
      lastSeenAt: device.lastSeenAt?.toISOString() ?? null,
      clientKind: device.clientKind ?? "WEB",
      principal: account ? isPrincipalDevice(account, device) : false,
    };
  }

  private serializeAccessRequest(request: AdminAccessRequest) {
    return {
      id: request.id,
      status: request.status,
      requestedAt: request.requestedAt.toISOString(),
      resolvedAt: request.resolvedAt?.toISOString() ?? null,
      approvalChannel: request.approvalChannel ?? "PANEL",
      confirmCode: request.confirmCode ?? null,
    };
  }

  /** Ventana privada cerrada: el navegador deja de estar aprobado. */
  private async signOutClosedEphemeral(device: AdminDevice) {
    device.status = AdminDeviceStatus.SIGNED_OUT;
    device.signedOutAt = new Date();
    device.trustedTokenHash = null;
    if (device.roleScope === AdminDeviceScope.ROOT_DEVICE) {
      device.roleScope = AdminDeviceScope.APPROVED_DEVICE;
    }
    await this.deviceRepo.save(device);
  }

  /**
   * El navegador avisa que se cerró la ventana del panel. Cerrar la página no
   * cierra la sesión; solo se anota para mostrarlo en la app y, en ventanas
   * privadas, para darla por cerrada si no vuelve (ver isEphemeralClosed).
   */
  async markWindowClosed(req: AdminRequest) {
    const payload = await this.readSession(req);
    if (!payload || payload.state !== "ACTIVE") return { ok: true };
    const device = await this.deviceRepo.findOne({
      where: { deviceId: payload.deviceId, adminAccountId: payload.accountId },
    });
    if (device && this.matchesTrustedDevice(req, device)) {
      device.windowClosedAt = new Date();
      await this.deviceRepo.save(device);
    }
    return { ok: true };
  }

  private async markRequestExpired(request: AdminAccessRequest) {
    request.status = AdminAccessRequestStatus.EXPIRED;
    request.resolvedAt = new Date();
    request.notes = request.notes ?? "Expired automatically";
    return this.accessRequestRepo.save(request);
  }

  private ensureRootDeviceBinding(account: AdminAccount, device: AdminDevice) {
    if (
      device.roleScope === AdminDeviceScope.ROOT_DEVICE &&
      account.role !== AdminRole.ROOT
    ) {
      throw new UnauthorizedException("Invalid root device binding");
    }
  }

  async getBootstrapAvailability() {
    if (!this.isBootstrapEnabled()) return false;

    const rootCount = await this.accountRepo.count({
      where: { role: AdminRole.ROOT },
    });

    return rootCount === 0;
  }

  async getRootRecoveryAvailability() {
    if (!this.isRootRecoveryEnabled()) return false;

    const rootCount = await this.accountRepo.count({
      where: { role: AdminRole.ROOT },
    });

    return rootCount === 1;
  }

  async getSessionStatus(
    req: AdminRequest,
    reply: FastifyReply,
  ): Promise<AdminSessionResponse> {
    const bootstrapAvailable = await this.getBootstrapAvailability();
    const payload = await this.readSession(req);

    if (!payload) {
      return {
        status: bootstrapAvailable ? "BOOTSTRAP_REQUIRED" : "UNAUTHENTICATED",
        bootstrapAvailable,
      };
    }

    // Con las asignaciones de iglesia: esta respuesta es la que usan la web y
    // la app para saber sobre qué iglesias puede operar el admin.
    const account = await this.accountRepo.findOne({
      where: { id: payload.accountId },
      relations: { churchAssignments: { church: true } },
    });

    if (!account || account.tokenVersion !== payload.tokenVersion) {
      this.clearAuthCookies(reply);
      return {
        status: bootstrapAvailable ? "BOOTSTRAP_REQUIRED" : "UNAUTHENTICATED",
        bootstrapAvailable,
      };
    }

    if (!account.isActive) {
      if (payload.state !== "INACTIVE_ACCOUNT") {
        await this.issueInactiveAccountSession(
          reply,
          account,
          payload.deviceId,
          payload.requestId,
        );
      }

      return {
        status: "INACTIVE_ACCOUNT",
        bootstrapAvailable,
        account: this.serializeAccount(account),
      };
    }

    const device = await this.deviceRepo.findOne({
      where: { deviceId: payload.deviceId },
    });

    if (device) {
      this.ensureRootDeviceBinding(account, device);
    }

    const accessRequest = payload.requestId
      ? await this.accessRequestRepo.findOne({
          where: { id: payload.requestId },
        })
      : device
        ? await this.accessRequestRepo.findOne({
            where: {
              adminAccountId: account.id,
              deviceId: device.deviceId,
              status: AdminAccessRequestStatus.PENDING,
            },
            order: { requestedAt: "DESC" },
          })
        : null;

    if (
      accessRequest?.status === AdminAccessRequestStatus.PENDING &&
      this.isPendingRequestExpired(accessRequest)
    ) {
      await this.markRequestExpired(accessRequest);
      this.clearAuthCookies(reply);
      return {
        status: "UNAUTHENTICATED",
        bootstrapAvailable,
      };
    }

    // Solicitud cancelada mientras la web esperaba (por ejemplo, se eligió un
    // número equivocado en la app): la espera termina y se vuelve al ingreso.
    if (
      payload.state === "PENDING" &&
      accessRequest?.status === AdminAccessRequestStatus.EXPIRED &&
      device?.status === AdminDeviceStatus.PENDING
    ) {
      this.clearAuthCookies(reply);
      return {
        status: "UNAUTHENTICATED",
        bootstrapAvailable,
      };
    }

    if (payload.state === "ACTIVE") {
      if (!device || device.adminAccountId !== account.id) {
        this.clearAuthCookies(reply);
        return {
          status: "UNAUTHENTICATED",
          bootstrapAvailable,
        };
      }

      if (device.status === AdminDeviceStatus.REVOKED) {
        await this.issueRevokedSession(
          reply,
          account,
          device.deviceId,
          payload.requestId,
        );
        return {
          status: "REVOKED",
          bootstrapAvailable,
          account: this.serializeAccount(account),
          device: this.serializeDevice(device, account),
        };
      }

      if (device.status === AdminDeviceStatus.REJECTED) {
        await this.issueRejectedSession(
          reply,
          account,
          device.deviceId,
          payload.requestId,
        );
        return {
          status: "REJECTED",
          bootstrapAvailable,
          account: this.serializeAccount(account),
          device: this.serializeDevice(device, account),
          accessRequest: accessRequest
            ? this.serializeAccessRequest(accessRequest)
            : undefined,
        };
      }

      if (device.status !== AdminDeviceStatus.APPROVED) {
        if (
          device.status === AdminDeviceStatus.PENDING &&
          accessRequest?.status === AdminAccessRequestStatus.PENDING
        ) {
          await this.issuePendingSession(reply, account, accessRequest);

          return {
            status: "PENDING",
            bootstrapAvailable,
            account: this.serializeAccount(account),
            device: this.serializeDevice(device, account),
            accessRequest: this.serializeAccessRequest(accessRequest),
          };
        }

        this.clearAuthCookies(reply);
        return {
          status: "UNAUTHENTICATED",
          bootstrapAvailable,
        };
      }

      if (device.pausedAt) {
        // Se conserva la sesión: al reactivarla desde la app sigue igual.
        return {
          status: "PAUSED",
          bootstrapAvailable,
          account: this.serializeAccount(account),
          device: this.serializeDevice(device, account),
        };
      }

      if (isEphemeralClosed(device)) {
        await this.signOutClosedEphemeral(device);
        this.clearAuthCookies(reply);
        return {
          status: "UNAUTHENTICATED",
          bootstrapAvailable,
        };
      }

      const trustedToken = req.cookies?.[ADMIN_TRUSTED_DEVICE_COOKIE];
      if (!trustedToken || !this.matchesTrustedDevice(req, device)) {
        this.clearAuthCookies(reply);
        return {
          status: "UNAUTHENTICATED",
          bootstrapAvailable,
        };
      }

      // Vida máxima desde la contraseña e inactividad del navegador. El
      // dispositivo sigue aprobado: volver a entrar pide solo la contraseña.
      if (this.isSessionTooOld(payload)) {
        this.clearAuthCookies(reply);
        return { status: "UNAUTHENTICATED", bootstrapAvailable };
      }
      if (this.isIdle(device)) {
        await this.clearDeviceTrust(device);
        this.clearAuthCookies(reply);
        return { status: "UNAUTHENTICATED", bootstrapAvailable };
      }

      // La sesión sigue viva (una recarga, por ejemplo): ya no cuenta como
      // ventana cerrada.
      device.lastSeenAt = new Date();
      await this.deviceRepo.save(device);

      // Renovación deslizante: esta rama (dispositivo ROOT) devolvía ACTIVE
      // sin refrescar las cookies, así que la sesión caducaba por antigüedad
      // aunque el admin siguiera usando la app. Reescribimos ambas cookies con
      // TTL nuevo reutilizando el MISMO trustedToken (ya validado arriba): no
      // se rota el token del dispositivo, así que no hay riesgo de perder el
      // vínculo ROOT si la respuesta no llegara.
      //
      // La renovación conserva el momento en que se escribió la contraseña
      // (authAt): sin eso, una sesión renovada a tiempo no vencía nunca. Las
      // sesiones emitidas antes de este cambio no lo traen y empiezan a contar
      // desde su primera renovación.
      await this.writeActiveSessionCookies(
        reply,
        account,
        device,
        trustedToken,
        { authAt: payload.authAt ?? Math.floor(Date.now() / 1000) },
      );

      return {
        status: "ACTIVE",
        bootstrapAvailable,
        account: this.serializeAccount(account),
        device: this.serializeDevice(device, account),
      };
    }

    if (
      device &&
      device.adminAccountId === account.id &&
      device.status === AdminDeviceStatus.APPROVED &&
      device.pausedAt
    ) {
      return {
        status: "PAUSED",
        bootstrapAvailable,
        account: this.serializeAccount(account),
        device: this.serializeDevice(device, account),
      };
    }

    if (
      device &&
      device.adminAccountId === account.id &&
      device.status === AdminDeviceStatus.APPROVED
    ) {
      // Solo pasa a sesión activa la espera de ESTA solicitud, y solo si se
      // aprobó. Antes bastaba con que el dispositivo estuviera aprobado:
      // cualquier cookie de espera, rechazo o cuenta inactiva con ese deviceId
      // se convertía en una sesión completa sin que nadie aprobara nada.
      const aprobadaParaEstaEspera =
        payload.state === "PENDING" &&
        !!payload.requestId &&
        accessRequest?.id === payload.requestId &&
        accessRequest.status === AdminAccessRequestStatus.APPROVED &&
        accessRequest.adminAccountId === account.id &&
        accessRequest.deviceId === payload.deviceId;

      if (!aprobadaParaEstaEspera) {
        this.clearAuthCookies(reply);
        return { status: "UNAUTHENTICATED", bootstrapAvailable };
      }

      account.lastLoginAt = new Date();
      await this.accountRepo.save(account);
      await this.issueActiveSession(reply, account, device);

      return {
        status: "ACTIVE",
        bootstrapAvailable,
        account: this.serializeAccount(account),
        device: this.serializeDevice(device, account),
      };
    }

    if (device?.status === AdminDeviceStatus.REVOKED) {
      if (payload.state !== "REVOKED") {
        await this.issueRevokedSession(
          reply,
          account,
          payload.deviceId,
          payload.requestId,
        );
      }

      return {
        status: "REVOKED",
        bootstrapAvailable,
        account: this.serializeAccount(account),
        device: this.serializeDevice(device, account),
      };
    }

    if (
      accessRequest?.status === AdminAccessRequestStatus.REJECTED ||
      device?.status === AdminDeviceStatus.REJECTED ||
      payload.state === "REJECTED"
    ) {
      if (payload.state !== "REJECTED") {
        await this.issueRejectedSession(
          reply,
          account,
          payload.deviceId,
          payload.requestId,
        );
      }

      return {
        status: "REJECTED",
        bootstrapAvailable,
        account: this.serializeAccount(account),
        device: device ? this.serializeDevice(device) : undefined,
        accessRequest: accessRequest
          ? this.serializeAccessRequest(accessRequest)
          : undefined,
      };
    }

    return {
      status: "PENDING",
      bootstrapAvailable,
      account: this.serializeAccount(account),
      device: device ? this.serializeDevice(device) : undefined,
      accessRequest: accessRequest
        ? this.serializeAccessRequest(accessRequest)
        : undefined,
    };
  }

  async validateActiveAdminRequest(
    req: AdminRequest,
  ): Promise<AuthenticatedAdminContext> {
    const payload = await this.readSession(req);
    if (!payload || payload.state !== "ACTIVE") {
      throw new UnauthorizedException("Admin session required");
    }

    const account = await this.accountRepo.findOne({
      where: { id: payload.accountId },
    });

    if (
      !account ||
      !account.isActive ||
      account.tokenVersion !== payload.tokenVersion
    ) {
      throw new UnauthorizedException("Admin account is not available");
    }

    const device = await this.deviceRepo.findOne({
      where: {
        deviceId: payload.deviceId,
        adminAccountId: account.id,
      },
    });

    if (!device) {
      throw new UnauthorizedException("Trusted device not found");
    }

    this.ensureRootDeviceBinding(account, device);

    if (device.status !== AdminDeviceStatus.APPROVED) {
      throw new ForbiddenException("Device is not approved");
    }

    if (device.pausedAt) {
      throw new ForbiddenException("Esta sesión está pausada desde la app.");
    }

    if (isEphemeralClosed(device)) {
      await this.signOutClosedEphemeral(device);
      throw new UnauthorizedException("La ventana privada se cerró.");
    }

    if (!this.matchesTrustedDevice(req, device)) {
      throw new UnauthorizedException("Trusted device token is invalid");
    }

    if (this.isSessionTooOld(payload)) {
      throw new UnauthorizedException(
        "La sesión venció. Vuelve a ingresar con tu contraseña.",
      );
    }

    if (this.isIdle(device)) {
      await this.clearDeviceTrust(device);
      throw new UnauthorizedException(
        "La sesión se cerró por inactividad. Vuelve a ingresar con tu contraseña.",
      );
    }

    device.lastSeenAt = new Date();
    device.ipLastSeen = this.getRequestIp(req);
    device.userAgent = this.getRequestUserAgent(req);
    await this.deviceRepo.save(device);

    return { account, device, session: payload };
  }

  /* ── Permisos de subida directa ─────────────────────────────────────────
   *
   * La web pasa por un proxy en Vercel que rechaza cuerpos de más de 4,5 MB,
   * así que los documentos grandes se suben directo a esta API. El navegador
   * no puede mandar aquí las cookies de sesión (son del dominio de la web),
   * de modo que, con la sesión ya validada, se emite un permiso de un solo
   * propósito que vence en minutos.
   *
   * Se firma con una clave derivada y distinta de la de sesión: un permiso
   * nunca sirve como sesión ni una sesión como permiso. Al usarlo se repiten
   * las comprobaciones de la sesión normal: cuenta activa, misma versión de
   * credenciales, dispositivo aprobado de esa cuenta, no pausado, ventana
   * privada abierta y el MISMO token de confianza con el que se pidió (un
   * cierre de sesión o un ingreso nuevo invalidan los permisos anteriores).
   */

  private get uploadTicketSecret() {
    return createHash("sha256")
      .update(`${this.sessionSecret}:upload-ticket:v1`)
      .digest("hex");
  }

  /** Resumen del token de confianza con el que se emitió el permiso. */
  private uploadTicketBinding(trustedTokenHash: string | null | undefined) {
    return createHash("sha256")
      .update(`upload-ticket-binding:${trustedTokenHash ?? ""}`)
      .digest("base64url")
      .slice(0, 22);
  }

  async issueUploadTicket(
    ctx: AuthenticatedAdminContext,
    scope: string,
    ttlSeconds = MAX_REPORT_TICKET_TTL_SECONDS,
  ): Promise<{ ticket: string; expiresAt: Date }> {
    const ttl = Math.max(
      1,
      Math.min(Math.floor(ttlSeconds), MAX_REPORT_TICKET_TTL_SECONDS),
    );
    const ticket = await this.jwtService.signAsync(
      {
        sub: ctx.account.id,
        dev: ctx.device.deviceId,
        tv: ctx.account.tokenVersion,
        scope,
        jti: randomUUID(),
        th: this.uploadTicketBinding(ctx.device.trustedTokenHash),
      },
      {
        secret: this.uploadTicketSecret,
        expiresIn: ttl,
        audience: "aienc-upload",
      },
    );
    return { ticket, expiresAt: new Date(Date.now() + ttl * 1000) };
  }

  /**
   * Permiso de documentos de un informe. Sirve para los dos envíos que hace
   * la web (de a cinco archivos, diez como máximo por informe) y ni uno más.
   */
  async validateUploadTicket(
    ticket: string | undefined,
    scope: string,
  ): Promise<{ account: AdminAccount; device: AdminDevice }> {
    const { account, device, payload } = await this.verifyUploadTicket(
      ticket,
      scope,
    );
    await this.consumeTicket(payload, REPORT_TICKET_MAX_USES);
    return { account, device };
  }

  /* ── Permiso de subida directa por ruta ─────────────────────────────────
   *
   * Mismo mecanismo, para las demás subidas del panel (anuncios, iglesias,
   * directivos, estudios en audio, fondos, foto de perfil y soporte). El
   * permiso queda atado a una ruta exacta de `direct-upload-routes.ts` y se
   * presenta en lugar de la cookie de sesión: la guarda de sesión lo convierte
   * en el mismo contexto de administrador, así que los permisos por iglesia,
   * el rol y el dispositivo principal se revisan igual que siempre.
   *
   * Sirve una sola vez, también después de un reinicio (los usos se guardan
   * en la base). Cada subida pide el suyo justo antes de enviar, así que basta
   * con que viva dos minutos.
   */

  private readonly usedTickets = new Map<
    string,
    { uses: number; expiresAt: number }
  >();
  private ticketCleanupCounter = 0;

  async issueRouteUploadTicket(
    ctx: AuthenticatedAdminContext,
    method: string,
    path: string,
    ttlSeconds = 120,
  ): Promise<{ ticket: string; expiresAt: Date }> {
    const ruta = rutaDeSubidaDirecta(method, path);
    if (!ruta) {
      throw new BadRequestException("Esta ruta no admite subida directa.");
    }
    const ttl = Math.max(
      1,
      Math.min(Math.floor(ttlSeconds), MAX_ROUTE_TICKET_TTL_SECONDS),
    );
    const ticket = await this.jwtService.signAsync(
      {
        sub: ctx.account.id,
        dev: ctx.device.deviceId,
        tv: ctx.account.tokenVersion,
        scope: `route:${ruta}`,
        jti: randomUUID(),
        th: this.uploadTicketBinding(ctx.device.trustedTokenHash),
      },
      {
        secret: this.uploadTicketSecret,
        expiresIn: ttl,
        audience: "aienc-upload",
      },
    );
    return { ticket, expiresAt: new Date(Date.now() + ttl * 1000) };
  }

  async validateRouteUploadTicket(
    req: AdminRequest,
    ticket: string,
  ): Promise<AuthenticatedAdminContext> {
    const ruta = rutaDeSubidaDirecta(req.method, req.url);
    if (!ruta) {
      throw new ForbiddenException("Upload ticket does not match this upload");
    }
    const { account, device, payload } = await this.verifyUploadTicket(
      ticket,
      `route:${ruta}`,
    );
    await this.consumeTicket(payload, ROUTE_TICKET_MAX_USES);
    return {
      account,
      device,
      session: {
        kind: ADMIN_SESSION_KIND,
        accountId: account.id,
        deviceId: device.deviceId,
        role: account.role,
        tokenVersion: account.tokenVersion,
        state: "ACTIVE",
      },
    };
  }

  /**
   * Cuenta un uso del permiso. Primero en memoria (rápido) y después en la
   * base, que es la que manda: así un permiso ya usado no vuelve a servir
   * aunque la API se haya reiniciado entretanto.
   */
  private async consumeTicket(
    payload: Pick<UploadTicketPayload, "jti" | "exp">,
    maxUses: number,
  ) {
    if (!payload.jti) {
      throw new UnauthorizedException("Upload ticket is invalid or expired");
    }
    const ahora = Date.now();
    const vence = payload.exp ? payload.exp * 1000 : ahora + 600_000;

    for (const [jti, uso] of this.usedTickets) {
      if (uso.expiresAt <= ahora) this.usedTickets.delete(jti);
    }
    const enMemoria = (this.usedTickets.get(payload.jti)?.uses ?? 0) + 1;
    if (enMemoria > maxUses) {
      throw new UnauthorizedException("Upload ticket was already used");
    }
    this.usedTickets.set(payload.jti, { uses: enMemoria, expiresAt: vence });

    if (!this.ticketUseRepo) return;

    let usosEnBase: number;
    try {
      const filas: Array<{ uses: number | string }> | undefined =
        await this.ticketUseRepo.query(
          `INSERT INTO "admin_upload_ticket_uses" ("jti", "uses", "expiresAt")
         VALUES ($1, 1, $2)
         ON CONFLICT ("jti") DO UPDATE
           SET "uses" = "admin_upload_ticket_uses"."uses" + 1
         RETURNING "uses"`,
          [payload.jti, new Date(vence)],
        );
      usosEnBase = Number(filas?.[0]?.uses ?? 1);

      this.ticketCleanupCounter += 1;
      if (this.ticketCleanupCounter % 50 === 0) {
        await this.ticketUseRepo.query(
          `DELETE FROM "admin_upload_ticket_uses" WHERE "expiresAt" < now()`,
        );
      }
    } catch (error) {
      // Sin la base, el control en memoria sigue valiendo para este proceso.
      this.logger.warn(
        `No se pudo registrar el uso del permiso de subida: ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
      return;
    }

    if (usosEnBase > maxUses) {
      throw new UnauthorizedException("Upload ticket was already used");
    }
  }

  private async verifyUploadTicket(
    ticket: string | undefined,
    scope: string,
  ): Promise<{
    account: AdminAccount;
    device: AdminDevice;
    payload: UploadTicketPayload;
  }> {
    if (!ticket) {
      throw new UnauthorizedException("Upload ticket required");
    }

    let payload: UploadTicketPayload;
    try {
      payload = await this.jwtService.verifyAsync<UploadTicketPayload>(ticket, {
        secret: this.uploadTicketSecret,
        audience: "aienc-upload",
      });
    } catch {
      throw new UnauthorizedException("Upload ticket is invalid or expired");
    }

    if (payload.scope !== scope) {
      throw new ForbiddenException("Upload ticket does not match this upload");
    }

    const account = await this.accountRepo.findOne({
      where: { id: payload.sub },
    });
    if (!account || !account.isActive || account.tokenVersion !== payload.tv) {
      throw new UnauthorizedException("Admin account is not available");
    }

    const device = await this.deviceRepo.findOne({
      where: { deviceId: payload.dev, adminAccountId: account.id },
    });
    if (!device) {
      throw new UnauthorizedException("Trusted device not found");
    }
    this.ensureRootDeviceBinding(account, device);
    if (device.status !== AdminDeviceStatus.APPROVED) {
      throw new ForbiddenException("Device is not approved");
    }
    // Las mismas comprobaciones que una petición con sesión: pausar desde la
    // app o cerrar la ventana privada cortan también los permisos ya emitidos.
    if (device.pausedAt) {
      throw new ForbiddenException("Esta sesión está pausada desde la app.");
    }
    if (isEphemeralClosed(device)) {
      await this.signOutClosedEphemeral(device);
      throw new UnauthorizedException("La ventana privada se cerró.");
    }
    // Atado al token de confianza con el que se pidió: cerrar sesión (que lo
    // borra) o volver a entrar (que lo cambia) invalida los anteriores. Un
    // permiso sin esta marca es de antes de la regla y ya no sirve.
    if (
      typeof payload.th !== "string" ||
      !this.hashesMatch(
        payload.th,
        this.uploadTicketBinding(device.trustedTokenHash),
      )
    ) {
      throw new UnauthorizedException("Upload ticket is invalid or expired");
    }

    return { account, device, payload };
  }
}
