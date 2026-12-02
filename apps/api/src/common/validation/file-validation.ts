import { BadRequestException } from "@nestjs/common";

/**
 * Topes por tipo que aplica la aplicación. Cada ruta pasa además sus propios
 * límites al lector de multipart (ver multipart-reader.ts), así que ningún
 * archivo se acumula en memoria por encima de lo que esa ruta admite.
 */
export const MAX_IMAGE_BYTES = 10 * 1024 * 1024; // 10 MB
export const MAX_VIDEO_BYTES = 50 * 1024 * 1024; // 50 MB
// Cloudinary guarda los PDF como imagen, y su plan gratuito no admite imágenes
// de más de 10 MB: por encima la subida fallaba allá con un error genérico.
export const MAX_PDF_BYTES = 10 * 1024 * 1024; // 10 MB
// Estudios en audio: tope prudente que cabe en el límite global de multipart
// (50 MB) y no satura la RAM del servidor. Para archivos más grandes se debe
// migrar a subida directa firmada a Cloudinary (ver church-studies.service).
export const MAX_AUDIO_BYTES = 25 * 1024 * 1024; // 25 MB
export const MAX_FILES_PER_ANNOUNCEMENT = 20;

const ALLOWED_AUDIO_MIMES = new Set([
  "audio/mpeg",
  "audio/mp3",
  "audio/mp4",
  "audio/aac",
  "audio/m4a",
  "audio/x-m4a",
  "audio/ogg",
  "audio/wav",
  "audio/x-wav",
  "audio/webm",
]);

const ALLOWED_IMAGE_MIMES = new Set([
  "image/jpeg",
  "image/jpg",
  "image/png",
  "image/webp",
  "image/gif",
]);

const ALLOWED_VIDEO_MIMES = new Set([
  "video/mp4",
  "video/webm",
  "video/quicktime",
]);

const ALLOWED_PDF_MIMES = new Set(["application/pdf"]);

/**
 * Firmas de contenido para comprobar que el archivo es lo que dice ser.
 *
 * Cada firma puede tener varios tramos con su posición, porque no todos los
 * formatos se identifican con los primeros bytes: WEBP es un contenedor RIFF y
 * su marca propia está en la posición 8. Comprobar sólo "RIFF" dejaba pasar
 * cualquier otro contenedor RIFF (un WAV o un AVI) declarado como imagen.
 */
type Firma = Array<{ offset: number; bytes: number[] }>;

const texto = (s: string) => [...s].map((c) => c.charCodeAt(0));

/** "ftyp" en la posición 4: contenedores MP4, MOV, M4A, 3GP. */
const FTYP: Firma = [{ offset: 4, bytes: texto("ftyp") }];
/** Cabecera EBML: WebM y Matroska. */
const EBML: Firma = [{ offset: 0, bytes: [0x1a, 0x45, 0xdf, 0xa3] }];

/**
 * Archivos QuickTime antiguos no traen la caja "ftyp": empiezan directamente
 * por otra caja. Se aceptan las de primer nivel que se ven en la práctica.
 */
const QUICKTIME_ANTIGUO: Firma[] = ["moov", "mdat", "wide", "free", "skip"].map(
  (caja) => [{ offset: 4, bytes: texto(caja) }],
);

const MAGIC_BYTES: Array<{ mime: string; segments: Firma }> = [
  { mime: "image/jpeg", segments: [{ offset: 0, bytes: [0xff, 0xd8, 0xff] }] },
  {
    mime: "image/png",
    segments: [{ offset: 0, bytes: [0x89, 0x50, 0x4e, 0x47] }],
  },
  {
    mime: "image/gif",
    segments: [{ offset: 0, bytes: [0x47, 0x49, 0x46, 0x38] }],
  },
  {
    mime: "image/webp",
    segments: [
      { offset: 0, bytes: [0x52, 0x49, 0x46, 0x46] }, // "RIFF"
      { offset: 8, bytes: [0x57, 0x45, 0x42, 0x50] }, // "WEBP"
    ],
  },
  {
    mime: "application/pdf",
    segments: [{ offset: 0, bytes: [0x25, 0x50, 0x44, 0x46] }], // "%PDF"
  },
  // Antes los videos se aceptaban por el tipo declarado, sin mirar el
  // contenido: un SVG o cualquier otro archivo declarado como video/mp4 pasaba
  // y Cloudinary lo clasificaba según lo que de verdad era.
  { mime: "video/mp4", segments: FTYP },
  { mime: "video/quicktime", segments: FTYP },
  ...QUICKTIME_ANTIGUO.map((segments) => ({
    mime: "video/quicktime",
    segments,
  })),
  { mime: "video/webm", segments: EBML },
];

