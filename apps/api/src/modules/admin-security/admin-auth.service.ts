import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Injectable,
  NotFoundException,
  UnauthorizedException,
} from "@nestjs/common";
import { InjectRepository } from "@nestjs/typeorm";
import type { FastifyReply } from "fastify";
import { DataSource, MoreThan, Repository } from "typeorm";
import { createHash, timingSafeEqual } from "node:crypto";

import { AdminAccount } from "./admin-account.entity";
import { AdminAccessRequest } from "./admin-access-request.entity";
import { AdminActionLog } from "./admin-action-log.entity";
import { AdminAuditService } from "./admin-audit.service";
import {
  AdminRateLimitService,
  type RateLimitPolicy,
} from "./admin-rate-limit.service";
import { AdminSessionService } from "./admin-session.service";
import { AdminDevice } from "./admin_device.entity";
import {
  DEVICE_KEY_REQUIRED_CODE,
  DEVICE_KEY_REQUIRED_MESSAGE,
} from "./admin-security.constants";
import { AdminLoginDto } from "./dto/admin-login.dto";
import { BootstrapRootDto } from "./dto/bootstrap-root.dto";
import { RecoverRootDeviceDto } from "./dto/recover-root-device.dto";
import { AdminAccessRequestStatus } from "./enums/admin-access-request-status.enum";
import { AdminDeviceScope } from "./enums/admin-device-scope.enum";
import { AdminDeviceStatus } from "./enums/admin-device-status.enum";
import { AdminRole } from "./enums/admin-role.enum";
import { AdminRequest } from "./admin-security.types";
import { verificacionDeDispositivoDesactivada } from "./dev-environment";
import {
  generateConfirmCode,
  isActiveKey,
  NOTA_NUMERO_EQUIVOCADO,
} from "./linked-devices.rules";

type DeviceInput = {
  deviceId: string;
  deviceName: string;
  platform: string;
  browser: string;
};

type ClientKind = "WEB" | "APP";

/*
 * Límites de solicitudes de ingreso por cuenta (no por deviceId, que lo elige
 * quien pide). Evitan que alguien con la contraseña inunde de "¿Eres tú?" a la
 * persona o a la principal hasta que una aprobación salga por cansancio.
 */
const MAX_SOLICITUDES_ABIERTAS = 3;
const MAX_SOLICITUDES_POR_HORA = 6;
const MAX_NUMEROS_EQUIVOCADOS = 2;

/*
 * Intentos fallidos por usuario (desde cualquier IP). No bloquean nunca: con
 * un bloqueo por usuario, cualquiera podía dejar afuera al dueño de la cuenta
 * con seis intentos cada cuarto de hora. En su lugar, pasado un umbral cada
 * respuesta fallida tarda más (hasta 8 s) y, más arriba, queda un aviso en la
 * auditoría. La contraseña correcta nunca espera.
 */
const VENTANA_FALLOS_USUARIO_S = 60 * 60;
const FALLOS_SIN_DEMORA = 5;
const DEMORA_BASE_MS = 250;
const DEMORA_MAXIMA_MS = 8000;
const FALLOS_PARA_AVISO = 20;

export function demoraProgresivaMs(fallos: number) {
  if (fallos <= FALLOS_SIN_DEMORA) return 0;
  return Math.min(
    DEMORA_BASE_MS * 2 ** (fallos - FALLOS_SIN_DEMORA - 1),
    DEMORA_MAXIMA_MS,
  );
}

@Injectable()
export class AdminAuthService {
  constructor(
    @InjectRepository(AdminAccount)
    private readonly accountRepo: Repository<AdminAccount>,
    @InjectRepository(AdminDevice)
    private readonly deviceRepo: Repository<AdminDevice>,
    @InjectRepository(AdminAccessRequest)
    private readonly accessRequestRepo: Repository<AdminAccessRequest>,
    private readonly dataSource: DataSource,
    private readonly rateLimitService: AdminRateLimitService,
    private readonly sessionService: AdminSessionService,
    private readonly auditService: AdminAuditService,
  ) {}

  normalizeUsername(username: string) {
    return username.trim().toLowerCase();
  }

  /**
   * IP del cliente para rate limiting. Usa req.ip, que Fastify calcula de
   * forma confiable a partir de X-Forwarded-For SOLO cuando trustProxy está
   * configurado (ver main.ts). Parsear el header a mano permitiría a un
   * cliente falsear su IP y eludir el rate limiting.
   */
  private getRateLimitIp(req: AdminRequest) {
    return req.ip ?? null;
  }

  /**
   * Comparación de secretos en tiempo constante, también respecto del largo:
   * se comparan los resúmenes SHA-256, que siempre miden lo mismo.
   */
  private secretsMatch(provided: string, configured: string): boolean {
    const a = createHash("sha256").update(provided, "utf8").digest();
    const b = createHash("sha256").update(configured, "utf8").digest();
    return timingSafeEqual(a, b);
  }

  /** Clave usuario+IP: el bloqueo duro nunca es solo por usuario. */
  private userIpKey(req: AdminRequest, username: string) {
    const ip = this.getRateLimitIp(req);
    return ip ? `${username}|${ip}` : null;
  }

  private getLoginRateLimitPolicy(
    req: AdminRequest,
    username: string,
  ): RateLimitPolicy {
    return {
      scope: "admin-login",
      windowSeconds: 15 * 60,
      blockSeconds: 15 * 60,
      message:
        "Demasiados intentos de inicio de sesión. Intenta nuevamente en unos minutos.",
      dimensions: [
        { label: "ip", value: this.getRateLimitIp(req), maxAttempts: 10 },
        {
          label: "user_ip",
          value: this.userIpKey(req, username),
          maxAttempts: 5,
        },
      ],
    };
  }

  private getBootstrapRateLimitPolicy(
    req: AdminRequest,
    username: string,
  ): RateLimitPolicy {
    return {
      scope: "admin-bootstrap",
      windowSeconds: 30 * 60,
      blockSeconds: 30 * 60,
      message:
        "Demasiados intentos de bootstrap root. Espera antes de intentarlo nuevamente.",
      dimensions: [
        { label: "ip", value: this.getRateLimitIp(req), maxAttempts: 5 },
        {
          label: "user_ip",
          value: this.userIpKey(req, username),
          maxAttempts: 3,
        },
      ],
    };
  }

  private getRootRecoveryRateLimitPolicy(
    req: AdminRequest,
    username: string,
  ): RateLimitPolicy {
    return {
      scope: "admin-root-recovery",
      windowSeconds: 30 * 60,
      blockSeconds: 30 * 60,
      message:
        "Demasiados intentos de recuperación root. Espera antes de intentarlo nuevamente.",
      dimensions: [
        { label: "ip", value: this.getRateLimitIp(req), maxAttempts: 5 },
        {
          label: "user_ip",
          value: this.userIpKey(req, username),
          maxAttempts: 3,
        },
      ],
    };
  }

