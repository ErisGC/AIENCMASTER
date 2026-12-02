import type {} from "@fastify/multipart";
import { BadRequestException, HttpException } from "@nestjs/common";
import type { FastifyRequest } from "fastify";

import {
  MAX_FILES_PER_ANNOUNCEMENT,
  MAX_VIDEO_BYTES,
  topeDeAnuncio,
  verifyMagicBytes,
} from "./file-validation";

/**
 * Lector de formularios con archivos, con límites propios de cada ruta.
 *
 * Antes cada controlador llamaba `req.parts()` sin límites y guardaba en
 * memoria cada archivo completo (`toBuffer`) bajo los topes globales (25
 * archivos de 50 MB), y sólo DESPUÉS comprobaba cuántos eran, de qué tipo y
 * cuánto pesaban. Una sola petición podía retener más de un gigabyte, también
 * en el canal anónimo de soporte, y unas pocas tumbaban la API entera.
 *
 * Aquí todo se decide mientras llegan los bytes:
 *  - el tipo declarado se revisa antes de leer el archivo;
 *  - la firma del contenido se revisa con los primeros bytes;
 *  - el tamaño por archivo y el total de la petición se cortan en cuanto se
 *    pasan, sin acumular el resto;
 *  - los archivos de campos que la ruta no usa se descartan sin guardarlos
 *    (o se rechazan, si la ruta lo pide);
 *  - busboy recibe los mismos límites, así que tampoco él lee de más.
 */

/** Bytes que hacen falta para reconocer cualquiera de las firmas usadas. */
export const BYTES_FIRMA = 16;

interface FlujoArchivo extends AsyncIterable<Buffer> {
  truncated?: boolean;
  resume(): unknown;
}

interface ParteMultipart {
  type: "file" | "field";
  fieldname: string;
  filename?: string;
  mimetype?: string;
  value?: unknown;
  valueTruncated?: boolean;
  file?: FlujoArchivo;
}

export interface ArchivoLeido {
  fieldname: string;
  filename: string;
  mimetype: string;
  buffer: Buffer;
}

export interface MensajesLectura {
  demasiadosArchivos: string;
  tipoNoPermitido: (mimetype: string) => string;
  archivoGrande: (nombre: string, tope: number) => string;
  firmaInvalida: (nombre: string) => string;
  campoDesconocido: (campo: string) => string;
  campoLargo: string;
  demasiadosCampos: string;
  totalGrande: string;
  noEsFormulario: string;
  formularioRoto: string;
}

export interface ReglasLectura {
  /** Archivos aceptados por petición. */
  maxArchivos: number;
  /** Tope duro por archivo; cada tipo puede tener uno menor (`topePorTipo`). */
  maxBytesArchivo: number;
  /** Campos de texto por petición. */
  maxCampos: number;
  /** Tope de cada campo de texto, en bytes. */
  maxBytesCampo: number;
  /** Tope de la suma de todos los archivos. Sin valor: archivos × tope. */
  maxBytesTotales?: number;
  /** Nombres de campo de archivo que la ruta usa. Sin valor: cualquiera. */
  camposDeArchivo?: readonly string[];
  /** Qué hacer con un archivo en un campo que la ruta no usa. */
  archivoDesconocido?: "descartar" | "rechazar";
  /**
   * Tope según el tipo declarado. `null` rechaza el archivo antes de leer un
   * solo byte. Sin función: sólo rige `maxBytesArchivo`.
   */
  topePorTipo?: (mimetype: string, fieldname: string) => number | null;
  /** Firma del contenido con los primeros bytes (`false`: se rechaza). */
  firmaValida?: (cabecera: Buffer, mimetype: string) => boolean;
  /** Se llama antes de leer cada archivo aceptado (p. ej. un cupo por IP). */
  antesDeArchivo?: (mimetype: string) => void;
  mensajes?: Partial<MensajesLectura>;
}

