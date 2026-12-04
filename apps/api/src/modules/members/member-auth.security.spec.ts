import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  UnauthorizedException,
  type ExecutionContext,
} from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import * as bcrypt from "bcryptjs";
import type { DataSource, Repository } from "typeorm";

import type { Church } from "../churches/church.entity";
import { ChatHub } from "./chat.service";
import {
  AllowMustChangePassword,
  AllowPendingMember,
  MAX_SESIONES_ABIERTAS,
  MemberAuthGuard,
  MemberAuthService,
  VIDA_MAXIMA_SESION_MS,
  type MemberContext,
} from "./member-auth";
import * as claves from "./member-passwords";
import {
  MemberStatus,
  type Member,
  type MemberJoinCode,
  type MemberSession,
} from "./members.entities";
import { VERSION_AUTORIZACION } from "./members.rules";

const CLAVE = "Hermano2026clave";
const HASH = bcrypt.hashSync(CLAVE, 4);
const DIA = 24 * 60 * 60 * 1000;

const cuenta = (extra: Partial<Member> = {}) =>
  ({
    id: "ana",
    email: "ana@prueba.co",
    passwordHash: HASH,
    status: MemberStatus.ACTIVE,
    mustChangePassword: false,
    tempPasswordExpiresAt: null,
    churchId: "iglesia-1",
    ...extra,
  }) as Member;

function servicio(
  opts: {
    existente?: Member | null;
    codigoUsado?: boolean;
    /** Correo de la invitación (null = código de iglesia de antes, sin correo). */
    correoInvitado?: string | null;
    guardar?: () => unknown;
    sesion?: Partial<MemberSession> | null;
  } = {},
) {
  const members = {
    findOne: jest.fn((q: { where: Record<string, unknown> }) =>
      Promise.resolve(
        "email" in q.where
          ? (opts.existente ?? null)
          : (opts.existente ?? cuenta()),
      ),
    ),
    create: jest.fn((x: object) => x),
    update: jest.fn(() => Promise.resolve()),
  };
  const sessions = {
    create: jest.fn((x: object) => x),
    save: jest.fn(() => Promise.resolve()),
    findOne: jest.fn(() => Promise.resolve(opts.sesion ?? null)),
    update: jest.fn(() => Promise.resolve()),
  };
  const codes = {
    findOne: jest.fn(() =>
      Promise.resolve({
        id: "k1",
        churchId: "iglesia-1",
        displayName: "Ana Pérez",
        email: opts.correoInvitado === undefined ? "ana@prueba.co" : opts.correoInvitado,
        uses: 0,
        maxUses: 1,
        revokedAt: null,
        expiresAt: new Date(Date.now() + DIA),
      }),
    ),
  };
  const churches = {
    findOne: jest.fn(() => Promise.resolve({ id: "iglesia-1" })),
  };
  const query = jest.fn((...[sql]: [string, unknown[]?]) => {
    const q = sql.replace(/\s+/g, " ").trim();
    if (q.startsWith("UPDATE member_join_codes"))
      return Promise.resolve(opts.codigoUsado ? [[], 0] : [[{ id: "k1" }], 1]);
    if (
      q.startsWith(`UPDATE member_sessions SET "revokedAt" = now() WHERE id IN`)
    )
      return Promise.resolve([[], 0]);
    if (
      q.startsWith(
        `UPDATE member_sessions SET "revokedAt" = now() WHERE id = $1`,
      )
    )
      return Promise.resolve([[], 1]);
    if (
      q.startsWith(
        `UPDATE member_sessions SET "revokedAt" = now() WHERE "memberId"`,
      )
    )
      return Promise.resolve([[], 0]);
    if (q.startsWith("DELETE FROM member_push_tokens"))
      return Promise.resolve([]);
    if (q.startsWith("SELECT id FROM member_devices"))
      return Promise.resolve([]);
    return Promise.reject(new Error(`Consulta no prevista: ${q}`));
  });
  const save = jest.fn((_e: unknown, m: object) =>
    opts.guardar
      ? Promise.resolve(opts.guardar())
      : Promise.resolve({ ...m, id: "nueva" }),
  );
  const transaction = jest.fn((fn: (t: unknown) => Promise<unknown>) =>
    fn({ query, save }),
  );
  const auth = new MemberAuthService(
    members as unknown as Repository<Member>,
    sessions as unknown as Repository<MemberSession>,
    codes as unknown as Repository<MemberJoinCode>,
    churches as unknown as Repository<Church>,
    { query, transaction } as unknown as DataSource,
    new ChatHub(),
  );
  return { auth, members, sessions, query, transaction, save, churches };
}

const registro = (extra: Record<string, unknown> = {}) => ({
  displayName: "Otra Ana",
  email: "ANA@prueba.co",
  password: CLAVE,
  code: "ABCD-EFGH-JKMN",
  device: { deviceName: "Teléfono" },
  ...extra,
});

