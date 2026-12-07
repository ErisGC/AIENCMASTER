import { Test, TestingModule } from '@nestjs/testing';

import { AdminAuditService } from '../admin-security/admin-audit.service';
import { AdminAuthGuard } from '../admin-security/guards/admin-auth.guard';
import { GlobalPermissionsGuard } from '../admin-security/permissions/global-permissions.guard';
import { PermissionsService } from '../admin-security/permissions/permissions.service';
import { AdminChurchesController } from './admin-churches.controller';
import { ChurchesService } from './churches.service';

const PROPIA = '11111111-1111-4111-8111-111111111111';
const AJENA = '22222222-2222-4222-8222-222222222222';
const actor = { account: { id: 'a1', role: 'ADMIN' }, device: { id: 'd1' } } as never;

/** Una petición multipart falsa con los campos dados. */
function peticion(campos: Record<string, string>) {
  return {
    ip: '1.1.1.1',
    headers: {},
    async *parts() {
      for (const [fieldname, value] of Object.entries(campos)) {
        yield { type: 'field', fieldname, value };
      }
    },
  } as never;
}

describe('AdminChurchesController', () => {
  let controller: AdminChurchesController;
  let service: Record<string, jest.Mock>;
  let permissions: Record<string, jest.Mock>;

  beforeEach(async () => {
    const module: TestingModule = await Test.createTestingModule({
      controllers: [AdminChurchesController],
      providers: [
        {
          provide: ChurchesService,
          useValue: {
            findAllForAdmin: jest.fn(),
            findByIdForAdmin: jest.fn(),
            create: jest.fn(),
            update: jest.fn(),
            toggleActive: jest.fn(),
            remove: jest.fn(),
          },
        },
        {
          provide: AdminAuditService,
          useValue: {
            log: jest.fn(),
          },
        },
        {
          provide: PermissionsService,
          useValue: {
            hasGlobalPermission: jest.fn(() => true),
            assertChurchPermission: jest.fn(),
            getAssignedChurchIds: jest.fn(async () => [PROPIA]),
          },
        },
      ],
    })
      .overrideGuard(AdminAuthGuard)
      .useValue({ canActivate: jest.fn(() => true) })
      .overrideGuard(GlobalPermissionsGuard)
      .useValue({ canActivate: jest.fn(() => true) })
      .compile();

    controller = module.get<AdminChurchesController>(AdminChurchesController);
    service = module.get(ChurchesService);
    permissions = module.get(PermissionsService);
  });

  it('should be defined', () => {
    expect(controller).toBeDefined();
  });

  describe('lectura según permisos', () => {
    it('quien gestiona todas las iglesias las ve completas', async () => {
      await controller.findAll(actor);
      expect(service.findAllForAdmin).toHaveBeenCalledWith(null);
    });

    it('los demás ven completas solo las suyas', async () => {
      permissions.hasGlobalPermission.mockReturnValue(false);
      await controller.findAll(actor);
      expect(service.findAllForAdmin).toHaveBeenCalledWith(new Set([PROPIA]));
    });

    it('la ficha de una iglesia ajena no existe para quien no la tiene', async () => {
      permissions.hasGlobalPermission.mockReturnValue(false);
      await expect(controller.findOne(AJENA, actor)).rejects.toThrow('Church not found');
      await controller.findOne(PROPIA, actor);
      expect(service.findByIdForAdmin).toHaveBeenCalledWith(PROPIA);
    });
  });

  describe('editar una iglesia', () => {
    beforeEach(() => {
      service.update.mockImplementation(async (id: string, dto: Record<string, unknown>) => ({ id, name: 'X', ...dto }));
    });

    it('con Editar información no cambia el nombre ni si está activa', async () => {
      permissions.hasGlobalPermission.mockReturnValue(false);
      await controller.update(PROPIA, peticion({ name: 'Otro nombre', isActive: 'false', city: 'Valledupar' }), actor);
      expect(permissions.assertChurchPermission).toHaveBeenCalled();
      const dto = service.update.mock.calls[0][1];
      expect(dto).not.toHaveProperty('name');
      expect(dto).not.toHaveProperty('isActive');
      expect(dto.city).toBe('Valledupar');
    });

    it('quien gestiona todas las iglesias sí los cambia', async () => {
      await controller.update(PROPIA, peticion({ name: '  Nuevo  ', isActive: 'false' }), actor);
      const dto = service.update.mock.calls[0][1];
      expect(dto.name).toBe('NUEVO'); // el nombre de registro va en mayúsculas
      expect(dto.isActive).toBe(false);
    });
  });
});
