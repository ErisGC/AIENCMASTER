import { Module } from "@nestjs/common";

import { AdminSecurityModule } from "../admin-security/admin-security.module";
import { MonitoringController } from "./monitoring.controller";
import { MonitoringService } from "./monitoring.service";

@Module({
  // Guards de la cuenta principal y de su dispositivo.
  imports: [AdminSecurityModule],
  controllers: [MonitoringController],
  providers: [MonitoringService],
})
export class MonitoringModule {}
