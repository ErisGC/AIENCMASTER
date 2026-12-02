import {
  BadRequestException,
  Injectable,
  Logger,
  OnModuleInit,
} from "@nestjs/common";
import {
  UploadApiErrorResponse,
  UploadApiOptions,
  UploadApiResponse,
  v2 as cloudinary,
} from "cloudinary";

import type { CloudinaryUploadResult } from "../../common/types";
import {
  formatoDeImagen,
  type TipoSubida,
} from "../../common/validation/file-validation";
import {
  ImagenIlegible,
  limpiarMetadatosImagen,
} from "../../common/validation/image-metadata";

/** Default folder used when no folder is specified. */
const DEFAULT_FOLDER = "misc";

/**
 * Carpetas cuyo contenido es opaco (cifrado en el teléfono): nunca se toca ni
 * se interpreta. Quien sube ahí debería pasar `{ tipo: "crudo" }`; esto es la
 * red de seguridad mientras tanto.
 */
const CARPETAS_OPACAS = new Set(["chat-cifrado"]);

/**
 * Cómo se entrega cada tipo en Cloudinary.
 *
 * Antes todo se subía con `resource_type: "auto"` y sin lista de formatos:
 * Cloudinary clasificaba el archivo por su contenido real, así que un SVG con
 * código, un ejecutable o un video declarados como foto o audio se guardaban
 * y se servían tal cual desde la cuenta de la organización. Con el tipo
 * explícito y los formatos permitidos, Cloudinary mismo rechaza lo que no
 * corresponde, además de la comprobación de firma que ya hace la API.
 */
const ENTREGA: Record<
  TipoSubida,
  Pick<UploadApiOptions, "resource_type" | "allowed_formats">
> = {
  imagen: {
    resource_type: "image",
    allowed_formats: ["jpg", "png", "webp", "gif"],
  },
  // Cloudinary guarda los PDF como imagen (así genera la vista previa).
  pdf: { resource_type: "image", allowed_formats: ["pdf"] },
  video: {
    resource_type: "video",
    allowed_formats: ["mp4", "webm", "mov", "m4v"],
  },
  // Cloudinary guarda el audio como `video`. No se fija lista de formatos
  // porque los nombres que reporta varían (m4a/mp4, ogg/opus); el tipo
  // `video` ya rechaza imágenes, SVG, PDF, HTML y archivos que no son media.
  audio: { resource_type: "video" },
  crudo: { resource_type: "raw" },
};

export interface OpcionesSubida {
  /** Tipo ya validado del archivo. Sin valor: se deduce del contenido. */
  tipo?: TipoSubida;
}

/** Variantes con transformación que la API entrega firmadas. */
export type VarianteFirmada = "vistaPreviaPdf" | "descarga";

@Injectable()
export class CloudinaryService implements OnModuleInit {
  private readonly logger = new Logger(CloudinaryService.name);

  onModuleInit() {
    const cloudName = process.env.CLOUDINARY_CLOUD_NAME;
    const apiKey = process.env.CLOUDINARY_API_KEY;
    const apiSecret = process.env.CLOUDINARY_API_SECRET;

    if (!cloudName || !apiKey || !apiSecret) {
      this.logger.warn(
        "Cloudinary credentials are incomplete — uploads will fail at runtime.",
      );
    }

    cloudinary.config({
      cloud_name: cloudName,
      api_key: apiKey,
      api_secret: apiSecret,
    });
  }

  /** Upload a buffer to the default "announcements" folder. */
  upload(
    buffer: Buffer,
    opciones?: OpcionesSubida,
  ): Promise<CloudinaryUploadResult> {
    return this.uploadToFolder(buffer, "announcements", opciones);
  }

