import { formatoDeImagen } from "./file-validation";

/**
 * Quita los metadatos de una imagen antes de publicarla.
 *
 * Las fotos de un teléfono traen EXIF con la posición GPS donde se tomaron
 * (muchas veces la casa de quien la sube), el modelo del aparato y la fecha.
 * Cloudinary guarda el original tal cual y la URL que devuelve la API sirve
 * ese original: cualquiera que la abriera podía leer las coordenadas.
 *
 * No se recodifica la imagen: se recorre su estructura y se copian sólo los
 * bloques que hacen falta para dibujarla. Así no se pierde calidad y no hace
 * falta ninguna dependencia nativa.
 *
 *  - JPEG: se descartan APP1 (EXIF y XMP), APP3–APP13 (IPTC, Photoshop),
 *    APP15, los comentarios, las imágenes secundarias (MPF) y lo que venga
 *    después del final de la imagen. Se conservan JFIF, el perfil de color
 *    (ICC) y el bloque Adobe, que cambian cómo se ven los colores. De todo el
 *    EXIF sólo se rescata la orientación, para que la foto no aparezca girada.
 *  - PNG: se descartan eXIf, tEXt, zTXt, iTXt y tIME, y lo que siga a IEND.
 *  - WebP: se descartan los bloques EXIF y XMP y se corrigen las banderas.
 *  - GIF y cualquier otro contenido se devuelven sin cambios.
 *
 * Una imagen cuya estructura no se puede recorrer lanza `ImagenIlegible`:
 * nunca se publica el original "por si acaso".
 */
export class ImagenIlegible extends Error {
  constructor(motivo: string) {
    super(`La imagen no se pudo procesar: ${motivo}`);
    this.name = "ImagenIlegible";
  }
}

export function limpiarMetadatosImagen(buffer: Buffer): Buffer {
  switch (formatoDeImagen(buffer)) {
    case "jpeg":
      return limpiarJpeg(buffer);
    case "png":
      return limpiarPng(buffer);
    case "webp":
      return limpiarWebp(buffer);
    default:
      return buffer;
  }
}

/* ── JPEG ───────────────────────────────────────────────────────────────── */

const SOI = 0xd8;
const EOI = 0xd9;
const SOS = 0xda;
const APP0 = 0xe0;
const APP1 = 0xe1;
const APP2 = 0xe2;
const APP14 = 0xee;
const COM = 0xfe;

const empiezaCon = (b: Buffer, inicio: number, txt: string) =>
  b.length >= inicio + txt.length &&
  b.toString("latin1", inicio, inicio + txt.length) === txt;

/** Decide si un segmento con longitud se copia a la imagen limpia. */
function conservarSegmento(marcador: number, datos: Buffer): boolean {
  if (marcador === COM) return false;
  if (marcador >= 0xe0 && marcador <= 0xef) {
    if (marcador === APP0) return empiezaCon(datos, 0, "JFIF\0");
    if (marcador === APP2) return empiezaCon(datos, 0, "ICC_PROFILE\0");
    if (marcador === APP14) return empiezaCon(datos, 0, "Adobe");
    return false;
  }
  return true;
}

/** Lee la orientación (etiqueta 0x0112) del primer IFD de un bloque TIFF. */
function orientacionExif(tiff: Buffer): number | null {
  if (tiff.length < 8) return null;
  const orden = tiff.toString("latin1", 0, 2);
  if (orden !== "II" && orden !== "MM") return null;
  const le = orden === "II";
  const u16 = (o: number) => (le ? tiff.readUInt16LE(o) : tiff.readUInt16BE(o));
  const u32 = (o: number) => (le ? tiff.readUInt32LE(o) : tiff.readUInt32BE(o));
  if (u16(2) !== 42) return null;
  const ifd = u32(4);
  if (ifd + 2 > tiff.length) return null;
  const entradas = u16(ifd);
  for (let k = 0; k < entradas; k++) {
    const e = ifd + 2 + k * 12;
    if (e + 12 > tiff.length) break;
    if (u16(e) !== 0x0112) continue;
    if (u16(e + 2) !== 3) return null; // debe ser SHORT
    const valor = u16(e + 8);
    return valor >= 1 && valor <= 8 ? valor : null;
  }
  return null;
}

/** Segmento APP1 mínimo con sólo la orientación (TIFF big-endian, un IFD). */
function exifSoloOrientacion(orientacion: number): Buffer {
  const tiff = Buffer.alloc(26);
  tiff.write("MM", 0, "latin1");
  tiff.writeUInt16BE(42, 2);
  tiff.writeUInt32BE(8, 4); // el IFD empieza justo después de la cabecera
  tiff.writeUInt16BE(1, 8); // una entrada
  tiff.writeUInt16BE(0x0112, 10); // Orientation
  tiff.writeUInt16BE(3, 12); // SHORT
  tiff.writeUInt32BE(1, 14); // un valor
  tiff.writeUInt16BE(orientacion, 18); // valor (alineado a la izquierda)
  tiff.writeUInt32BE(0, 22); // no hay más IFD
  const cuerpo = Buffer.concat([Buffer.from("Exif\0\0", "latin1"), tiff]);
  const cabecera = Buffer.from([0xff, APP1, 0, 0]);
  cabecera.writeUInt16BE(cuerpo.length + 2, 2);
  return Buffer.concat([cabecera, cuerpo]);
}

