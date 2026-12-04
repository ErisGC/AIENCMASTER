import {
  DEFAULT_NOTIFICATION_PREFS,
  DEFAULT_PRIVACY,
  MAX_PINNED_CHATS,
  MUTE_DURATIONS,
  audienceAllows,
  correoOculto,
  esEtapa,
  funcionesDeEtapa,
  canAddToGroup,
  canMemberSeePost,
  canStartChat,
  chatRefusedMessage,
  cleanText,
  contactFlags,
  decideDelivery,
  effectiveNotificationPrefs,
  effectivePrivacy,
  fechaDeCursor,
  isMutedNow,
  isQuietNow,
  muteUntil,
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
      readReceipts: true,
      messages: "EVERYONE",
      groupAdd: "EVERYONE",
      directory: false,
    });
  });

  it("sin nada guardado no se muestra nada en el directorio", () => {
    expect(effectivePrivacy(null)).toEqual(DEFAULT_PRIVACY);
    expect(effectivePrivacy("basura")).toEqual(DEFAULT_PRIVACY);
    expect(DEFAULT_PRIVACY.directory).toBe(false);
    expect(DEFAULT_PRIVACY.phone).toBe("NOBODY");
    expect(DEFAULT_PRIVACY.email).toBe("NOBODY");
  });

  it("el cumpleaños ya no se guarda (no hace falta para el área)", () => {
    expect(effectivePrivacy({ birthday: true })).not.toHaveProperty("birthday");
  });

  it("guarda mensajes, grupos y directorio y descarta valores inválidos", () => {
    expect(
      effectivePrivacy({
        messages: "CHURCH",
        groupAdd: "NOBODY",
        directory: false,
      }),
    ).toMatchObject({
      messages: "CHURCH",
      groupAdd: "NOBODY",
      directory: false,
    });
    const raro = effectivePrivacy({
      messages: "church",
      groupAdd: 3,
      directory: "false",
      otraCosa: true,
    });
    expect(raro).toMatchObject({
      messages: "EVERYONE",
      groupAdd: "EVERYONE",
      directory: false,
    });
    expect(raro).not.toHaveProperty("otraCosa");
  });

  it("decide quién ve cada dato", () => {
    expect(audienceAllows("NOBODY", true, false)).toBe(false);
    expect(audienceAllows("NOBODY", false, true)).toBe(true);
    expect(audienceAllows("CHURCH", true, false)).toBe(true);
    expect(audienceAllows("CHURCH", false, false)).toBe(false);
    expect(audienceAllows("EVERYONE", false, false)).toBe(true);
  });

});

describe("etapas del área de miembros", () => {
  it("la etapa 1 solo abre el área básica y el directorio voluntario", () => {
    expect(funcionesDeEtapa(1)).toEqual({
      directorio: true,
      denunciasYBloqueos: false,
      muroYOracion: false,
      gruposDelChat: false,
      mensajesPrivados: false,
    });
  });

  it("cada etapa suma lo suyo a lo anterior", () => {
    expect(funcionesDeEtapa(2)).toMatchObject({ denunciasYBloqueos: true, muroYOracion: false });
    expect(funcionesDeEtapa(3)).toMatchObject({
      denunciasYBloqueos: true,
      muroYOracion: true,
      gruposDelChat: true,
      mensajesPrivados: false,
    });
    expect(Object.values(funcionesDeEtapa(4)).every(Boolean)).toBe(true);
  });

  it("solo hay cuatro etapas", () => {
    expect([0, 1, 2, 3, 4, 5, "3", null].map(esEtapa)).toEqual([
      false, true, true, true, true, false, false, false,
    ]);
  });

  it("la invitación muestra solo una pista del correo", () => {
    expect(correoOculto("juana.perez@gmail.com")).toBe("ju•••@gmail.com");
    expect(correoOculto("a@x.co")).toBe("a•••@x.co");
  });
});