  /**
   * Opciones de subida y bytes finales para un archivo.
   *
   * Las fotos (JPEG, PNG, WebP) se suben SIN metadatos: el EXIF de un teléfono
   * trae la posición GPS donde se tomó la foto, y el original queda público.
   * Exportado como estático para poder probarlo sin red.
   */
  static prepararSubida(
    buffer: Buffer,
    folder: string,
    opciones?: OpcionesSubida,
  ): { datos: Buffer; params: UploadApiOptions } {
    const safeFolder = folder?.trim() || DEFAULT_FOLDER;
    const base: UploadApiOptions = {
      folder: safeFolder,
      access_mode: "public",
    };

    if (CARPETAS_OPACAS.has(safeFolder) && !opciones?.tipo) {
      return { datos: buffer, params: { ...base, resource_type: "auto" } };
    }

    let tipo = opciones?.tipo;
    // Quien no declara el tipo (módulos que aún no lo pasan): si el contenido
    // es una imagen, se trata como imagen; si no, se deja como estaba.
    if (!tipo && formatoDeImagen(buffer)) tipo = "imagen";
    if (!tipo) {
      return { datos: buffer, params: { ...base, resource_type: "auto" } };
    }

    let datos = buffer;
    if (tipo === "imagen") {
      try {
        datos = limpiarMetadatosImagen(buffer);
      } catch (err) {
        if (err instanceof ImagenIlegible) {
          throw new BadRequestException(
            "La imagen no se pudo procesar. Prueba con otra foto.",
          );
        }
        throw err;
      }
    }
    return { datos, params: { ...base, ...ENTREGA[tipo] } };
  }

  /** Upload a buffer to a specific Cloudinary folder. */
  uploadToFolder(
    buffer: Buffer,
    folder: string,
    opciones?: OpcionesSubida,
  ): Promise<CloudinaryUploadResult> {
    let preparado: { datos: Buffer; params: UploadApiOptions };
    try {
      preparado = CloudinaryService.prepararSubida(buffer, folder, opciones);
    } catch (err) {
      return Promise.reject(err as Error);
    }

    return new Promise<CloudinaryUploadResult>((resolve, reject) => {
      cloudinary.uploader
        .upload_stream(
          preparado.params,
          (
            error: UploadApiErrorResponse | undefined,
            result: UploadApiResponse | undefined,
          ) => {
            if (error) {
              reject(CloudinaryService.errorDeSubida(error));
            } else if (result) {
              resolve({
                public_id: result.public_id,
                secure_url: result.secure_url,
                resource_type: result.resource_type,
                format: result.format,
                original_filename: result.original_filename,
                bytes: result.bytes,
              });
            } else {
              reject(new Error("Cloudinary upload returned no result"));
            }
          },
        )
        .end(preparado.datos);
    });
  }

  /**
   * Un archivo que Cloudinary rechaza por su formato (400) es un error de
   * quien lo sube, no del servidor: se responde 400 en vez de 500.
   */
  static errorDeSubida(error: UploadApiErrorResponse): Error {
    if (error.http_code === 400) {
      return new BadRequestException(
        "El archivo no tiene un formato permitido.",
      );
    }
    const message =
      typeof error.message === "string" && error.message.length > 0
        ? error.message
        : "Cloudinary upload failed";
    return new Error(message);
  }

  /**
   * Traduce el `resource_type` guardado al que acepta el borrado.
   *
   * Cloudinary clasifica los audios como `video`, y borrar con el tipo
   * equivocado no falla: simplemente no borra nada. Por eso el tipo con el que
   * se subió el archivo se guarda en la base de datos y se usa al eliminarlo.
   * Cualquier valor desconocido cae a `image`, que es el tipo por defecto.
   */
  static resourceTypeFor(
    raw: string | null | undefined,
  ): "image" | "video" | "raw" {
    if (raw === "video" || raw === "raw") return raw;
    return "image";
  }

  /* ── Variantes firmadas ──────────────────────────────────────────────── */