  private resetRateLimit(scope: string, req: AdminRequest, username: string) {
    this.rateLimitService.reset(scope, [
      { label: "ip", value: this.getRateLimitIp(req) },
      { label: "user_ip", value: this.userIpKey(req, username) },
    ]);
  }

  private async enforceRateLimit(
    policy: RateLimitPolicy,
    req: AdminRequest,
    reply: FastifyReply,
    auditActionType: string,
    metadata?: Record<string, unknown>,
  ) {
    try {
      this.rateLimitService.consume(policy, reply);
    } catch (error) {
      if (error instanceof HttpException && error.getStatus() === 429) {
        // Una fila por IP y ventana, no una por cada petición rechazada.
        await this.auditService.logThrottled(
          `${auditActionType}:${this.getRateLimitIp(req) ?? "?"}`,
          {
            actionType: auditActionType,
            targetType: "ADMIN_AUTH",
            description: `${policy.scope} rate limited`,
            ip: this.sessionService.getRequestIp(req),
            userAgent: this.sessionService.getRequestUserAgent(req),
            metadata,
          },
        );
      }

      throw error;
    }
  }

  /** Espera de las demoras progresivas (separada para poder probarla). */
  protected esperar(ms: number) {
    return new Promise<void>((resolve) => setTimeout(resolve, ms));
  }

  /**
   * Intento fallido de un usuario: suma al contador por usuario (sin
   * bloquear), deja aviso si parece un ataque dirigido y demora la respuesta.
   */
  private async frenarIntentoFallido(username: string, req: AdminRequest) {
    const fallos = this.rateLimitService.hit(
      "admin-login-user-failures",
      username,
      VENTANA_FALLOS_USUARIO_S,
    );

    if (fallos === FALLOS_PARA_AVISO) {
      await this.auditService.logThrottled(
        `LOGIN_TARGETED:${username}`,
        {
          actionType: "LOGIN_TARGETED",
          targetType: "ADMIN_ACCOUNT",
          description: `Muchos intentos fallidos para el usuario ${username} en la última hora`,
          ip: this.sessionService.getRequestIp(req),
          userAgent: this.sessionService.getRequestUserAgent(req),
          metadata: { username, fallos },
        },
        { grupo: "cuenta", ventanaMs: VENTANA_FALLOS_USUARIO_S * 1000 },
      );
    }

    const demora = demoraProgresivaMs(fallos);
    if (demora > 0) await this.esperar(demora);
  }

  private async logBootstrapFailure(
    reason: string,
    req: AdminRequest,
    metadata?: Record<string, unknown>,
  ) {
    await this.auditService.logThrottled(
      `ROOT_BOOTSTRAP_FAILED:${this.getRateLimitIp(req) ?? "?"}`,
      {
        actionType: "ROOT_BOOTSTRAP_FAILED",
        targetType: "ADMIN_BOOTSTRAP",
        description: reason,
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
        metadata,
      },
    );
  }

  private async logRootRecoveryFailure(
    reason: string,
    req: AdminRequest,
    metadata?: Record<string, unknown>,
  ) {
    await this.auditService.logThrottled(
      `ROOT_RECOVERY_FAILED:${this.getRateLimitIp(req) ?? "?"}`,
      {
        actionType: "ROOT_RECOVERY_FAILED",
        targetType: "ADMIN_ROOT_RECOVERY",
        description: reason,
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
        metadata,
      },
      { grupo: "cuenta" },
    );
  }

  /**
   * Estado público del arranque y de la recuperación: solo si están
   * disponibles, que es lo único que la web necesita para mostrar el enlace.
   * No se dice si la variable está encendida.
   */
  async getBootstrapStatus() {
    return { available: await this.sessionService.getBootstrapAvailability() };
  }

  async getRootRecoveryStatus() {
    return {
      available: await this.sessionService.getRootRecoveryAvailability(),
    };
  }

  async bootstrapRoot(
    dto: BootstrapRootDto,
    req: AdminRequest,
    reply: FastifyReply,
  ) {
    // Primero, sin tocar contadores ni escribir nada: si ya existe la cuenta
    // principal (o el arranque está apagado), esta ruta no existe. Así ni
    // siquiera se evalúa el secreto una vez hecha la instalación, aunque la
    // variable se haya quedado encendida.
    if (!(await this.sessionService.getBootstrapAvailability())) {
      throw new NotFoundException();
    }

    const username = this.normalizeUsername(dto.username);

    await this.enforceRateLimit(
      this.getBootstrapRateLimitPolicy(req, username),
      req,
      reply,
      "ROOT_BOOTSTRAP_RATE_LIMITED",
      { username },
    );

    const configuredSecret = process.env.ADMIN_BOOTSTRAP_SECRET?.trim();
    if (!configuredSecret || !this.secretsMatch(dto.secret, configuredSecret)) {
      await this.logBootstrapFailure("Secreto de arranque inválido", req, {
        username,
      });
      throw new ForbiddenException("Credenciales de arranque inválidas");
    }

    const result = await this.dataSource.transaction(
      "SERIALIZABLE",
      async (manager) => {
        const accountRepo = manager.getRepository(AdminAccount);
        const deviceRepo = manager.getRepository(AdminDevice);
        const auditRepo = manager.getRepository(AdminActionLog);

        const [rootExists, rootDeviceExists] = await Promise.all([
          accountRepo.exists({
            where: { role: AdminRole.ROOT },
          }),
          deviceRepo.exists({
            where: {
              roleScope: AdminDeviceScope.ROOT_DEVICE,
            },
          }),
        ]);

        // Solo se llega aquí en una carrera entre dos arranques simultáneos:
        // la respuesta es la misma que cuando ya hay cuenta principal.
        if (rootExists || rootDeviceExists) {
          throw new NotFoundException();
        }

        const account = await accountRepo.save(
          accountRepo.create({
            username: this.normalizeUsername(dto.username),
            passwordHash: await this.sessionService.hashPassword(dto.password),
            displayName: dto.displayName.trim(),
            role: AdminRole.ROOT,
            isActive: true,
            tokenVersion: 1,
            lastLoginAt: new Date(),
          }),
        );

        const device = await deviceRepo.save(
          deviceRepo.create({
            adminAccountId: account.id,
            deviceId: dto.deviceId,
            deviceName: dto.deviceName.trim(),
            platform: dto.platform,
            browser: dto.browser,
            userAgent: this.sessionService.getRequestUserAgent(req),
            ipLastSeen: this.sessionService.getRequestIp(req),
            roleScope: AdminDeviceScope.ROOT_DEVICE,
            status: AdminDeviceStatus.APPROVED,
            clientKind: "WEB",
            approvedAt: new Date(),
            lastSeenAt: new Date(),
          }),
        );

        const { trustedToken, deviceKey } =
          await this.sessionService.prepareDeviceCredentials(
            device,
            deviceRepo,
          );

        await this.auditService.log(
          {
            actorAdminAccountId: account.id,
            actorDeviceId: device.id,
            actionType: "ROOT_BOOTSTRAPPED",
            targetType: "ADMIN_ACCOUNT",
            targetId: account.id,
            description: "Cuenta root y dispositivo principal inicializados",
            ip: this.sessionService.getRequestIp(req),
            userAgent: this.sessionService.getRequestUserAgent(req),
            metadata: {
              username: account.username,
              deviceId: device.deviceId,
            },
          },
          auditRepo,
        );

        return { account, device, trustedToken, deviceKey };
      },
    );

    this.resetRateLimit("admin-bootstrap", req, username);

    await this.sessionService.writeActiveSessionCookies(
      reply,
      result.account,
      result.device,
      result.trustedToken,
      { deviceKey: result.deviceKey },
    );

    return {
      status: "ACTIVE",
      account: this.sessionService.serializeAccount(result.account),
      device: this.sessionService.serializeDevice(result.device),
    };
  }

