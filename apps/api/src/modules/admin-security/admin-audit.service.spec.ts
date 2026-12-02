import { Test } from "@nestjs/testing";
import { getRepositoryToken } from "@nestjs/typeorm";
import { Repository } from "typeorm";

import { AdminActionLog } from "./admin-action-log.entity";
import { AdminAuditService } from "./admin-audit.service";

/**
 * Regresión: el registro de auditoría se traga cualquier fallo para que una
 * caída del registro no tumbe la operación del usuario. Eso está bien fuera de
 * una transacción, pero dentro es peligroso.
 *
 * Si el registro falla estando en una transacción, Postgres la deja abortada:
 * el COMMIT posterior se convierte en ROLLBACK sin devolver error, y el
 * llamante sigue como si todo hubiera ido bien. En el arranque del
 * administrador principal eso llegaba a emitir cookies de sesión válidas para
 * una cuenta que la base de datos nunca guardó.
 */
describe("AdminAuditService.log", () => {
  let service: AdminAuditService;
  let repoPorDefecto: { create: jest.Mock; save: jest.Mock };

  const entrada = {
    actionType: "PRUEBA",
    targetType: "ADMIN_ACCOUNT",
    description: "Registro de prueba",
  };

  beforeEach(async () => {
    repoPorDefecto = {
      create: jest.fn((v: unknown) => v),
      save: jest.fn(),
    };

    const moduleRef = await Test.createTestingModule({
      providers: [
        AdminAuditService,
        {
          provide: getRepositoryToken(AdminActionLog),
          useValue: repoPorDefecto,
        },
      ],
    }).compile();

    service = moduleRef.get(AdminAuditService);
  });

  it("fuera de transacción, un fallo NO rompe la operación", async () => {
    repoPorDefecto.save.mockRejectedValue(new Error("BD caída"));

    await expect(service.log(entrada)).resolves.toBeNull();
  });

  it("dentro de una transacción, el fallo SÍ se propaga", async () => {
    const repoTransaccional = {
      create: jest.fn((v: unknown) => v),
      save: jest.fn().mockRejectedValue(new Error("transacción abortada")),
    } as unknown as Repository<AdminActionLog>;

    await expect(service.log(entrada, repoTransaccional)).rejects.toThrow(
      /transacción abortada/,
    );
  });

  it("en el camino feliz devuelve la entrada guardada", async () => {
    repoPorDefecto.save.mockResolvedValue({ id: "log-1" });

    await expect(service.log(entrada)).resolves.toEqual({ id: "log-1" });
  });
});

/*
 * S07: el tráfico sin cuenta no puede llenar la base de registros. Cada fila
 * tiene tope de tamaño y los eventos repetidos se agrupan.
 */
