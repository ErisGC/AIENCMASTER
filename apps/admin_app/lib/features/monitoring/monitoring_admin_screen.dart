import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/services/monitoring_service.dart';
import '../../core/state/locator.dart';
import '../../core/theme/amanecer.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'monitoring_widgets.dart';

/// Seguimiento de una sola cuenta: su horario, en qué trabaja, qué iglesias
/// toca, desde qué equipos y direcciones entra, sus alertas y su registro.
class MonitoringAdminScreen extends StatefulWidget {
  const MonitoringAdminScreen({
    super.key,
    required this.adminId,
    this.nombre,
    this.servicio,
  });

  final String adminId;

  /// Para el título mientras carga.
  final String? nombre;
  final MonitoringService? servicio;

  @override
  State<MonitoringAdminScreen> createState() => _MonitoringAdminScreenState();
}

class _MonitoringAdminScreenState extends State<MonitoringAdminScreen> {
  MonitoringService get _srv => widget.servicio ?? Locator.monitoring;

  int _dias = 30;
  late DateTime _desde;
  late DateTime _hasta;
  MonAdminDetalle? _datos;
  bool _cargando = true;
  String? _error;
  final _scroll = ScrollController();
  final _registro = GlobalKey<MonRegistroState>();

  @override
  void initState() {
    super.initState();
    _calcularRango();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      if (p.pixels > p.maxScrollExtent - 500) {
        _registro.currentState?.cargarMas();
      }
    });
    _cargar();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _calcularRango() {
    final hoy = DateTime.now();
    _hasta = DateTime(hoy.year, hoy.month, hoy.day);
    _desde = _hasta.subtract(Duration(days: _dias - 1));
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final d = await _srv.admin(widget.adminId, from: _desde, to: _hasta);
      if (mounted) setState(() => _datos = d);
    } catch (e) {
      if (mounted) setState(() => _error = userMessageFor(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _datos;
    final titulo = d?.admin.nombre ?? widget.nombre ?? 'Administrador';
    return ConAmanecer(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: GemAppBar(
          title: Text(titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        body: RefreshIndicator(
          onRefresh: _cargar,
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: [
              MonRangos(
                dias: _dias,
                onCambio: (n) {
                  setState(() {
                    _dias = n;
                    _calcularRango();
                  });
                  _cargar();
                },
              ),
              const SizedBox(height: 14),
              if (_error != null) ...[
                GemErrorBanner(message: _error!),
                const SizedBox(height: 12),
              ],
              if (d == null && _cargando)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (d != null)
                AnimatedOpacity(
                  opacity: _cargando ? 0.55 : 1,
                  duration: const Duration(milliseconds: 160),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _contenido(d),
                  ),
                ),
              const SizedBox(height: 18),
              const MonTitulo('Registro de la cuenta'),
              MonRegistro(
                key: _registro,
                servicio: _srv,
                desde: _desde,
                hasta: _hasta,
                actorFijo: widget.adminId,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _contenido(MonAdminDetalle d) {
    final a = d.admin;
    final h = d.horario;
    final fecha = DateFormat("d 'de' MMMM 'de' y", 'es');
    return [
      _encabezado(a, fecha),
      const SizedBox(height: 14),
      MonKpis(
        items: [
          MonKpi(
            etiqueta: 'Acciones',
            valor: monNum(a.totales.acciones),
            sub: 'Todo lo registrado',
            color: GemPalette.sapphire,
            icono: Icons.bolt_outlined,
          ),
          MonKpi(
            etiqueta: 'Cambios',
            valor: monNum(a.totales.cambios),
            color: GemPalette.amethyst,
            icono: Icons.edit_note,
          ),
          MonKpi(
            etiqueta: 'Ingresos',
            valor: monNum(a.totales.ingresos),
            color: GemPalette.emerald,
            icono: Icons.login_rounded,
          ),
          MonKpi(
            etiqueta: 'Intentos fallidos',
            valor: monNum(a.totales.fallidos),
            color: GemPalette.ruby,
            icono: Icons.gpp_maybe_outlined,
          ),
          MonKpi(
            etiqueta: 'Días activos',
            valor: monNum(h.diasActivos),
            sub: 'de $_dias',
            color: GemPalette.sapphire,
            icono: Icons.calendar_month_outlined,
          ),
          MonKpi(
            etiqueta: 'Hora pico',
            valor: h.horaPico == null ? '—' : '${h.horaPico}:00',
            sub: h.primeraHora == null
                ? 'Sin actividad'
                : 'Entre ${h.primeraHora} y ${h.ultimaHora ?? h.primeraHora}',
            color: GemPalette.topazText,
            icono: Icons.schedule,
          ),
        ],
      ),
      if (d.alertas.isNotEmpty) ...[
        const SizedBox(height: 16),
        const MonTitulo('Alertas'),
        GemCard(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Column(
            children: [for (final x in d.alertas) MonAlertaTile(alerta: x)],
          ),
        ),
      ],
      const SizedBox(height: 16),
      const MonTitulo('Actividad por día'),
      GemCard(child: MonGraficoDias(serie: d.serie)),
      const SizedBox(height: 16),
      const MonTitulo(
        'Su horario',
        detalle: 'Acciones por día de la semana y hora, en hora de Colombia.',
      ),
      GemCard(child: MonMapaCalor(datos: d.mapaCalor)),
      const SizedBox(height: 16),
      const MonTitulo('En qué trabaja'),
      GemCard(
        child: MonBarras(
          filas: [
            for (final c in d.porCategoria.where((c) => c.total > 0))
              MonFila(
                c.etiqueta,
                c.total,
                color: monCategoria(c.clave).color,
                icono: monCategoria(c.clave).icono,
              ),
          ],
          vacio: 'Sin actividad en este periodo.',
        ),
      ),
      if (d.acciones.isNotEmpty) ...[
        const SizedBox(height: 16),
        const MonTitulo('Lo que más hace'),
        GemCard(
          child: MonBarras(
            filas: [for (final x in d.acciones) MonFila(x.etiqueta, x.total)],
          ),
        ),
      ],
      const SizedBox(height: 16),
      const MonTitulo('Iglesias que toca'),
      GemCard(
        child: MonBarras(
          filas: [
            for (final i in d.iglesias)
              MonFila(i.name, i.total, color: GemPalette.emerald),
          ],
          vacio: 'No cambió nada de ninguna iglesia en este periodo.',
        ),
      ),
      const SizedBox(height: 16),
      MonTitulo(
        'Equipos',
        detalle: d.dispositivos.isEmpty
            ? null
            : 'Navegadores y teléfonos vinculados a la cuenta.',
      ),
      GemCard(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        child: d.dispositivos.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No tiene equipos vinculados.',
                  style: TextStyle(color: GemPalette.textMuted),
                ),
              )
            : Column(
                children: [
                  for (final (i, x) in d.dispositivos.indexed) ...[
                    if (i > 0) Divider(height: 1, color: GemPalette.borderSoft),
                    _equipo(x),
                  ],
                ],
              ),
      ),
      const SizedBox(height: 16),
      const MonTitulo(
        'Direcciones de conexión',
        detalle: 'Desde dónde entró en el periodo y cuántas veces.',
      ),
      GemCard(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        child: d.ips.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Sin conexiones registradas en este periodo.',
                  style: TextStyle(color: GemPalette.textMuted),
                ),
              )
            : Column(
                children: [
                  for (final (i, x) in d.ips.indexed) ...[
                    if (i > 0) Divider(height: 1, color: GemPalette.borderSoft),
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.public, color: GemPalette.sapphire),
                      title: Text(
                        x.ip,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${monNum(x.veces)} ${x.veces == 1 ? 'vez' : 'veces'} · '
                        'última ${monHace(x.ultimaVez)}',
                        style: TextStyle(color: GemPalette.textMuted),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    ];
  }

  Widget _encabezado(MonAdmin a, DateFormat fecha) {
    final (color, estado) = monEstado(a);
    final permisos = <String>[
      if (a.esPrincipal) 'Todos los permisos',
      if (!a.esPrincipal && a.permisosGlobales.isNotEmpty)
        '${a.permisosGlobales.length} ${a.permisosGlobales.length == 1 ? 'permiso general' : 'permisos generales'}',
      if (!a.esPrincipal && a.permisosPorIglesia > 0)
        '${a.permisosPorIglesia} ${a.permisosPorIglesia == 1 ? 'permiso' : 'permisos'} en sus iglesias',
    ];
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MonAvatar(admin: a, tam: 58),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.nombre,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      '@${a.username}',
                      style: TextStyle(color: GemPalette.textMuted),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        GemBadge(label: estado, color: color),
                        if (a.esPrincipal)
                          GemBadge(label: 'Principal', color: GemPalette.topaz),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _dato(
            Icons.event_available_outlined,
            'Cuenta creada',
            a.creado == null ? 'Sin fecha' : fecha.format(a.creado!),
          ),
          _dato(
            Icons.login_rounded,
            'Último ingreso',
            monHace(a.ultimoIngreso),
          ),
          _dato(
            Icons.touch_app_outlined,
            'Última actividad',
            monHace(a.ultimaActividad),
          ),
          _dato(
            Icons.devices_outlined,
            'Equipos',
            '${a.dispositivosTotal} vinculados, ${a.dispositivosActivos} '
                '${a.dispositivosActivos == 1 ? 'activo' : 'activos'}'
                ' (${a.dispositivosWeb} web, ${a.dispositivosApp} app)',
          ),
          if (permisos.isNotEmpty)
            _dato(Icons.key_outlined, 'Permisos', permisos.join(' · ')),
          if (a.iglesias.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final i in a.iglesias)
                  GemBadge(label: i.name, color: GemPalette.emerald),
              ],
            ),
          ] else if (!a.esPrincipal)
            _dato(Icons.church_outlined, 'Iglesias', 'Sin iglesias asignadas'),
        ],
      ),
    );
  }

  Widget _dato(IconData icono, String etiqueta, String valor) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icono, size: 17, color: GemPalette.textMuted),
        const SizedBox(width: 8),
        SizedBox(
          width: 118,
          child: Text(
            etiqueta,
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
          ),
        ),
        Expanded(child: Text(valor, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );

  Widget _equipo(MonDispositivo x) {
    final estado = switch (x.estado) {
      'APPROVED' => 'Aprobado',
      'PENDING' => 'Pendiente',
      'REVOKED' => 'Revocado',
      'REJECTED' => 'Rechazado',
      'SIGNED_OUT' => 'Sesión cerrada',
      '' => '',
      _ => x.estado,
    };
    final lineas = [
      [
        if (x.navegador != null) x.navegador!,
        if (estado.isNotEmpty) estado,
      ].join(' · '),
      [
        if (x.ip != null) x.ip!,
        x.enLinea ? 'en línea ahora' : 'visto ${monHace(x.ultimaVez)}',
      ].join(' · '),
    ].where((s) => s.isNotEmpty).join('\n');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            x.tipo == 'APP' ? Icons.phone_android : Icons.laptop_chromebook,
            color: GemPalette.sapphire,
            size: 28,
          ),
          Positioned(
            right: -3,
            bottom: -2,
            child: Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: x.enLinea ? GemPalette.emerald : GemPalette.textMuted,
                border: Border.all(color: GemPalette.surface, width: 2),
              ),
            ),
          ),
        ],
      ),
      title: Text(
        x.nombre,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        lineas,
        style: TextStyle(color: GemPalette.textMuted, height: 1.35),
      ),
      isThreeLine: lineas.contains('\n'),
    );
  }
}
