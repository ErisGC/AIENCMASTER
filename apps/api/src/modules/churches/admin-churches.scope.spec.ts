import { ForbiddenException, NotFoundException } from "@nestjs/common";
import { Test } from "@nestjs/testing";

import { AdminAuditService } from "../admin-security/admin-audit.service";
import type {
  AdminRequest,
  AuthenticatedAdminContext,
} from "../admin-security/admin-security.types";
import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import { GlobalPermissionsGuard } from "../admin-security/permissions/global-permissions.guard";
import { PermissionsService } from "../admin-security/permissions/permissions.service";
import { AdminChurchesController } from "./admin-churches.controller";
import { ChurchesService } from "./churches.service";
import {
  AdminDirectorByIdController,
  AdminDirectorsController,
} from "./directors.controller";
import { DirectorsService } from "./directors.service";

/**
 * Regresión: GET /admin/churches devolvía a CUALQUIER administrador la fila
 * completa de todas las iglesias (asistencia promedio, identificadores de
 * Cloudinary, datos ocultos de las fichas reducidas). Y los representantes
 * leían el formulario con la foto antes de revisar el permiso.
 */
const PROPIA = "11111111-1111-4111-8111-111111111111";
const AJENA = "22222222-2222-4222-8222-222222222222";

const fila = (id: string) => ({
  id,
  name: `Iglesia ${id.slice(0, 4)}`,
  city: "Valledupar",
  address: "Calle 1",
  avgAttendance: 120,
  mainImageUrl: "https://res.cloudinary.com/x/a.jpg",
  mainImagePublicId: "churches/a",
  coverImagePublicId: "churches/b",
  isActive: true,
  isHeadquarters: false,
  limitedProfile: false,
  createdAt: new Date(),
  updatedAt: new Date(),
});

const actor = {
  account: { id: "admin-1", role: "ADMIN", globalPermissions: [] },
  device: { id: "dev-1" },
} as unknown as AuthenticatedAdminContext;

describe("AdminChurchesController — alcance de lectura", () => {
  let controller: AdminChurchesController;
  const service = {
    findAllForAdmin: jest.fn(),
    findByIdForAdmin: jest.fn(),
  };
  const permissions = {
    hasGlobalPermission: jest.fn(),
    getAssignedChurchIds: jest.fn(),
    assertChurchPermission: jest.fn(),
  };

  beforeEach(async () => {
    jest.clearAllMocks();
    // La proyección vive en el servicio: se usa la real sobre filas falsas.
    service.findAllForAdmin.mockImplementation(
      (completas: ReadonlySet<string> | null) =>
        ChurchesService.prototype.findAllForAdmin.call(
          { repo: { find: () => Promise.resolve([fila(PROPIA), fila(AJENA)]) } },
          completas,
        ),
    );
    service.findByIdForAdmin.mockImplementation((id: string) =>
      Promise.resolve(fila(id)),
    );
    permissions.hasGlobalPermission.mockReturnValue(false);
    permissions.getAssignedChurchIds.mockResolvedValue([PROPIA]);
    const module = await Test.createTestingModule({
      controllers: [AdminChurchesController],
      providers: [
        { provide: ChurchesService, useValue: service },
        { provide: AdminAuditService, useValue: { log: jest.fn() } },
        { provide: PermissionsService, useValue: permissions },
      ],
    })
      .overrideGuard(AdminOriginGuard)
      .useValue({ canActivate: () => true })
      .overrideGuard(AdminAuthGuard)
      .useValue({ canActivate: () => true })
      .overrideGuard(GlobalPermissionsGuard)
      .useValue({ canActivate: () => true })
      .compile();
    controller = module.get(AdminChurchesController);
  });

  it("un administrador local no recibe los datos privados de otras iglesias", async () => {
    const lista = (await controller.findAll(actor)) as Array<
      Record<string, unknown>
    >;
    const propia = lista.find((c) => c.id === PROPIA)!;
    const ajena = lista.find((c) => c.id === AJENA)!;
    // Lo suyo completo.
    expect(propia.avgAttendance).toBe(120);
    // Lo ajeno, sólo lo público: los selectores siguen teniendo id y nombre.
    expect(ajena).toMatchObject({ id: AJENA, isActive: true });
    expect(ajena.name).toBeTruthy();
    expect(ajena).not.toHaveProperty("avgAttendance");
    expect(ajena).not.toHaveProperty("mainImagePublicId");
    expect(ajena).not.toHaveProperty("coverImagePublicId");
  });

  it("quien gestiona todas las iglesias las recibe completas", async () => {
    permissions.hasGlobalPermission.mockReturnValue(true);
    const lista = (await controller.findAll(actor)) as Array<
      Record<string, unknown>
    >;
    expect(lista.every((c) => c.avgAttendance === 120)).toBe(true);
  });

  it("la ficha de una iglesia ajena no existe para quien no la tiene", async () => {
    await expect(controller.findOne(AJENA, actor)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(service.findByIdForAdmin).not.toHaveBeenCalled();
    const propia = await controller.findOne(PROPIA, actor);
    expect(propia.avgAttendance).toBe(120);
  });
});

describe("Representantes — permiso antes de leer la foto", () => {
  let crear: AdminDirectorsController;
  let editar: AdminDirectorByIdController;
  const directors = {
    assertPuedeGestionarIglesia: jest.fn(),
    assertPuedeGestionarDirector: jest.fn(),
    create: jest.fn(),
    update: jest.fn(),
  };

  beforeEach(async () => {
    jest.clearAllMocks();
    const module = await Test.createTestingModule({
      controllers: [AdminDirectorsController, AdminDirectorByIdController],
      providers: [
        { provide: DirectorsService, useValue: directors },
        { provide: AdminAuditService, useValue: { log: jest.fn() } },
      ],
    })
      .overrideGuard(AdminOriginGuard)
      .useValue({ canActivate: () => true })
      .overrideGuard(AdminAuthGuard)
      .useValue({ canActivate: () => true })
      .compile();
    crear = module.get(AdminDirectorsController);
    editar = module.get(AdminDirectorByIdController);
  });

  const peticion = () =>
    ({
      ip: "203.0.113.1",
      headers: {},
      parts: jest.fn(),
    }) as unknown as AdminRequest & { parts: jest.Mock };

  it("sin permiso sobre la iglesia no se lee el formulario al crear", async () => {
    directors.assertPuedeGestionarIglesia.mockRejectedValue(
      new ForbiddenException("Permiso requerido sobre la iglesia"),
    );
    const req = peticion();
    await expect(crear.create(AJENA, req, actor)).rejects.toBeInstanceOf(
      ForbiddenException,
    );
    expect(req.parts).not.toHaveBeenCalled();
    expect(directors.create).not.toHaveBeenCalled();
  });

  it("sin permiso sobre el representante no se lee el formulario al editar", async () => {
    directors.assertPuedeGestionarDirector.mockRejectedValue(
      new ForbiddenException("Permiso requerido sobre la iglesia"),
    );
    const req = peticion();
    await expect(
      editar.update("33333333-3333-4333-8333-333333333333", req, actor),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(req.parts).not.toHaveBeenCalled();
  });
});
