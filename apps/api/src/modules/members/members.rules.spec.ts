import {
  DEFAULT_NOTIFICATION_PREFS,
  audienceAllows,
  birthdayDayMonth,
  canMemberSeePost,
  cleanText,
  decideDelivery,
  effectiveNotificationPrefs,
  effectivePrivacy,
  isQuietNow,
  newJoinCode,
  newTemporaryPassword,
  normalizeJoinCode,
  summaryOf,
} from "./members.rules";

/** Hora de Colombia (UTC-5) expresada en UTC. */
const co = (iso: string) => new Date(`${iso}-05:00`);

describe("privacidad", () => {
  it("completa con los valores por defecto y descarta lo inválido", () => {
    expect(effectivePrivacy({ phone: "EVERYONE", email: "x" })).toEqual({
      phone: "EVERYONE",
      email: "NOBODY",
      birthday: true,
      readReceipts: true,
    });
  });

  it("decide quién ve cada dato", () => {
    expect(audienceAllows("NOBODY", true, false)).toBe(false);
    expect(audienceAllows("NOBODY", false, true)).toBe(true);
    expect(audienceAllows("CHURCH", true, false)).toBe(true);
    expect(audienceAllows("CHURCH", false, false)).toBe(false);
    expect(audienceAllows("EVERYONE", false, false)).toBe(true);
  });

  it("el cumpleaños nunca muestra el año", () => {
    expect(birthdayDayMonth("1988-03-14")).toBe("03-14");
    expect(birthdayDayMonth(null)).toBeNull();
  });
});

describe("preferencias de notificación", () => {
  it("los avisos de la cuenta no se pueden apagar", () => {
    const p = effectiveNotificationPrefs({
      categories: { ACCOUNT: false, EVENTS: false },
    });
    expect(p.categories.ACCOUNT).toBe(true);
    expect(p.categories.EVENTS).toBe(false);
    expect(p.categories.MESSAGES).toBe(true);
  });

  it("descarta horas y días inválidos", () => {
    const p = effectiveNotificationPrefs({
      quietHours: {
        enabled: true,
        start: "25:00",
        end: "07:30",
        days: [0, 3, 3, 9, 1],
      },
    });
    expect(p.quietHours).toEqual({
      enabled: true,
      start: "22:00",
      end: "07:30",
      days: [1, 3],
    });
  });
});

describe("horario de silencio (hora de Colombia)", () => {
  const noche = {
    enabled: true,
    start: "22:00",
    end: "06:00",
    days: [1, 2, 3, 4, 5, 6, 7],
  };

  it("cruza la medianoche", () => {
    expect(isQuietNow(noche, co("2026-12-01T23:30:00"))).toBe(true);
    expect(isQuietNow(noche, co("2026-12-02T05:59:00"))).toBe(true);
    expect(isQuietNow(noche, co("2026-12-02T06:00:00"))).toBe(false);
    expect(isQuietNow(noche, co("2026-12-02T12:00:00"))).toBe(false);
  });

  it("la madrugada cuenta como el día en que empezó el silencio", () => {
    // Solo domingos (7): el silencio del domingo 22:00 sigue el lunes 03:00.
    const domingos = { ...noche, days: [7] };
    expect(isQuietNow(domingos, co("2026-12-07T03:00:00"))).toBe(true); // lunes
    expect(isQuietNow(domingos, co("2026-12-06T03:00:00"))).toBe(false); // domingo madrugada (viene del sábado)
    expect(isQuietNow(domingos, co("2026-12-06T22:30:00"))).toBe(true); // domingo noche
  });

  it("franja dentro del mismo día y apagado", () => {
    const culto = { enabled: true, start: "09:00", end: "12:00", days: [7] };
    expect(isQuietNow(culto, co("2026-12-06T10:00:00"))).toBe(true);
    expect(isQuietNow(culto, co("2026-12-07T10:00:00"))).toBe(false);
    expect(
      isQuietNow({ ...culto, enabled: false }, co("2026-12-06T10:00:00")),
    ).toBe(false);
  });

  it("lo urgente atraviesa el silencio solo si la persona lo permite", () => {
    const prefs = { ...DEFAULT_NOTIFICATION_PREFS, quietHours: noche };
    const t = co("2026-12-01T23:30:00");
    expect(decideDelivery(prefs, "PRAYER", false, t)).toEqual({
      inbox: true,
      push: false,
    });
    expect(decideDelivery(prefs, "PRAYER_URGENT", true, t)).toEqual({
      inbox: true,
      push: true,
    });
    expect(
      decideDelivery(
        { ...prefs, urgentBypassesQuiet: false },
        "PRAYER_URGENT",
        true,
        t,
      ),
    ).toEqual({ inbox: true, push: false });
    const sinEventos = effectiveNotificationPrefs({
      categories: { EVENTS: false },
    });
    expect(decideDelivery(sinEventos, "EVENTS", false, t)).toEqual({
      inbox: false,
      push: false,
    });
  });
});

