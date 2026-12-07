import { join } from "path";

import { Module } from "@nestjs/common";
import { TypeOrmModule, type TypeOrmModuleOptions } from "@nestjs/typeorm";
import { ConfigModule } from "@nestjs/config";

import { validateEnvironment } from "./config/environment.validation";
import { AdminSecurityModule } from "./modules/admin-security/admin-security.module";
import { opcionesTlsDeBaseDeDatos } from "./modules/admin-security/database-tls";
import { esEntornoDeDesarrollo } from "./modules/admin-security/dev-environment";
import { AnnouncementsModule } from "./modules/announcements/announcements.module";
import { ChurchAnnouncementsModule } from "./modules/church-announcements/church-announcements.module";
import { ChurchStudiesModule } from "./modules/church-studies/church-studies.module";
import { ChurchesModule } from "./modules/churches/churches.module";
import { AnalyticsModule } from "./modules/analytics/analytics.module";
import { MonitoringModule } from "./modules/admin-monitoring/monitoring.module";
import { EventsModule } from "./modules/events/events.module";
import { MembersModule } from "./modules/members/members.module";
import { ReportsModule } from "./modules/reports/reports.module";
import { SiteModule } from "./modules/site/site.module";
import { SupportModule } from "./modules/support/support.module";

/**
 * En producción aceptamos un único `DATABASE_URL` (Neon, Railway, Supabase…).
 * En desarrollo seguimos usando los DB_* sueltos.
 *
 * Con `DATABASE_URL` la conexión va siempre por TLS con el certificado
 * verificado (`sslmode=verify-full`), escriba como escriba la URL el
 * proveedor. Solo en desarrollo local se puede apagar (ver database-tls.ts).
 */
function buildTypeOrmOptions(): TypeOrmModuleOptions {
  const databaseUrl = process.env.DATABASE_URL?.trim();
  const wantsSync = process.env.DB_SYNCHRONIZE === "true";

  // Fail-safe: el esquema SOLO se sincroniza solo en desarrollo o pruebas
  // declarados explícitamente. TypeORM `synchronize` puede alterar o eliminar
  // columnas y provocar pérdida de datos; un NODE_ENV ausente o mal escrito
  // ("prod", "staging") ya no lo enciende. Los cambios de esquema van por
  // migraciones.
  const synchronize = esEntornoDeDesarrollo() ? wantsSync : false;

  if (!esEntornoDeDesarrollo() && wantsSync) {
    console.warn(
      "[TypeORM] DB_SYNCHRONIZE=true fue IGNORADO fuera de desarrollo. Usa migraciones para cambios de esquema.",
    );
  }

  const base: Partial<TypeOrmModuleOptions> = {
    type: "postgres",
    autoLoadEntities: true,
    synchronize,
    // Con synchronize apagado, el esquema evoluciona por migraciones. Las
    // aplicamos automáticamente al arrancar (idempotente: TypeORM lleva
    // registro en la tabla "migrations"), así un deploy nuevo actualiza el
    // esquema sin intervención manual. __dirname apunta a dist/ en runtime.
    migrations: [join(__dirname, "database", "migrations", "*.{js,ts}")],
    migrationsRun: true,
  };

  if (databaseUrl) {
    const tls = opcionesTlsDeBaseDeDatos(databaseUrl);
    return {
      ...base,
      url: tls.url,
      ssl: tls.ssl,
    } as TypeOrmModuleOptions;
  }

  return {
    ...base,
    host: process.env.DB_HOST,
    port: Number(process.env.DB_PORT),
    username: process.env.DB_USERNAME,
    password: process.env.DB_PASSWORD,
    database: process.env.DB_NAME,
  } as TypeOrmModuleOptions;
}

@Module({
  imports: [
    ConfigModule.forRoot({
      isGlobal: true,
      validate: validateEnvironment,
    }),
    TypeOrmModule.forRoot(buildTypeOrmOptions()),
    AdminSecurityModule,
    AnnouncementsModule,
    ChurchAnnouncementsModule,
    ChurchStudiesModule,
    ChurchesModule,
    EventsModule,
    ReportsModule,
    SiteModule,
    SupportModule,
    AnalyticsModule,
    MembersModule,
    MonitoringModule,
  ],
})
export class AppModule {}
