import {
  ConflictException,
  ForbiddenException,
  GoneException,
  HttpException,
  UnauthorizedException,
} from "@nestjs/common";
import type { FastifyReply } from "fastify";
import type { DataSource, Repository } from "typeorm";

import type { Church } from "../churches/church.entity";
import { ChatController } from "./chat.controller";
import type { ChatService } from "./chat.service";
import type {
  MemberAuthService,
  MemberContext,
  MemberRequest,
} from "./member-auth";
import type { MemberNotificationsService } from "./member-notifications.service";
import { MemberRateLimitService } from "./member-rate-limit";
import {
  MemberAuthController,
  MemberMeController,
} from "./members.controllers";
import type { Member, MemberSession } from "./members.entities";
import type { MembersService } from "./members.service";

const limites = () =>
  new MemberRateLimitService({
    query: jest.fn(() => Promise.resolve([])),
  } as unknown as DataSource);
const reply = () =>
  ({ header: jest.fn() }) as unknown as FastifyReply & {
    header: jest.Mock;
  };
const req = (ip = "10.0.0.1") => ({ ip }) as MemberRequest;
const ctx = (id = "ana") =>
  ({
    member: { id, churchId: "iglesia-1" } as Member,
    session: { id: "s1", deviceName: "Moto G" } as MemberSession,
  }) as MemberContext;

const estado = async (p: Promise<unknown>) => {
  const e = await p.then(
    () => 0,
    (x: unknown) => x,
  );
  return e instanceof HttpException ? e.getStatus() : e;
};

describe("contraseña de la cuenta: límite antes de bcrypt (S10)", () => {
  const armar = () => {
    const auth = {
      verifyPassword: jest.fn(() =>
        Promise.reject(new ForbiddenException("La contraseña no es correcta.")),
      ),
      changePassword: jest.fn(() =>
        Promise.reject(
          new ForbiddenException("La contraseña actual no es correcta."),
        ),
      ),
    };
    const c = new MemberMeController(
      auth as unknown as MemberAuthService,
      { deleteAccount: jest.fn() } as unknown as MembersService,
      {} as MemberNotificationsService,
      limites(),
    );
    return { c, auth };
  };

  it("borrar la cuenta: al sexto intento responde 429 sin tocar bcrypt", async () => {
    const { c, auth } = armar();
    for (let i = 0; i < 5; i++)
      expect(
        await estado(c.remove(ctx(), { password: "x" }, req(), reply())),
      ).toBe(403);
    const r = reply();
    expect(await estado(c.remove(ctx(), { password: "x" }, req(), r))).toBe(
      429,
    );
    expect(auth.verifyPassword).toHaveBeenCalledTimes(5);
    expect(r.header).toHaveBeenCalledWith("Retry-After", "900");
  });

  it("cambiar la contraseña comparte el mismo cupo (no se suman)", async () => {
    const { c, auth } = armar();
    for (let i = 0; i < 3; i++)
      await estado(c.remove(ctx("beto"), { password: "x" }, req(), reply()));
    const cambio = { currentPassword: "x", newPassword: "NuevaClave2026" };
    expect(await estado(c.password(ctx("beto"), cambio, req(), reply()))).toBe(
      403,
    );
    expect(await estado(c.password(ctx("beto"), cambio, req(), reply()))).toBe(
      403,
    );
    expect(await estado(c.password(ctx("beto"), cambio, req(), reply()))).toBe(
      429,
    );
    expect(auth.changePassword).toHaveBeenCalledTimes(2);
  });

  it("muchas cuentas desde la misma conexión también se frenan (20 por IP)", async () => {
    const { c, auth } = armar();
    for (let i = 0; i < 20; i++)
      await estado(
        c.remove(
          ctx(`cuenta-${i}`),
          { password: "x" },
          req("10.9.9.9"),
          reply(),
        ),
      );
    expect(
      await estado(
        c.remove(
          ctx("cuenta-nueva"),
          { password: "x" },
          req("10.9.9.9"),
          reply(),
        ),
      ),
    ).toBe(429);
    expect(auth.verifyPassword).toHaveBeenCalledTimes(20);
  });
});

