import { BadRequestException } from "@nestjs/common";

import {
  pareceAudio,
  tipoSubidaPara,
  validateChurchImage,
  validateStudyAudio,
  validateUploadedFile,
  verifyMagicBytes,
  type ValidatableFile,
} from "./file-validation";

/**
 * Regresión: la comprobación de contenido de WEBP sólo miraba "RIFF", que es
 * la marca del contenedor, no del formato. Cualquier otro contenedor RIFF —un
 * WAV o un AVI— declarado como `image/webp` pasaba el filtro, que era
 * justamente lo que la comprobación pretendía evitar.
 */
describe("validateChurchImage — firmas de contenido", () => {
  const archivo = (mimetype: string, bytes: number[]): ValidatableFile => ({
    filename: "prueba",
    mimetype,
    buffer: Buffer.from(bytes),
  });

  const RIFF = [0x52, 0x49, 0x46, 0x46];
  const TAMANO = [0x00, 0x00, 0x00, 0x00];
  const WEBP = [0x57, 0x45, 0x42, 0x50];
  const WAVE = [0x57, 0x41, 0x56, 0x45];

  it("acepta un webp de verdad", () => {
    expect(() =>
      validateChurchImage(
        archivo("image/webp", [...RIFF, ...TAMANO, ...WEBP, 0x00]),
      ),
    ).not.toThrow();
  });

  it("rechaza un WAV disfrazado de webp", () => {
    expect(() =>
      validateChurchImage(
        archivo("image/webp", [...RIFF, ...TAMANO, ...WAVE, 0x00]),
      ),
    ).toThrow(BadRequestException);
  });

  it("rechaza un archivo que ni siquiera es RIFF", () => {
    expect(() =>
      validateChurchImage(archivo("image/webp", [0x00, 0x01, 0x02, 0x03])),
    ).toThrow(BadRequestException);
  });

  it("sigue aceptando los formatos de siempre", () => {
    expect(() =>
      validateChurchImage(archivo("image/png", [0x89, 0x50, 0x4e, 0x47, 0x0d])),
    ).not.toThrow();
    expect(() =>
      validateChurchImage(archivo("image/jpeg", [0xff, 0xd8, 0xff, 0xe0])),
    ).not.toThrow();
  });

  it("rechaza un ejecutable renombrado a png", () => {
    // "MZ" — cabecera de un ejecutable de Windows.
    expect(() =>
      validateChurchImage(archivo("image/png", [0x4d, 0x5a, 0x90, 0x00])),
    ).toThrow(BadRequestException);
  });
});

/**
 * Regresión: los videos se aceptaban por el tipo declarado, el audio de los
 * estudios también, y un tipo sin firma conocida pasaba ("que Cloudinary lo
 * resuelva"). Cloudinary, con `resource_type: auto`, guardaba el contenido
 * real: un SVG con código declarado como video quedaba publicado.
 */
describe("firmas de video y audio", () => {
  const archivo = (mimetype: string, buffer: Buffer): ValidatableFile => ({
    filename: "prueba",
    mimetype,
    buffer,
  });
  const MP4 = Buffer.concat([
    Buffer.from([0, 0, 0, 0x18]),
    Buffer.from("ftypisom", "latin1"),
  ]);
  const MOV_ANTIGUO = Buffer.concat([
    Buffer.from([0, 0, 0, 0x08]),
    Buffer.from("wide", "latin1"),
  ]);
  const WEBM = Buffer.from([0x1a, 0x45, 0xdf, 0xa3, 0x01, 0x00]);
  const SVG = Buffer.from("<svg><script>alert(1)</script></svg>", "latin1");
  const MP3_ID3 = Buffer.from("ID3\x04\x00\x00\x00\x00", "latin1");
  const MP3_TRAMA = Buffer.from([0xff, 0xfb, 0x90, 0x64]);
  const OGG = Buffer.from("OggS\x00\x02\x00\x00", "latin1");
  const WAV = Buffer.from("RIFF\x24\x00\x00\x00WAVEfmt ", "latin1");
  const JPG = Buffer.from([0xff, 0xd8, 0xff, 0xe0]);

  it("acepta videos reales", () => {
    expect(() => validateUploadedFile(archivo("video/mp4", MP4))).not.toThrow();
    expect(() =>
      validateUploadedFile(archivo("video/quicktime", MP4)),
    ).not.toThrow();
    expect(() =>
      validateUploadedFile(archivo("video/quicktime", MOV_ANTIGUO)),
    ).not.toThrow();
    expect(() =>
      validateUploadedFile(archivo("video/webm", WEBM)),
    ).not.toThrow();
  });

  it("rechaza un SVG o un ejecutable declarado como video", () => {
    expect(() => validateUploadedFile(archivo("video/mp4", SVG))).toThrow(
      BadRequestException,
    );
    expect(() =>
      validateUploadedFile(archivo("video/webm", Buffer.from("MZ\x90\x00"))),
    ).toThrow(BadRequestException);
  });

  it("un tipo sin firma conocida falla cerrado", () => {
    expect(verifyMagicBytes(SVG, "image/svg+xml")).toBe(false);
    expect(verifyMagicBytes(MP4, "video/x-msvideo")).toBe(false);
  });

  it("el audio de un estudio debe ser audio de verdad", () => {
    for (const [mime, buf] of [
      ["audio/mpeg", MP3_ID3],
      ["audio/mpeg", MP3_TRAMA],
      ["audio/ogg", OGG],
      ["audio/wav", WAV],
      ["audio/mp4", MP4],
      ["audio/webm", WEBM],
    ] as const) {
      expect(() => validateStudyAudio(archivo(mime, buf))).not.toThrow();
    }
    expect(() => validateStudyAudio(archivo("audio/mpeg", SVG))).toThrow(
      BadRequestException,
    );
    expect(() => validateStudyAudio(archivo("audio/mpeg", JPG))).toThrow(
      BadRequestException,
    );
  });

  it("una imagen no se confunde con audio", () => {
    expect(pareceAudio(JPG)).toBe(false);
    expect(pareceAudio(Buffer.from([0x89, 0x50, 0x4e, 0x47]))).toBe(false);
  });

  it("asigna el tipo de entrega en Cloudinary según el tipo validado", () => {
    expect(tipoSubidaPara("image/png")).toBe("imagen");
    expect(tipoSubidaPara("video/mp4")).toBe("video");
    expect(tipoSubidaPara("application/pdf")).toBe("pdf");
    expect(tipoSubidaPara("audio/webm")).toBe("audio");
    expect(tipoSubidaPara("image/svg+xml")).toBeNull();
  });
});