  async recoverRootDevice(
    dto: RecoverRootDeviceDto,
    req: AdminRequest,
    reply: FastifyReply,
  ) {
    // Apagada (o sin una cuenta principal que recuperar): la ruta no existe,
    // y no se gastan contadores ni se escribe auditoría por cada intento.
    if (!(await this.sessionService.getRootRecoveryAvailability())) {
      throw new NotFoundException();
    }

    const username = this.normalizeUsername(dto.username);

    await this.enforceRateLimit(
      this.getRootRecoveryRateLimitPolicy(req, username),
      req,
      reply,
      "ROOT_RECOVERY_RATE_LIMITED",
      { username },
    );

    // Un solo mensaje para todo fallo de credenciales: no se distingue entre
    // secreto, usuario o contraseña.
    const configuredSecret = process.env.ADMIN_ROOT_RECOVERY_SECRET?.trim();
    if (!configuredSecret || !this.secretsMatch(dto.secret, configuredSecret)) {
      await this.logRootRecoveryFailure(
        "Secreto de recuperación inválido",
        req,
        {
          username,
        },
      );
      throw new UnauthorizedException("Credenciales inválidas");
    }

    const rootAccount = await this.accountRepo.findOne({
      where: { username, role: AdminRole.ROOT },
    });

    if (!rootAccount) {
      await this.sessionService.verifyPasswordAgainstDummy(dto.password);
      await this.logRootRecoveryFailure(
        "Root recovery attempted with an unknown root username",
        req,
        { username },
      );
      throw new UnauthorizedException("Credenciales inválidas");
    }

    const passwordMatches = await this.sessionService.verifyPassword(
      dto.password,
      rootAccount.passwordHash,
    );

    if (!passwordMatches) {
      await this.logRootRecoveryFailure(
        "Root recovery attempted with invalid credentials",
        req,
        { username },
      );
      throw new UnauthorizedException("Credenciales inválidas");
    }

    if (!rootAccount.isActive) {
      await this.logRootRecoveryFailure(
        "Root recovery attempted for an inactive root account",
        req,
        { rootAccountId: rootAccount.id },
      );
      throw new ForbiddenException("La cuenta root está desactivada");
    }

    let newPasswordHash: string | null = null;
    if (dto.newPassword) {
      if (
        await this.sessionService.verifyPassword(
          dto.newPassword,
          rootAccount.passwordHash,
        )
      ) {
        throw new BadRequestException(
          "La nueva contraseña debe ser distinta de la actual.",
        );
      }
      newPasswordHash = await this.sessionService.hashPassword(dto.newPassword);
    }

    const result = await this.dataSource.transaction(
      "SERIALIZABLE",
      async (manager) => {
        const accountRepo = manager.getRepository(AdminAccount);
        const deviceRepo = manager.getRepository(AdminDevice);
        const requestRepo = manager.getRepository(AdminAccessRequest);
        const auditRepo = manager.getRepository(AdminActionLog);
        const ahora = new Date();

        const account = await accountRepo.findOne({
          where: { id: rootAccount.id, role: AdminRole.ROOT },
        });

        if (!account) {
          throw new BadRequestException("Root account not found");
        }

        const existingDevice = await deviceRepo.findOne({
          where: { deviceId: dto.deviceId },
        });

        if (
          existingDevice?.adminAccountId &&
          existingDevice.adminAccountId !== account.id
        ) {
          throw new ConflictException(
            "Este dispositivo ya está vinculado a otra cuenta administrativa.",
          );
        }

        const existingRootDevices = await deviceRepo.find({
          where: {
            roleScope: AdminDeviceScope.ROOT_DEVICE,
          },
        });

        for (const rootDevice of existingRootDevices) {
          rootDevice.status = AdminDeviceStatus.REVOKED;
          rootDevice.roleScope = AdminDeviceScope.APPROVED_DEVICE;
          rootDevice.revokedAt = ahora;
          rootDevice.trustedTokenHash = null;
          rootDevice.deviceKeyHash = null;
          rootDevice.approvedByDeviceId = null;
          await deviceRepo.save(rootDevice);
        }

        // La recuperación termina el incidente: ningún otro dispositivo de la
        // cuenta principal conserva su sesión ni sus poderes (una app o un
        // navegador aprobado por la app también los tenían). Quedan como
        // "sesión cerrada", no revocados, para que el dueño pueda volver a
        // vincular su teléfono de inmediato; esa vinculación la aprueba solo
        // el dispositivo recuperado.
        const revocados = new Set(existingRootDevices.map((d) => d.id));
        const otros = await deviceRepo.find({
          where: { adminAccountId: account.id },
        });
        const cerrados: string[] = [];
        for (const otro of otros ?? []) {
          if (otro.deviceId === dto.deviceId || revocados.has(otro.id)) {
            continue;
          }
          if (
            otro.status === AdminDeviceStatus.APPROVED ||
            otro.status === AdminDeviceStatus.PENDING
          ) {
            otro.status = AdminDeviceStatus.SIGNED_OUT;
            otro.signedOutAt = ahora;
          }
          otro.roleScope = AdminDeviceScope.APPROVED_DEVICE;
          otro.trustedTokenHash = null;
          otro.deviceKeyHash = null;
          otro.pausedAt = null;
          otro.approvedVia = null;
          otro.approvedByDeviceId = null;
          otro.windowClosedAt = null;
          await deviceRepo.save(otro);
          cerrados.push(otro.id);
        }

        await requestRepo
          .createQueryBuilder()
          .update(AdminAccessRequest)
          .set({
            status: AdminAccessRequestStatus.EXPIRED,
            resolvedAt: ahora,
            notes: "Resolved automatically by root device recovery",
          })
          .where("adminAccountId = :adminAccountId", {
            adminAccountId: account.id,
          })
          .andWhere("status = :status", {
            status: AdminAccessRequestStatus.PENDING,
          })
          .execute();

        account.tokenVersion += 1;
        account.lastLoginAt = ahora;
        // Lo ocurrido antes de la recuperación ya no frena nuevas solicitudes
        // de ingreso de la cuenta (por ejemplo, volver a vincular la app).
        account.credentialsResetAt = ahora;
        if (newPasswordHash) account.passwordHash = newPasswordHash;
        await accountRepo.save(account);

        const device =
          existingDevice ??
          deviceRepo.create({
            deviceId: dto.deviceId,
            clientKind: "WEB",
          });

        device.adminAccountId = account.id;
        device.deviceName = dto.deviceName.trim();
        device.platform = dto.platform;
        device.browser = dto.browser;
        device.userAgent = this.sessionService.getRequestUserAgent(req);
        device.ipLastSeen = this.sessionService.getRequestIp(req);
        device.roleScope = AdminDeviceScope.ROOT_DEVICE;
        device.status = AdminDeviceStatus.APPROVED;
        device.approvedAt = ahora;
        device.revokedAt = null;
        device.approvedByDeviceId = null;
        device.approvedVia = null;
        device.pausedAt = null;
        device.signedOutAt = null;
        device.windowClosedAt = null;
        device.ephemeral = false;

        await deviceRepo.save(device);
        const { trustedToken, deviceKey } =
          await this.sessionService.prepareDeviceCredentials(
            device,
            deviceRepo,
          );

        await this.auditService.log(
          {
            actorAdminAccountId: account.id,
            actorDeviceId: device.id,
            actionType: "ROOT_DEVICE_RECOVERED",
            targetType: "ADMIN_DEVICE",
            targetId: device.id,
            description:
              "Break-glass recovery ejecutado para transferir el ROOT_DEVICE.",
            ip: this.sessionService.getRequestIp(req),
            userAgent: this.sessionService.getRequestUserAgent(req),
            metadata: {
              deviceId: device.deviceId,
              revokedRootDeviceIds: existingRootDevices.map(
                (rootDevice) => rootDevice.id,
              ),
              signedOutDeviceIds: cerrados,
              passwordRotated: newPasswordHash !== null,
            },
          },
          auditRepo,
        );

        return { account, device, trustedToken, deviceKey };
      },
    );

    await this.sessionService.writeActiveSessionCookies(
      reply,
      result.account,
      result.device,
      result.trustedToken,
      { deviceKey: result.deviceKey },
    );

    this.resetRateLimit("admin-root-recovery", req, username);

    return {
      status: "ACTIVE",
      account: this.sessionService.serializeAccount(result.account),
      device: this.sessionService.serializeDevice(result.device),
      passwordRotated: newPasswordHash !== null,
    };
  }