describe("ingreso y registro (S58, S31)", () => {
  const armar = (login: jest.Mock, register?: jest.Mock) => {
    const c = new MemberAuthController(
      { login, register } as unknown as MemberAuthService,
      {
        me: jest.fn((m: Member) => Promise.resolve({ id: m.id })),
      } as unknown as MembersService,
      limites(),
      {} as Repository<Church>,
    );
    return c;
  };
  const dto = (email = "ana@prueba.co", password = "mala") => ({
    email,
    password,
  });

  it("los fallos imponen espera y la espera se cumple antes de bcrypt", async () => {
    const login = jest.fn(() =>
      Promise.reject(
        new UnauthorizedException("Correo o contraseña incorrectos."),
      ),
    );
    const c = armar(login);
    for (let i = 0; i < 6; i++)
      expect(await estado(c.login(dto() as never, req(), reply()))).not.toBe(
        429,
      );
    expect(await estado(c.login(dto() as never, req(), reply()))).toBe(429);
    expect(login).toHaveBeenCalledTimes(6);
  });

  it("una cuenta suspendida (contraseña correcta) no cuenta como fallo", async () => {
    const login = jest.fn(() =>
      Promise.reject(new ForbiddenException("suspendida")),
    );
    const c = armar(login);
    for (let i = 0; i < 12; i++)
      expect(await estado(c.login(dto() as never, req(), reply()))).toBe(403);
  });

  it("el atacante en otra conexión no deja a la dueña por fuera", async () => {
    let correcta = false;
    const login = jest.fn(() =>
      correcta
        ? Promise.resolve({ token: "t", member: { id: "ana" } })
        : Promise.reject(
            new UnauthorizedException("Correo o contraseña incorrectos."),
          ),
    );
    const c = armar(login);
    for (let i = 0; i < 15; i++)
      await estado(c.login(dto() as never, req("200.1.1.1"), reply()));
    correcta = true;
    await expect(
      c.login(
        dto("ana@prueba.co", "buena") as never,
        req("181.50.1.1"),
        reply(),
      ),
    ).resolves.toMatchObject({ token: "t" });
  });

  it("registro: cinco choques con correos existentes y la conexión queda frenada", async () => {
    const register = jest.fn(() =>
      Promise.reject(
        new ConflictException("No pudimos crear la cuenta con esos datos."),
      ),
    );
    const c = armar(jest.fn(), register);
    const datos = (n: number) =>
      ({
        displayName: "X",
        email: `otro${n}@prueba.co`,
        password: "Clave2026segura",
        churchId: "iglesia-1",
      }) as never;
    for (let i = 0; i < 5; i++)
      expect(await estado(c.register(datos(i), req("10.1.1.1"), reply()))).toBe(
        409,
      );
    expect(await estado(c.register(datos(9), req("10.1.1.1"), reply()))).toBe(
      409,
    );
    // Desde aquí, 429 sin volver a mirar correos.
    expect(await estado(c.register(datos(10), req("10.1.1.1"), reply()))).toBe(
      429,
    );
    expect(register).toHaveBeenCalledTimes(6);
  });
});

describe("respaldo del chat: contraseña y contrato nuevo (S13)", () => {
  const armar = (clave = "buena") => {
    const auth = {
      verifyPassword: jest.fn((_m: Member, p: string) =>
        p === clave
          ? Promise.resolve()
          : Promise.reject(
              new ForbiddenException("La contraseña no es correcta."),
            ),
      ),
    };
    const chat = {
      putBackup: jest.fn(() => Promise.resolve()),
      downloadBackup: jest.fn(() =>
        Promise.resolve({ blob: "cifrado", version: 3, updatedAt: new Date() }),
      ),
    };
    const c = new ChatController(
      chat as unknown as ChatService,
      auth as unknown as MemberAuthService,
      limites(),
    );
    return { c, auth, chat };
  };

  it("subir con la contraseña equivocada: 403 y no se guarda nada", async () => {
    const { c, chat } = armar();
    const e = await c
      .putBackup(ctx(), { blob: "x", password: "mala" }, req())
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).message).toBe(
      "La contraseña no es correcta.",
    );
    expect(chat.putBackup).not.toHaveBeenCalled();
  });

  it("subir con la buena guarda el contenido tal cual", async () => {
    const { c, chat } = armar();
    await c.putBackup(ctx(), { blob: "opaco", password: "buena" }, req());
    expect(chat.putBackup).toHaveBeenCalledWith("ana", "opaco");
  });

  it("descargar pide la contraseña y le avisa a la dueña desde qué teléfono", async () => {
    const { c, chat } = armar();
    await expect(
      c.downloadBackup(ctx(), { password: "buena" }, req()),
    ).resolves.toMatchObject({ blob: "cifrado" });
    expect(chat.downloadBackup).toHaveBeenCalledWith(
      expect.objectContaining({ id: "ana" }),
      "Moto G",
    );
  });

  it("cinco intentos por hora entre subir y descargar; el sexto, 429 sin bcrypt", async () => {
    const { c, auth } = armar();
    for (let i = 0; i < 3; i++)
      await estado(c.downloadBackup(ctx("caro"), { password: "mala" }, req()));
    for (let i = 0; i < 2; i++)
      await estado(
        c.putBackup(ctx("caro"), { blob: "x", password: "mala" }, req()),
      );
    const e = await c
      .downloadBackup(ctx("caro"), { password: "buena" }, req())
      .catch((x: unknown) => x);
    expect((e as HttpException).getStatus()).toBe(429);
    expect((e as HttpException).getResponse()).toMatchObject({
      message: "Demasiados intentos. Espera una hora.",
    });
    expect(auth.verifyPassword).toHaveBeenCalledTimes(5);
  });

  it("la ruta vieja (GET) ya no entrega el respaldo: 410 con aviso de actualizar", () => {
    const { c } = armar();
    let e: unknown;
    try {
      c.oldBackup();
    } catch (x) {
      e = x;
    }
    expect(e).toBeInstanceOf(GoneException);
    expect((e as GoneException).getResponse()).toEqual({
      statusCode: 410,
      code: "APP_UPDATE_REQUIRED",
      message: "Actualiza la app para recuperar tu copia del chat.",
    });
  });
});