function limpiarJpeg(b: Buffer): Buffer {
  const segmentos: Array<{ marcador: number; bytes: Buffer }> = [];
  let orientacion: number | null = null;
  let i = 2; // después de SOI

  while (i < b.length) {
    if (b[i] !== 0xff) throw new ImagenIlegible("JPEG sin marcador");
    // Bytes de relleno 0xFF antes del marcador.
    while (i + 1 < b.length && b[i + 1] === 0xff) i++;
    if (i + 1 >= b.length) throw new ImagenIlegible("JPEG truncado");
    const marcador = b[i + 1];
    i += 2;

    if (marcador === EOI) break; // lo que siga (MPF, datos pegados) se descarta
    if (marcador === SOI) throw new ImagenIlegible("JPEG anidado");
    if ((marcador >= 0xd0 && marcador <= 0xd7) || marcador === 0x01) {
      segmentos.push({ marcador, bytes: Buffer.from([0xff, marcador]) });
      continue;
    }

    if (i + 2 > b.length) throw new ImagenIlegible("JPEG truncado");
    const largo = b.readUInt16BE(i);
    if (largo < 2 || i + largo > b.length) {
      throw new ImagenIlegible("segmento JPEG fuera de rango");
    }
    const datos = b.subarray(i + 2, i + largo);
    if (marcador === APP1 && empiezaCon(datos, 0, "Exif\0\0")) {
      orientacion ??= orientacionExif(datos.subarray(6));
    }
    if (conservarSegmento(marcador, datos)) {
      segmentos.push({ marcador, bytes: b.subarray(i - 2, i + largo) });
    }
    i += largo;

    if (marcador === SOS) {
      // Datos comprimidos hasta el siguiente marcador que no sea relleno
      // (FF 00) ni de reinicio (FF D0–D7).
      let j = i;
      while (j < b.length) {
        if (b[j] === 0xff && j + 1 < b.length) {
          const n = b[j + 1];
          if (n === 0x00 || (n >= 0xd0 && n <= 0xd7)) {
            j += 2;
            continue;
          }
          if (n === 0xff) {
            j += 1;
            continue;
          }
          break;
        }
        j++;
      }
      segmentos.push({ marcador: -1, bytes: b.subarray(i, j) });
      i = j;
    }
  }

  if (!segmentos.some((s) => s.marcador === SOS)) {
    throw new ImagenIlegible("JPEG sin datos de imagen");
  }

  const partes: Buffer[] = [Buffer.from([0xff, SOI])];
  let resto = segmentos;
  if (resto[0]?.marcador === APP0) {
    partes.push(resto[0].bytes);
    resto = resto.slice(1);
  }
  if (orientacion !== null && orientacion !== 1) {
    partes.push(exifSoloOrientacion(orientacion));
  }
  for (const s of resto) partes.push(s.bytes);
  // Un JPEG cortado al final (sin EOI) lo dibujan igual los navegadores; se
  // cierra siempre para que quede bien formado.
  partes.push(Buffer.from([0xff, EOI]));
  return Buffer.concat(partes);
}

/* ── PNG ────────────────────────────────────────────────────────────────── */

const PNG_DESCARTAR = new Set(["eXIf", "tEXt", "zTXt", "iTXt", "tIME"]);

function limpiarPng(b: Buffer): Buffer {
  const partes: Buffer[] = [b.subarray(0, 8)];
  let i = 8;
  let fin = false;
  while (i + 12 <= b.length) {
    const largo = b.readUInt32BE(i);
    const tipo = b.toString("latin1", i + 4, i + 8);
    const total = 12 + largo;
    if (largo > 0x7fffffff || i + total > b.length) {
      throw new ImagenIlegible("bloque PNG fuera de rango");
    }
    if (!PNG_DESCARTAR.has(tipo)) partes.push(b.subarray(i, i + total));
    i += total;
    if (tipo === "IEND") {
      fin = true;
      break; // lo que venga después se descarta
    }
  }
  if (!fin) throw new ImagenIlegible("PNG sin final");
  return Buffer.concat(partes);
}

/* ── WebP ───────────────────────────────────────────────────────────────── */

const WEBP_DESCARTAR = new Set(["EXIF", "XMP "]);
const VP8X_EXIF = 0x08;
const VP8X_XMP = 0x04;

function limpiarWebp(b: Buffer): Buffer {
  if (b.length < 12) throw new ImagenIlegible("WebP truncado");
  const finRiff = Math.min(b.length, 8 + b.readUInt32LE(4));
  const bloques: Buffer[] = [];
  let i = 12;
  while (i + 8 <= finRiff) {
    const tipo = b.toString("latin1", i, i + 4);
    const largo = b.readUInt32LE(i + 4);
    const total = 8 + largo + (largo % 2);
    if (i + 8 + largo > finRiff) {
      throw new ImagenIlegible("bloque WebP fuera de rango");
    }
    if (!WEBP_DESCARTAR.has(tipo)) {
      let bloque = b.subarray(i, Math.min(i + total, finRiff));
      if (tipo === "VP8X" && largo >= 1) {
        bloque = Buffer.from(bloque);
        bloque[8] &= ~(VP8X_EXIF | VP8X_XMP) & 0xff;
      }
      bloques.push(bloque);
    }
    i += total;
  }
  if (bloques.length === 0) throw new ImagenIlegible("WebP vacío");
  const cuerpo = Buffer.concat(bloques);
  const cabecera = Buffer.alloc(12);
  cabecera.write("RIFF", 0, "latin1");
  cabecera.writeUInt32LE(4 + cuerpo.length, 4);
  cabecera.write("WEBP", 8, "latin1");
  return Buffer.concat([cabecera, cuerpo]);
}
