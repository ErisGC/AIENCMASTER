import multipart from "@fastify/multipart";
import { HttpException } from "@nestjs/common";
import Fastify, { type FastifyInstance } from "fastify";

import { formatoDeImagen } from "./file-validation";
import {
  leerMultipart,
  reglasDeAnuncio,
  type ReglasLectura,
} from "./multipart-reader";

/**
 * El lector con una instancia real de Fastify y @fastify/multipart (busboy de
 * verdad), registrada con los mismos límites globales de main.ts. Prueba que
 * cada ruta impone los suyos, más estrictos, y que los errores salen como 400
 * en español.
 */
const MB = 1024 * 1024;
const FRONTERA = "----prueba-aienc";
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const PDF = Buffer.from("%PDF-1.4 ", "latin1");
const MP4 = Buffer.concat([
  Buffer.from([0, 0, 0, 0x18]),
  Buffer.from("ftypisom", "latin1"),
]);

type Parte =
  | { campo: string; valor: string }
  | { campo: string; archivo: string; tipo: string; datos: Buffer };

function formulario(partes: Parte[]): Buffer {
  const trozos: Buffer[] = [];
  for (const p of partes) {
    const cabecera =
      "archivo" in p
        ? `--${FRONTERA}\r\nContent-Disposition: form-data; name="${p.campo}"; filename="${p.archivo}"\r\nContent-Type: ${p.tipo}\r\n\r\n`
        : `--${FRONTERA}\r\nContent-Disposition: form-data; name="${p.campo}"\r\n\r\n`;
    trozos.push(Buffer.from(cabecera, "utf8"));
    trozos.push("archivo" in p ? p.datos : Buffer.from(p.valor, "utf8"));
    trozos.push(Buffer.from("\r\n"));
  }
  trozos.push(Buffer.from(`--${FRONTERA}--\r\n`));
  return Buffer.concat(trozos);
}

const conRelleno = (inicio: Buffer, bytes: number) =>
  Buffer.concat([inicio, Buffer.alloc(bytes - inicio.length, 1)]);

const REGLAS_FOTOS: ReglasLectura = {
  maxArchivos: 2,
  maxBytesArchivo: 5 * MB,
  maxCampos: 3,
  maxBytesCampo: 1024,
  camposDeArchivo: ["files"],
  archivoDesconocido: "rechazar",
  topePorTipo: (mime) => (mime === "image/png" ? 5 * MB : null),
  firmaValida: (cabecera) => formatoDeImagen(cabecera) === "png",
};

async function servidor(reglas: ReglasLectura): Promise<FastifyInstance> {
  const app = Fastify();
  // Los mismos valores por defecto que main.ts.
  await app.register(multipart, {
    limits: {
      fileSize: 25 * MB + 1,
      files: 5,
      fields: 30,
      fieldSize: 64 * 1024,
      parts: 40,
    },
    attachFieldsToBody: false,
  });
  app.setErrorHandler((err, _req, reply) => {
    if (err instanceof HttpException) {
      return reply.status(err.getStatus()).send(err.getResponse());
    }
    return reply.status(500).send({ message: String(err) });
  });
  app.post("/subir", async (req) => {
    const { campos, archivos } = await leerMultipart(req, reglas);
    return {
      campos,
      archivos: archivos.map((a) => ({
        campo: a.fieldname,
        nombre: a.filename,
        bytes: a.buffer.length,
      })),
    };
  });
  await app.ready();
  return app;
}

const enviar = (app: FastifyInstance, partes: Parte[]) =>
  app.inject({
    method: "POST",
    url: "/subir",
    payload: formulario(partes),
    headers: { "content-type": `multipart/form-data; boundary=${FRONTERA}` },
  });