describe("AdminAuditService — filas acotadas y agrupadas", () => {
  let service: AdminAuditService;
  let repo: {
    create: jest.Mock;
    save: jest.Mock<Promise<unknown>, [unknown]>;
  };

  beforeEach(() => {
    repo = {
      create: jest.fn((v: unknown) => v),
      save: jest.fn<Promise<unknown>, [unknown]>((v) => Promise.resolve(v)),
    };
    service = new AdminAuditService(
      repo as unknown as Repository<AdminActionLog>,
    );
  });

  const ultimaFila = () =>
    repo.save.mock.calls.at(-1)?.[0] as {
      description: string;
      userAgent: string;
      ip: string | null;
      metadata: Record<string, unknown> | null;
    };

  it("recorta los campos que vienen de cabeceras del cliente", async () => {
    await service.log({
      actionType: "PRUEBA",
      targetType: "X",
      description: "d".repeat(20_000),
      userAgent: "u".repeat(20_000),
      ip: "i".repeat(500),
      metadata: { referer: "r".repeat(20_000) },
    });
    const fila = ultimaFila();
    expect(fila.description.length).toBeLessThanOrEqual(1001);
    expect(fila.userAgent.length).toBeLessThanOrEqual(513);
    expect(fila.ip?.length).toBeLessThanOrEqual(65);
    expect(JSON.stringify(fila.metadata).length).toBeLessThanOrEqual(16 * 1024);
  });

  it("una metadata enorme queda como vista previa marcada", async () => {
    const grande: Record<string, string> = {};
    for (let i = 0; i < 50; i++) grande[`k${i}`] = "v".repeat(1500);
    await service.log({
      actionType: "PRUEBA",
      targetType: "X",
      description: "d",
      metadata: grande,
    });
    expect(ultimaFila().metadata).toMatchObject({ truncated: true });
  });

  it("lo normal se guarda tal cual", async () => {
    await service.log({
      actionType: "ADMIN_CHURCH_ASSIGNED",
      targetType: "ADMIN_CHURCH_ASSIGNMENT",
      description: "@pastor asignado a iglesia Central",
      metadata: { churchId: "c1", permissions: ["SUBMIT_REPORTS"] },
    });
    expect(ultimaFila()).toMatchObject({
      description: "@pastor asignado a iglesia Central",
      metadata: { churchId: "c1", permissions: ["SUBMIT_REPORTS"] },
    });
  });

  it("agrupa por clave: una fila por ventana y la siguiente cuenta las omitidas", async () => {
    const reloj = jest.spyOn(Date, "now");
    try {
      reloj.mockReturnValue(1_000_000);
      for (let i = 0; i < 40; i++) {
        await service.logThrottled("ORIGEN:1.2.3.4", {
          actionType: "ADMIN_ORIGIN_REJECTED",
          targetType: "X",
          description: "rechazo",
        });
      }
      expect(repo.save).toHaveBeenCalledTimes(1);

      reloj.mockReturnValue(1_000_000 + 11 * 60 * 1000);
      await service.logThrottled("ORIGEN:1.2.3.4", {
        actionType: "ADMIN_ORIGIN_REJECTED",
        targetType: "X",
        description: "rechazo",
      });
      expect(repo.save).toHaveBeenCalledTimes(2);
      expect(ultimaFila().metadata).toMatchObject({
        suppressedInPreviousWindow: 39,
      });
    } finally {
      reloj.mockRestore();
    }
  });

  it("con muchas claves distintas (IPs rotando) hay un cupo de filas por ventana", async () => {
    for (let i = 0; i < 1000; i++) {
      await service.logThrottled(`ORIGEN:${i}`, {
        actionType: "ADMIN_ORIGIN_REJECTED",
        targetType: "X",
        description: "rechazo",
      });
    }
    expect(repo.save.mock.calls.length).toBeLessThanOrEqual(100);
  });

  it("inundar el grupo anónimo no deja sin registro a los intentos sobre cuentas reales", async () => {
    for (let i = 0; i < 1000; i++) {
      await service.logThrottled(`ORIGEN:${i}`, {
        actionType: "ADMIN_ORIGIN_REJECTED",
        targetType: "X",
        description: "rechazo",
      });
    }
    repo.save.mockClear();
    await service.logThrottled(
      "LOGIN_FAILED:admin-1",
      {
        actionType: "LOGIN_FAILED",
        targetType: "X",
        description: "clave mala",
      },
      { grupo: "cuenta" },
    );
    expect(repo.save).toHaveBeenCalledTimes(1);
  });

  it("al abrirse la ventana siguiente deja constancia de lo omitido", async () => {
    const reloj = jest.spyOn(Date, "now");
    try {
      reloj.mockReturnValue(5_000_000);
      for (let i = 0; i < 150; i++) {
        await service.logThrottled(`ORIGEN:${i}`, {
          actionType: "ADMIN_ORIGIN_REJECTED",
          targetType: "X",
          description: "rechazo",
        });
      }
      reloj.mockReturnValue(5_000_000 + 11 * 60 * 1000);
      await service.logThrottled("ORIGEN:nueva", {
        actionType: "ADMIN_ORIGIN_REJECTED",
        targetType: "X",
        description: "rechazo",
      });
      const tipos = repo.save.mock.calls.map(
        (c) => (c[0] as { actionType: string }).actionType,
      );
      expect(tipos).toContain("AUDIT_NOISE_SUPPRESSED");
    } finally {
      reloj.mockRestore();
    }
  });
});
