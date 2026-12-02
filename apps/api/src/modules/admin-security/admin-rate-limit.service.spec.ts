import { HttpException, HttpStatus } from "@nestjs/common";

import { AdminRateLimitService } from "./admin-rate-limit.service";

describe("AdminRateLimitService", () => {
  let service: AdminRateLimitService;

  beforeEach(() => {
    service = new AdminRateLimitService();
  });

  it("blocks repeated attempts for the same identifier inside the window", () => {
    const policy = {
      scope: "admin-login",
      windowSeconds: 60,
      blockSeconds: 60,
      message: "blocked",
      dimensions: [
        {
          label: "ip",
          value: "127.0.0.1",
          maxAttempts: 2,
        },
      ],
    };

    service.consume(policy);
    service.consume(policy);

    try {
      service.consume(policy);
      fail("Expected the policy to throw HttpException");
    } catch (error) {
      expect(error).toBeInstanceOf(HttpException);
      expect((error as HttpException).getStatus()).toBe(
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
  });

  it("clears counters when reset is requested", () => {
    const policy = {
      scope: "admin-login",
      windowSeconds: 60,
      blockSeconds: 60,
      message: "blocked",
      dimensions: [
        {
          label: "ip",
          value: "127.0.0.1",
          maxAttempts: 1,
        },
      ],
    };

    service.consume(policy);
    service.reset("admin-login", [{ label: "ip", value: "127.0.0.1" }]);

    expect(() => service.consume(policy)).not.toThrow();
  });

  // S16: piezas para limitar sin dejar afuera a nadie por algo ajeno.
  it("hit cuenta sin bloquear nunca", () => {
    for (let i = 1; i <= 50; i++) {
      expect(service.hit("fallos", "pastor", 3600)).toBe(i);
    }
    expect(service.peek("fallos", "pastor", 3600)).toBe(50);
    expect(service.peek("fallos", "otro", 3600)).toBe(0);
  });

  it("un bloqueo por usuario+IP no afecta al mismo usuario desde otra IP", () => {
    const politica = (ip: string) => ({
      scope: "admin-login",
      windowSeconds: 60,
      blockSeconds: 60,
      message: "blocked",
      dimensions: [{ label: "user_ip", value: `pastor|${ip}`, maxAttempts: 2 }],
    });
    service.consume(politica("1.1.1.1"));
    service.consume(politica("1.1.1.1"));
    expect(() => service.consume(politica("1.1.1.1"))).toThrow(HttpException);
    expect(() => service.assertNotBlocked(politica("1.1.1.1"))).toThrow(
      HttpException,
    );
    expect(() => service.consume(politica("2.2.2.2"))).not.toThrow();
  });
});
