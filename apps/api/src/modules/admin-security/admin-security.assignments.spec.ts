import { MODULE_METADATA } from "@nestjs/common/constants";
import type { DataSource, QueryRunner, Repository } from "typeorm";

import { ClearStaleAssignedChurch1798000000000 } from "../../database/migrations/1798000000000-ClearStaleAssignedChurch";
import { AdminAccount } from "./admin-account.entity";
import { AdminAccessRequest } from "./admin-access-request.entity";
import { AdminActionLog } from "./admin-action-log.entity";
import type { AdminAuditService } from "./admin-audit.service";
import { AdminChurchAssignment } from "./admin-church-assignment.entity";
import { AdminSecurityModule } from "./admin-security.module";
import { AdminSecurityService } from "./admin-security.service";
import type { AuthenticatedAdminContext } from "./admin-security.types";
import type { AdminSessionService } from "./admin-session.service";
import { AdminDevice } from "./admin_device.entity";
import { AdminAccessRequestStatus } from "./enums/admin-access-request-status.enum";
import { AdminRole } from "./enums/admin-role.enum";
import { Church } from "../churches/church.entity";

/*
 * S01: retirar una iglesia de un administrador tiene que quedar retirado.
 * Antes, el campo antiguo assignedChurchId seguía apuntando a la iglesia y un
 * servicio que corría en cada arranque le devolvía la asignación con TODOS
 * los permisos.
 *
 * S02: la principal ve qué tipo de equipo pide ingreso antes de aprobarlo.
 */

function repo() {
  return {
    findOne: jest.fn(),
    find: jest.fn(),
    save: jest.fn((v: unknown) => Promise.resolve(v)),
    remove: jest.fn((v: unknown) => Promise.resolve(v)),
    create: jest.fn((v: unknown) => v),
    count: jest.fn(),
    createQueryBuilder: jest.fn(),
  };
}