const MB = 1024 * 1024;
const enMb = (bytes: number) =>
  `${Math.round((bytes / MB) * 10) / 10}`.replace(".", ",");

const MENSAJES_BASE: MensajesLectura = {
  demasiadosArchivos: "Se enviaron demasiados archivos.",
  tipoNoPermitido: (mime) =>
    `Tipo de archivo no permitido: ${mime || "desconocido"}.`,
  archivoGrande: (nombre, tope) =>
    nombre
      ? `El archivo ${nombre} supera el máximo de ${enMb(tope)} MB.`
      : `Uno de los archivos supera el tamaño máximo de ${enMb(tope)} MB.`,
  firmaInvalida: (nombre) =>
    `El archivo ${nombre} no coincide con el tipo declarado.`,
  campoDesconocido: (campo) => `Campo de archivo no esperado: ${campo}.`,
  campoLargo: "Uno de los campos del formulario es demasiado largo.",
  demasiadosCampos: "El formulario trae demasiados campos.",
  totalGrande: "Los archivos superan, en conjunto, el tamaño permitido.",
  noEsFormulario: "La petición debe enviarse como formulario con archivos.",
  formularioRoto: "El formulario llegó incompleto o mal formado.",
};

/** Traduce los errores del plugin y de busboy a respuestas 400 en español. */
function traducir(
  err: unknown,
  m: MensajesLectura,
  maxBytesArchivo: number,
): Error {
  if (err instanceof HttpException) return err;
  if (!(err instanceof Error)) return new Error(String(err));
  const code = (err as { code?: string }).code;
  switch (code) {
    case "FST_REQ_FILE_TOO_LARGE":
      return new BadRequestException(m.archivoGrande("", maxBytesArchivo));
    case "FST_FILES_LIMIT":
      return new BadRequestException(m.demasiadosArchivos);
    case "FST_FIELDS_LIMIT":
    case "FST_PARTS_LIMIT":
      return new BadRequestException(m.demasiadosCampos);
    case "FST_INVALID_MULTIPART_CONTENT_TYPE":
      return new BadRequestException(m.noEsFormulario);
    case "FST_PROTO_VIOLATION":
    case "FST_INVALID_JSON_FIELD_ERROR":
      return new BadRequestException(m.formularioRoto);
  }
  if (
    /multipart|boundary|unexpected end of form|malformed part header/i.test(
      err.message,
    )
  ) {
    return new BadRequestException(m.formularioRoto);
  }
  return err;
}

/**
 * Lee un formulario multipart aplicando las reglas de la ruta.
 *
 * Todo error de formato o de límites sale como 400 con un mensaje en
 * español; cualquier otro (p. ej. el cliente cortó la conexión) se relanza.
 */