function coincide(buffer: Buffer, firma: Firma): boolean {
  return firma.every((seg) =>
    seg.bytes.every((byte, i) => buffer[seg.offset + i] === byte),
  );
}

type Kind = "image" | "video" | "pdf";

function detectKind(mimetype: string): Kind | null {
  if (ALLOWED_IMAGE_MIMES.has(mimetype)) return "image";
  if (ALLOWED_VIDEO_MIMES.has(mimetype)) return "video";
  if (ALLOWED_PDF_MIMES.has(mimetype)) return "pdf";
  return null;
}

/**
 * Comprueba que el contenido corresponde al tipo declarado.
 *
 * Falla cerrado: un tipo sin firma conocida se rechaza. Antes devolvía
 * verdadero ("que Cloudinary lo resuelva"), y Cloudinary no lo resolvía: con
 * `resource_type: auto` guardaba el archivo según su contenido real.
 */
export function verifyMagicBytes(buffer: Buffer, mimetype: string): boolean {
  const mime = mimetype === "image/jpg" ? "image/jpeg" : mimetype;
  const matches = MAGIC_BYTES.filter((m) => m.mime === mime);
  if (matches.length === 0) return false;
  return matches.some((m) => coincide(buffer, m.segments));
}

/* ── Familias de contenido ─────────────────────────────────────────────── */

export type FormatoImagen = "jpeg" | "png" | "gif" | "webp";

/** Formato de imagen según los primeros bytes, o null si no es una imagen. */
export function formatoDeImagen(buffer: Buffer): FormatoImagen | null {
  if (coincide(buffer, [{ offset: 0, bytes: [0xff, 0xd8, 0xff] }]))
    return "jpeg";
  if (
    coincide(buffer, [
      { offset: 0, bytes: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] },
    ])
  )
    return "png";
  if (coincide(buffer, [{ offset: 0, bytes: texto("GIF8") }])) return "gif";
  if (
    coincide(buffer, [
      { offset: 0, bytes: texto("RIFF") },
      { offset: 8, bytes: texto("WEBP") },
    ])
  )
    return "webp";
  return null;
}

/**
 * Si los primeros bytes son de un contenedor de audio conocido.
 *
 * Se compara por familia, no por formato exacto: el portal etiqueta toda nota
 * de voz como `audio/webm` aunque Safari la grabe en MP4.
 */
export function pareceAudio(buffer: Buffer): boolean {
  if (buffer.length < 4) return false;
  if (coincide(buffer, [{ offset: 0, bytes: texto("ID3") }])) return true;
  // Sincronía de trama MPEG (MP3) o ADTS (AAC). No choca con JPEG (FF D8).
  if (buffer[0] === 0xff && (buffer[1] & 0xe0) === 0xe0) return true;
  if (coincide(buffer, [{ offset: 0, bytes: texto("OggS") }])) return true;
  if (
    coincide(buffer, [
      { offset: 0, bytes: texto("RIFF") },
      { offset: 8, bytes: texto("WAVE") },
    ])
  )
    return true;
  return coincide(buffer, FTYP) || coincide(buffer, EBML);
}

/** Tipo de entrega en Cloudinary según el tipo (ya validado) del archivo. */
export type TipoSubida = "imagen" | "video" | "audio" | "pdf" | "crudo";

export function tipoSubidaPara(mimetype: string): TipoSubida | null {
  if (ALLOWED_IMAGE_MIMES.has(mimetype)) return "imagen";
  if (ALLOWED_VIDEO_MIMES.has(mimetype)) return "video";
  if (ALLOWED_PDF_MIMES.has(mimetype)) return "pdf";
  if (ALLOWED_AUDIO_MIMES.has(mimetype)) return "audio";
  return null;
}

/** Tope por archivo de un anuncio según su tipo declarado (null: no se acepta). */
export function topeDeAnuncio(mimetype: string): number | null {
  switch (detectKind(mimetype)) {
    case "image":
      return MAX_IMAGE_BYTES;
    case "video":
      return MAX_VIDEO_BYTES;
    case "pdf":
      return MAX_PDF_BYTES;
    default:
      return null;
  }
}

export function esImagenPermitida(mimetype: string): boolean {
  return ALLOWED_IMAGE_MIMES.has(mimetype);
}

