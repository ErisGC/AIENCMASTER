import { Module } from "@nestjs/common";
import { TypeOrmModule } from "@nestjs/typeorm";

import { AdminSecurityModule } from "../admin-security/admin-security.module";
import { Church } from "../churches/church.entity";
import { CloudinaryModule } from "../cloudinary/cloudinary.module";
import { AdminMembersService } from "./admin-members.service";
import { AreaMiembrosService, EtapaGuard } from "./area-miembros";
import { ChatController } from "./chat.controller";
import { ChatHub, ChatService } from "./chat.service";
import { FeedService } from "./feed.service";
import { MemberAuthGuard, MemberAuthService } from "./member-auth";
import { MemberRateLimitService } from "./member-rate-limit";
import {
  FcmService,
  MemberNotificationsService,
} from "./member-notifications.service";
import {
  AdminMembersController,
  MemberAuthController,
  MemberCommunityController,
  MemberMeController,
} from "./members.controllers";
import {
  Member,
  MemberAreaSettings,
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
} from "./members.entities";
import { MembersService } from "./members.service";

/**
 * Modo feligrés: cuentas de hermanos, directorio, muro y oración,
 * notificaciones. Exporta MemberNotificationsService para que anuncios y
 * eventos avisen a los hermanos.
 */
@Module({
  imports: [
    TypeOrmModule.forFeature([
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
      MemberAreaSettings,
      Church,
    ]),
    AdminSecurityModule,
    CloudinaryModule,
  ],
  controllers: [
    MemberAuthController,
    MemberMeController,
    MemberCommunityController,
    AdminMembersController,
    ChatController,
  ],
  providers: [
    MemberAuthService,
    MemberAuthGuard,
    MemberRateLimitService,
    MembersService,
    FeedService,
    FcmService,
    MemberNotificationsService,
    AdminMembersService,
    ChatHub,
    ChatService,
    AreaMiembrosService,
    EtapaGuard,
  ],
  exports: [
    MemberNotificationsService,
    MemberAuthService,
    MemberAuthGuard,
    MemberRateLimitService,
    MembersService,
    AreaMiembrosService,
  ],
})
export class MembersModule {}
