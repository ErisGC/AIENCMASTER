import {
  BadRequestException,
  ForbiddenException,
  HttpException,
  HttpStatus,
} from "@nestjs/common";
import { Test } from "@nestjs/testing";

import { AdminRateLimitService } from "../admin-security/admin-rate-limit.service";
import type {
  AdminRequest,
  AuthenticatedAdminContext,
} from "../admin-security/admin-security.types";
import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import {
  AdminSupportController,
  MAX_GUEST_FILES,
  MAX_GUEST_IMAGE_BYTES,
  MAX_GUEST_UPLOADS_IN_FLIGHT,
  PublicSupportController,
} from "./support.controllers";
import { SupportService } from "./support.service";

/**
 * Regresión de abuso: los endpoints de soporte para visitantes no piden
 * autenticación.
 *
 * 1. El tope de mensajes del servicio se cuenta contra el token que guarda el
 *    navegador, y ese token lo elige quien llama: bastaba con omitirlo para
 *    estrenar identidad y saltarse el límite. Hace falta un freno por IP.
 * 2. Los archivos se acumulaban en memoria (hasta 25 archivos de 50 MB) y se
 *    validaban al terminar de leer la petición: unas pocas peticiones
 *    simultáneas tumbaban el proceso.
 * 3. Cualquier contenido declarado como imagen o audio se publicaba en la
 *    cuenta de Cloudinary de la organización.
 */

const PNG = Buffer.from([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48,
  0x44, 0x52, 0, 0, 0, 1,
]);
const JPG = Buffer.from([
  0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0,
  1,
]);
const SVG = Buffer.from(
  '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
);
const MP4 = Buffer.concat([
  Buffer.from([0, 0, 0, 0x18]),
  Buffer.from("ftypisom", "latin1"),
  Buffer.alloc(16),
]);
const WEBM_AUDIO = Buffer.concat([
  Buffer.from([0x1a, 0x45, 0xdf, 0xa3]),
  Buffer.alloc(28),
]);

interface ArchivoFalso {
  mimetype: string;
  contenido: Buffer | Buffer[];
  fieldname?: string;
  filename?: string;
}

/** Flujo falso que cuenta cuántos trozos se llegaron a leer. */
function flujo(trozos: Buffer[], leidos: { n: number }) {
  return {
    truncated: false,
    resume: jest.fn(),
    async *[Symbol.asyncIterator]() {
      await Promise.resolve();
      for (const t of trozos) {
        leidos.n++;
        yield t;
      }
    },
  };
}

/** Petición multipart falsa. Guarda los límites con que se pidió leerla. */
function fakeRequest(
  archivos: ArchivoFalso[] = [],
  ip = "203.0.113.7",
  campos: Record<string, string> = {
    name: "Visitante",
    subject: "Un asunto",
    body: "Hola",
  },
) {
  const leidos = { n: 0 };
  const limites: unknown[] = [];
  const partes = [
    ...Object.entries(campos).map(([fieldname, value]) => ({
      type: "field",
      fieldname,
      value,
    })),
    ...archivos.map((a, i) => ({
      type: "file",
      fieldname: a.fieldname ?? "files",
      filename: a.filename ?? `captura-${i}.png`,
      mimetype: a.mimetype,
      file: flujo(
        Array.isArray(a.contenido) ? a.contenido : [a.contenido],
        leidos,
      ),
    })),
  ];
  const req = {
    ip,
    raw: { destroy: jest.fn() },
    parts: jest.fn((opciones: unknown) => {
      limites.push(opciones);
      return {
        async *[Symbol.asyncIterator]() {
          await Promise.resolve();
          for (const p of partes) yield p;
        },
      };
    }),
  } as unknown as AdminRequest;
  return { req, leidos, limites };
}

const fotos = (n: number) =>
  Array.from({ length: n }, () => ({ mimetype: "image/png", contenido: PNG }));

