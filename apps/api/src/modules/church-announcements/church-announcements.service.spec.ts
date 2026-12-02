import { Test } from "@nestjs/testing";
import { getRepositoryToken } from "@nestjs/typeorm";
import { DataSource } from "typeorm";

import { Church } from "../churches/church.entity";
import { CloudinaryService } from "../cloudinary/cloudinary.service";
import { ChurchAnnouncementAttachment } from "./church-announcement-attachment.entity";
import { ChurchAnnouncement } from "./church-announcement.entity";
import { ChurchAnnouncementsService } from "./church-announcements.service";

/**
 * Regresión: si fallaba el guardado de un anuncio de iglesia, lo ya subido se
 * borraba con el tipo por defecto ("image"); un video o un PDF no se borraba
 * (Cloudinary no falla, simplemente no borra) y quedaba huérfano.
 */
describe("ChurchAnnouncementsService — subidas", () => {
  let service: ChurchAnnouncementsService;
  const IGLESIA = "11111111-1111-4111-8111-111111111111";
  const cloudinary = { uploadToFolder: jest.fn(), delete: jest.fn() };
  const dataSource = { transaction: jest.fn() };

  beforeEach(async () => {
    jest.clearAllMocks();
    const module = await Test.createTestingModule({
      providers: [
        ChurchAnnouncementsService,
        { provide: getRepositoryToken(ChurchAnnouncement), useValue: {} },
        {
          provide: getRepositoryToken(ChurchAnnouncementAttachment),
          useValue: { create: (x: unknown) => x },
        },
        {
          provide: getRepositoryToken(Church),
          useValue: { findOne: jest.fn().mockResolvedValue({ id: IGLESIA }) },
        },
        { provide: CloudinaryService, useValue: cloudinary },
        { provide: DataSource, useValue: dataSource },
      ],
    }).compile();
    service = module.get(ChurchAnnouncementsService);
  });

  const archivos = [
    { filename: "v.mp4", mimetype: "video/mp4", buffer: Buffer.alloc(4) },
    { filename: "f.png", mimetype: "image/png", buffer: Buffer.alloc(4) },
  ];

  it("sube cada archivo con su tipo y, si falla el guardado, los borra con ese tipo", async () => {
    cloudinary.uploadToFolder
      .mockResolvedValueOnce({
        public_id: "church-announcements/v",
        secure_url: "https://x/v",
        resource_type: "video",
        format: "mp4",
        bytes: 4,
      })
      .mockResolvedValueOnce({
        public_id: "church-announcements/f",
        secure_url: "https://x/f",
        resource_type: "image",
        format: "png",
        bytes: 4,
      });
    dataSource.transaction.mockRejectedValue(new Error("bd"));

    await expect(
      service.create(
        IGLESIA,
        { title: "T", description: "D", author: "A" },
        archivos,
        { id: "admin-1" },
      ),
    ).rejects.toThrow("bd");

    expect(cloudinary.uploadToFolder).toHaveBeenNthCalledWith(
      1,
      expect.any(Buffer),
      `church-announcements/${IGLESIA}`,
      { tipo: "video" },
    );
    expect(cloudinary.uploadToFolder).toHaveBeenNthCalledWith(
      2,
      expect.any(Buffer),
      `church-announcements/${IGLESIA}`,
      { tipo: "imagen" },
    );
    expect(cloudinary.delete).toHaveBeenCalledWith(
      "church-announcements/v",
      "video",
    );
    expect(cloudinary.delete).toHaveBeenCalledWith(
      "church-announcements/f",
      "image",
    );
  });
});
