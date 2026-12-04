import { BadRequestException, ConflictException, ForbiddenException } from "@nestjs/common";
import type { ExecutionContext } from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import type { DataSource, Repository } from "typeorm";

import type { AuthenticatedAdminContext } from "../admin-security/admin-security.types";
import { GlobalPermission } from "../admin-security/permissions/permission.enums";
import { PermissionsService } from "../admin-security/permissions/permissions.service";
import { AdminMembersService } from "./admin-members.service";
import { AreaMiembrosService, EtapaGuard, RequiereFuncion } from "./area-miembros";
import type { MemberAuthService } from "./member-auth";
import type { MemberNotificationsService } from "./member-notifications.service";
import type {
  Member,
  MemberAreaSettings,
  MemberComment,
  MemberJoinCode,
  MemberPost,
  MemberReport,
} from "./members.entities";
import { publicProfileOf } from "./members.service";

/* ───────────────────────── Etapa vigente ───────────────────────── */

function area(etapaGuardada: number | null) {
  let fila = etapaGuardada === null ? null : { id: 1, stage: etapaGuardada, note: "" };
  const repo = {
    findOne: jest.fn(() => Promise.resolve(fila)),
    create: jest.fn((x: object) => x),
    save: jest.fn((x: { stage: number }) => {
      fila = { id: 1, stage: x.stage, note: "" };
      return Promise.resolve(x);
    }),
  };
  const s = new AreaMiembrosService(repo as unknown as Repository<MemberAreaSettings>);
  return { s, repo };
}

describe("etapa vigente del área de miembros", () => {
  it("sin nada guardado queda en la etapa 1, la más cerrada", async () => {
    expect(await area(null).s.etapa()).toBe(1);
    expect(await area(7).s.etapa()).toBe(1);
  });

  it("se guarda unos segundos en memoria (no lee la base en cada petición)", async () => {
    const { s, repo } = area(3);
    await s.etapa();
    await s.etapa();
    await s.etapa();
    expect(repo.findOne).toHaveBeenCalledTimes(1);
  });

  it("cambiarla exige la nota de la decisión y una etapa válida", async () => {
    const { s } = area(1);
    await expect(s.cambiar(5, "Acta 12 del 10-ene-2027", "root")).rejects.toBeInstanceOf(BadRequestException);
    await expect(s.cambiar(2, "  ", "root")).rejects.toBeInstanceOf(BadRequestException);
  });

  it("al cambiarla se aplica de una vez, sin esperar la memoria", async () => {
    const { s } = area(1);
    expect(await s.etapa()).toBe(1);
    const r = await s.cambiar(3, "Acta 12 del 10-ene-2027", "root");
    expect(r.etapa).toBe(3);
    expect(await s.etapa()).toBe(3);
  });
});

/* ───────────────────────── Guardia por función ───────────────────────── */

class Rutas {
  @RequiereFuncion("muroYOracion")
  muro() {}

  @RequiereFuncion("mensajesPrivados")
  directo() {}

  libre() {}
}

function contexto(metodo: keyof Rutas) {
  return {
    getHandler: () => Rutas.prototype[metodo],
    getClass: () => Rutas,
  } as unknown as ExecutionContext;
}

describe("EtapaGuard", () => {
  it("en la etapa 1 el muro y los mensajes responden 403 MEMBER_AREA_STAGE_LOCKED", async () => {
    const g = new EtapaGuard(new Reflector(), area(1).s);
    const e = await g.canActivate(contexto("muro")).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).getResponse()).toMatchObject({
      code: "MEMBER_AREA_STAGE_LOCKED",
      funcion: "muroYOracion",
      etapa: 3,
    });
  });

  it("en la etapa 3 abre el muro pero no los mensajes privados", async () => {
    const g = new EtapaGuard(new Reflector(), area(3).s);
    await expect(g.canActivate(contexto("muro"))).resolves.toBe(true);
    await expect(g.canActivate(contexto("directo"))).rejects.toBeInstanceOf(ForbiddenException);
  });

  it("una ruta sin marca no depende de la etapa", async () => {
    const g = new EtapaGuard(new Reflector(), area(1).s);
    await expect(g.canActivate(contexto("libre"))).resolves.toBe(true);
  });
});

/* ───────────────────────── Invitaciones ───────────────────────── */