  async login(dto: AdminLoginDto, req: AdminRequest, reply: FastifyReply) {
    const username = this.normalizeUsername(dto.username);

    // Límite por IP y por usuario+IP, contado al entrar (resiste ráfagas en
    // paralelo). Nunca por usuario solo: eso permitía a cualquiera dejar
    // afuera al dueño de la cuenta.
    await this.enforceRateLimit(
      this.getLoginRateLimitPolicy(req, username),
      req,
      reply,
      "LOGIN_RATE_LIMITED",
      { username },
    );

    // Con las asignaciones de iglesia: la respuesta del login incluye la
    // cuenta serializada, y de ahí sale el alcance del admin en la web y en
    // la app (selector de iglesia activa, permisos por iglesia).
    const account = await this.accountRepo.findOne({
      where: { username },
      relations: { churchAssignments: { church: true } },
    });

    if (!account) {
      // Mismo trabajo de bcrypt que con una cuenta real: el tiempo de
      // respuesta no revela si el usuario existe.
      await this.sessionService.verifyPasswordAgainstDummy(dto.password);
      await this.frenarIntentoFallido(username, req);
      await this.auditService.logThrottled(
        `LOGIN_FAILED_UNKNOWN:${this.getRateLimitIp(req) ?? "?"}`,
        {
          actionType: "LOGIN_FAILED",
          targetType: "ADMIN_ACCOUNT",
          description: "Intento de login con username inexistente",
          ip: this.sessionService.getRequestIp(req),
          userAgent: this.sessionService.getRequestUserAgent(req),
          metadata: { username },
        },
      );
      throw new UnauthorizedException("Credenciales inválidas");
    }

    const passwordMatches = await this.sessionService.verifyPassword(
      dto.password,
      account.passwordHash,
    );

    if (!passwordMatches) {
      await this.frenarIntentoFallido(username, req);
      await this.auditService.logThrottled(
        `LOGIN_FAILED:${account.id}`,
        {
          actorAdminAccountId: account.id,
          actionType: "LOGIN_FAILED",
          targetType: "ADMIN_ACCOUNT",
          targetId: account.id,
          description: "Intento de login con contraseña inválida",
          ip: this.sessionService.getRequestIp(req),
          userAgent: this.sessionService.getRequestUserAgent(req),
        },
        { grupo: "cuenta", ventanaMs: 60 * 1000 },
      );
      throw new UnauthorizedException("Credenciales inválidas");
    }

    if (!account.isActive) {
      await this.auditService.log({
        actorAdminAccountId: account.id,
        actionType: "LOGIN_BLOCKED_INACTIVE_ACCOUNT",
        targetType: "ADMIN_ACCOUNT",
        targetId: account.id,
        description: "Intento de login bloqueado por cuenta inactiva",
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
      });
      throw new ForbiddenException("La cuenta administrativa está desactivada");
    }

    const deviceInput: DeviceInput = {
      deviceId: dto.deviceId,
      deviceName: dto.deviceName.trim(),
      platform: dto.platform,
      browser: dto.browser,
    };

    // Lo que DICE ser el cliente según su origen. Solo sirve para registrar
    // un dispositivo nuevo; un dispositivo existente conserva el tipo con el
    // que se registró (ver upsertPendingDevice).
    const claimedKind: ClientKind = this.isAppRequest(req) ? "APP" : "WEB";

    const existingDevice = await this.deviceRepo.findOne({
      where: { deviceId: dto.deviceId },
    });

    if (
      existingDevice?.adminAccountId &&
      existingDevice.adminAccountId !== account.id
    ) {
      await this.auditService.log({
        actorAdminAccountId: account.id,
        actionType: "LOGIN_BLOCKED_DEVICE_CONFLICT",
        targetType: "ADMIN_DEVICE",
        targetId: existingDevice.id,
        description:
          "Intento de login bloqueado: el deviceId ya pertenece a otra cuenta admin.",
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
        metadata: {
          deviceId: existingDevice.deviceId,
          conflictingAdminAccountId: existingDevice.adminAccountId,
        },
      });
      throw new ConflictException(
        "Este dispositivo ya está vinculado a otra cuenta administrativa.",
      );
    }

    const kindEfectivo: ClientKind =
      existingDevice?.clientKind === "APP"
        ? "APP"
        : existingDevice
          ? "WEB"
          : claimedKind;

    /*
     * Atajo de desarrollo (ADMIN_DEVICE_VERIFICATION_DISABLED): cualquier
     * dispositivo con usuario+contraseña entra como APPROVED sin aprobación.
     * Solo funciona en desarrollo local (NODE_ENV "development"/"test" y base
     * de datos en localhost); fuera de eso la variable no tiene efecto y la
     * API se niega a arrancar si está encendida (ver dev-environment.ts).
     */
    if (verificacionDeDispositivoDesactivada()) {
      const device = await this.upsertDeviceAsApproved(
        existingDevice,
        account,
        deviceInput,
        req,
        claimedKind,
      );

      account.lastLoginAt = new Date();
      await this.accountRepo.save(account);

      await this.sessionService.issueActiveSession(reply, account, device);

      await this.auditService.log({
        actorAdminAccountId: account.id,
        actorDeviceId: device.id,
        actionType: "LOGIN_SUCCEEDED_DEVICE_VERIFICATION_DISABLED",
        targetType: "ADMIN_ACCOUNT",
        targetId: account.id,
        description:
          "Login con verificación de dispositivo deshabilitada (modo relajado).",
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
        metadata: { deviceId: device.deviceId },
      });

      this.resetRateLimit("admin-login", req, username);

      return {
        status: "ACTIVE",
        account: this.sessionService.serializeAccount(account),
        device: this.sessionService.serializeDevice(device),
      };
    }

    let latestRequest = await this.findLatestAccessRequest(
      account.id,
      deviceInput.deviceId,
    );

    if (
      latestRequest?.status === AdminAccessRequestStatus.PENDING &&
      this.sessionService.isPendingRequestExpired(latestRequest)
    ) {
      latestRequest.status = AdminAccessRequestStatus.EXPIRED;
      latestRequest.resolvedAt = new Date();
      latestRequest.notes = latestRequest.notes ?? "Expired automatically";
      await this.accessRequestRepo.save(latestRequest);
      latestRequest = await this.findLatestAccessRequest(
        account.id,
        deviceInput.deviceId,
      );
    }

    if (
      existingDevice &&
      existingDevice.adminAccountId === account.id &&
      existingDevice.status === AdminDeviceStatus.APPROVED &&
      existingDevice.pausedAt
    ) {
      // Pausado desde la app: la contraseña no basta, hay que reactivarlo
      // desde allá.
      this.resetRateLimit("admin-login", req, username);
      return {
        status: "PAUSED",
        account: this.sessionService.serializeAccount(account),
        device: this.sessionService.serializeDevice(existingDevice, account),
      };
    }

    if (
      existingDevice &&
      existingDevice.adminAccountId === account.id &&
      existingDevice.status === AdminDeviceStatus.APPROVED
    ) {
      // La contraseña ya fue correcta: el contador de este usuario+IP vuelve a
      // cero aunque el navegador tenga que pedir aprobación nueva.
      this.resetRateLimit("admin-login", req, username);

      // Un navegador aprobado entra solo con su llave (cookie HttpOnly). El
      // deviceId lo puede leer cualquier script de la página o quien se siente
      // un minuto frente al equipo; con él y la contraseña, antes se entraba
      // desde cualquier lado sin aprobación.
      //
      // La app del teléfono queda fuera de esta regla hasta que su versión
      // nueva conserve la llave al cerrar sesión: la actual borra todas sus
      // cookies y quedaría pidiendo aprobación cada vez.
      if (existingDevice.clientKind !== "APP") {
        await this.exigirLlaveDelDispositivo(req, account, existingDevice);
      }

      // El tipo del dispositivo NO cambia en un ingreso: antes, un navegador
      // aprobado que mandaba la cabecera Origin de la app quedaba convertido
      // para siempre en la "llave" de la cuenta (y, en la cuenta principal,
      // con poderes de principal).
      existingDevice.ephemeral =
        existingDevice.clientKind !== "APP" && dto.ephemeral === true;
      existingDevice.windowClosedAt = null;
      existingDevice.deviceName = deviceInput.deviceName;
      existingDevice.platform = deviceInput.platform;
      existingDevice.browser = deviceInput.browser;
      existingDevice.userAgent = this.sessionService.getRequestUserAgent(req);
      existingDevice.ipLastSeen = this.sessionService.getRequestIp(req);
      existingDevice.lastSeenAt = new Date();
      await this.deviceRepo.save(existingDevice);

      account.lastLoginAt = new Date();
      await this.accountRepo.save(account);
      await this.sessionService.issueActiveSession(
        reply,
        account,
        existingDevice,
      );

      await this.auditService.log({
        actorAdminAccountId: account.id,
        actorDeviceId: existingDevice.id,
        actionType: "LOGIN_SUCCEEDED",
        targetType: "ADMIN_ACCOUNT",
        targetId: account.id,
        description: "Inicio de sesión administrativo exitoso",
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
      });

      return {
        status: "ACTIVE",
        account: this.sessionService.serializeAccount(account),
        device: this.sessionService.serializeDevice(existingDevice, account),
      };
    }

    if (
      existingDevice &&
      existingDevice.adminAccountId === account.id &&
      existingDevice.status === AdminDeviceStatus.REVOKED &&
      this.sessionService.isRetryBlockedByRevocation(existingDevice)
    ) {
      await this.sessionService.issueRevokedSession(
        reply,
        account,
        existingDevice.deviceId,
        latestRequest?.id,
      );

      this.resetRateLimit("admin-login", req, username);

      return {
        status: "REVOKED",
        account: this.sessionService.serializeAccount(account),
        device: this.sessionService.serializeDevice(existingDevice),
        accessRequest: latestRequest
          ? {
              id: latestRequest.id,
              status: latestRequest.status,
              requestedAt: latestRequest.requestedAt,
              resolvedAt: latestRequest.resolvedAt,
            }
          : undefined,
      };
    }

    if (
      latestRequest?.status === AdminAccessRequestStatus.REJECTED &&
      this.sessionService.isRetryBlockedByRequest(latestRequest)
    ) {
      if (
        existingDevice &&
        existingDevice.adminAccountId === account.id &&
        existingDevice.status !== AdminDeviceStatus.REVOKED
      ) {
        existingDevice.status = AdminDeviceStatus.REJECTED;
        existingDevice.trustedTokenHash = null;
        await this.deviceRepo.save(existingDevice);
      }

      await this.sessionService.issueRejectedSession(
        reply,
        account,
        deviceInput.deviceId,
        latestRequest.id,
      );

      this.resetRateLimit("admin-login", req, username);

      return {
        status: "REJECTED",
        account: this.sessionService.serializeAccount(account),
        device:
          existingDevice && existingDevice.adminAccountId === account.id
            ? this.sessionService.serializeDevice(existingDevice)
            : undefined,
        accessRequest: {
          id: latestRequest.id,
          status: latestRequest.status,
          requestedAt: latestRequest.requestedAt,
          resolvedAt: latestRequest.resolvedAt,
        },
      };
    }

    let pendingRequest = await this.findPendingAccessRequest(
      account.id,
      deviceInput.deviceId,
    );

    if (pendingRequest) {
      // Solicitud creada cuando la cuenta aún no tenía su app como llave (o
      // antes de existir este mecanismo): si ahora la tiene, pasa a aprobarse
      // desde la app con su número, en vez de esperar a la principal.
      if (
        pendingRequest.approvalChannel !== "APP" &&
        kindEfectivo === "WEB" &&
        (await this.hasActiveKey(account.id, deviceInput.deviceId))
      ) {
        pendingRequest.approvalChannel = "APP";
        pendingRequest.confirmCode = generateConfirmCode();
        // Por la app la solicitud vive solo unos minutos: si esta ya es más
        // vieja que eso, se cierra y se abre una nueva más abajo.
        if (this.sessionService.isPendingRequestExpired(pendingRequest)) {
          pendingRequest.status = AdminAccessRequestStatus.EXPIRED;
          pendingRequest.resolvedAt = new Date();
          pendingRequest.notes =
            pendingRequest.notes ?? "Expired automatically";
        }
        await this.accessRequestRepo.save(pendingRequest);
        if (pendingRequest.status !== AdminAccessRequestStatus.PENDING) {
          pendingRequest = null;
        }
      }
    }

    if (pendingRequest) {
      await this.sessionService.issuePendingSession(
        reply,
        account,
        pendingRequest,
      );

      this.resetRateLimit("admin-login", req, username);

      return {
        status: "PENDING",
        account: this.sessionService.serializeAccount(account),
        device:
          existingDevice && existingDevice.adminAccountId === account.id
            ? this.sessionService.serializeDevice(existingDevice)
            : undefined,
        accessRequest: this.pendingInfo(pendingRequest),
      };
    }

    // Solicitud nueva: antes de abrirla, los límites por cuenta.
    await this.assertCanOpenAccessRequest(account, req, reply);

    const device = await this.upsertPendingDevice(account, deviceInput, req, {
      clientKind: claimedKind,
      ephemeral: dto.ephemeral === true,
    });
    const accessRequest = await this.createPendingAccessRequest(
      account,
      device,
      req,
    );

    await this.sessionService.issuePendingSession(
      reply,
      account,
      accessRequest,
    );

    await this.auditService.log({
      actorAdminAccountId: account.id,
      actorDeviceId: device.id,
      actionType: "ACCESS_REQUEST_CREATED",
      targetType: "ADMIN_ACCESS_REQUEST",
      targetId: accessRequest.id,
      description: "Dispositivo en espera de aprobación",
      ip: this.sessionService.getRequestIp(req),
      userAgent: this.sessionService.getRequestUserAgent(req),
      metadata: {
        deviceId: device.deviceId,
        deviceName: device.deviceName,
        clientKind: device.clientKind,
      },
    });

    this.resetRateLimit("admin-login", req, username);

    return {
      status: "PENDING",
      account: this.sessionService.serializeAccount(account),
      device: this.sessionService.serializeDevice(device),
      accessRequest: this.pendingInfo(accessRequest),
    };
  }