export async function leerMultipart(
  req: FastifyRequest,
  reglas: ReglasLectura,
): Promise<{ campos: Record<string, string>; archivos: ArchivoLeido[] }> {
  const m: MensajesLectura = { ...MENSAJES_BASE, ...reglas.mensajes };
  const campos: Record<string, string> = {};
  const archivos: ArchivoLeido[] = [];
  const maxTotal =
    reglas.maxBytesTotales ?? reglas.maxArchivos * reglas.maxBytesArchivo;
  let total = 0;

  const leerArchivo = async (
    parte: ParteMultipart,
    tope: number,
  ): Promise<Buffer> => {
    const nombre = parte.filename || "sin nombre";
    const mime = parte.mimetype ?? "";
    const flujo = parte.file!;
    const trozos: Buffer[] = [];
    let largo = 0;
    let firmaRevisada = !reglas.firmaValida;
    for await (const trozo of flujo) {
      largo += trozo.length;
      total += trozo.length;
      if (largo > tope) {
        throw new BadRequestException(m.archivoGrande(nombre, tope));
      }
      if (total > maxTotal) throw new BadRequestException(m.totalGrande);
      trozos.push(trozo);
      if (!firmaRevisada && largo >= BYTES_FIRMA) {
        firmaRevisada = true;
        const cabecera = Buffer.concat(trozos, largo);
        if (!reglas.firmaValida!(cabecera, mime)) {
          throw new BadRequestException(m.firmaInvalida(nombre));
        }
      }
    }
    if (flujo.truncated) {
      throw new BadRequestException(m.archivoGrande(nombre, tope));
    }
    const buffer = Buffer.concat(trozos, largo);
    if (!firmaRevisada && !reglas.firmaValida!(buffer, mime)) {
      throw new BadRequestException(m.firmaInvalida(nombre));
    }
    return buffer;
  };

  try {
    const partes = req.parts({
      limits: {
        files: reglas.maxArchivos,
        // Un byte más que el tope: así busboy marca el exceso y no lo recorta
        // en silencio a un archivo "válido".
        fileSize: reglas.maxBytesArchivo + 1,
        fields: reglas.maxCampos,
        fieldSize: reglas.maxBytesCampo,
        parts: reglas.maxArchivos + reglas.maxCampos,
      },
    }) as AsyncIterable<ParteMultipart>;

    for await (const parte of partes) {
      if (parte.type !== "file") {
        if (parte.valueTruncated) throw new BadRequestException(m.campoLargo);
        if (typeof parte.value === "string") {
          campos[parte.fieldname] = parte.value;
        }
        continue;
      }

      if (
        reglas.camposDeArchivo &&
        !reglas.camposDeArchivo.includes(parte.fieldname)
      ) {
        if (reglas.archivoDesconocido === "rechazar") {
          throw new BadRequestException(m.campoDesconocido(parte.fieldname));
        }
        // Se deja correr sin guardarlo: busboy ya lo limita en tamaño.
        parte.file?.resume();
        continue;
      }
      if (archivos.length >= reglas.maxArchivos) {
        throw new BadRequestException(m.demasiadosArchivos);
      }
      const mime = parte.mimetype ?? "";
      const tope = reglas.topePorTipo
        ? reglas.topePorTipo(mime, parte.fieldname)
        : reglas.maxBytesArchivo;
      if (tope === null) throw new BadRequestException(m.tipoNoPermitido(mime));
      reglas.antesDeArchivo?.(mime);

      archivos.push({
        fieldname: parte.fieldname,
        filename: parte.filename ?? "",
        mimetype: mime,
        buffer: await leerArchivo(
          parte,
          Math.min(tope, reglas.maxBytesArchivo),
        ),
      });
    }
  } catch (err) {
    throw traducir(err, m, reglas.maxBytesArchivo);
  }

  return { campos, archivos };
}

/* ── Reglas compartidas ────────────────────────────────────────────────── */

const MAX_TOTAL_ANUNCIO = 200 * MB;

/**
 * Adjuntos de un anuncio (global o de una iglesia): hasta 20 archivos;
 * imágenes y PDF de 10 MB, videos de 50 MB, y no más de 200 MB en total por
 * anuncio. El tipo se revisa antes de leer y la firma con los primeros bytes.
 */
export function reglasDeAnuncio(): ReglasLectura {
  return {
    maxArchivos: MAX_FILES_PER_ANNOUNCEMENT,
    maxBytesArchivo: MAX_VIDEO_BYTES,
    maxBytesTotales: MAX_TOTAL_ANUNCIO,
    maxCampos: 10,
    maxBytesCampo: 64 * 1024,
    topePorTipo: (mime) => topeDeAnuncio(mime),
    firmaValida: (cabecera, mime) => verifyMagicBytes(cabecera, mime),
    mensajes: {
      demasiadosArchivos: `Máximo ${MAX_FILES_PER_ANNOUNCEMENT} archivos por anuncio.`,
      tipoNoPermitido: (mime) =>
        `Tipo de archivo no permitido: ${mime || "desconocido"}`,
      totalGrande: `Los archivos de un anuncio no pueden pasar de ${MAX_TOTAL_ANUNCIO / MB} MB en total.`,
    },
  };
}