export function esAudioPermitido(mimetype: string): boolean {
  return ALLOWED_AUDIO_MIMES.has(mimetype);
}

export interface ValidatableFile {
  filename: string;
  mimetype: string;
  buffer: Buffer;
}

/**
 * Validate an uploaded file:
 * - MIME must be in an allow-list
 * - Size must not exceed the per-kind limit
 * - Magic bytes must match the declared mime (where applicable)
 */
export function validateUploadedFile(file: ValidatableFile): void {
  const kind = detectKind(file.mimetype);
  if (!kind) {
    throw new BadRequestException(
      `Tipo de archivo no permitido: ${file.mimetype}`,
    );
  }

  const size = file.buffer.byteLength;
  if (kind === "image" && size > MAX_IMAGE_BYTES) {
    throw new BadRequestException(
      `La imagen ${file.filename} excede el tamaño máximo (10 MB).`,
    );
  }
  if (kind === "video" && size > MAX_VIDEO_BYTES) {
    throw new BadRequestException(
      `El video ${file.filename} excede el tamaño máximo (50 MB).`,
    );
  }
  if (kind === "pdf" && size > MAX_PDF_BYTES) {
    throw new BadRequestException(
      `El PDF ${file.filename} excede el tamaño máximo (10 MB).`,
    );
  }

  if (!verifyMagicBytes(file.buffer, file.mimetype)) {
    throw new BadRequestException(
      `El archivo ${file.filename} no coincide con el tipo declarado.`,
    );
  }
}

export function validateUploadedFiles(files: ValidatableFile[]): void {
  if (files.length > MAX_FILES_PER_ANNOUNCEMENT) {
    throw new BadRequestException(
      `Máximo ${MAX_FILES_PER_ANNOUNCEMENT} archivos por anuncio.`,
    );
  }
  for (const f of files) {
    validateUploadedFile(f);
  }
}

/** For church studies: only audio files are allowed, up to 25 MB. */
export function validateStudyAudio(file: ValidatableFile): void {
  if (!ALLOWED_AUDIO_MIMES.has(file.mimetype)) {
    throw new BadRequestException(
      `Solo se permiten archivos de audio para los estudios (recibido: ${file.mimetype}).`,
    );
  }
  if (file.buffer.byteLength > MAX_AUDIO_BYTES) {
    throw new BadRequestException(
      `El audio ${file.filename} excede el tamaño máximo (25 MB).`,
    );
  }
  // Antes sólo se miraba el tipo declarado: un video, un PDF o un SVG
  // declarados como audio se publicaban igual.
  if (!pareceAudio(file.buffer)) {
    throw new BadRequestException(
      `El archivo ${file.filename} no parece un audio válido.`,
    );
  }
}

/* ── Documentos de informes ─────────────────────────────────────────────── */

/**
 * Tope por documento. Es el máximo que admite el plan gratuito de Cloudinary
 * para archivos crudos, que es como se guardan estos documentos.
 */
export const MAX_REPORT_DOCUMENT_BYTES = 10 * 1024 * 1024; // 10 MB
export const MAX_REPORT_DOCUMENTS_PER_UPLOAD = 5;
export const MAX_REPORT_DOCUMENTS_PER_REPORT = 10;

export type ReportDocumentKind = "pdf" | "image" | "word" | "excel";

const OLE = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
const ZIP = [0x50, 0x4b, 0x03, 0x04];

const REPORT_DOCUMENT_TYPES: Record<
  string,
  {
    mime: string;
    kind: ReportDocumentKind;
    segments: Array<{ offset: number; bytes: number[] }>;
    /** Texto que debe aparecer dentro del archivo (formatos ZIP de Office). */
    contiene?: string;
  }
> = {
  pdf: {
    mime: "application/pdf",
    kind: "pdf",
    segments: [{ offset: 0, bytes: [0x25, 0x50, 0x44, 0x46] }],
  },
  jpg: {
    mime: "image/jpeg",
    kind: "image",
    segments: [{ offset: 0, bytes: [0xff, 0xd8, 0xff] }],
  },
  png: {
    mime: "image/png",
    kind: "image",
    segments: [{ offset: 0, bytes: [0x89, 0x50, 0x4e, 0x47] }],
  },
  webp: {
    mime: "image/webp",
    kind: "image",
    segments: [
      { offset: 0, bytes: [0x52, 0x49, 0x46, 0x46] },
      { offset: 8, bytes: [0x57, 0x45, 0x42, 0x50] },
    ],
  },
  docx: {
    mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    kind: "word",
    segments: [{ offset: 0, bytes: ZIP }],
    contiene: "word/",
  },
  xlsx: {
    mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    kind: "excel",
    segments: [{ offset: 0, bytes: ZIP }],
    contiene: "xl/",
  },
  doc: {
    mime: "application/msword",
    kind: "word",
    segments: [{ offset: 0, bytes: OLE }],
  },
  xls: {
    mime: "application/vnd.ms-excel",
    kind: "excel",
    segments: [{ offset: 0, bytes: OLE }],
  },
};