  /**
   * Un navegador aprobado presenta su llave o no entra. Sin llave responde
   * 409 sin emitir ninguna sesión ni tocar ese dispositivo (que sigue siendo
   * de su dueño): la web y la app ya publicadas, al ver "otra cuenta" en el
   * mensaje, piden una identidad nueva y reintentan, que termina en una
   * solicitud de aprobación normal.
   *
   * Los dispositivos aprobados antes de existir la llave no tienen ninguna:
   * se aceptan si traen el token de confianza vigente o, mientras no se
   * active ADMIN_DEVICE_KEY_STRICT=true, por única vez, y ahí reciben la suya.
   */
  private async exigirLlaveDelDispositivo(
    req: AdminRequest,
    account: AdminAccount,
    device: AdminDevice,
  ) {
    const llave = this.sessionService.checkDeviceKey(req, device);
    if (llave === "ok") return;

    if (llave === "legacy") {
      const conSesionVigente = this.sessionService.matchesTrustedDevice(
        req,
        device,
      );
      const estricto =
        process.env.ADMIN_DEVICE_KEY_STRICT?.trim().toLowerCase() === "true";
      if (conSesionVigente || !estricto) {
        await this.auditService.log({
          actorAdminAccountId: account.id,
          actorDeviceId: device.id,
          actionType: "DEVICE_KEY_LEGACY_ACCEPTED",
          targetType: "ADMIN_DEVICE",
          targetId: device.id,
          description:
            "Dispositivo aprobado antes de la llave: entra y recibe su llave",
          ip: this.sessionService.getRequestIp(req),
          userAgent: this.sessionService.getRequestUserAgent(req),
          metadata: { deviceId: device.deviceId, conSesionVigente },
        });
        return;
      }
    }

    await this.auditService.logThrottled(
      `LOGIN_BLOCKED_DEVICE_KEY:${device.id}`,
      {
        actorAdminAccountId: account.id,
        actorDeviceId: device.id,
        actionType: "LOGIN_BLOCKED_DEVICE_KEY",
        targetType: "ADMIN_DEVICE",
        targetId: device.id,
        description:
          "Ingreso con un deviceId aprobado pero sin su llave: se pide aprobación nueva",
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
        metadata: { deviceId: device.deviceId },
      },
      { grupo: "cuenta" },
    );
    throw new ConflictException({
      statusCode: HttpStatus.CONFLICT,
      message: DEVICE_KEY_REQUIRED_MESSAGE,
      code: DEVICE_KEY_REQUIRED_CODE,
    });
  }

