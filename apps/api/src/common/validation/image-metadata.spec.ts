import { ImagenIlegible, limpiarMetadatosImagen } from "./image-metadata";

/**
 * Las fotos de teléfono traen EXIF con la posición GPS. Cloudinary guardaba el
 * original tal cual y la URL pública lo servía: cualquiera podía leer dónde se
 * tomó la foto (muchas veces, la casa de quien la subió).
 */

const b = (...partes: Array<number[] | string | Buffer>) =>
  Buffer.concat(
    partes.map((p) =>
      typeof p === "string"
        ? Buffer.from(p, "latin1")
        : Buffer.isBuffer(p)
          ? p
          : Buffer.from(p),
    ),
  );

/** Segmento JPEG con marcador y longitud correcta. */
const seg = (marcador: number, datos: Buffer) => {
  const cab = Buffer.from([0xff, marcador, 0, 0]);
  cab.writeUInt16BE(datos.length + 2, 2);
  return Buffer.concat([cab, datos]);
};

/** EXIF little-endian con orientación y un texto que hace de "GPS". */
function exifConGps(orientacion: number) {
  const tiff = Buffer.alloc(64);
  tiff.write("II", 0, "latin1");
  tiff.writeUInt16LE(42, 2);
  tiff.writeUInt32LE(8, 4);
  tiff.writeUInt16LE(2, 8); // dos entradas
  // Orientation
  tiff.writeUInt16LE(0x0112, 10);
  tiff.writeUInt16LE(3, 12);
  tiff.writeUInt32LE(1, 14);
  tiff.writeUInt16LE(orientacion, 18);
  // Puntero al IFD de GPS
  tiff.writeUInt16LE(0x8825, 22);
  tiff.writeUInt16LE(4, 24);
  tiff.writeUInt32LE(1, 26);
  tiff.writeUInt32LE(40, 30);
  tiff.write("GPS-SECRETO-10.4736", 40, "latin1");
  return b("Exif\0\0", tiff);
}

const SOS_DATOS = [0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56, 0x78];

function jpegDePrueba(orientacion: number | null) {
  return b(
    [0xff, 0xd8],
    seg(0xe0, b("JFIF\0", [1, 1, 0, 0, 1, 0, 1, 0, 0])),
    orientacion === null ? Buffer.alloc(0) : seg(0xe1, exifConGps(orientacion)),
    seg(0xe1, b("http://ns.adobe.com/xap/1.0/\0<x:xmpmeta>GPS</x:xmpmeta>")),
    seg(0xe2, b("ICC_PROFILE\0", [1, 1, 9, 9, 9])),
    seg(0xed, b("Photoshop 3.0\0", "8BIM IPTC ciudad")),
    seg(0xfe, b("comentario secreto")),
    seg(0xdb, Buffer.from([0x00, 0x01, 0x02])),
    seg(0xc0, Buffer.from([8, 0, 1, 0, 1, 1, 1, 0x11, 0])),
    seg(0xc4, Buffer.from([0x00, 0x01, 0x02])),
    seg(0xda, Buffer.from([1, 1, 0, 0, 0x3f, 0])),
    SOS_DATOS,
    [0xff, 0xd9],
    "<html>pegado al final</html>",
    [0xff, 0xd8],
    seg(0xe1, exifConGps(1)),
  );
}

const contiene = (buf: Buffer, txt: string) =>
  buf.includes(Buffer.from(txt, "latin1"));

describe("limpiarMetadatosImagen — JPEG", () => {
  it("quita EXIF (GPS), XMP, IPTC, comentarios y lo pegado al final", () => {
    const limpia = limpiarMetadatosImagen(jpegDePrueba(6));
    expect(contiene(limpia, "GPS-SECRETO")).toBe(false);
    expect(contiene(limpia, "xmpmeta")).toBe(false);
    expect(contiene(limpia, "Photoshop")).toBe(false);
    expect(contiene(limpia, "comentario")).toBe(false);
    expect(contiene(limpia, "<html>")).toBe(false);
    // Termina en el fin de imagen: la segunda imagen pegada no viaja.
    expect(limpia.subarray(-2).equals(Buffer.from([0xff, 0xd9]))).toBe(true);
    expect(limpia.indexOf(Buffer.from([0xff, 0xd8]), 2)).toBe(-1);
  });

  it("conserva intactos los datos de la imagen y el perfil de color", () => {
    const original = jpegDePrueba(6);
    const limpia = limpiarMetadatosImagen(original);
    for (const marcador of [0xdb, 0xc0, 0xc4, 0xda]) {
      const i = original.indexOf(Buffer.from([0xff, marcador]));
      const largo = original.readUInt16BE(i + 2);
      expect(limpia.includes(original.subarray(i, i + 2 + largo))).toBe(true);
    }
    expect(limpia.includes(Buffer.from(SOS_DATOS))).toBe(true);
    expect(contiene(limpia, "ICC_PROFILE")).toBe(true);
    expect(
      limpia.subarray(0, 4).equals(Buffer.from([0xff, 0xd8, 0xff, 0xe0])),
    ).toBe(true);
  });

  it("conserva sólo la orientación, para que la foto no salga girada", () => {
    const limpia = limpiarMetadatosImagen(jpegDePrueba(6));
    const app1 = Buffer.from([0xff, 0xe1, 0x00, 0x22]);
    const i = limpia.indexOf(app1);
    expect(i).toBeGreaterThan(0);
    const tiff = limpia.subarray(i + 4 + 6, i + 4 + 6 + 26);
    expect(tiff.toString("latin1", 0, 2)).toBe("MM");
    expect(tiff.readUInt16BE(8)).toBe(1); // una sola entrada
    expect(tiff.readUInt16BE(10)).toBe(0x0112);
    expect(tiff.readUInt16BE(18)).toBe(6);
    // Va justo después de JFIF.
    expect(i).toBe(2 + 2 + 16);
  });

  it("sin orientación (o normal) no agrega EXIF alguno", () => {
    for (const o of [null, 1]) {
      const limpia = limpiarMetadatosImagen(jpegDePrueba(o));
      expect(contiene(limpia, "Exif")).toBe(false);
    }
  });

  it("rechaza un JPEG con un segmento fuera de rango", () => {
    const roto = b([0xff, 0xd8, 0xff, 0xe1, 0x7f, 0xff], "corto");
    expect(() => limpiarMetadatosImagen(roto)).toThrow(ImagenIlegible);
  });

  it("rechaza un JPEG sin datos de imagen", () => {
    const sinImagen = b([0xff, 0xd8], seg(0xe1, exifConGps(6)), [0xff, 0xd9]);
    expect(() => limpiarMetadatosImagen(sinImagen)).toThrow(ImagenIlegible);
  });

  it("cierra un JPEG al que le falta el final", () => {
    const original = jpegDePrueba(null);
    const corte = original.indexOf(Buffer.from([0xff, 0xd9]));
    const limpia = limpiarMetadatosImagen(original.subarray(0, corte));
    expect(limpia.subarray(-2).equals(Buffer.from([0xff, 0xd9]))).toBe(true);
  });
});

