import { ForbiddenException } from "@nestjs/common";
import type { DataSource, Repository } from "typeorm";

import type { AuthenticatedAdminContext } from "../admin-security/admin-security.types";
import type { PermissionsService } from "../admin-security/permissions/permissions.service";
import { AdminMembersService } from "./admin-members.service";
import type { MemberAuthService } from "./member-auth";
import type { MemberNotificationsService } from "./member-notifications.service";
import {
  MemberStatus,
  ReportTarget,
  type Member,
  type MemberComment,
  type MemberJoinCode,
  type MemberPost,
  type MemberReport,
} from "./members.entities";

const actor = { account: { id: "pastor-a" } } as AuthenticatedAdminContext;

function servicio(opts: { alcance: string[] | null; autor: Partial<Member> }) {
  const members = {
    findOne: jest.fn(() =>
      Promise.resolve({ id: "autor", churchId: "iglesia-b", ...opts.autor }),
    ),
    update: jest.fn(() => Promise.resolve()),
  };
  const reports = {
    findOne: jest.fn(() =>
      Promise.resolve({
        id: "r1",
        churchId: "iglesia-a",
        targetType: ReportTarget.COMMENT,
        targetId: "comentario",
      }),
    ),
    update: jest.fn(() => Promise.resolve()),
  };
  const comments = {
    findOne: jest.fn(() =>
      Promise.resolve({ id: "comentario", authorId: "autor" }),
    ),
    update: jest.fn(() => Promise.resolve()),
  };
  const auth = {
    revokeAll: jest.fn(() => Promise.resolve(0)),
    hashPassword: jest.fn(() => Promise.resolve("hash")),
  };
  const notify = jest.fn();
  const s = new AdminMembersService(
    members as unknown as Repository<Member>,
    {} as Repository<MemberJoinCode>,
    {} as Repository<MemberPost>,
    comments as unknown as Repository<MemberComment>,
    reports as unknown as Repository<MemberReport>,
    {
      query: jest.fn(() => Promise.resolve([{ name: "Iglesia Betania" }])),
    } as unknown as DataSource,
    {
      churchIdsWithPermission: jest.fn(() => Promise.resolve(opts.alcance)),
    } as unknown as PermissionsService,
    auth as unknown as MemberAuthService,
    { notify } as unknown as MemberNotificationsService,
  );
  return { s, members, reports, comments, auth, notify };
}

describe("suspender por una denuncia respeta la iglesia del autor (S30)", () => {
  it("un comentario de alguien de otra iglesia: 403 y no cambia nada", async () => {
    const { s, members, reports, auth } = servicio({
      alcance: ["iglesia-a"],
      autor: { churchId: "iglesia-b", status: MemberStatus.ACTIVE },
    });
    const e = await s
      .resolveReport(actor, "r1", "SUSPEND")
      .catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ForbiddenException);
    expect((e as ForbiddenException).message).toBe(
      "Esa persona es de otra iglesia: solo su pastor puede suspenderla. Puedes ocultar el comentario.",
    );
    expect(members.update).not.toHaveBeenCalled();
    expect(auth.revokeAll).not.toHaveBeenCalled();
    expect(reports.update).not.toHaveBeenCalled();
  });

  it("ocultar el comentario sí puede (es contenido de su iglesia)", async () => {
    const { s, comments, reports } = servicio({
      alcance: ["iglesia-a"],
      autor: { churchId: "iglesia-b" },
    });
    await s.resolveReport(actor, "r1", "HIDE");
    expect(comments.update).toHaveBeenCalled();
    expect(reports.update).toHaveBeenCalled();
  });

  it("si el autor es de su iglesia, lo suspende y cierra sus sesiones", async () => {
    const { s, members, auth } = servicio({
      alcance: ["iglesia-a"],
      autor: { churchId: "iglesia-a", status: MemberStatus.ACTIVE },
    });
    await s.resolveReport(actor, "r1", "SUSPEND");
    expect(members.update).toHaveBeenCalledWith(
      "autor",
      expect.objectContaining({ status: MemberStatus.SUSPENDED }),
    );
    expect(auth.revokeAll).toHaveBeenCalledWith("autor");
  });

  it("la cuenta principal (todas las iglesias) puede; una cuenta pendiente no cambia de estado", async () => {
    const raiz = servicio({
      alcance: null,
      autor: { churchId: "iglesia-b", status: MemberStatus.ACTIVE },
    });
    await raiz.s.resolveReport(actor, "r1", "SUSPEND");
    expect(raiz.members.update).toHaveBeenCalled();

    const pendiente = servicio({
      alcance: null,
      autor: { churchId: "iglesia-b", status: MemberStatus.PENDING },
    });
    await pendiente.s.resolveReport(actor, "r1", "SUSPEND");
    expect(pendiente.members.update).not.toHaveBeenCalled();
    expect(pendiente.reports.update).toHaveBeenCalled();
  });
});

describe("contraseña temporal (S29)", () => {
  it("vence en 72 horas y la persona recibe un aviso", async () => {
    const { s, members, notify } = servicio({
      alcance: null,
      autor: { id: "ana", churchId: "iglesia-a" },
    });
    const antes = Date.now();
    const r = await s.resetPassword(actor, "ana");
    expect(r.temporaryPassword).toMatch(/^[a-zA-Z0-9]{11}$/);
    const cambios = (
      members.update.mock.calls[0] as unknown[]
    )[1] as Partial<Member>;
    expect(cambios.mustChangePassword).toBe(true);
    const vence = cambios.tempPasswordExpiresAt!.getTime() - antes;
    expect(vence).toBeGreaterThanOrEqual(72 * 3600 * 1000 - 1000);
    expect(vence).toBeLessThanOrEqual(72 * 3600 * 1000 + 1000);
    expect(notify).toHaveBeenCalledWith(
      { memberIds: ["ana"] },
      expect.objectContaining({
        category: "ACCOUNT",
        title: "Tu contraseña se restableció",
        body: "Un pastor de Iglesia Betania te dio una contraseña temporal. Si no la pediste, avísale de inmediato.",
      }),
    );
  });
});