function admin(opts: { rol: "ROOT" | "ADMIN"; globales?: GlobalPermission[]; correoTomado?: boolean }) {
  const actor = {
    account: { id: "secretaria", role: opts.rol, globalPermissions: opts.globales ?? [] },
    device: { id: "d1" },
  } as unknown as AuthenticatedAdminContext;
  const members = {
    exist: jest.fn(() => Promise.resolve(Boolean(opts.correoTomado))),
  };
  const codes = {
    create: jest.fn((x: object) => x),
    save: jest.fn((x: object) => Promise.resolve({ ...x, id: "inv-1" })),
    findOne: jest.fn(() => Promise.resolve({ id: "inv-1" })),
    update: jest.fn(() => Promise.resolve()),
  };
  const query = jest.fn((sql: string) =>
    Promise.resolve(sql.startsWith("SELECT name FROM churches") ? [{ name: "IGLESIA CRISTIANA EL SHADDAI DE VALLEDUPAR" }] : []),
  );
  const permisos = new PermissionsService({} as never);
  const s = new AdminMembersService(
    members as unknown as Repository<Member>,
    codes as unknown as Repository<MemberJoinCode>,
    {} as Repository<MemberPost>,
    {} as Repository<MemberComment>,
    {} as Repository<MemberReport>,
    { query } as unknown as DataSource,
    permisos,
    {} as MemberAuthService,
    { notify: jest.fn() } as unknown as MemberNotificationsService,
  );
  return { s, actor, codes, query, members };
}

const nueva = {
  churchId: "6b1f2f0e-1111-4c2a-9a55-000000000001",
  displayName: "Juana Pérez",
  email: "Juana.Perez@Gmail.com",
  expiresInDays: 14,
};

describe("invitaciones personales al área de miembros", () => {
  it("un pastor (sin el permiso de la Secretaría) no puede invitar", async () => {
    const { s, actor, codes } = admin({ rol: "ADMIN" });
    await expect(s.createInvitation(actor, nueva)).rejects.toBeInstanceOf(ForbiddenException);
    await expect(s.listInvitations(actor)).rejects.toBeInstanceOf(ForbiddenException);
    expect(codes.save).not.toHaveBeenCalled();
  });

  it("la Secretaría invita: una persona, su correo, de un solo uso", async () => {
    const { s, actor, codes, query } = admin({ rol: "ADMIN", globales: [GlobalPermission.INVITE_MEMBERS] });
    const r = await s.createInvitation(actor, nueva);
    expect(r).toMatchObject({
      id: "inv-1",
      email: "juana.perez@gmail.com",
      displayName: "Juana Pérez",
      churchName: "IGLESIA CRISTIANA EL SHADDAI DE VALLEDUPAR",
    });
    expect(r.code).toMatch(/^[A-Z0-9-]{8,}$/);
    expect(codes.save.mock.calls[0][0]).toMatchObject({
      email: "juana.perez@gmail.com",
      maxUses: 1,
    });
    // La invitación anterior a ese correo queda revocada.
    expect(query.mock.calls.some(([sql]) => sql.includes('SET "revokedAt" = now()') && sql.includes("WHERE email = $1"))).toBe(true);
  });

  it("la cuenta principal también invita", async () => {
    const { s, actor } = admin({ rol: "ROOT" });
    await expect(s.createInvitation(actor, nueva)).resolves.toMatchObject({ id: "inv-1" });
  });

  it("no se invita un correo que ya tiene cuenta", async () => {
    const { s, actor, codes } = admin({ rol: "ROOT", correoTomado: true });
    await expect(s.createInvitation(actor, nueva)).rejects.toBeInstanceOf(ConflictException);
    expect(codes.save).not.toHaveBeenCalled();
  });
});

/* ───────────────────────── Directorio voluntario ───────────────────────── */

describe("perfil de otra persona según el directorio voluntario", () => {
  const base = {
    id: "ana",
    displayName: "ANA PEREZ",
    photoUrl: "https://foto",
    bio: "Hola",
    churchId: "c1",
    phone: "3000000000",
    email: "ana@x.co",
  };
  const rel = { status: "ACTIVE", blocked: false, directChat: false, mutedByMe: false } as never;

  it("quien no eligió aparecer solo deja ver su nombre y su iglesia", () => {
    const p = publicProfileOf({ ...base, privacy: {} }, "BETANIA", { memberId: "otro", churchId: "c1" }, rel);
    expect(p).toMatchObject({ displayName: "ANA PEREZ", churchName: "BETANIA", photoUrl: null, bio: null, phone: null, email: null });
  });

  it("quien eligió aparecer muestra foto y presentación, y el teléfono solo si lo abrió", () => {
    const p = publicProfileOf(
      { ...base, privacy: { directory: true, phone: "CHURCH" } },
      "BETANIA",
      { memberId: "otro", churchId: "c1" },
      rel,
    );
    expect(p).toMatchObject({ photoUrl: "https://foto", bio: "Hola", phone: "3000000000", email: null });
  });

  it("uno mismo siempre ve todo lo suyo", () => {
    const p = publicProfileOf({ ...base, privacy: {} }, "BETANIA", { memberId: "ana", churchId: "c1" }, rel);
    expect(p).toMatchObject({ photoUrl: "https://foto", phone: "3000000000" });
  });
});