  /**
   * Límites para abrir una solicitud de ingreso NUEVA, contados por cuenta
   * (el deviceId lo inventa quien pide, así que contar por él no frena nada):
   *  - un "No fui yo" o un rechazo de la principal, o un dispositivo revocado,
   *    frenan nuevas solicitudes de la cuenta durante el enfriamiento;
   *  - lo mismo tras dos números equivocados elegidos en la app;
   *  - no más de MAX_SOLICITUDES_ABIERTAS esperando a la vez;
   *  - no más de MAX_SOLICITUDES_POR_HORA en una hora.
   * Un cambio de contraseña hecho por la principal (o una recuperación)
   * levanta los tres primeros: con la contraseña nueva, el intruso ya no la
   * tiene. Los dispositivos ya aprobados siguen entrando con normalidad.
   */
  private async assertCanOpenAccessRequest(
    account: AdminAccount,
    req: AdminRequest,
    reply: FastifyReply,
  ) {
    const ahora = Date.now();
    const enfriamientoMs =
      this.sessionService.accessRequestRetryCooldownSeconds * 1000;
    const reinicio = account.credentialsResetAt?.getTime() ?? 0;
    const desde = new Date(Math.max(ahora - enfriamientoMs, reinicio));

    let motivo: string | null = null;
    let esperaSegundos = Math.ceil(enfriamientoMs / 1000);

    const rechazada = await this.accessRequestRepo.findOne({
      where: {
        adminAccountId: account.id,
        status: AdminAccessRequestStatus.REJECTED,
        resolvedAt: MoreThan(desde),
      },
      order: { resolvedAt: "DESC" },
    });
    if (rechazada?.resolvedAt) {
      motivo = "REJECTED_RECENTLY";
      esperaSegundos = Math.ceil(
        (rechazada.resolvedAt.getTime() + enfriamientoMs - ahora) / 1000,
      );
    }

    if (!motivo) {
      const revocado = await this.deviceRepo.findOne({
        where: {
          adminAccountId: account.id,
          status: AdminDeviceStatus.REVOKED,
          revokedAt: MoreThan(desde),
        },
        order: { revokedAt: "DESC" },
      });
      if (revocado?.revokedAt) {
        motivo = "DEVICE_REVOKED_RECENTLY";
        esperaSegundos = Math.ceil(
          (revocado.revokedAt.getTime() + enfriamientoMs - ahora) / 1000,
        );
      }
    }

    if (!motivo) {
      const equivocadas = await this.accessRequestRepo.count({
        where: {
          adminAccountId: account.id,
          status: AdminAccessRequestStatus.EXPIRED,
          notes: NOTA_NUMERO_EQUIVOCADO,
          resolvedAt: MoreThan(desde),
        },
      });
      if (equivocadas >= MAX_NUMEROS_EQUIVOCADOS) motivo = "WRONG_CODES";
    }

    if (!motivo) {
      const pendientes = await this.accessRequestRepo.find({
        where: {
          adminAccountId: account.id,
          status: AdminAccessRequestStatus.PENDING,
        },
      });
      const abiertas = (pendientes ?? []).filter(
        (r) => !this.sessionService.isPendingRequestExpired(r),
      ).length;
      if (abiertas >= MAX_SOLICITUDES_ABIERTAS) {
        motivo = "TOO_MANY_OPEN";
        esperaSegundos = this.sessionService.appAccessRequestTtlSeconds;
      }
    }

    if (!motivo) {
      const ultimaHora = await this.accessRequestRepo.count({
        where: {
          adminAccountId: account.id,
          requestedAt: MoreThan(new Date(ahora - 60 * 60 * 1000)),
        },
      });
      if (ultimaHora >= MAX_SOLICITUDES_POR_HORA) {
        motivo = "TOO_MANY_PER_HOUR";
        esperaSegundos = 60 * 60;
      }
    }

    if (!motivo) return;

    await this.auditService.logThrottled(
      `ACCESS_REQUEST_THROTTLED:${account.id}`,
      {
        actorAdminAccountId: account.id,
        actionType: "ACCESS_REQUEST_THROTTLED",
        targetType: "ADMIN_ACCOUNT",
        targetId: account.id,
        description:
          "Solicitud de ingreso frenada por demasiados intentos con esta cuenta",
        ip: this.sessionService.getRequestIp(req),
        userAgent: this.sessionService.getRequestUserAgent(req),
        metadata: { motivo },
      },
      { grupo: "cuenta" },
    );

    reply.header?.("Retry-After", String(Math.max(1, esperaSegundos)));
    throw new HttpException(
      "Hay demasiados intentos de ingreso con esta cuenta. Espera un rato; si no fuiste tú, pide a la administración principal que cambie tu contraseña.",
      HttpStatus.TOO_MANY_REQUESTS,
    );
  }