beforeEach(() => {
  // El costo real (12) haría lenta cada prueba: aquí basta un hash cualquiera.
  jest.spyOn(claves, "cifrarClave").mockResolvedValue(HASH);
});
afterEach(() => jest.restoreAllMocks());

describe("registro solo por invitación, sin delatar qué correos existen", () => {
  it("sin invitación no se entra ni se mira el correo (antes era una consulta gratis)", async () => {
    const s = servicio({ existente: cuenta() });
    await expect(
      s.auth.register(registro({ code: undefined })),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(s.members.findOne).not.toHaveBeenCalled();
  });

  it("una invitación para otro correo no sirve y tampoco mira el correo", async () => {
    const s = servicio({ existente: cuenta(), correoInvitado: "otra@prueba.co" });
    const e = await s.auth.register(registro()).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).message).toContain("otro correo");
    expect(s.members.findOne).not.toHaveBeenCalled();
  });

  it("un código de iglesia de antes (sin correo) ya no sirve", async () => {
    const s = servicio({ existente: null, correoInvitado: null });
    await expect(s.auth.register(registro())).rejects.toBeInstanceOf(
      ForbiddenException,
    );
    expect(s.save).not.toHaveBeenCalled();
  });

  it("correo existente con otra contraseña: 409 neutro y nada se crea", async () => {
    const s = servicio({ existente: cuenta() });
    const e = await s.auth
      .register(registro({ password: "OtraClave2026x" }))
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ConflictException);
    expect((e as ConflictException).message).toBe(
      "No pudimos crear la cuenta con esos datos. Si ya tienes una cuenta, entra con tu contraseña o pide que la restablezcan.",
    );
    expect(s.transaction).not.toHaveBeenCalled();
    expect(s.sessions.save).not.toHaveBeenCalled();
  });

  it("correo existente con SU contraseña: entra a su cuenta, sin crear otra", async () => {
    const s = servicio({ existente: cuenta() });
    const r = await s.auth.register(registro());
    expect(r.reingreso).toBe(true);
    expect(r.member.id).toBe("ana");
    expect(r.joinedWithCode).toBe(false);
    expect(s.transaction).not.toHaveBeenCalled();
    expect(s.sessions.save).toHaveBeenCalledTimes(1);
  });

  it("correo nuevo con su invitación: el cupo y la cuenta van en la misma transacción", async () => {
    const s = servicio({ existente: null });
    const r = await s.auth.register(registro());
    expect(r).toMatchObject({ reingreso: false, joinedWithCode: true });
    expect(s.transaction).toHaveBeenCalledTimes(1);
    expect(s.save).toHaveBeenCalledTimes(1);
    expect(s.save.mock.calls[0][1]).toMatchObject({
      email: "ana@prueba.co",
      churchId: "iglesia-1",
      status: MemberStatus.ACTIVE,
      joinCodeId: "k1",
      dataConsentVersion: VERSION_AUTORIZACION,
    });
    expect((s.save.mock.calls[0][1] as { dataConsentAt: Date }).dataConsentAt).toBeInstanceOf(Date);
  });

  it("dos registros del mismo correo a la vez: el segundo recibe el mismo 409 (no 500)", async () => {
    const s = servicio({
      existente: null,
      guardar: () => {
        throw Object.assign(new Error("duplicada"), { code: "23505" });
      },
    });
    await expect(s.auth.register(registro())).rejects.toBeInstanceOf(
      ConflictException,
    );
  });

  it("una invitación ya usada responde 403 y la cuenta no se guarda", async () => {
    const s = servicio({ existente: null, codigoUsado: true });
    await expect(s.auth.register(registro())).rejects.toBeInstanceOf(
      ForbiddenException,
    );
    expect(s.save).not.toHaveBeenCalled();
  });
});

describe("contraseña temporal del pastor", () => {
  it("vencida: con la contraseña correcta no entra y se le pide otra", async () => {
    const s = servicio({
      existente: cuenta({
        mustChangePassword: true,
        tempPasswordExpiresAt: new Date(Date.now() - 1000),
      }),
    });
    const e = await s.auth
      .login("ana@prueba.co", CLAVE, {})
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).getResponse()).toMatchObject({
      code: "MEMBER_TEMP_PASSWORD_EXPIRED",
    });
    expect(s.sessions.save).not.toHaveBeenCalled();
  });

  it("vigente: entra", async () => {
    const s = servicio({
      existente: cuenta({
        mustChangePassword: true,
        tempPasswordExpiresAt: new Date(Date.now() + DIA),
      }),
    });
    await expect(
      s.auth.login("ana@prueba.co", CLAVE, {}),
    ).resolves.toMatchObject({
      member: { id: "ana" },
    });
  });

  it("no se puede 'cambiar' por la misma: la temporal quedaría viva", async () => {
    const s = servicio();
    await expect(
      s.auth.changePassword(
        cuenta({ mustChangePassword: true }),
        CLAVE,
        CLAVE,
        "s1",
      ),
    ).rejects.toBeInstanceOf(BadRequestException);
    expect(s.members.update).not.toHaveBeenCalled();
  });

  it("al cambiarla se borra la marca y su vencimiento", async () => {
    const s = servicio();
    await s.auth.changePassword(
      cuenta({
        mustChangePassword: true,
        tempPasswordExpiresAt: new Date(Date.now() + DIA),
      }),
      CLAVE,
      "NuevaClave2026",
      "s1",
    );
    expect(s.members.update).toHaveBeenCalledWith("ana", {
      passwordHash: HASH,
      mustChangePassword: false,
      tempPasswordExpiresAt: null,
    });
  });
});

