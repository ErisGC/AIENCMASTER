import { NestFactory } from "@nestjs/core";
import { AppModule } from "./app.module";
import { Logger, ValidationPipe } from "@nestjs/common";
import {
  FastifyAdapter,
  NestFastifyApplication,
} from "@nestjs/platform-fastify";
import cookie from "@fastify/cookie";
import helmet from "@fastify/helmet";
import multipart from "@fastify/multipart";
import {
  fueraDelLimiteGlobal,
  limiteGlobalDesdeEntorno,
  registrarLimiteGlobal,
} from "./common/http/global-rate-limit";
import { registrarIpDelProxy } from "./common/http/proxy-client-ip";
import { limitarCuerpoDeRutas } from "./common/http/route-body-limit";
import { ampliarLimiteDelRespaldo } from "./modules/members/chat-backup-limit";
import { confiarEnUnProxy } from './common/http/confianza-proxy';

async function bootstrap() {
  const logger = new Logger("Bootstrap");

  const app = await NestFactory.create<NestFastifyApplication>(
    AppModule,
    // trustProxy: 1 => confiamos en exactamente 1 proxy reverso (Railway).
    // Así req.ip es la IP real del cliente y NO el header X-Forwarded-For
    // crudo (que un cliente podría falsear para eludir el rate limiting).
    //
    // requestTimeout: tiempo máximo para RECIBIR la petición completa. Fastify
    // lo deja en 0 (sin límite) y apaga el de Node, así que quien mandaba un
    // archivo gota a gota retenía memoria y una conexión indefinidamente. Cinco
    // minutos alcanzan para el video más grande (50 MB) en una conexión lenta.
    // No afecta a las respuestas largas (el canal en vivo del chat).
    new FastifyAdapter({
      trustProxy: confiarEnUnProxy,
      requestTimeout: 5 * 60 * 1000,
    }),
  );

  const fastify = app.getHttpAdapter().getInstance();

  // Va PRIMERO: antes de que nada lea request.ip. Ver proxy-client-ip.ts.
  registrarIpDelProxy(fastify, process.env.PROXY_IP_SECRET, (m) =>
    logger.warn(m),
  );

  // Freno global por IP (ya resuelta por el gancho anterior). Generoso: sólo
  // corta abusos. API_RATE_LIMIT_PER_MINUTE lo ajusta; 0 lo apaga.
  registrarLimiteGlobal(fastify, {
    maxPorMinuto: limiteGlobalDesdeEntorno(
      process.env.API_RATE_LIMIT_PER_MINUTE,
    ),
    excluir: fueraDelLimiteGlobal,
  });

  // El contador de visitas recibe unos pocos bytes; no necesita 1 MiB.
  limitarCuerpoDeRutas(fastify, { "/analytics/hit": 4 * 1024 });

  // Security headers (CSP deshabilitado porque la API solo devuelve JSON).
  await app.register(helmet, {
    contentSecurityPolicy: false,
    crossOriginResourcePolicy: { policy: "cross-origin" },
  });

  // Un PUT o DELETE sin cuerpo pero con Content-Type JSON (como los manda la
  // app móvil al orar, bloquear, etc.) se trata como petición sin cuerpo en
  // vez de un error 400 "Body cannot be empty". El parser JSON de Nest no
  // cambia: solo se quita el encabezado cuando de verdad no hay cuerpo.
  fastify.addHook("onRequest", (req, _reply, done) => {
    const tipo = req.headers["content-type"] ?? "";
    const largo = req.headers["content-length"];
    const sinCuerpo =
      largo === "0" ||
      (largo === undefined && req.headers["transfer-encoding"] === undefined);
    if (sinCuerpo && tipo.startsWith("application/json")) {
      delete req.headers["content-type"];
    }
    done();
  });

  // El respaldo cifrado del chat pasa del tope de 1 MiB de Fastify: se amplía
  // solo para esa ruta (y solo con sesión). Va antes de listen(), que es
  // cuando Nest registra las rutas.
  ampliarLimiteDelRespaldo(app);

  await app.register(cookie);
  await app.register(multipart, {
    // Límites POR DEFECTO, para las rutas que no pasan los suyos. Cada ruta
    // con archivos de este código los fija más estrictos con el lector de
    // multipart (common/validation/multipart-reader.ts); los anuncios, que
    // admiten 20 adjuntos y videos de 50 MB, los amplían sólo para ellos.
    //
    // Antes eran 25 archivos de 50 MB y campos de 1 MB: una sola petición,
    // también anónima, podía retener más de un gigabyte en memoria.
    limits: {
      // 25 MB: el mayor que necesita una ruta sin límites propios (los
      // archivos cifrados del chat de hermanos). Las fotos se cortan en 10 MB
      // en sus propias rutas.
      fileSize: 25 * 1024 * 1024 + 1,
      files: 5,
      fields: 30,
      // El texto más largo es la descripción de un anuncio: 10 000 caracteres,
      // como mucho 40 KB en UTF-8.
      fieldSize: 64 * 1024,
      parts: 40,
    },
    attachFieldsToBody: false,
  });

  app.enableCors({
    // Admite varios dominios (lista separada por comas) para poder migrar
    // sin dejar fuera al dominio anterior.
    origin: (process.env.WEB_ORIGIN ?? "http://localhost:3000")
      .split(",")
      .map((o) => o.trim())
      .filter((o) => o.length > 0),
    credentials: true,
    methods: ["GET", "POST", "PUT", "PATCH", "DELETE"],
  });

  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true,
      transform: true,
    }),
  );

  const port = process.env.PORT ?? 3001;
  await app.listen(port, "0.0.0.0");
  logger.log(`API running on http://localhost:${port}`);

  // Graceful shutdown
  const shutdown = async (signal: string) => {
    logger.log(`Received ${signal} — shutting down gracefully`);
    await app.close();
    process.exit(0);
  };

  process.on("SIGTERM", () => void shutdown("SIGTERM"));
  process.on("SIGINT", () => void shutdown("SIGINT"));
}

void bootstrap();
