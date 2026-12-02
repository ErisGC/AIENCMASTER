import { ForbiddenException, NotFoundException } from "@nestjs/common";
import { Test } from "@nestjs/testing";
import { getRepositoryToken } from "@nestjs/typeorm";

import { AdminAccount } from "../admin-security/admin-account.entity";
import { AdminRole } from "../admin-security/enums/admin-role.enum";
import { CloudinaryService } from "../cloudinary/cloudinary.service";
import {
  SupportAuthorKind,
  SupportConversation,
  SupportConversationStatus,
} from "./support-conversation.entity";
import { SupportMessage, SupportSenderKind } from "./support-message.entity";
import { hashGuestToken } from "./support-crypto";
import { SupportService } from "./support.service";

/**
 * Los archivos de soporte nunca se borraban: un abuso bloqueado seguía
 * publicado en la cuenta de Cloudinary de la organización. Y todo se subía
 * con `resource_type: auto`, así que Cloudinary guardaba cualquier contenido.
 */
describe("SupportService — archivos", () => {
  let service: SupportService;
  const CONV = "11111111-1111-4111-8111-111111111111";

  const root = { id: "root-1", role: AdminRole.ROOT } as AdminAccount;
  const admin = {
    id: "admin-1",
    role: AdminRole.ADMIN,
    displayName: "Tesorero",
  } as AdminAccount;

  const convRepo = {
    findOne: jest.fn(),
    find: jest.fn(),
    save: jest.fn((c: unknown) => Promise.resolve(c)),
    create: jest.fn((c: unknown) => c),
  };
  const msgRepo = {
    find: jest.fn(),
    save: jest.fn((m: unknown) =>
      Promise.resolve({ ...(m as object), createdAt: new Date() }),
    ),
    create: jest.fn((m: unknown) => m),
    createQueryBuilder: jest.fn(),
  };
  const cloudinary = {
    uploadToFolder: jest.fn(),
    delete: jest.fn().mockResolvedValue(undefined),
  };

  const conversacion = (over: Partial<SupportConversation> = {}) =>
    ({
      id: CONV,
      authorKind: SupportAuthorKind.GUEST,
      authorName: "Visitante",
      guestTokenHash: hashGuestToken("token-bueno"),
      status: SupportConversationStatus.OPEN,
      lastMessageAt: new Date(),
      ...over,
    }) as SupportConversation;

  beforeAll(() => {
    process.env.ADMIN_SESSION_SECRET ??= "secreto-de-prueba-para-soporte";
  });

  beforeEach(async () => {
    jest.clearAllMocks();
    const module = await Test.createTestingModule({
      providers: [
        SupportService,
        {
          provide: getRepositoryToken(SupportConversation),
          useValue: convRepo,
        },
        { provide: getRepositoryToken(SupportMessage), useValue: msgRepo },
        { provide: CloudinaryService, useValue: cloudinary },
      ],
    }).compile();
    service = module.get(SupportService);
  });

  it("al bloquear a un visitante se borran de Cloudinary sus archivos", async () => {
    convRepo.findOne.mockResolvedValue(conversacion());
    const mensaje = {
      id: "m1",
      senderKind: SupportSenderKind.AUTHOR,
      attachments: [
        { publicId: "support/a", resourceType: "image", kind: "image" },
        { publicId: "support/b", resourceType: "video", kind: "audio" },
      ],
    };
    msgRepo.find.mockResolvedValue([mensaje]);

    await service.setStatus(root, CONV, SupportConversationStatus.BLOCKED);

    expect(msgRepo.find).toHaveBeenCalledWith({
      where: { conversationId: CONV, senderKind: SupportSenderKind.AUTHOR },
    });
    expect(cloudinary.delete).toHaveBeenCalledWith("support/a", "image");
    expect(cloudinary.delete).toHaveBeenCalledWith("support/b", "video");
    expect(mensaje.attachments).toEqual([]);
    expect(msgRepo.save).toHaveBeenCalledWith(mensaje);
  });

  it("cerrar una conversación no borra nada", async () => {
    convRepo.findOne.mockResolvedValue(conversacion());
    await service.setStatus(root, CONV, SupportConversationStatus.CLOSED);
    expect(msgRepo.find).not.toHaveBeenCalled();
    expect(cloudinary.delete).not.toHaveBeenCalled();
  });

  it("bloquear la conversación de un administrador no borra sus archivos", async () => {
    convRepo.findOne.mockResolvedValue(
      conversacion({ authorKind: SupportAuthorKind.ADMIN }),
    );
    await service.setStatus(root, CONV, SupportConversationStatus.BLOCKED);
    expect(cloudinary.delete).not.toHaveBeenCalled();
  });

  it("solo el principal puede bloquear", async () => {
    await expect(
      service.setStatus(admin, CONV, SupportConversationStatus.BLOCKED),
    ).rejects.toBeInstanceOf(ForbiddenException);
  });

  it("sube fotos como imagen y notas de voz como audio (nunca 'auto')", async () => {
    convRepo.findOne.mockResolvedValue(null);
    cloudinary.uploadToFolder.mockResolvedValue({
      public_id: "support/x",
      secure_url: "https://res.cloudinary.com/x",
      resource_type: "image",
      bytes: 10,
    });
    await service.adminStart(admin, {
      subject: "",
      body: "Hola",
      files: [
        { filename: "a.png", mimetype: "image/png", buffer: Buffer.alloc(4) },
        { filename: "b.webm", mimetype: "audio/webm", buffer: Buffer.alloc(4) },
      ],
    });
    expect(cloudinary.uploadToFolder).toHaveBeenNthCalledWith(
      1,
      expect.any(Buffer),
      "support",
      { tipo: "imagen" },
    );
    expect(cloudinary.uploadToFolder).toHaveBeenNthCalledWith(
      2,
      expect.any(Buffer),
      "support",
      { tipo: "audio" },
    );
  });

  it("si falla una subida, borra las que ya habían subido", async () => {
    convRepo.findOne.mockResolvedValue(null);
    cloudinary.uploadToFolder
      .mockResolvedValueOnce({
        public_id: "support/ok",
        secure_url: "https://res.cloudinary.com/ok",
        resource_type: "image",
        bytes: 10,
      })
      .mockRejectedValueOnce(new Error("caída"));
    await expect(
      service.adminStart(admin, {
        subject: "",
        body: "Hola",
        files: [
          { filename: "a.png", mimetype: "image/png", buffer: Buffer.alloc(4) },
          { filename: "b.png", mimetype: "image/png", buffer: Buffer.alloc(4) },
        ],
      }),
    ).rejects.toThrow("caída");
    expect(cloudinary.delete).toHaveBeenCalledWith("support/ok", "image");
  });

  describe("assertGuestCanReply (antes de leer el cuerpo)", () => {
    it("rechaza un hilo inexistente", async () => {
      convRepo.findOne.mockResolvedValue(null);
      await expect(
        service.assertGuestCanReply(CONV, null),
      ).rejects.toBeInstanceOf(NotFoundException);
    });

    it("rechaza el hilo de un administrador", async () => {
      convRepo.findOne.mockResolvedValue(
        conversacion({ authorKind: SupportAuthorKind.ADMIN }),
      );
      await expect(
        service.assertGuestCanReply(CONV, null),
      ).rejects.toBeInstanceOf(ForbiddenException);
    });

    it("rechaza un hilo bloqueado", async () => {
      convRepo.findOne.mockResolvedValue(
        conversacion({ status: SupportConversationStatus.BLOCKED }),
      );
      await expect(
        service.assertGuestCanReply(CONV, null),
      ).rejects.toBeInstanceOf(ForbiddenException);
    });

    it("con token en la cabecera, exige que sea el del hilo", async () => {
      convRepo.findOne.mockResolvedValue(conversacion());
      await expect(
        service.assertGuestCanReply(CONV, "token-ajeno"),
      ).rejects.toBeInstanceOf(ForbiddenException);
      await expect(
        service.assertGuestCanReply(CONV, "token-bueno"),
      ).resolves.toBeUndefined();
    });

    it("sin token deja pasar un hilo abierto de visitante", async () => {
      convRepo.findOne.mockResolvedValue(conversacion());
      await expect(
        service.assertGuestCanReply(CONV, null),
      ).resolves.toBeUndefined();
    });
  });
});
