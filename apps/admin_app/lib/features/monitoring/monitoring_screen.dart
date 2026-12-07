import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/services/monitoring_service.dart';
import '../../core/state/locator.dart';
import '../../core/theme/amanecer.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'monitoring_widgets.dart';

/// Monitoreo de los administradores, para la cuenta principal desde su
/// dispositivo principal: quién está en línea, cuánto y cuándo trabaja cada
/// cuenta, en qué, las alertas de acceso y el registro completo.
class MonitoringScreen extends StatefulWidget {
  const MonitoringScreen({super.key, this.servicio});

  /// Por defecto el del Locator; las pruebas pasan uno falso.
  final MonitoringService? servicio;

  @override
  State<MonitoringScreen> createState() => _MonitoringScreenState();
}

class _MonitoringScreenState extends State<MonitoringScreen> {
  MonitoringService get _srv => widget.servicio ?? Locator.monitoring;

  int _dias = 30;
  late DateTime _desde;
  late DateTime _hasta;
  MonOverview? _datos;
  bool _cargando = true;
  String? _error;
  final _scroll = ScrollController();
  final _registro = GlobalKey<MonRegistroState>();

  @override
  void initState() {
    super.initState();
    _calcularRango();
    _scroll.addListener(_alDesplazar);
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

  void _alDesplazar() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.pixels > p.maxScrollExtent - 500) {
      _registro.currentState?.cargarMas();
    }
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final d = await _srv.overview(from: _desde, to: _hasta);
      if (mounted) setState(() => _datos = d);
    } catch (e) {
      if (mounted) setState(() => _error = userMessageFor(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  void _abrirAdmin(String id) {
    final a = _datos?.admins.where((x) => x.id == id).firstOrNull;
    context.push('/monitoring/${Uri.encodeComponent(id)}', extra: a?.nombre);
  }

  @override
  Widget build(BuildContext context) {
    final d = _datos;
    return ConAmanecer(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: GemAppBar(title: const Text('Monitoreo')),
        body: RefreshIndicator(
          onRefresh: _cargar,
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: [
              Text(
                'Lo que hace cada administrador en el panel y en la app: '
                'quién está en línea, a qué horas trabaja, qué cambia y '
                'los intentos de acceso que merecen una mirada.',
                style: TextStyle(color: GemPalette.textMuted, height: 1.4),
              ),
              const SizedBox(height: 12),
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
              if (d != null) ...[
                const SizedBox(height: 18),
                const MonTitulo(
                  'Registro',
                  detalle:
                      'Cada acción con su hora, la cuenta, el equipo y la '
                      'dirección desde donde se hizo.',
                ),
                MonRegistro(
                  key: _registro,
                  servicio: _srv,
                  desde: _desde,
                  hasta: _hasta,
                  admins: d.admins,
                  onAbrirAdmin: _abrirAdmin,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _contenido(MonOverview d) {
    final t = d.totales;
    final total = d.admins.length;
    return [
      MonKpis(
        items: [
          MonKpi(
            etiqueta: 'En línea ahora',
            valor: monNum(t.enLinea),
            sub: 'de ${monNum(total)} ${total == 1 ? 'cuenta' : 'cuentas'}',
            color: GemPalette.emerald,
            icono: Icons.wifi_tethering,
          ),
          MonKpi(
            etiqueta: 'Con actividad',
            valor: monNum(t.adminsConActividad),
            sub: 'Cuentas que hicieron algo',
            color: GemPalette.sapphire,
            icono: Icons.groups_2_outlined,
          ),
          MonKpi(
            etiqueta: 'Cambios',
            valor: monNum(t.cambios),
            sub: 'Anuncios, eventos, informes, iglesias…',
            color: GemPalette.amethyst,
            icono: Icons.edit_note,
          ),
          MonKpi(
            etiqueta: 'Ingresos',
            valor: monNum(t.ingresos),
            sub: 'Web y app',
            color: GemPalette.sapphire,
            icono: Icons.login_rounded,
          ),
          MonKpi(
            etiqueta: 'Intentos fallidos',
            valor: monNum(t.fallidos),
            sub: 'Contraseña, número o acceso negado',
            color: GemPalette.ruby,
            icono: Icons.gpp_maybe_outlined,
          ),
          MonKpi(
            etiqueta: 'Alertas',
            valor: monNum(t.alertas),
            sub: t.alertas == 0 ? 'Todo en orden' : 'Revísalas abajo',
            color: GemPalette.topazText,
            icono: Icons.notifications_active_outlined,
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (d.alertas.isNotEmpty) ...[
        const MonTitulo('Alertas'),
        GemCard(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Column(
            children: [
              for (final a in d.alertas)
                MonAlertaTile(
                  alerta: a,
                  onTap: a.adminId == null
                      ? null
                      : () => _abrirAdmin(a.adminId!),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],
      MonTitulo(
        'Administradores',
        detalle: d.admins.isEmpty
            ? null
            : 'Toca una cuenta para ver su detalle.',
      ),
      if (d.admins.isEmpty)
        Text(
          'Todavía no hay otras cuentas.',
          style: TextStyle(color: GemPalette.textMuted),
        ),
      for (final a in d.admins) ...[
        _AdminCard(admin: a, onTap: () => _abrirAdmin(a.id)),
        const SizedBox(height: 10),
      ],
      const SizedBox(height: 6),
      const MonTitulo('Actividad por día'),
      GemCard(child: MonGraficoDias(serie: d.serie)),
      const SizedBox(height: 16),
      const MonTitulo(
        'Cuándo se trabaja',
        detalle: 'Acciones por día de la semana y hora, en hora de Colombia.',
      ),
      GemCard(child: MonMapaCalor(datos: d.mapaCalor)),
      const SizedBox(height: 16),
      const MonTitulo('En qué se trabaja'),
      GemCard(
        child: MonBarras(
          filas: [
            for (final c in d.categorias.where((c) => c.total > 0))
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
    ];
  }
}

/// Tarjeta de un administrador: estado, actividad del periodo y lo último
/// que hizo.
class _AdminCard extends StatelessWidget {
  const _AdminCard({required this.admin, required this.onTap});
  final MonAdmin admin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = admin;
    final (color, estado) = monEstado(a);
    final ultima = a.ultimaAccion;
    final iglesias = a.iglesias.map((i) => i.name).toList();
    return GemCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MonAvatar(admin: a),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            a.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (a.esPrincipal) ...[
                          const SizedBox(width: 6),
                          GemBadge(label: 'Principal', color: GemPalette.topaz),
                        ],
                      ],
                    ),
                    Text(
                      '@${a.username}',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      estado,
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: GemPalette.textMuted),
            ],
          ),
          const SizedBox(height: 12),
          MonSparkline(valores: a.serie),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              _cifra('Cambios', a.totales.cambios, GemPalette.sapphire),
              _cifra('Ingresos', a.totales.ingresos, GemPalette.emerald),
              _cifra(
                'Fallidos',
                a.totales.fallidos,
                a.totales.fallidos > 0 ? GemPalette.ruby : GemPalette.textMuted,
              ),
              _cifra(
                a.dispositivosTotal == 1 ? 'Equipo' : 'Equipos',
                a.dispositivosTotal,
                GemPalette.textMuted,
              ),
            ],
          ),
          if (iglesias.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              iglesias.length <= 2
                  ? iglesias.join(' · ')
                  : '${iglesias.take(2).join(' · ')} y ${iglesias.length - 2} más',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
            ),
          ] else if (!a.esPrincipal) ...[
            const SizedBox(height: 8),
            Text(
              'Sin iglesias asignadas',
              style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
            ),
          ],
          if (ultima != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  monCategoria(ultima.categoria).icono,
                  size: 15,
                  color: monCategoria(ultima.categoria).color,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Último: ${ultima.etiqueta}'
                    '${ultima.createdAt == null ? '' : ', ${monHace(ultima.createdAt)}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: GemPalette.textPrimary.withValues(alpha: 0.85),
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _cifra(String etiqueta, int n, Color color) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: monNum(n),
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
        TextSpan(
          text: ' $etiqueta',
          style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
        ),
      ],
    ),
  );
}
