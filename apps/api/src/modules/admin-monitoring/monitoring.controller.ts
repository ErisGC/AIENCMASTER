import { Controller, Get, Param, Query, UseGuards } from "@nestjs/common";

import { AdminAuthGuard } from "../admin-security/guards/admin-auth.guard";
import { AdminOriginGuard } from "../admin-security/guards/admin-origin.guard";
import { RootDeviceGuard } from "../admin-security/guards/root-device.guard";
import { RootRoleGuard } from "../admin-security/guards/root-role.guard";
import { MonitoringService } from "./monitoring.service";

/**
 * Monitoreo de los administradores: solo la cuenta principal y desde su
 * dispositivo principal, como el resto de Seguridad.
 */
@Controller("admin/monitoring")
@UseGuards(AdminOriginGuard, AdminAuthGuard, RootRoleGuard, RootDeviceGuard)
export class MonitoringController {
  constructor(private readonly service: MonitoringService) {}

  @Get("overview")
  overview(@Query("from") from?: string, @Query("to") to?: string) {
    return this.service.vistaGeneral(from, to);
  }

  @Get("timeline")
  timeline(
    @Query("from") from?: string,
    @Query("to") to?: string,
    @Query("actor") actor?: string,
    @Query("categoria") categoria?: string,
    @Query("q") q?: string,
    @Query("soloAlertas") soloAlertas?: string,
    @Query("antes") antes?: string,
    @Query("limite") limite?: string,
  ) {
    return this.service.lineaDeTiempo({ from, to, actor, categoria, q, soloAlertas, antes, limite });
  }

  @Get("accounts/:id")
  account(@Param("id") id: string, @Query("from") from?: string, @Query("to") to?: string) {
    return this.service.detalleCuenta(id, from, to);
  }
}
