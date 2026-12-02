import { BadRequestException } from "@nestjs/common";
import { v2 as cloudinary } from "cloudinary";

import { CloudinaryService } from "./cloudinary.service";

/**
 * Regresión de fuga de almacenamiento: Cloudinary archiva los audios como
 * `video`, y borrar con el tipo equivocado NO falla — simplemente no borra
 * nada. Por eso el tipo con el que se subió cada archivo se guarda en la base
 * de datos y debe usarse al eliminarlo.
 *
 * Cuando los adjuntos de los anuncios se borraban sin pasar el tipo, cada
 * anuncio con video eliminado dejaba el archivo huérfano en Cloudinary para
 * siempre, consumiendo cuota.
 */
describe("CloudinaryService.resourceTypeFor", () => {
  it("conserva los tipos que Cloudinary acepta al borrar", () => {
    expect(CloudinaryService.resourceTypeFor("video")).toBe("video");
    expect(CloudinaryService.resourceTypeFor("raw")).toBe("raw");
    expect(CloudinaryService.resourceTypeFor("image")).toBe("image");
  });

  it("un audio guardado como video se borra como video", () => {
    // Es el caso de los estudios: se suben como audio y Cloudinary los
    // clasifica como `video`.
    expect(CloudinaryService.resourceTypeFor("video")).toBe("video");
  });

  it("cae a imagen ante valores desconocidos o ausentes", () => {
    expect(CloudinaryService.resourceTypeFor(null)).toBe("image");
    expect(CloudinaryService.resourceTypeFor(undefined)).toBe("image");
    expect(CloudinaryService.resourceTypeFor("")).toBe("image");
    expect(CloudinaryService.resourceTypeFor("cualquier-cosa")).toBe("image");
  });
});

/**
 * Antes todo se subía con `resource_type: "auto"`, sin lista de formatos y
 * con los metadatos intactos: Cloudinary publicaba cualquier contenido según
 * lo que de verdad era, y las fotos conservaban la ubicación GPS.
 */