describe("sesiones: vida máxima y tope de teléfonos", () => {
  const TOKEN = "t".repeat(43);

  it("una sesión de más de un año ya no sirve aunque se use a diario", async () => {
    const ahora = Date.now();
    const s = servicio({
      sesion: {
        id: "s1",
        memberId: "ana",
        createdAt: new Date(ahora - VIDA_MAXIMA_SESION_MS - 1000),
        lastUsedAt: new Date(ahora - 1000),
        expiresAt: new Date(ahora + 100 * DIA),
      },
    });
    await expect(s.auth.resolve(TOKEN)).resolves.toBeNull();
    expect(
      s.query.mock.calls.some(([q]) =>
        String(q).startsWith(
          `UPDATE member_sessions SET "revokedAt" = now() WHERE id = $1`,
        ),
      ),
    ).toBe(true);
  });

  it("al renovarse nunca pasa de su vida máxima", async () => {
    const ahora = Date.now();
    const nacida = ahora - 300 * DIA;
    const s = servicio({
      sesion: {
        id: "s1",
        memberId: "ana",
        createdAt: new Date(nacida),
        lastUsedAt: new Date(ahora - 7 * 60 * 60 * 1000),
        expiresAt: new Date(ahora + DIA),
      },
    });
    const ctx = await s.auth.resolve(TOKEN);
    expect(ctx?.session.expiresAt.getTime()).toBe(
      nacida + VIDA_MAXIMA_SESION_MS,
    );
  });

  it("al abrir una sesión se cierran las que pasen del tope", async () => {
    const s = servicio({ existente: cuenta() });
    await s.auth.login("ana@prueba.co", CLAVE, {});
    const tope = s.query.mock.calls.find(([q]) =>
      String(q).includes("OFFSET $2"),
    );
    expect(tope?.[1]).toEqual(["ana", MAX_SESIONES_ABIERTAS]);
  });
});

describe("guardia: con la contraseña temporal solo se puede cambiarla", () => {
  class Rutas {
    @AllowMustChangePassword()
    cambiar() {}

    @AllowMustChangePassword()
    @AllowPendingMember()
    yo() {}

    chat() {}
  }

  const contexto = (metodo: keyof Rutas, req: object) =>
    ({
      switchToHttp: () => ({ getRequest: () => req }),
      getHandler: () => Rutas.prototype[metodo],
      getClass: () => Rutas,
    }) as unknown as ExecutionContext;

  const guardia = (m: Partial<Member>) =>
    new MemberAuthGuard(
      {
        resolve: () =>
          Promise.resolve({ member: cuenta(m), session: {} } as MemberContext),
      } as unknown as MemberAuthService,
      new Reflector(),
    );
  const req = () => ({ headers: { authorization: "Bearer x" } });

  it("el chat, el respaldo y todo lo demás responden 403 MEMBER_MUST_CHANGE_PASSWORD", async () => {
    const g = guardia({
      mustChangePassword: true,
      tempPasswordExpiresAt: new Date(Date.now() + DIA),
    });
    const e = await g
      .canActivate(contexto("chat", req()))
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).getResponse()).toMatchObject({
      code: "MEMBER_MUST_CHANGE_PASSWORD",
    });
    await expect(g.canActivate(contexto("cambiar", req()))).resolves.toBe(true);
    await expect(g.canActivate(contexto("yo", req()))).resolves.toBe(true);
  });

  it("si la temporal venció, ni siquiera eso: 401 para volver a entrar", async () => {
    const g = guardia({
      mustChangePassword: true,
      tempPasswordExpiresAt: new Date(Date.now() - 1000),
    });
    await expect(
      g.canActivate(contexto("cambiar", req())),
    ).rejects.toBeInstanceOf(UnauthorizedException);
  });

  it("una cuenta normal pasa por todas", async () => {
    await expect(
      guardia({}).canActivate(contexto("chat", req())),
    ).resolves.toBe(true);
  });
});
