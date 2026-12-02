import { v2 as cloudinary } from "cloudinary";

/**
 * Archivos del chat (fotos, audios, documentos), ya cifrados en el teléfono.
 *
 * Se guardan en Cloudinary como archivo crudo (`raw`) con entrega
 * `authenticated`: Cloudinary nunca los interpreta, transforma ni muestra
 * como imagen o video, y sin la firma de la URL no se pueden abrir. La URL
 * firmada no vence porque viaja dentro del mensaje cifrado y el teléfono la
 * descarga cuando la persona abre el adjunto (incluso días después, o tras
 * restaurar un respaldo) con un GET simple, sin token. El nombre de cada
 * archivo lo pone el servidor (un uuid al azar): no se puede adivinar.
 */

/** Tope por archivo (lo que la app deja adjuntar, más el sobre del cifrado). */
export const MAX_ARCHIVO_CHAT = 25 * 1024 * 1024;
/** Cuota por persona en 24 horas. */
export const CUOTA_DIARIA_CHAT = 300 * 1024 * 1024;
export const MAX_ARCHIVOS_DIA_CHAT = 200;
/** Lo cifrado lleva al menos la etiqueta de AES-GCM (16 bytes). */
export const MIN_ARCHIVO_CHAT = 17;
/** Archivos más viejos que esto se borran de la nube. */
export const DIAS_RETENCION_CHAT = 365;

const CARPETA = "chat-cifrado";

export function publicIdDeArchivo(id: string) {
  return `${CARPETA}/${id}`;
}

/** URL de descarga firmada (no vence; sin la firma, Cloudinary responde 401). */
export function urlFirmadaDelChat(publicId: string): string {
  return cloudinary.url(publicId, {
    resource_type: "raw",
    type: "authenticated",
    sign_url: true,
    secure: true,
    urlAnalytics: false,
  });
}

/** Firmas de formatos conocidos (inicio del archivo). */
const FIRMAS: Array<[number, number[]]> = [
  [0, [0xff, 0xd8, 0xff]], // JPEG
  [0, [0x89, 0x50, 0x4e, 0x47]], // PNG
  [0, [0x47, 0x49, 0x46, 0x38]], // GIF
  [0, [0x25, 0x50, 0x44, 0x46]], // %PDF
  [0, [0x50, 0x4b, 0x03, 0x04]], // ZIP, DOCX, APK
  [0, [0x52, 0x49, 0x46, 0x46]], // RIFF (WEBP, WAV, AVI)
  [0, [0x49, 0x44, 0x33]], // MP3 con ID3
  [0, [0x4f, 0x67, 0x67, 0x53]], // OGG
  [0, [0x1a, 0x45, 0xdf, 0xa3]], // MKV, WEBM
  [0, [0x7f, 0x45, 0x4c, 0x46]], // ELF
  [4, [0x66, 0x74, 0x79, 0x70]], // MP4, MOV, HEIC ("ftyp")
];

const TEXTO = ["<svg", "<?xm", "<!do", "<htm", "<scr", "{\\rt"];

/**
 * ¿Parece un archivo sin cifrar? Lo cifrado se ve como bytes al azar: que
 * empiece justo con una de estas firmas (de 3 o 4 bytes) pasa más o menos una
 * vez cada varios millones de archivos.
 * Así nadie usa el chat para alojar fotos, videos o páginas a la vista.
 */
export function pareceArchivoSinCifrar(datos: Buffer): boolean {
  for (const [desde, firma] of FIRMAS) {
    if (datos.length < desde + firma.length) continue;
    if (firma.every((b, i) => datos[desde + i] === b)) return true;
  }
  // Se saltan espacios y la marca BOM de UTF-8 (EF BB BF) del comienzo.
  let i = 0;
  while (
    i < datos.length &&
    i < 64 &&
    [0x09, 0x0a, 0x0d, 0x20, 0xef, 0xbb, 0xbf].includes(datos[i])
  )
    i++;
  const inicio = datos
    .subarray(i, i + 16)
    .toString("latin1")
    .toLowerCase();
  return TEXTO.some((t) => inicio.startsWith(t));
}
