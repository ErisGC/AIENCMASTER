import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/coach_card.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../member/member_session.dart';
import '../reports/informes_en_curso.dart';
import 'metricas_pendientes.dart';

/// Rangos rápidos de las métricas. El elegido se recuerda; las fechas a mano
/// valen solo mientras la app esté abierta.
enum RangoPanel { mes, anterior, trimestre, anio, fechas }

const _etiquetasRango = {
  RangoPanel.mes: 'Este mes',
  RangoPanel.anterior: 'Mes anterior',
  RangoPanel.trimestre: '3 meses',
  RangoPanel.anio: 'Este año',
};

const _kRango = 'aienc_panel_rango';
const _kOcultar = 'aienc_panel_ocultar_cifras';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    this.showcaseKey,
    this.coachCard,
    this.onReplayTutorial,
  });

  /// Clave del spotlight del tutorial sobre la cabecera del panel. Si es null,
  /// la cabecera se renderiza sin envoltura de showcase.
  final GlobalKey? showcaseKey;

  /// Tarjeta del recorrido que se muestra al iluminar la cabecera. La arma el
  /// HomeShell (consciente de rol e iglesia) para centralizar el texto.
  final Widget? coachCard;

  /// Reinvoca el tutorial manualmente (botón de ayuda de la cabecera).
  final VoidCallback? onReplayTutorial;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final InformesEnCurso _s = InformesEnCurso.I;

  /// Métricas como las devolvió el servidor (o la memoria del teléfono).
  MetricsTimeline? _metrics;

  /// Rango e iglesia a los que corresponden [_metrics].
  String? _claveMostrada;

  /// Marca de [InformesEnCurso] con la que se pidieron [_metrics]: lo creado
  /// o eliminado después se suma al pintar.
  int _marcaDatos = -1;

  bool _loading = true;

  /// Se cambió el rango y lo nuevo no estaba en el teléfono: las cifras
  /// anteriores se atenúan mientras llega.
  bool _cambiandoRango = false;
  bool _sinRed = false;
  String? _error;
  int _cargaVigente = 0;

  /// Iglesia con la que se pidieron las métricas (cambia si se cambia la
  /// iglesia activa).
  String? _iglesia;

  RangoPanel _rango = RangoPanel.mes;

  /// Oculta los montos (por ejemplo, al mostrar el teléfono en una reunión).
  bool _ocultarCifras = false;

  // Por defecto, el mes en curso: del día 1 a hoy. Para comparar meses se
  // amplía con los atajos o con el calendario de arriba.
  late DateTime _from;
  late DateTime _to;

  /// "1 – 11 nov 2026", "20 oct – 11 nov 2026" o con los dos años.
  String get _rangoTexto {
    final largo = DateFormat('d MMM yyyy', 'es');
    if (_from.year != _to.year) {
      return '${largo.format(_from)} – ${largo.format(_to)}';
    }
    if (_from.month != _to.month) {
      return '${DateFormat('d MMM', 'es').format(_from)} – ${largo.format(_to)}';
    }
    return '${_from.day} – ${largo.format(_to)}';
  }

  @override
  void initState() {
    super.initState();
    _ponerRango(RangoPanel.mes);
    _iglesia = Locator.authState.activeChurchId;
    _s.addListener(_alMoverInformes);
    Locator.reports.cambios.addListener(_alCambiar);
    Locator.authState.addListener(_alCambiarSesion);
    _iniciar();
  }

  @override
  void dispose() {
    _s.removeListener(_alMoverInformes);
    Locator.reports.cambios.removeListener(_alCambiar);
    Locator.authState.removeListener(_alCambiarSesion);
    super.dispose();
  }

  /// Recupera el rango y la preferencia de cifras de la última vez y carga.
  Future<void> _iniciar() async {
    try {
      final p = await SharedPreferences.getInstance();
      final r = RangoPanel.values
          .where((e) => e.name == p.getString(_kRango))
          .firstOrNull;
      if (r != null && r != RangoPanel.fechas) _ponerRango(r);
      _ocultarCifras = p.getBool(_kOcultar) ?? false;
    } catch (_) {
      // Sin preferencias: el mes en curso, con las cifras a la vista.
    }
    if (mounted) _load();
  }

  void _ponerRango(RangoPanel r) {
    final hoy = DateTime.now();
    final dia = DateTime(hoy.year, hoy.month, hoy.day);
    _rango = r;
    switch (r) {
      case RangoPanel.mes:
        _from = DateTime(hoy.year, hoy.month, 1);
        _to = dia;
      case RangoPanel.anterior:
        _from = DateTime(hoy.year, hoy.month - 1, 1);
        _to = DateTime(hoy.year, hoy.month, 0);
      case RangoPanel.trimestre:
        _from = DateTime(hoy.year, hoy.month - 2, 1);
        _to = dia;
      case RangoPanel.anio:
        _from = DateTime(hoy.year, 1, 1);
        _to = dia;
      case RangoPanel.fechas:
        break;
    }
  }

  Future<void> _guardarPreferencias() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_rango != RangoPanel.fechas) await p.setString(_kRango, _rango.name);
      await p.setBool(_kOcultar, _ocultarCifras);
    } catch (_) {
      // Si no se guarda, vale mientras la app esté abierta.
    }
  }

  void _elegirRango(RangoPanel r) {
    if (!mounted || r == _rango) return;
    Ajustes.I.tocar();
    setState(() => _ponerRango(r));
    _guardarPreferencias();
    _load();
  }

  void _alternarCifras() {
    Ajustes.I.tocar();
    setState(() => _ocultarCifras = !_ocultarCifras);
    _guardarPreferencias();
  }

  void _alMoverInformes() {
    if (mounted) setState(() {});
  }

  /// Se creó o eliminó un informe: las cifras se ponen al día por detrás. Si
  /// ese refresco falla no avisa, porque taparía el aviso de la acción (por
  /// ejemplo, "No se guardó el informe… Revisar"), que es el que importa.
  void _alCambiar() {
    if (mounted) _load(avisar: false);
  }

  /// Si cambia la iglesia activa, las métricas son otras.
  void _alCambiarSesion() {
    final iglesia = Locator.authState.activeChurchId;
    if (!mounted || iglesia == _iglesia) return;
    _iglesia = iglesia;
    _load();
  }

  static String _dia(DateTime d) => d.toIso8601String().substring(0, 10);

  /// Con [avisar] en false (refrescos que nadie pidió), un fallo no muestra
  /// aviso abajo; las cifras siguen como estaban.
  Future<void> _load({bool avisar = true}) async {
    // Puede llegar desde el botón de un aviso, que sobrevive a la pantalla.
    if (!mounted) return;
    final mia = ++_cargaVigente;
    final iglesia = Locator.authState.activeChurchId;
    _iglesia = iglesia;
    final clave = 'panel|${iglesia ?? '*'}|${_dia(_from)}|${_dia(_to)}';
    final marca = _s.marca;
    final habiaDatos = _metrics != null;
    setState(() {
      _loading = true;
      _error = null;
      _cambiandoRango = habiaDatos && _claveMostrada != clave;
    });
    try {
      final pedido = Locator.reports.metrics(
        churchId: iglesia,
        fromDate: _from,
        toDate: _to,
        enCache: (m) {
          // Un refresco no pisa lo que se ve con algo más viejo.
          if (!mounted || mia != _cargaVigente || _claveMostrada == clave) {
            return;
          }
          setState(() {
            _metrics = m;
            _claveMostrada = clave;
            _marcaDatos = _s.marcaDeCarga(clave);
            _cambiandoRango = false;
          });
        },
      );
      final m = habiaDatos
          ? await Sincronia.I.seguir(pedido, silencioso: true)
          : await pedido;
      if (!mounted || mia != _cargaVigente) return;
      _s.anotarCarga(clave, marca);
      setState(() {
        _metrics = m;
        _claveMostrada = clave;
        _marcaDatos = marca;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted || mia != _cargaVigente) return;
      final hayDeEste = _claveMostrada == clave;
      setState(() {
        if (hayDeEste) {
          _sinRed = Sincronia.esDeRed(e);
        } else {
          // Las cifras que se veían son de otro rango: no sirven.
          _metrics = null;
          _claveMostrada = null;
          _error = Sincronia.motivoDe(e);
        }
      });
      if (avisar && hayDeEste && !Sincronia.esDeRed(e)) {
        Sincronia.I.avisarFallo(
          'No se pudieron actualizar las métricas',
          e,
          accion: 'Reintentar',
          alAccion: () {
            if (mounted) _load();
          },
        );
      }
    } finally {
      if (mounted && mia == _cargaVigente) {
        setState(() {
          _loading = false;
          _cambiandoRango = false;
        });
      }
    }
  }

  /// Sin datos (cargando o con error) las cifras van como "—": un $0 se
  /// confundía con un período sin ofrendas.
  String _cifra(MetricsTimeline? m, String Function() valor) =>
      m == null ? '—' : valor();

  String _dinero(MetricsTimeline? m, double v) =>
      _cifra(m, () => _ocultarCifras ? r'$ •••••' : _formatCop(v));

  @override
  Widget build(BuildContext context) {
    final base = _metrics;
    final movimientos = base == null
        ? const <MovimientoInforme>[]
        : _s.movimientos(_marcaDatos);
    // Lo creado o eliminado aquí se ve en las cifras sin esperar al servidor.
    final m = base == null
        ? null
        : ajustarMetricas(
            base,
            movimientos,
            iglesiaId: _iglesia,
            desde: _from,
            hasta: _to,
          );
    final porConfirmar = base == null
        ? 0
        : _s.creaciones
              .where(
                (c) =>
                    c.creando &&
                    entraEnMetricas(
                      c.vista,
                      iglesiaId: _iglesia,
                      desde: _from,
                      hasta: _to,
                    ),
              )
              .length;
    final offerings = m == null
        ? 0.0
        : m.offerings.fold<double>(0, (a, p) => a + p.total);
    final expenses = m == null
        ? 0.0
        : m.expenses.fold<double>(0, (a, p) => a + p.total);
    final attendance = m == null
        ? 0
        : m.attendance.fold<int>(0, (a, p) => a + p.total.toInt());
    final net = offerings - expenses;
    final mensual = m == null ? const <_MonthlyRow>[] : _monthlyData(m);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
        children: [
          _buildHeader(context),
          const SizedBox(height: 8),
          _atajos(),
          if (_sinRed && m != null) const AvisoSinConexion(),
          if (_error != null) ...[
            const SizedBox(height: 8),
            GemErrorBanner(message: _error!),
          ],
          const SizedBox(height: 12),
          AnimatedOpacity(
            opacity: _cambiandoRango ? 0.5 : 1,
            duration: duracionSuave(context, 160),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.6,
                  children: [
                    KpiTile(
                      label: 'Ofrendas',
                      value: _dinero(m, offerings),
                      subtitle: 'Total del período',
                      borderGradient: GemPalette.sapphireEmeraldGradient,
                      icon: Icons.savings_outlined,
                    ),
                    KpiTile(
                      label: 'Egresos',
                      value: _dinero(m, expenses),
                      subtitle: 'Gastos reportados',
                      borderGradient: LinearGradient(
                        colors: [GemPalette.ruby, GemPalette.topaz],
                      ),
                      icon: Icons.payments_outlined,
                    ),
                    KpiTile(
                      label: 'Balance',
                      value: _dinero(m, net),
                      subtitle: 'Ofrendas − egresos',
                      borderGradient: LinearGradient(
                        colors: [GemPalette.topaz, GemPalette.emerald],
                      ),
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                    KpiTile(
                      label: 'Asistencia',
                      value: _cifra(
                        m,
                        () => NumberFormat.decimalPattern(
                          'es',
                        ).format(attendance),
                      ),
                      subtitle: 'Suma del período',
                      borderGradient: LinearGradient(
                        colors: [GemPalette.sapphire, GemPalette.amethyst],
                      ),
                      icon: Icons.group_outlined,
                    ),
                  ],
                ),
                if (porConfirmar > 0) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 15,
                        color: GemPalette.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          porConfirmar == 1
                              ? 'Incluye un informe que se está guardando.'
                              : 'Incluye $porConfirmar informes que se están guardando.',
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 20),
                GemCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Ofrendas vs Egresos por mes',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 220,
                        child: m == null
                            ? _sinGrafico()
                            : mensual.isEmpty
                            ? _emptyChart()
                            : _buildBarChart(mensual),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                GemCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Asistencia mensual',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 200,
                        child: m == null
                            ? _sinGrafico()
                            : mensual.isEmpty
                            ? _emptyChart()
                            : _buildLineChart(mensual),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Gráfico todavía sin datos: silueta mientras llegan; vacío si fallaron.
  Widget _sinGrafico() => _loading
      ? const Esqueleto(filas: 3, conAvatar: false, alto: 60)
      : _emptyChart();

  /// Atajos de rango y el botón para ocultar los montos.
  Widget _atajos() {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final e in _etiquetasRango.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(e.value),
                      selected: _rango == e.key,
                      onSelected: (_) => _elegirRango(e.key),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: _ocultarCifras ? 'Mostrar los montos' : 'Ocultar los montos',
          icon: Icon(
            _ocultarCifras
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
          onPressed: _alternarCifras,
        ),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final hasReplay = widget.onReplayTutorial != null;
    final header = GemSectionHeader(
      eyebrow: 'Panel',
      title: 'Resumen',
      subtitle: _rangoTexto,
      margin: EdgeInsets.zero,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasReplay)
            IconButton(
              icon: const Icon(Icons.help_outline),
              onPressed: widget.onReplayTutorial,
              tooltip: 'Ver el tutorial',
            ),
          IconButton(
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: _pickRange,
            tooltip: 'Elegir las fechas',
          ),
          IconButton(
            icon: const Icon(Icons.how_to_reg_outlined),
            tooltip: 'Hermanos: solicitudes, urgentes y denuncias',
            onPressed: () => context.push('/hermanos'),
          ),
          IconButton(
            icon: const Icon(Icons.people_alt_outlined),
            tooltip: 'Cambiar al modo hermano',
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Modo hermano'),
                  content: const Text(
                    'Pasas al muro, la oración, el directorio y los mensajes. '
                    'Tu sesión de administración queda guardada para volver.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Cambiar'),
                    ),
                  ],
                ),
              );
              if (ok != true) return;
              await Locator.modo.set(AppMode.member);
              await Locator.member.bootstrap();
            },
          ),
        ],
      ),
    );

    if (widget.showcaseKey != null && widget.coachCard != null) {
      return Showcase.withWidget(
        key: widget.showcaseKey!,
        height: coachHeight(context),
        width: coachWidth(context),
        container: widget.coachCard!,
        child: header,
      );
    }
    return header;
  }

  Widget _emptyChart() => Center(
    child: Text(
      'Sin datos en este rango',
      style: TextStyle(color: GemPalette.textMuted),
    ),
  );

  List<_MonthlyRow> _monthlyData(MetricsTimeline m) {
    final map = <String, _MonthlyRow>{};
    for (final p in m.offerings) {
      map.putIfAbsent(p.month, () => _MonthlyRow(month: p.month)).offerings =
          p.total;
    }
    for (final p in m.expenses) {
      map.putIfAbsent(p.month, () => _MonthlyRow(month: p.month)).expenses =
          p.total;
    }
    for (final p in m.attendance) {
      map.putIfAbsent(p.month, () => _MonthlyRow(month: p.month)).attendance =
          p.total;
    }
    final list = map.values.toList()
      ..sort((a, b) => a.month.compareTo(b.month));
    return list;
  }

  Widget _buildBarChart(List<_MonthlyRow> data) {
    final maxV = data
        .map((r) => [r.offerings, r.expenses])
        .expand((e) => e)
        .fold<double>(1, (m, v) => v > m ? v : m);
    return BarChart(
      BarChartData(
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(
            color: GemPalette.borderSoft.withValues(alpha: 0.4),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        maxY: maxV * 1.15,
        // Con los montos ocultos, las barras siguen comparando meses pero sin
        // cifras ni globos al tocarlas.
        barTouchData: BarTouchData(enabled: !_ocultarCifras),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: !_ocultarCifras,
              reservedSize: 44,
              getTitlesWidget: (v, _) => Text(
                _shortCop(v),
                style: TextStyle(color: GemPalette.textMuted, fontSize: 10),
              ),
            ),
          ),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (v, _) {
                final idx = v.toInt();
                if (idx < 0 || idx >= data.length) return const SizedBox();
                return Text(
                  _formatMonth(data[idx].month),
                  style: TextStyle(color: GemPalette.textMuted, fontSize: 10),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < data.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: data[i].offerings,
                  color: GemPalette.emerald,
                  width: 10,
                  borderRadius: BorderRadius.circular(3),
                ),
                BarChartRodData(
                  toY: data[i].expenses,
                  color: GemPalette.ruby,
                  width: 10,
                  borderRadius: BorderRadius.circular(3),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildLineChart(List<_MonthlyRow> data) {
    final maxV = data
        .map((r) => r.attendance)
        .fold<double>(1, (m, v) => v > m ? v : m);
    final spots = [
      for (var i = 0; i < data.length; i++)
        FlSpot(i.toDouble(), data[i].attendance),
    ];
    return LineChart(
      LineChartData(
        maxY: maxV * 1.2,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(
            color: GemPalette.borderSoft.withValues(alpha: 0.4),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              getTitlesWidget: (v, _) => Text(
                v.toInt().toString(),
                style: TextStyle(color: GemPalette.textMuted, fontSize: 10),
              ),
            ),
          ),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              getTitlesWidget: (v, _) {
                final idx = v.toInt();
                if (idx < 0 || idx >= data.length) return const SizedBox();
                return Text(
                  _formatMonth(data[idx].month),
                  style: TextStyle(color: GemPalette.textMuted, fontSize: 10),
                );
              },
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            color: GemPalette.sapphire,
            barWidth: 3,
            dotData: const FlDotData(show: true),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  GemPalette.sapphire.withValues(alpha: 0.35),
                  GemPalette.sapphire.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickRange() async {
    final res = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
      initialDateRange: DateTimeRange(start: _from, end: _to),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: Theme.of(ctx).colorScheme.copyWith(
            primary: GemPalette.sapphire,
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (res != null && mounted) {
      setState(() {
        _rango = RangoPanel.fechas;
        _from = res.start;
        _to = res.end;
      });
      _load();
    }
  }

  String _formatMonth(String yyyyMm) {
    final parts = yyyyMm.split('-');
    if (parts.length != 2) return yyyyMm;
    final y = int.tryParse(parts[0]) ?? 2026;
    final mo = int.tryParse(parts[1]) ?? 1;
    return DateFormat('MMM', 'es').format(DateTime(y, mo));
  }

  String _formatCop(double v) => NumberFormat.currency(
    locale: 'es-CO',
    symbol: r'$',
    decimalDigits: 0,
  ).format(v);

  String _shortCop(double v) {
    if (v.abs() >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
    if (v.abs() >= 1000) return '${(v / 1000).toStringAsFixed(0)}K';
    return v.toStringAsFixed(0);
  }
}

class _MonthlyRow {
  final String month;
  double offerings = 0;
  double expenses = 0;
  double attendance = 0;
  _MonthlyRow({required this.month});
}