describe("CloudinaryService.prepararSubida", () => {
  /** JPEG mínimo con un EXIF que contiene un texto de "GPS". */
  const jpegConGps = () => {
    const exif = Buffer.concat([
      Buffer.from([0x45, 0x78, 0x69, 0x66, 0, 0]), // Exif
      Buffer.from([0x49, 0x49, 0x2a, 0, 8, 0, 0, 0, 0, 0]),
      Buffer.from("GPS-SECRETO", "latin1"),
    ]);
    const app1 = Buffer.from([0xff, 0xe1, 0, 0]);
    app1.writeUInt16BE(exif.length + 2, 2);
    return Buffer.concat([
      Buffer.from([0xff, 0xd8]),
      app1,
      exif,
      Buffer.from([0xff, 0xda, 0x00, 0x08, 1, 1, 0, 0, 0x3f, 0]),
      Buffer.from([0x11, 0x22, 0x33]),
      Buffer.from([0xff, 0xd9]),
    ]);
  };

  it("una foto se sube como imagen, con formatos cerrados y sin metadatos", () => {
    const { datos, params } = CloudinaryService.prepararSubida(
      jpegConGps(),
      "church-directors",
      { tipo: "imagen" },
    );
    expect(params).toMatchObject({
      resource_type: "image",
      allowed_formats: ["jpg", "png", "webp", "gif"],
      folder: "church-directors",
      access_mode: "public",
    });
    expect(datos.includes(Buffer.from("GPS-SECRETO", "latin1"))).toBe(false);
    expect(datos.includes(Buffer.from([0x11, 0x22, 0x33]))).toBe(true);
  });

  it("sin tipo declarado, una foto se reconoce por su contenido", () => {
    const { datos, params } = CloudinaryService.prepararSubida(
      jpegConGps(),
      "members",
    );
    expect(params.resource_type).toBe("image");
    expect(datos.includes(Buffer.from("GPS-SECRETO", "latin1"))).toBe(false);
  });

  it("audio, video y PDF van con su tipo, nunca 'auto'", () => {
    const b = Buffer.from("x");
    expect(
      CloudinaryService.prepararSubida(b, "support", { tipo: "audio" }).params
        .resource_type,
    ).toBe("video");
    expect(
      CloudinaryService.prepararSubida(b, "announcements", { tipo: "video" })
        .params,
    ).toMatchObject({
      resource_type: "video",
      allowed_formats: ["mp4", "webm", "mov", "m4v"],
    });
    expect(
      CloudinaryService.prepararSubida(b, "announcements", { tipo: "pdf" })
        .params,
    ).toMatchObject({ resource_type: "image", allowed_formats: ["pdf"] });
  });

  it("los archivos cifrados del chat no se tocan", () => {
    // Bytes cifrados que por azar empiezan como un JPEG.
    const cifrado = Buffer.concat([
      Buffer.from([0xff, 0xd8, 0xff]),
      Buffer.alloc(64, 7),
    ]);
    const { datos, params } = CloudinaryService.prepararSubida(
      cifrado,
      "chat-cifrado",
    );
    expect(datos).toBe(cifrado);
    expect(params.resource_type).toBe("auto");
  });

  it("una imagen que no se puede recorrer se rechaza con 400, nunca se publica", () => {
    const rota = Buffer.from([0xff, 0xd8, 0xff, 0xe1, 0x7f, 0xff, 1, 2]);
    expect(() =>
      CloudinaryService.prepararSubida(rota, "support", { tipo: "imagen" }),
    ).toThrow(BadRequestException);
  });

  it("un rechazo de formato de Cloudinary es un 400, no un 500", () => {
    expect(
      CloudinaryService.errorDeSubida({
        http_code: 400,
        message: "Image format not allowed",
        name: "Error",
      }),
    ).toBeInstanceOf(BadRequestException);
    expect(
      CloudinaryService.errorDeSubida({
        http_code: 500,
        message: "caída",
        name: "Error",
      }),
    ).not.toBeInstanceOf(BadRequestException);
  });
});

describe("CloudinaryService — borrado y enlaces firmados", () => {
  afterEach(() => jest.restoreAllMocks());

  it("al borrar purga también la caché de la red de distribución", async () => {
    const destroy = jest
      .spyOn(cloudinary.uploader, "destroy")
      .mockResolvedValue({ result: "ok" });
    const service = new CloudinaryService();
    await service.delete("anuncios/x", "video");
    await service.deletePrivateDocument("informes/y.pdf");
    expect(destroy).toHaveBeenCalledWith("anuncios/x", {
      resource_type: "video",
      invalidate: true,
    });
    expect(destroy).toHaveBeenCalledWith("informes/y.pdf", {
      resource_type: "raw",
      type: "authenticated",
      invalidate: true,
    });
  });

  it("firma las variantes con transformación (válidas con Strict transformations)", () => {
    cloudinary.config({
      cloud_name: "demo",
      api_key: "1234",
      api_secret: "secreto",
    });
    const vista = CloudinaryService.urlFirmada(
      "announcements/doc",
      "image",
      "vistaPreviaPdf",
    );
    expect(vista).toMatch(
      /^https:\/\/res\.cloudinary\.com\/demo\/image\/upload\/s--[A-Za-z0-9_-]{8}--\/pg_1,w_640,q_auto,f_jpg\/.*announcements\/doc\.jpg$/,
    );
    const descarga = CloudinaryService.urlFirmada(
      "announcements/video",
      "video",
      "descarga",
      "mp4",
    );
    expect(descarga).toMatch(
      /\/video\/upload\/s--[A-Za-z0-9_-]{8}--\/fl_attachment\/.*announcements\/video\.mp4$/,
    );
  });

  it("sin secreto no inventa enlaces", () => {
    cloudinary.config({ api_secret: "" });
    expect(CloudinaryService.urlFirmada("a/b", "image", "descarga")).toBeNull();
  });
});