describe("quién me escribe y quién me mete a grupos", () => {
  it("chat nuevo según la privacidad de mensajes", () => {
    expect(canStartChat({ messages: "EVERYONE" }, false)).toBe(true);
    expect(canStartChat({ messages: "CHURCH" }, true)).toBe(true);
    expect(canStartChat({ messages: "CHURCH" }, false)).toBe(false);
    expect(canStartChat({ messages: "NOBODY" }, true)).toBe(false);
  });

  it("grupos según la privacidad de grupos", () => {
    expect(canAddToGroup({ groupAdd: "EVERYONE" }, false)).toBe(true);
    expect(canAddToGroup({ groupAdd: "CHURCH" }, true)).toBe(true);
    expect(canAddToGroup({ groupAdd: "CHURCH" }, false)).toBe(false);
    expect(canAddToGroup({ groupAdd: "NOBODY" }, true)).toBe(false);
  });

  const base = {
    isSelf: false,
    sameChurch: false,
    active: true,
    blocked: false,
    directChat: false,
    privacy: { messages: "EVERYONE" as const, groupAdd: "EVERYONE" as const },
  };

  it("lo que ofrece el perfil: escribirle y meterlo a un grupo", () => {
    expect(contactFlags(base)).toEqual({
      canMessage: true,
      canAddToGroup: true,
    });
    expect(
      contactFlags({
        ...base,
        privacy: { messages: "CHURCH", groupAdd: "NOBODY" },
      }),
    ).toEqual({ canMessage: false, canAddToGroup: false });
    expect(
      contactFlags({
        ...base,
        sameChurch: true,
        privacy: { messages: "CHURCH", groupAdd: "CHURCH" },
      }),
    ).toEqual({ canMessage: true, canAddToGroup: true });
  });

  it("un chat que ya existe sigue abierto aunque cierre los mensajes nuevos", () => {
    expect(
      contactFlags({
        ...base,
        directChat: true,
        privacy: { messages: "NOBODY", groupAdd: "NOBODY" },
      }),
    ).toEqual({ canMessage: true, canAddToGroup: false });
  });

  it("un bloqueo, una cuenta inactiva o yo mismo: nada", () => {
    const nada = { canMessage: false, canAddToGroup: false };
    expect(contactFlags({ ...base, blocked: true, directChat: true })).toEqual(
      nada,
    );
    expect(contactFlags({ ...base, active: false })).toEqual(nada);
    expect(contactFlags({ ...base, isSelf: true })).toEqual(nada);
  });

  it("el 403 explica por qué", () => {
    expect(chatRefusedMessage("CHURCH")).toContain("de su iglesia");
    expect(chatRefusedMessage("NOBODY")).toBe(
      "Esta persona no recibe mensajes nuevos.",
    );
  });
});

describe("chats silenciados y fijados", () => {
  const t = new Date("2026-12-01T12:00:00Z");

  it("8 horas, una semana o siempre", () => {
    expect(MUTE_DURATIONS).toEqual(["8h", "1w", "always"]);
    expect(muteUntil("8h", t)?.toISOString()).toBe("2026-12-01T20:00:00.000Z");
    expect(muteUntil("1w", t)?.toISOString()).toBe("2026-12-08T12:00:00.000Z");
    expect(muteUntil("always", t)).toBeNull();
  });

  it("el silencio por un rato vence solo", () => {
    const hasta = muteUntil("8h", t);
    expect(isMutedNow(true, hasta, t)).toBe(true);
    expect(isMutedNow(true, hasta, new Date("2026-12-01T19:59:59Z"))).toBe(
      true,
    );
    expect(isMutedNow(true, hasta, new Date("2026-12-01T20:00:00Z"))).toBe(
      false,
    );
    // Como llega de la base (texto ISO) también sirve.
    expect(isMutedNow(true, "2026-12-01T13:00:00.000Z", t)).toBe(true);
  });

  it("siempre es siempre, y apagado es apagado", () => {
    expect(isMutedNow(true, null, new Date("2099-01-01T00:00:00Z"))).toBe(true);
    expect(isMutedNow(false, null, t)).toBe(false);
    expect(isMutedNow(false, muteUntil("1w", t), t)).toBe(false);
  });

  it("se pueden fijar hasta tres chats", () => {
    expect(MAX_PINNED_CHATS).toBe(3);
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

describe("texto sin tiempos cuadráticos (ReDoS)", () => {
  /** La versión anterior, con la expresión que se demoraba (solo para comparar). */
  const viejo = (t: string) =>
    t
      .replace(/\r\n?/g, "\n")
      .replace(/[ \t]+\n/g, "\n")
      .replace(/\n{3,}/g, "\n\n")
      .trim();

  it("da exactamente lo mismo que antes en miles de textos al azar", () => {
    const letras = [" ", "\t", "\n", "\r", "a", "b", " "];
    let semilla = 7;
    const azar = () => {
      semilla = (semilla * 1103515245 + 12345) & 0x7fffffff;
      return semilla;
    };
    for (let i = 0; i < 20_000; i++) {
      const largo = azar() % 40;
      let t = "";
      for (let j = 0; j < largo; j++) t += letras[azar() % letras.length];
      expect(cleanText(t)).toBe(viejo(t));
    }
  });

  it("un texto hostil (miles de espacios sin salto) se limpia en milisegundos", () => {
    const hostiles = [
      "x" + " ".repeat(4998) + "x",
      "x" + "\t".repeat(4998) + "x",
      "x" + " \t".repeat(2499) + "x",
      "x" + " ".repeat(19_998) + "x",
      ("a" + " ".repeat(200) + "\r").repeat(24),
    ];
    for (const h of hostiles) {
      const inicio = performance.now();
      for (let i = 0; i < 50; i++) {
        cleanText(h);
        summaryOf(h);
      }
      // 50 vueltas: con la expresión vieja eran segundos; ahora, pocos ms.
      expect(performance.now() - inicio).toBeLessThan(250);
    }
  });

  it("el tope de largo también aplica si algo llega sin pasar por un DTO", () => {
    expect(cleanText("a".repeat(100_000)).length).toBe(20_000);
    expect(summaryOf(" ".repeat(50_000) + "motivo")).toBe("");
  });

  it("la fecha del cursor: válida o null (para responder 400 y no 500)", () => {
    expect(fechaDeCursor("2026-11-30T10:00:00.000Z")?.toISOString()).toBe(
      "2026-11-30T10:00:00.000Z",
    );
    expect(fechaDeCursor("basura")).toBeNull();
    expect(fechaDeCursor("x".repeat(100))).toBeNull();
  });
});
