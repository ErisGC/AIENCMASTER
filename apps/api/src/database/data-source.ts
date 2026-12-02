import "reflect-metadata";

import { DataSource } from "typeorm";

import { Announcement } from "../modules/announcements/announcement.entity";
import { AnnouncementAttachment } from "../modules/announcements/attachment.entity";
import { AdminAccount } from "../modules/admin-security/admin-account.entity";
import { AdminAccessRequest } from "../modules/admin-security/admin-access-request.entity";
import { AdminActionLog } from "../modules/admin-security/admin-action-log.entity";
import { AdminChurchAssignment } from "../modules/admin-security/admin-church-assignment.entity";
import { AdminDevice } from "../modules/admin-security/admin_device.entity";
import { AdminInvitation } from "../modules/admin-security/admin-invitation.entity";
import { AdminUploadTicketUse } from "../modules/admin-security/admin-upload-ticket-use.entity";
import { opcionesTlsDeBaseDeDatos } from "../modules/admin-security/database-tls";
import { ChurchAnnouncement } from "../modules/church-announcements/church-announcement.entity";
import { ChurchAnnouncementAttachment } from "../modules/church-announcements/church-announcement-attachment.entity";
import { ChurchStudy } from "../modules/church-studies/church-study.entity";
import { ChurchDirector } from "../modules/churches/church-director.entity";
import { Church } from "../modules/churches/church.entity";
import { Report } from "../modules/reports/report.entity";
import { ReportDocument } from "../modules/reports/report-document.entity";
import { SiteBackground } from "../modules/site/site-background.entity";
import { SiteSettings } from "../modules/site/site-settings.entity";
import { SupportConversation } from "../modules/support/support-conversation.entity";
import { SupportMessage } from "../modules/support/support-message.entity";
import { Event } from "../modules/events/event.entity";
import { EventCustomType } from "../modules/events/event-custom-type.entity";
import {
  AnalyticsDaily,
  AnalyticsVisitor,
  AnalyticsPlaceDaily,
  AnalyticsPlace,
} from "../modules/analytics/analytics.entities";
import {
  Member,
  MemberBlock,
  MemberComment,
  MemberJoinCode,
  MemberNotification,
  MemberPost,
  MemberPostPrayer,
  MemberPostReaction,
  MemberPushToken,
  MemberReport,
  MemberSession,
} from "../modules/members/members.entities";

function required(name: string) {
  const value = process.env[name]?.trim();
  if (!value) {
    throw new Error(`Missing required environment variable ${name}`);
  }

  return value;
}

function requiredPositiveInt(name: string) {
  const value = Number(required(name));
  if (!Number.isInteger(value) || value <= 0) {
    throw new Error(`Environment variable ${name} must be a positive integer`);
  }

  return value;
}

const ENTITIES = [
  AdminAccount,
  AdminDevice,
  AdminAccessRequest,
  AdminActionLog,
  AdminInvitation,
  AdminChurchAssignment,
  AdminUploadTicketUse,
  Announcement,
  AnnouncementAttachment,
  Church,
  ChurchDirector,
  ChurchAnnouncement,
  ChurchAnnouncementAttachment,
  ChurchStudy,
  Report,
  ReportDocument,
  SiteBackground,
  SiteSettings,
  SupportConversation,
  SupportMessage,
  Event,
  EventCustomType,
  AnalyticsDaily,
  AnalyticsVisitor,
  AnalyticsPlaceDaily,
  AnalyticsPlace,
  Member,
  MemberSession,
  MemberJoinCode,
  MemberNotification,
  MemberPushToken,
  MemberPost,
  MemberPostPrayer,
  MemberPostReaction,
  MemberComment,
  MemberReport,
  MemberBlock,
];

const databaseUrl = process.env.DATABASE_URL?.trim();

// La CLI de migraciones se conecta igual que la API: con el certificado de la
// base verificado (sslmode=verify-full). Antes usaba rejectUnauthorized:false,
// así que un intermediario podía hacerse pasar por la base al migrar.
const tls = databaseUrl ? opcionesTlsDeBaseDeDatos(databaseUrl) : null;

const appDataSource = tls
  ? new DataSource({
      type: "postgres",
      url: tls.url,
      ssl: tls.ssl,
      entities: ENTITIES,
      migrations: ["src/database/migrations/*{.ts,.js}"],
      synchronize: false,
    })
  : new DataSource({
      type: "postgres",
      host: required("DB_HOST"),
      port: requiredPositiveInt("DB_PORT"),
      username: required("DB_USERNAME"),
      password: required("DB_PASSWORD"),
      database: required("DB_NAME"),
      entities: ENTITIES,
      migrations: ["src/database/migrations/*{.ts,.js}"],
      synchronize: false,
    });

export default appDataSource;