describe("PublicSupportController — protección de abuso", () => {
  let controller: PublicSupportController;
  let rateLimit: AdminRateLimitService;

  const service = {
    guestStart: jest.fn().mockResolvedValue({ token: "t", conversation: {} }),
    replyAsAuthor: jest.fn().mockResolvedValue({}),
    assertGuestCanReply: jest.fn().mockResolvedValue(undefined),
    guestList: jest.fn(),
    threadForAuthor: jest.fn(),
  };

  beforeEach(async () => {
    jest.clearAllMocks();
    service.guestStart.mockResolvedValue({ token: "t", conversation: {} });
    service.assertGuestCanReply.mockResolvedValue(undefined);
    const module = await Test.createTestingModule({
      controllers: [PublicSupportController],
      providers: [
        { provide: SupportService, useValue: service },
        AdminRateLimitService,
      ],
    }).compile();

    controller = module.get(PublicSupportController);
    rateLimit = module.get(AdminRateLimitService);
  });

  it("pide al lector los límites estrictos del canal anónimo", async () => {
    const { req, limites } = fakeRequest(fotos(1));
    await controller.start(req);
    expect(limites[0]).toEqual({
      limits: expect.objectContaining({
        files: MAX_GUEST_FILES,
        fileSize: MAX_GUEST_IMAGE_BYTES + 1,
        fields: 6,
        fieldSize: 16 * 1024,
      }) as unknown,
    });
  });

  it("corta la lectura al superar el máximo de fotos", async () => {
    const { req } = fakeRequest(fotos(MAX_GUEST_FILES + 1));
    await expect(controller.start(req)).rejects.toBeInstanceOf(
      BadRequestException,
    );
    // No debe haber llegado al servicio: se corta durante la lectura.
    expect(service.guestStart).not.toHaveBeenCalled();
  });

  it("acepta un mensaje normal con fotos dentro del máximo", async () => {
    const { req } = fakeRequest([
      { mimetype: "image/png", contenido: PNG },
      { mimetype: "image/jpeg", contenido: JPG },
    ]);
    await expect(controller.start(req)).resolves.toBeDefined();
    const enviado = (service.guestStart.mock.calls as unknown[][])[0][0] as {
      files: Array<{ buffer: Buffer }>;
      name: string;
    };
    expect(enviado.files).toHaveLength(2);
    expect(enviado.files[0].buffer.equals(PNG)).toBe(true);
    expect(enviado.name).toBe("Visitante");
  });

  it("acepta un mensaje de solo texto", async () => {
    const { req } = fakeRequest();
    await expect(controller.start(req)).resolves.toBeDefined();
    expect(service.guestStart).toHaveBeenCalledTimes(1);
  });

  it("un visitante no puede subir audio: se rechaza sin leer un byte", async () => {
    const { req, leidos } = fakeRequest([
      { mimetype: "audio/webm", contenido: WEBM_AUDIO },
    ]);
    await expect(controller.start(req)).rejects.toBeInstanceOf(
      BadRequestException,
    );
    expect(leidos.n).toBe(0);
    expect(service.guestStart).not.toHaveBeenCalled();
  });

  it("rechaza un SVG con código declarado como PNG", async () => {
    const { req } = fakeRequest([{ mimetype: "image/png", contenido: SVG }]);
    await expect(controller.start(req)).rejects.toBeInstanceOf(
      BadRequestException,
    );
    expect(service.guestStart).not.toHaveBeenCalled();
  });

  it("rechaza un video MP4 declarado como imagen", async () => {
    const { req } = fakeRequest([{ mimetype: "image/jpeg", contenido: MP4 }]);
    await expect(controller.start(req)).rejects.toBeInstanceOf(
      BadRequestException,
    );
  });

  it("rechaza un GIF en el canal anónimo", async () => {
    const { req } = fakeRequest([
      { mimetype: "image/gif", contenido: Buffer.from("GIF89a-----------") },
    ]);
    await expect(controller.start(req)).rejects.toBeInstanceOf(
      BadRequestException,
    );
  });

  it("deja de leer en cuanto una foto pasa de 5 MB", async () => {
    const trozo = Buffer.alloc(1024 * 1024);
    PNG.copy(trozo);
    const trozos = Array.from({ length: 20 }, () => trozo); // 20 MB
    const { req, leidos } = fakeRequest([
      { mimetype: "image/png", contenido: trozos },
    ]);
    await expect(controller.start(req)).rejects.toThrow(/5 MB/);
    // Se cortó al sexto mega, sin recorrer los veinte.
    expect(leidos.n).toBe(6);
  });

  it("rechaza archivos en campos que el portal no usa", async () => {
    const { req } = fakeRequest([
      { mimetype: "image/png", contenido: PNG, fieldname: "otro" },
    ]);
    await expect(controller.start(req)).rejects.toBeInstanceOf(
      BadRequestException,
    );
  });

  it("un campo de texto recortado por el límite se rechaza", async () => {
    const { req } = fakeRequest();
    const partes = [
      { type: "field", fieldname: "body", value: "x", valueTruncated: true },
    ];
    (req as unknown as { parts: jest.Mock }).parts.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        await Promise.resolve();
        for (const p of partes) yield p;
      },
    });
    await expect(controller.start(req)).rejects.toThrow(/demasiado largo/);
  });

  it("traduce el corte de busboy por tamaño a un 400 en español", async () => {
    const { req } = fakeRequest();
    (req as unknown as { parts: jest.Mock }).parts.mockReturnValue({
      // eslint-disable-next-line require-yield
      async *[Symbol.asyncIterator]() {
        await Promise.resolve();
        throw Object.assign(new Error("reach files limit"), {
          code: "FST_FILES_LIMIT",
        });
      },
    });
    await expect(controller.start(req)).rejects.toThrow(/hasta 3 fotos/);
  });

  it("bloquea por IP aunque cada envío estrene un token distinto", async () => {
    const ip = "198.51.100.4";

    // El tope por IP de la política son 20 envíos por hora.
    for (let i = 0; i < 20; i++) {
      await controller.start(fakeRequest([], ip).req);
    }
    expect(service.guestStart).toHaveBeenCalledTimes(20);

    // El siguiente cae, sin importar que no se mande token alguno.
    await expect(
      controller.start(fakeRequest([], ip).req),
    ).rejects.toBeInstanceOf(HttpException);
    expect(service.guestStart).toHaveBeenCalledTimes(20);
  });

  it("el bloqueo de una IP no afecta a otra", async () => {
    for (let i = 0; i < 20; i++) {
      await controller.start(fakeRequest([], "198.51.100.10").req);
    }
    await expect(
      controller.start(fakeRequest([], "198.51.100.10").req),
    ).rejects.toBeInstanceOf(HttpException);

    // Otro visitante, otra IP: sigue pudiendo escribir.
    await expect(
      controller.start(fakeRequest([], "198.51.100.11").req),
    ).resolves.toBeDefined();
  });

  it("limita las fotos por IP aunque se repartan en varios mensajes", async () => {
    const ip = "198.51.100.20";
    // Diez fotos por hora: cinco mensajes de dos.
    for (let i = 0; i < 5; i++) {
      await controller.start(fakeRequest(fotos(2), ip).req);
    }
    await expect(
      controller.start(fakeRequest(fotos(1), ip).req),
    ).rejects.toThrow(/demasiadas fotos/);
    // Un mensaje sin fotos de la misma IP sigue pasando.
    await expect(
      controller.start(fakeRequest([], ip).req),
    ).resolves.toBeDefined();
  });

  it("una IP no puede tener dos subidas en curso a la vez", async () => {
    let soltar!: () => void;
    service.guestStart.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          soltar = () => resolve({ token: "t", conversation: {} });
        }),
    );
    const ip = "198.51.100.30";
    const primera = controller.start(fakeRequest(fotos(1), ip).req);
    await new Promise((r) => setImmediate(r));

    const { req: segunda } = fakeRequest(fotos(1), ip);
    await expect(controller.start(segunda)).rejects.toMatchObject({
      status: HttpStatus.SERVICE_UNAVAILABLE,
    });
    // La rechazada ni siquiera empezó a leer el cuerpo.
    expect(
      (segunda as unknown as { parts: jest.Mock }).parts,
    ).not.toHaveBeenCalled();

    // Otra IP sí puede mientras tanto.
    await expect(
      controller.start(fakeRequest(fotos(1), "198.51.100.31").req),
    ).resolves.toBeDefined();

    soltar();
    await primera;
    // Al terminar, la IP recupera su lugar.
    await expect(
      controller.start(fakeRequest(fotos(1), ip).req),
    ).resolves.toBeDefined();
  });

  it("hay un tope global de subidas anónimas simultáneas", async () => {
    const soltar: Array<() => void> = [];
    service.guestStart.mockImplementation(
      () =>
        new Promise((resolve) => {
          soltar.push(() => resolve({ token: "t", conversation: {} }));
        }),
    );
    const enCurso = Array.from(
      { length: MAX_GUEST_UPLOADS_IN_FLIGHT },
      (_, i) => controller.start(fakeRequest([], `192.0.2.${i + 1}`).req),
    );
    await new Promise((r) => setImmediate(r));
    await expect(
      controller.start(fakeRequest([], "192.0.2.200").req),
    ).rejects.toMatchObject({ status: HttpStatus.SERVICE_UNAVAILABLE });
    soltar.forEach((s) => s());
    await Promise.all(enCurso);
  });

  it("las respuestas a un hilo también pasan por el freno de IP", async () => {
    const spy = jest.spyOn(rateLimit, "consume");
    await controller.reply(
      "11111111-1111-4111-8111-111111111111",
      fakeRequest().req,
    );
    expect(spy).toHaveBeenCalledWith(
      expect.objectContaining({ scope: "support-guest" }),
    );
  });

  it("una respuesta a un hilo inexistente o bloqueado no lee el cuerpo", async () => {
    service.assertGuestCanReply.mockRejectedValueOnce(
      new ForbiddenException("Esta conversación fue bloqueada."),
    );
    const { req } = fakeRequest(fotos(1));
    await expect(
      controller.reply("11111111-1111-4111-8111-111111111111", req),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(
      (req as unknown as { parts: jest.Mock }).parts,
    ).not.toHaveBeenCalled();
    expect(service.replyAsAuthor).not.toHaveBeenCalled();
  });

  it("una respuesta normal llega al servicio con el token del formulario", async () => {
    const { req } = fakeRequest(fotos(1), "203.0.113.50", {
      body: "Gracias",
      token: "mi-token",
    });
    await controller.reply("11111111-1111-4111-8111-111111111111", req);
    expect(service.replyAsAuthor).toHaveBeenCalledWith(
      "11111111-1111-4111-8111-111111111111",
      "Gracias",
      expect.any(Array),
      { guestToken: "mi-token" },
    );
  });
});