  /**
   * URL firmada de una variante con transformación.
   *
   * Con "Strict transformations" activado en la consola de Cloudinary, sólo
   * se sirven transformaciones firmadas o marcadas como permitidas: nadie
   * puede pedir miles de variantes (w_1, w_2…) y agotar los créditos de la
   * cuenta. La firma la hace la API, con su secreto; las variantes son una
   * lista cerrada. Devuelve null si no hay credenciales.
   */
  static urlFirmada(
    publicId: string,
    resourceType: string | null | undefined,
    variante: VarianteFirmada,
    formato?: string | null,
  ): string | null {
    if (!publicId || !cloudinary.config().api_secret) return null;
    try {
      // Las mismas cadenas que hoy arma la web, para reutilizar las variantes
      // que Cloudinary ya generó en vez de crear otras.
      if (variante === "vistaPreviaPdf") {
        return cloudinary.url(publicId, {
          resource_type: "image",
          secure: true,
          sign_url: true,
          urlAnalytics: false,
          format: "jpg",
          raw_transformation: "pg_1,w_640,q_auto,f_jpg",
        });
      }
      return cloudinary.url(publicId, {
        resource_type: CloudinaryService.resourceTypeFor(resourceType),
        secure: true,
        sign_url: true,
        urlAnalytics: false,
        raw_transformation: "fl_attachment",
        ...(formato ? { format: formato } : {}),
      });
    } catch {
      return null;
    }
  }

  /* ── Documentos privados ─────────────────────────────────────────────── */

  /**
   * Sube un documento privado: archivo crudo con entrega `authenticated`.
   * Sin una URL firmada no se puede abrir (Cloudinary responde 401).
   *
   * Ojo: el `secure_url` que devuelve Cloudinary para estos archivos ya viene
   * firmado y no vence. Por eso no se devuelve ni se guarda: solo el
   * `public_id`, y las descargas se hacen con enlaces que expiran.
   */
  uploadPrivateDocument(
    buffer: Buffer,
    publicId: string,
  ): Promise<{ publicId: string; bytes: number }> {
    return new Promise((resolve, reject) => {
      cloudinary.uploader
        .upload_stream(
          {
            resource_type: "raw",
            type: "authenticated",
            public_id: publicId,
            overwrite: false,
          },
          (
            error: UploadApiErrorResponse | undefined,
            result: UploadApiResponse | undefined,
          ) => {
            if (error) {
              reject(
                new Error(
                  typeof error.message === "string" && error.message
                    ? error.message
                    : "Cloudinary upload failed",
                ),
              );
            } else if (result) {
              resolve({ publicId: result.public_id, bytes: result.bytes });
            } else {
              reject(new Error("Cloudinary upload returned no result"));
            }
          },
        )
        .end(buffer);
    });
  }

  /** Enlace temporal para descargar un documento privado. */
  privateDownloadUrl(
    publicId: string,
    ttlSeconds = 300,
  ): { url: string; expiresAt: Date } {
    const expiresAtSeconds = Math.floor(Date.now() / 1000) + ttlSeconds;
    const url = cloudinary.utils.private_download_url(publicId, "", {
      resource_type: "raw",
      type: "authenticated",
      expires_at: expiresAtSeconds,
    });
    return { url, expiresAt: new Date(expiresAtSeconds * 1000) };
  }

  /**
   * Borra un documento privado. `invalidate` purga también las copias en la
   * red de distribución: sin él, un archivo borrado se seguía sirviendo desde
   * la caché durante días.
   */
  async deletePrivateDocument(publicId: string): Promise<void> {
    try {
      await cloudinary.uploader.destroy(publicId, {
        resource_type: "raw",
        type: "authenticated",
        invalidate: true,
      });
    } catch (error) {
      this.logger.warn(
        `Failed to delete private document ${publicId}: ${String(error)}`,
      );
    }
  }

  /**
   * Borra un archivo público con el tipo con el que se guardó, y purga la
   * caché de la red de distribución (`invalidate`).
   */
  async delete(
    publicId: string,
    resourceType: "image" | "video" | "raw" = "image",
  ): Promise<void> {
    try {
      await cloudinary.uploader.destroy(publicId, {
        resource_type: resourceType,
        invalidate: true,
      });
    } catch (error) {
      this.logger.warn(
        `Failed to delete Cloudinary resource ${publicId}: ${String(error)}`,
      );
    }
  }
}