describe("AdminSecurityService — asignaciones de iglesia (S01)", () => {
  let accountRepo: ReturnType<typeof repo>;
  let assignmentRepo: ReturnType<typeof repo>;
  let deviceRepo: ReturnType<typeof repo>;
  let requestRepo: ReturnType<typeof repo>;
  let auditLog: jest.Mock;
  let service: AdminSecurityService;

  const actor = {
    account: { id: "root-1" },
    device: { id: "root-device" },
    session: {},
  } as unknown as AuthenticatedAdminContext;

  beforeEach(() => {
    accountRepo = repo();
    assignmentRepo = repo();
    deviceRepo = repo();
    requestRepo = repo();
    auditLog = jest.fn();

    const manager = {
      getRepository: (entity: unknown) => {
        if (entity === AdminChurchAssignment) return assignmentRepo;
        if (entity === AdminAccount) return accountRepo;
        throw new Error("Repositorio inesperado");
      },
    };
    const dataSource = {
      transaction: jest.fn((a: unknown, b?: unknown) => {
        const trabajo = (typeof a === "function" ? a : b) as (
          m: typeof manager,
        ) => Promise<unknown>;
        return trabajo(manager);
      }),
    };

    service = new AdminSecurityService(
      accountRepo as unknown as Repository<AdminAccount>,
      deviceRepo as unknown as Repository<AdminDevice>,
      requestRepo as unknown as Repository<AdminAccessRequest>,
      repo() as unknown as Repository<AdminActionLog>,
      assignmentRepo as unknown as Repository<AdminChurchAssignment>,
      repo() as unknown as Repository<Church>,
      dataSource as unknown as DataSource,
      {
        accessRequestTtlSeconds: 86400,
        appAccessRequestTtlSeconds: 300,
      } as unknown as AdminSessionService,
      { log: auditLog } as unknown as AdminAuditService,
    );
  });

  function cuentaCon(assignedChurchId: string | null) {
    const cuenta = {
      id: "admin-x",
      username: "tesorero",
      displayName: "Tesorero",
      role: AdminRole.ADMIN,
      isActive: true,
      assignedChurchId,
      createdAt: new Date(),
      updatedAt: new Date(),
    };
    accountRepo.findOne.mockResolvedValue(cuenta);
    return cuenta;
  }

  it("al retirar la iglesia a la que apunta el campo antiguo, el campo queda vacío", async () => {
    const cuenta = cuentaCon("iglesia-a");
    assignmentRepo.findOne
      .mockResolvedValueOnce({
        id: "asig-1",
        adminAccountId: "admin-x",
        churchId: "iglesia-a",
      })
      .mockResolvedValueOnce(null); // no le queda ninguna otra

    await service.removeChurchAssignment("admin-x", "iglesia-a", actor);

    expect(assignmentRepo.remove).toHaveBeenCalledWith(
      expect.objectContaining({ id: "asig-1" }),
    );
    expect(cuenta.assignedChurchId).toBeNull();
    expect(accountRepo.save).toHaveBeenCalledWith(
      expect.objectContaining({ assignedChurchId: null }),
    );
  });

  it("si conserva otra iglesia, el campo pasa a esa", async () => {
    const cuenta = cuentaCon("iglesia-a");
    assignmentRepo.findOne
      .mockResolvedValueOnce({
        id: "asig-1",
        adminAccountId: "admin-x",
        churchId: "iglesia-a",
      })
      .mockResolvedValueOnce({
        id: "asig-2",
        adminAccountId: "admin-x",
        churchId: "iglesia-b",
      });

    await service.removeChurchAssignment("admin-x", "iglesia-a", actor);

    expect(cuenta.assignedChurchId).toBe("iglesia-b");
  });

  it("si el campo apuntaba a otra iglesia, no se toca", async () => {
    cuentaCon("iglesia-b");
    assignmentRepo.findOne.mockResolvedValueOnce({
      id: "asig-1",
      adminAccountId: "admin-x",
      churchId: "iglesia-a",
    });

    await service.removeChurchAssignment("admin-x", "iglesia-a", actor);

    expect(accountRepo.save).not.toHaveBeenCalled();
  });

  it("la auditoría identifica la cuenta afectada", async () => {
    cuentaCon("iglesia-a");
    assignmentRepo.findOne
      .mockResolvedValueOnce({
        id: "asig-1",
        adminAccountId: "admin-x",
        churchId: "iglesia-a",
      })
      .mockResolvedValueOnce(null);

    await service.removeChurchAssignment("admin-x", "iglesia-a", actor);

    expect(auditLog).toHaveBeenCalledWith(
      expect.objectContaining({
        actionType: "ADMIN_CHURCH_UNASSIGNED",
        targetId: "asig-1",
        metadata: expect.objectContaining({
          churchId: "iglesia-a",
          adminAccountId: "admin-x",
          username: "tesorero",
          assignedChurchIdAfter: null,
        }) as unknown,
      }),
    );
  });

  it("el módulo ya no registra el migrador que restauraba asignaciones al arrancar", () => {
    const providers = (Reflect.getMetadata(
      MODULE_METADATA.PROVIDERS,
      AdminSecurityModule,
    ) ?? []) as Array<{ name?: string }>;
    const nombres = providers.map((p) => p.name);
    expect(nombres).not.toContain("AdminAssignmentsMigratorService");
    // El único servicio con lógica de arranque es el control de integridad.
    const conArranque = providers.filter(
      (p) =>
        typeof (p as { prototype?: { onApplicationBootstrap?: unknown } })
          .prototype?.onApplicationBootstrap === "function",
    );
    expect(conArranque.map((p) => p.name)).toEqual([
      "AdminSecurityIntegrityService",
    ]);
  });

  it("la migración limpia los punteros sin asignación real y no tiene vuelta atrás", async () => {
    const consultas: string[] = [];
    const runner = {
      query: jest.fn((sql: string) => {
        consultas.push(sql);
        return Promise.resolve();
      }),
    } as unknown as QueryRunner;
    const migracion = new ClearStaleAssignedChurch1798000000000();

    await migracion.up(runner);
    await migracion.down();

    expect(consultas).toHaveLength(1);
    const sql = consultas[0].replace(/\s+/g, " ");
    expect(sql).toContain('UPDATE "admin_accounts"');
    expect(sql).toContain('"assignedChurchId" IS NOT NULL');
    expect(sql).toContain("NOT EXISTS");
    expect(sql).toContain('x."churchId" = a."assignedChurchId"');
  });

  /* ── S02: tipo de equipo en las solicitudes ─────────────────────────── */

  it("la principal ve cuándo una solicitud se presenta como la app (llave y poderes de principal)", async () => {
    const qb = {
      update: jest.fn().mockReturnThis(),
      set: jest.fn().mockReturnThis(),
      where: jest.fn().mockReturnThis(),
      andWhere: jest.fn().mockReturnThis(),
      execute: jest.fn().mockResolvedValue(undefined),
    };
    requestRepo.createQueryBuilder.mockReturnValue(qb);
    const base = {
      requestedUsername: "root",
      deviceName: "Equipo",
      platform: "Windows",
      browser: "Chrome",
      userAgent: "",
      ip: null,
      status: AdminAccessRequestStatus.PENDING,
      requestedAt: new Date(),
      resolvedAt: null,
      notes: null,
    };
    requestRepo.find.mockResolvedValue([
      {
        ...base,
        id: "r-app",
        deviceId: "d-app",
        adminAccount: { id: "root-1", role: AdminRole.ROOT },
      },
      {
        ...base,
        id: "r-web",
        deviceId: "d-web",
        adminAccount: { id: "root-1", role: AdminRole.ROOT },
      },
    ]);
    deviceRepo.find.mockResolvedValue([
      { deviceId: "d-app", clientKind: "APP" },
      { deviceId: "d-web", clientKind: "WEB" },
    ]);

    const lista = await service.getPendingAccessRequests();

    const app = lista.find((r) => r.id === "r-app");
    const web = lista.find((r) => r.id === "r-web");
    expect(app).toMatchObject({
      clientKind: "APP",
      grantsKey: true,
      grantsPrincipal: true,
    });
    expect(app?.approvalWarning).toMatch(/poderes de principal/);
    expect(web).toMatchObject({
      clientKind: "WEB",
      grantsKey: false,
      grantsPrincipal: false,
      approvalWarning: null,
    });
    // Las solicitudes por la app también vencen en bloque a los minutos.
    expect(qb.andWhere).toHaveBeenCalledWith('"approvalChannel" = :channel', {
      channel: "APP",
    });
  });
});