  /**
   * Datos de la solicitud pendiente para quien la hizo: incluye el número que
   * hay que elegir en la app cuando se aprueba por ahí.
   */
  private pendingInfo(request: AdminAccessRequest) {
    return {
      id: request.id,
      status: request.status,
      requestedAt: request.requestedAt,
      resolvedAt: request.resolvedAt,
      approvalChannel: request.approvalChannel ?? "PANEL",
      confirmCode: request.confirmCode ?? null,
    };
  }

  /**
   * ¿El origen de la petición es el de la app? Es una cabecera que cualquier
   * cliente puede enviar, así que solo se usa para el tipo de un dispositivo
   * NUEVO (que igual tiene que aprobarse), nunca para subir de privilegio a
   * uno existente.
   */
  private isAppRequest(req: AdminRequest) {
    const norm = (v: string | undefined) =>
      (v ?? "").trim().toLowerCase().replace(/\/+$/, "");
    const mobile = norm(process.env.MOBILE_APP_ORIGIN);
    const origin = req.headers.origin;
    return (
      mobile.length > 0 && typeof origin === "string" && norm(origin) === mobile
    );
  }

  /** ¿La cuenta tiene una app aprobada (distinta de este dispositivo)? */
  private async hasActiveKey(accountId: string, exceptDeviceId?: string) {
    const apps = await this.deviceRepo.find({
      where: {
        adminAccountId: accountId,
        clientKind: "APP",
        status: AdminDeviceStatus.APPROVED,
      },
    });
    return (apps ?? []).some(
      (d) => isActiveKey(d) && d.deviceId !== (exceptDeviceId ?? ""),
    );
  }

  /**
   * Cerrar sesión cambia el estado del dispositivo solo si la petición
   * demuestra ser la sesión vigente de ese dispositivo: cuenta con la misma
   * versión de credenciales y el token de confianza actual. Una cookie de
   * sesión vieja o robada (por ejemplo, de antes de un cambio de contraseña)
   * ya no sirve para cerrar ni degradar el dispositivo de nadie; en ese caso
   * solo se borran las cookies de quien llama.
   */
  async logout(req: AdminRequest, reply: FastifyReply) {
    const payload = await this.sessionService.readSession(req);

    if (payload) {
      const account = await this.accountRepo.findOne({
        where: { id: payload.accountId },
      });
      const device =
        account && account.tokenVersion === payload.tokenVersion
          ? await this.deviceRepo.findOne({
              where: {
                deviceId: payload.deviceId,
                adminAccountId: payload.accountId,
              },
            })
          : null;

      if (device && this.sessionService.matchesTrustedDevice(req, device)) {
        // Navegador de una cuenta que tiene su app como llave: cerrar sesión
        // lo desaprueba y para volver a entrar se aprueba otra vez desde la
        // app. Sin llave (cuentas que no usan la app) se conserva el
        // comportamiento de siempre para no obligar a pedir aprobación en
        // cada ingreso.
        const desaprobar =
          device.clientKind === "WEB" &&
          device.status === AdminDeviceStatus.APPROVED &&
          (await this.hasActiveKey(payload.accountId, device.deviceId));

        if (desaprobar) {
          device.status = AdminDeviceStatus.SIGNED_OUT;
          device.signedOutAt = new Date();
          device.trustedTokenHash = null;
          device.deviceKeyHash = null;
          device.windowClosedAt = null;
          if (device.roleScope === AdminDeviceScope.ROOT_DEVICE) {
            // Sus poderes de principal vuelven al aprobarlo con la app.
            device.roleScope = AdminDeviceScope.APPROVED_DEVICE;
          }
          await this.deviceRepo.save(device);
        } else if (device.trustedTokenHash) {
          device.trustedTokenHash = null;
          await this.deviceRepo.save(device);
        }

        await this.auditService.log({
          actorAdminAccountId: payload.accountId,
          actorDeviceId: device.id,
          actionType: desaprobar ? "LOGOUT_DEVICE_SIGNED_OUT" : "LOGOUT",
          targetType: "ADMIN_ACCOUNT",
          targetId: payload.accountId,
          description: "Cierre de sesión administrativo",
          ip: this.sessionService.getRequestIp(req),
          userAgent: this.sessionService.getRequestUserAgent(req),
        });
      } else {
        await this.auditService.logThrottled(
          `LOGOUT_STALE_SESSION_IGNORED:${this.getRateLimitIp(req) ?? "?"}`,
          {
            actionType: "LOGOUT_STALE_SESSION_IGNORED",
            targetType: "ADMIN_ACCOUNT",
            targetId: payload.accountId,
            description:
              "Cierre de sesión con una sesión que ya no es la vigente: no se tocó el dispositivo",
            ip: this.sessionService.getRequestIp(req),
            userAgent: this.sessionService.getRequestUserAgent(req),
          },
        );
      }
    }

    this.sessionService.clearAuthCookies(reply);
    return { success: true };
  }