/** Tipos genéricos que mandan algunos navegadores cuando no reconocen el archivo. */
const MIME_GENERICOS = new Set([
  "",
  "application/octet-stream",
  "binary/octet-stream",
  "application/x-download",
]);

export interface ValidatedReportDocument {
  extension: string;
  mimeType: string;
  kind: ReportDocumentKind;
}

/**
 * Valida un documento de informe: PDF, imagen JPG, PNG o WEBP, Word o Excel,
 * de hasta 10 MB.
 *
 * El tipo se decide por la extensión y se confirma con el contenido real del
 * archivo. El tipo que declara el cliente solo se usa para rechazar
 * contradicciones: hay navegadores que no reconocen los formatos de Office y
 * los mandan como genéricos, y eso no debe impedir la subida.
 */
export function validateReportDocument(
  file: ValidatableFile,
): ValidatedReportDocument {
  const nombre = (file.filename ?? "").trim();
  const punto = nombre.lastIndexOf(".");
  let ext = punto >= 0 ? nombre.slice(punto + 1).toLowerCase() : "";
  if (ext === "jpeg") ext = "jpg";

  const spec = REPORT_DOCUMENT_TYPES[ext];
  if (!spec) {
    throw new BadRequestException(
      `No se acepta "${nombre || "el archivo"}". Se permiten PDF, imágenes JPG, PNG o WEBP, Word y Excel.`,
    );
  }

  const declarado = (file.mimetype ?? "").toLowerCase();
  const coincide =
    declarado === spec.mime ||
    (spec.mime === "image/jpeg" && declarado === "image/jpg");
  if (!coincide && !MIME_GENERICOS.has(declarado)) {
    throw new BadRequestException(
      `El archivo ${nombre} no coincide con el tipo declarado.`,
    );
  }

  const size = file.buffer.byteLength;
  if (size === 0) {
    throw new BadRequestException(`El archivo ${nombre} está vacío.`);
  }
  if (size > MAX_REPORT_DOCUMENT_BYTES) {
    throw new BadRequestException(
      `El archivo ${nombre} supera el tamaño máximo de 10 MB.`,
    );
  }

  const firmaOk = spec.segments.every((seg) =>
    seg.bytes.every((byte, i) => file.buffer[seg.offset + i] === byte),
  );
  const contenidoOk =
    !spec.contiene ||
    file.buffer.includes(Buffer.from(spec.contiene, "latin1"));
  if (!firmaOk || !contenidoOk) {
    throw new BadRequestException(
      `El contenido de ${nombre} no corresponde a un archivo ${ext.toUpperCase()} válido.`,
    );
  }

  return { extension: ext, mimeType: spec.mime, kind: spec.kind };
}

/** For churches: only images are allowed for main/cover. */
export function validateChurchImage(file: ValidatableFile): void {
  const kind = detectKind(file.mimetype);
  if (kind !== "image") {
    throw new BadRequestException(
      `Solo se permiten imágenes para las iglesias (recibido: ${file.mimetype}).`,
    );
  }
  if (file.buffer.byteLength > MAX_IMAGE_BYTES) {
    throw new BadRequestException(
      `La imagen ${file.filename} excede el tamaño máximo (10 MB).`,
    );
  }
  if (!verifyMagicBytes(file.buffer, file.mimetype)) {
    throw new BadRequestException(
      `El archivo ${file.filename} no coincide con el tipo declarado.`,
    );
  }
}

/** Foto de perfil o de una publicación del modo feligrés. */
export function validateMemberImage(file: ValidatableFile): void {
  if (detectKind(file.mimetype) !== "image") {
    throw new BadRequestException(
      "Solo se pueden subir fotos (JPG, PNG o WebP).",
    );
  }
  if (file.buffer.byteLength > MAX_IMAGE_BYTES) {
    throw new BadRequestException("Cada foto puede pesar hasta 10 MB.");
  }
  if (!verifyMagicBytes(file.buffer, file.mimetype)) {
    throw new BadRequestException("Ese archivo no parece una foto válida.");
  }
}