describe("quién ve cada publicación", () => {
  const viewer = {
    memberId: "yo",
    churchId: "c1",
    blockedIds: new Set<string>(),
  };
  const base = {
    authorId: "otro",
    churchId: "c1",
    visibility: "CHURCH" as const,
    hiddenAt: null,
    deletedAt: null,
  };

  it("mi iglesia, toda la asociación y solo pastores", () => {
    expect(canMemberSeePost(base, viewer)).toBe(true);
    expect(canMemberSeePost({ ...base, churchId: "c2" }, viewer)).toBe(false);
    expect(
      canMemberSeePost(
        { ...base, churchId: "c2", visibility: "ASSOCIATION" },
        viewer,
      ),
    ).toBe(true);
    expect(canMemberSeePost({ ...base, visibility: "PASTORS" }, viewer)).toBe(
      false,
    );
    expect(
      canMemberSeePost(
        { ...base, authorId: "yo", visibility: "PASTORS" },
        viewer,
      ),
    ).toBe(true);
  });

  it("lo ocultado solo lo ve su autor; lo borrado, nadie", () => {
    expect(canMemberSeePost({ ...base, hiddenAt: new Date() }, viewer)).toBe(
      false,
    );
    expect(
      canMemberSeePost(
        { ...base, authorId: "yo", hiddenAt: new Date() },
        viewer,
      ),
    ).toBe(true);
    expect(
      canMemberSeePost(
        { ...base, authorId: "yo", deletedAt: new Date() },
        viewer,
      ),
    ).toBe(false);
  });

  it("el bloqueo oculta en los dos sentidos", () => {
    expect(
      canMemberSeePost(
        { ...base, visibility: "ASSOCIATION" },
        { ...viewer, blockedIds: new Set(["otro"]) },
      ),
    ).toBe(false);
  });
});

describe("códigos, contraseñas y texto", () => {
  it("los códigos se leen fácil y se aceptan como sea que los escriban", () => {
    const c = newJoinCode();
    expect(c).toMatch(
      /^[2-9A-HJKMNP-Z]{4}-[2-9A-HJKMNP-Z]{4}-[2-9A-HJKMNP-Z]{4}$/,
    );
    expect(normalizeJoinCode(c.toLowerCase().replace(/-/g, " "))).toBe(c);
    expect(normalizeJoinCode("corto")).toBeNull();
  });

  it("la contraseña temporal cumple la regla de contraseñas nuevas", () => {
    for (let i = 0; i < 200; i++) {
      const p = newTemporaryPassword();
      expect(p.length).toBeGreaterThanOrEqual(10);
      expect(p).toMatch(/\d/);
      expect(p).toMatch(/[a-zA-Z]/);
    }
  });

  it("limpia el texto y resume el motivo", () => {
    expect(cleanText("  hola \r\n\r\n\r\n\r\nmundo  ")).toBe("hola\n\nmundo");
    expect(summaryOf("Salud de mi madre\nestá en la clínica")).toBe(
      "Salud de mi madre",
    );
    expect(summaryOf("x".repeat(200), 10)).toBe("xxxxxxxxx…");
  });
});