describe("AdminSupportController — adjuntos de administradores", () => {
  let controller: AdminSupportController;
  const service = {
    adminStart: jest.fn().mockResolvedValue({}),
    replyAsAuthor: jest.fn().mockResolvedValue({}),
    replyAsRoot: jest.fn().mockResolvedValue({}),
  };
  const actor = {
    account: { id: "admin-1", role: "ADMIN" },
  } as unknown as AuthenticatedAdminContext;

  beforeEach(async () => {
    jest.clearAllMocks();
    const module = await Test.createTestingModule({
      controllers: [AdminSupportController],
      providers: [{ provide: SupportService, useValue: service }],
    })
      .overrideGuard(AdminOriginGuard)
      .useValue({ canActivate: () => true })
      .overrideGuard(AdminAuthGuard)
      .useValue({ canActivate: () => true })
      .compile();
    controller = module.get(AdminSupportController);
  });

  it("acepta capturas y notas de voz reales", async () => {
    const { req } = fakeRequest([
      { mimetype: "image/png", contenido: PNG },
      // El portal marca toda nota de voz como audio/webm, aunque Safari la
      // grabe en MP4: se compara por familia.
      { mimetype: "audio/webm", contenido: MP4 },
      { mimetype: "audio/webm", contenido: WEBM_AUDIO },
    ]);
    await controller.start(req, actor);
    const enviado = (service.adminStart.mock.calls as unknown[][])[0][1] as {
      files: unknown[];
    };
    expect(enviado.files).toHaveLength(3);
  });

  it("rechaza contenido que no es de la familia declarada", async () => {
    await expect(
      controller.start(
        fakeRequest([{ mimetype: "audio/mpeg", contenido: SVG }]).req,
        actor,
      ),
    ).rejects.toBeInstanceOf(BadRequestException);
    await expect(
      controller.start(
        fakeRequest([{ mimetype: "image/png", contenido: MP4 }]).req,
        actor,
      ),
    ).rejects.toBeInstanceOf(BadRequestException);
    expect(service.adminStart).not.toHaveBeenCalled();
  });

  it("rechaza tipos que no son imagen ni audio", async () => {
    await expect(
      controller.start(
        fakeRequest([{ mimetype: "image/svg+xml", contenido: SVG }]).req,
        actor,
      ),
    ).rejects.toThrow(/Sólo se permiten imágenes y audios/);
  });
});