/* ── PNG ── */

const chunk = (tipo: string, datos: Buffer) => {
  const largo = Buffer.alloc(4);
  largo.writeUInt32BE(datos.length);
  return b(largo, tipo, datos, [0, 0, 0, 0]);
};
const FIRMA_PNG = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

describe("limpiarMetadatosImagen — PNG", () => {
  it("quita eXIf, textos y fecha, y lo que sigue a IEND", () => {
    const ihdr = chunk("IHDR", Buffer.alloc(13, 1));
    const idat = chunk("IDAT", Buffer.from([9, 8, 7, 6]));
    const iend = chunk("IEND", Buffer.alloc(0));
    const png = b(
      FIRMA_PNG,
      ihdr,
      chunk("tEXt", b("Location\0Valledupar")),
      chunk("eXIf", exifConGps(6).subarray(6)),
      chunk("iTXt", b("XML:com.adobe.xmp\0GPS")),
      chunk("tIME", Buffer.alloc(7)),
      idat,
      iend,
      "<script>",
    );
    const limpia = limpiarMetadatosImagen(png);
    expect(limpia.equals(b(FIRMA_PNG, ihdr, idat, iend))).toBe(true);
  });

  it("rechaza un PNG sin final", () => {
    const png = b(FIRMA_PNG, chunk("IHDR", Buffer.alloc(13)));
    expect(() => limpiarMetadatosImagen(png)).toThrow(ImagenIlegible);
  });
});

/* ── WebP ── */

const bloqueWebp = (tipo: string, datos: Buffer) => {
  const largo = Buffer.alloc(4);
  largo.writeUInt32LE(datos.length);
  return b(tipo, largo, datos, datos.length % 2 ? [0] : []);
};
const riff = (cuerpo: Buffer) => {
  const cab = Buffer.alloc(12);
  cab.write("RIFF", 0, "latin1");
  cab.writeUInt32LE(4 + cuerpo.length, 4);
  cab.write("WEBP", 8, "latin1");
  return Buffer.concat([cab, cuerpo]);
};

describe("limpiarMetadatosImagen — WebP", () => {
  it("quita EXIF y XMP y apaga sus banderas, conservando el perfil", () => {
    const vp8x = Buffer.alloc(10);
    vp8x[0] = 0x20 | 0x08 | 0x04; // ICC + EXIF + XMP
    const iccp = bloqueWebp("ICCP", Buffer.from([1, 2, 3]));
    const vp8 = bloqueWebp("VP8 ", Buffer.from([5, 5, 5, 5]));
    const webp = riff(
      b(
        bloqueWebp("VP8X", vp8x),
        iccp,
        vp8,
        bloqueWebp("EXIF", exifConGps(6).subarray(6)),
        bloqueWebp("XMP ", b("<x:xmpmeta>GPS</x:xmpmeta>")),
      ),
    );
    const limpia = limpiarMetadatosImagen(webp);
    expect(contiene(limpia, "GPS")).toBe(false);
    expect(contiene(limpia, "EXIF")).toBe(false);
    const flags = limpia[12 + 8];
    expect(flags).toBe(0x20);
    expect(limpia.readUInt32LE(4)).toBe(limpia.length - 8);
    expect(limpia.includes(iccp)).toBe(true);
    expect(limpia.includes(vp8)).toBe(true);
  });
});

describe("limpiarMetadatosImagen — otros", () => {
  it("devuelve sin cambios lo que no es JPEG, PNG ni WebP", () => {
    const gif = Buffer.from("GIF89a....", "latin1");
    expect(limpiarMetadatosImagen(gif)).toBe(gif);
    const pdf = Buffer.from("%PDF-1.4", "latin1");
    expect(limpiarMetadatosImagen(pdf)).toBe(pdf);
  });
});