describe("leerMultipart con Fastify y busboy reales", () => {
  let app: FastifyInstance;
  afterEach(async () => {
    await app?.close();
  });

  it("deja pasar un envío normal", async () => {
    app = await servidor(REGLAS_FOTOS);
    const res = await enviar(app, [
      { campo: "body", valor: "Hola" },
      {
        campo: "files",
        archivo: "a.png",
        tipo: "image/png",
        datos: conRelleno(PNG, 1000),
      },
    ]);
    expect(res.statusCode).toBe(200);
    expect(res.json()).toEqual({
      campos: { body: "Hola" },
      archivos: [{ campo: "files", nombre: "a.png", bytes: 1000 }],
    });
  });

  it("corta un archivo que pasa el tope de la ruta (no el global de 25 MB)", async () => {
    app = await servidor(REGLAS_FOTOS);
    const res = await enviar(app, [
      {
        campo: "files",
        archivo: "grande.png",
        tipo: "image/png",
        datos: conRelleno(PNG, 6 * MB),
      },
    ]);
    expect(res.statusCode).toBe(400);
    expect(res.json<{ message: string }>().message).toMatch(
      /grande\.png.*5 MB/,
    );
  });

  it("rechaza más archivos de los que admite la ruta", async () => {
    app = await servidor(REGLAS_FOTOS);
    const foto = {
      campo: "files",
      archivo: "a.png",
      tipo: "image/png",
      datos: conRelleno(PNG, 100),
    };
    const res = await enviar(app, [foto, foto, foto]);
    expect(res.statusCode).toBe(400);
    expect(res.json<{ message: string }>().message).toMatch(
      /demasiados archivos/i,
    );
  });

  it("rechaza un tipo no permitido y un contenido que no es el declarado", async () => {
    app = await servidor(REGLAS_FOTOS);
    const tipo = await enviar(app, [
      {
        campo: "files",
        archivo: "x.svg",
        tipo: "image/svg+xml",
        datos: Buffer.from("<svg/>"),
      },
    ]);
    expect(tipo.statusCode).toBe(400);
    expect(tipo.json<{ message: string }>().message).toMatch(/no permitido/);
    const firma = await enviar(app, [
      {
        campo: "files",
        archivo: "x.png",
        tipo: "image/png",
        datos: conRelleno(MP4, 200),
      },
    ]);
    expect(firma.statusCode).toBe(400);
    expect(firma.json<{ message: string }>().message).toMatch(/no coincide/);
  });

  it("rechaza un archivo en un campo que la ruta no usa", async () => {
    app = await servidor(REGLAS_FOTOS);
    const res = await enviar(app, [
      {
        campo: "otro",
        archivo: "a.png",
        tipo: "image/png",
        datos: conRelleno(PNG, 100),
      },
    ]);
    expect(res.statusCode).toBe(400);
  });

  it("rechaza demasiados campos y campos demasiado largos", async () => {
    app = await servidor(REGLAS_FOTOS);
    const muchos = await enviar(
      app,
      Array.from({ length: 5 }, (_, i) => ({ campo: `c${i}`, valor: "x" })),
    );
    expect(muchos.statusCode).toBe(400);
    const largo = await enviar(app, [
      { campo: "body", valor: "x".repeat(4096) },
    ]);
    expect(largo.statusCode).toBe(400);
    expect(largo.json<{ message: string }>().message).toMatch(
      /demasiado largo/,
    );
  });

  it("una petición que no es formulario da 400 en español", async () => {
    app = await servidor(REGLAS_FOTOS);
    const res = await app.inject({
      method: "POST",
      url: "/subir",
      payload: { a: 1 },
    });
    expect(res.statusCode).toBe(400);
    expect(res.json<{ message: string }>().message).toMatch(/formulario/);
  });

  describe("anuncios", () => {
    it("un video puede pesar más que una imagen o un PDF", async () => {
      app = await servidor(reglasDeAnuncio());
      const video = await enviar(app, [
        {
          campo: "attachments",
          archivo: "v.mp4",
          tipo: "video/mp4",
          datos: conRelleno(MP4, 11 * MB),
        },
      ]);
      expect(video.statusCode).toBe(200);
      const pdf = await enviar(app, [
        {
          campo: "attachments",
          archivo: "d.pdf",
          tipo: "application/pdf",
          datos: conRelleno(PDF, 11 * MB),
        },
      ]);
      expect(pdf.statusCode).toBe(400);
      expect(pdf.json<{ message: string }>().message).toMatch(/d\.pdf.*10 MB/);
    });

    it("rechaza un SVG declarado como video", async () => {
      app = await servidor(reglasDeAnuncio());
      const res = await enviar(app, [
        {
          campo: "attachments",
          archivo: "v.mp4",
          tipo: "video/mp4",
          datos: Buffer.from("<svg><script>alert(1)</script></svg>"),
        },
      ]);
      expect(res.statusCode).toBe(400);
    });
  });
});