  private async findLatestAccessRequest(accountId: string, deviceId: string) {
    return this.accessRequestRepo.findOne({
      where: {
        adminAccountId: accountId,
        deviceId,
      },
      order: { requestedAt: "DESC" },
    });
  }

  private async findPendingAccessRequest(accountId: string, deviceId: string) {
    const request = await this.accessRequestRepo.findOne({
      where: {
        adminAccountId: accountId,
        deviceId,
        status: AdminAccessRequestStatus.PENDING,
      },
      order: { requestedAt: "DESC" },
    });

    if (request && this.sessionService.isPendingRequestExpired(request)) {
      request.status = AdminAccessRequestStatus.EXPIRED;
      request.resolvedAt = new Date();
      request.notes = request.notes ?? "Expired automatically";
      await this.accessRequestRepo.save(request);
      return null;
    }

    return request;
  }

  private async upsertPendingDevice(
    account: AdminAccount,
    deviceInput: DeviceInput,
    req: AdminRequest,
    cliente: { clientKind: ClientKind; ephemeral: boolean } = {
      clientKind: "WEB",
      ephemeral: false,
    },
  ) {
    const existing = await this.deviceRepo.findOne({
      where: { deviceId: deviceInput.deviceId },
    });
    const device =
      existing ??
      this.deviceRepo.create({
        deviceId: deviceInput.deviceId,
      });

    // El tipo se fija al registrar el dispositivo. En uno existente solo
    // puede bajar (APP a WEB), nunca subir: así un navegador que cerró sesión
    // o fue rechazado no se convierte en la llave de la cuenta con solo
    // mandar la cabecera Origin de la app y conseguir una aprobación.
    const kind: ClientKind = !existing
      ? cliente.clientKind
      : existing.clientKind === "APP" && cliente.clientKind === "APP"
        ? "APP"
        : "WEB";

    device.adminAccountId = account.id;
    device.deviceName = deviceInput.deviceName;
    device.platform = deviceInput.platform;
    device.browser = deviceInput.browser;
    device.userAgent = this.sessionService.getRequestUserAgent(req);
    device.ipLastSeen = this.sessionService.getRequestIp(req);
    device.status = AdminDeviceStatus.PENDING;
    device.roleScope = AdminDeviceScope.APPROVED_DEVICE;
    device.trustedTokenHash = null;
    device.deviceKeyHash = null;
    device.approvedByDeviceId = null;
    device.approvedAt = null;
    device.revokedAt = null;
    device.lastSeenAt = new Date();
    device.clientKind = kind;
    device.ephemeral = kind === "WEB" && cliente.ephemeral;
    device.approvedVia = null;
    device.windowClosedAt = null;
    device.signedOutAt = null;
    device.pausedAt = null;

    return this.deviceRepo.save(device);
  }

  private async createPendingAccessRequest(
    account: AdminAccount,
    device: AdminDevice,
    req: AdminRequest,
  ) {
    // Un navegador de una cuenta con su app como llave se aprueba desde esa
    // app, confirmando el número que muestra la web. Si no hay llave, lo
    // aprueba la administración principal como siempre.
    const porApp =
      device.clientKind === "WEB" &&
      (await this.hasActiveKey(account.id, device.deviceId));
    return this.accessRequestRepo.save(
      this.accessRequestRepo.create({
        requestedUsername: account.username,
        adminAccountId: account.id,
        deviceId: device.deviceId,
        deviceName: device.deviceName,
        platform: device.platform,
        browser: device.browser,
        userAgent: device.userAgent,
        ip: this.sessionService.getRequestIp(req),
        status: AdminAccessRequestStatus.PENDING,
        approvalChannel: porApp ? "APP" : "PANEL",
        confirmCode: porApp ? generateConfirmCode() : null,
      }),
    );
  }

  /**
   * Crea o actualiza un dispositivo dejándolo como APPROVED, vinculado
   * al `account` indicado. Usado SOLO por el atajo de desarrollo local
   * (ADMIN_DEVICE_VERIFICATION_DISABLED, ver dev-environment.ts).
   *
   * Si el dispositivo ya existía con `roleScope = ROOT_DEVICE`, se
   * preserva ese roleScope (no degradamos un root device existente). El tipo
   * (APP/WEB) solo se fija al crearlo.
   */
  private async upsertDeviceAsApproved(
    existingDevice: AdminDevice | null,
    account: AdminAccount,
    deviceInput: DeviceInput,
    req: AdminRequest,
    clientKind: ClientKind,
  ): Promise<AdminDevice> {
    const now = new Date();
    const ip = this.sessionService.getRequestIp(req);
    const userAgent = this.sessionService.getRequestUserAgent(req);

    if (existingDevice) {
      existingDevice.adminAccountId = account.id;
      existingDevice.deviceName = deviceInput.deviceName;
      existingDevice.platform = deviceInput.platform;
      existingDevice.browser = deviceInput.browser;
      existingDevice.userAgent = userAgent;
      existingDevice.ipLastSeen = ip;
      existingDevice.lastSeenAt = now;
      existingDevice.status = AdminDeviceStatus.APPROVED;
      if (!existingDevice.approvedAt) existingDevice.approvedAt = now;
      // Si era ROOT_DEVICE, mantenemos. Si no, dejamos APPROVED_DEVICE.
      if (existingDevice.roleScope !== AdminDeviceScope.ROOT_DEVICE) {
        existingDevice.roleScope = AdminDeviceScope.APPROVED_DEVICE;
      }
      existingDevice.revokedAt = null;
      return this.deviceRepo.save(existingDevice);
    }

    return this.deviceRepo.save(
      this.deviceRepo.create({
        adminAccountId: account.id,
        deviceId: deviceInput.deviceId,
        deviceName: deviceInput.deviceName,
        platform: deviceInput.platform,
        browser: deviceInput.browser,
        userAgent,
        ipLastSeen: ip,
        roleScope: AdminDeviceScope.APPROVED_DEVICE,
        status: AdminDeviceStatus.APPROVED,
        clientKind,
        approvedAt: now,
        lastSeenAt: now,
      }),
    );
  }
}
