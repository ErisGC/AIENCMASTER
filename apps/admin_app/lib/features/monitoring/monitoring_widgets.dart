import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../core/api/api_client.dart';
import '../../core/services/monitoring_service.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/gem_widgets.dart';

/*
 * Piezas comunes del monitoreo: categorías con su color e ícono, avatar con
 * el punto de estado, mapa de calor, serie por día, barras y el registro con
 * filtros y carga por páginas.
 */

/// Una categoría del registro, como la nombra la API.
class MonCat {
  const MonCat(this.clave, this.etiqueta, this.icono, this._color);
  final String clave;
  final String etiqueta;
  final IconData icono;
  final Color Function() _color;
  Color get color => _color();
}

final List<MonCat> monCategorias = [
  MonCat('acceso', 'Accesos', Icons.login_rounded, () => GemPalette.sapphire),
  MonCat(
    'fallido',
    'Intentos fallidos',
    Icons.gpp_maybe_outlined,
    () => GemPalette.ruby,
  ),
  MonCat(
    'anuncios',
    'Anuncios',
    Icons.campaign_outlined,
    () => GemPalette.topazText,
  ),
  MonCat('eventos', 'Eventos', Icons.event_outlined, () => GemPalette.amethyst),
  MonCat(
    'informes',
    'Informes',
    Icons.assignment_outlined,
    () => GemPalette.emerald,
  ),
  MonCat(
    'iglesias',
    'Iglesias',
    Icons.church_outlined,
    () => GemPalette.current.isDark
        ? const Color(0xFF5AA9E6)
        : const Color(0xFF1E6FA6),
  ),
  MonCat(
    'cuentas',
    'Cuentas y permisos',
    Icons.admin_panel_settings_outlined,
    () => GemPalette.current.isDark
        ? const Color(0xFFB08AD6)
        : const Color(0xFF5E3F96),
  ),
  MonCat('portal', 'Portal', Icons.web_outlined, () => GemPalette.emerald),
  MonCat('perfil', 'Perfil', Icons.person_outline, () => GemPalette.textMuted),
  MonCat('otros', 'Otros', Icons.more_horiz, () => GemPalette.textMuted),
];

MonCat monCategoria(String clave) => monCategorias.firstWhere(
  (c) => c.clave == clave,
  orElse: () => monCategorias.last,
);

final _num = NumberFormat.decimalPattern('es');
String monNum(int n) => _num.format(n);

/// "hace 5 min", "hace 3 h", "ayer a las 9:40", "2 dic".
String monHace(DateTime? t, {DateTime? ahora}) {
  if (t == null) return 'nunca';
  final now = ahora ?? DateTime.now();
  final d = now.difference(t);
  if (d.inSeconds < 60) return 'hace un momento';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  final hoy = DateTime(now.year, now.month, now.day);
  final dia = DateTime(t.year, t.month, t.day);
  final hora = DateFormat('H:mm', 'es').format(t);
  if (dia == hoy) return 'hace ${d.inHours} h';
  if (hoy.difference(dia).inDays == 1) return 'ayer a las $hora';
  if (hoy.difference(dia).inDays < 7) {
    return '${DateFormat('EEEE', 'es').format(t)} a las $hora';
  }
  return DateFormat(t.year == now.year ? 'd MMM' : 'd MMM y', 'es').format(t);
}

/// Encabezado de un día en el registro: "Hoy", "Ayer", "lunes 1 de diciembre".
String monTituloDia(DateTime dia, {DateTime? ahora}) {
  final now = ahora ?? DateTime.now();
  final hoy = DateTime(now.year, now.month, now.day);
  final d = DateTime(dia.year, dia.month, dia.day);
  final dif = hoy.difference(d).inDays;
  if (dif == 0) return 'Hoy';
  if (dif == 1) return 'Ayer';
  return DateFormat(
    d.year == now.year ? "EEEE d 'de' MMMM" : "EEEE d 'de' MMMM 'de' y",
    'es',
  ).format(d);
}

/// Color, ícono y texto de cada estado de un administrador.
(Color, String) monEstado(MonAdmin a) => switch (a.estado) {
  EstadoAdmin.enLinea => (GemPalette.emerald, 'En línea'),
  EstadoAdmin.reciente => (
    GemPalette.sapphire,
    a.ultimaActividad == null
        ? 'Activo esta semana'
        : 'Activo ${monHace(a.ultimaActividad)}',
  ),
  EstadoAdmin.inactivo => (
    GemPalette.textMuted,
    a.ultimaActividad == null
        ? 'Sin actividad registrada'
        : 'Sin actividad desde ${monHace(a.ultimaActividad)}',
  ),
  EstadoAdmin.desactivado => (GemPalette.ruby, 'Cuenta desactivada'),
};

Color monColorNivel(NivelAlerta n) => switch (n) {
  NivelAlerta.alta => GemPalette.ruby,
  NivelAlerta.media => GemPalette.topazText,
  NivelAlerta.baja => GemPalette.sapphire,
};

String monEtiquetaNivel(NivelAlerta n) => switch (n) {
  NivelAlerta.alta => 'Alta',
  NivelAlerta.media => 'Media',
  NivelAlerta.baja => 'Baja',
};

/// Título de bloque dentro de las pantallas de monitoreo.
class MonTitulo extends StatelessWidget {
  const MonTitulo(this.texto, {super.key, this.detalle});
  final String texto;
  final String? detalle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(texto, style: Theme.of(context).textTheme.titleLarge),
          if (detalle != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                detalle!,
                style: TextStyle(
                  color: GemPalette.textMuted,
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Avatar con foto o iniciales, y el punto de estado en la esquina.
class MonAvatar extends StatelessWidget {
  const MonAvatar({super.key, required this.admin, this.tam = 46});
  final MonAdmin admin;
  final double tam;

  @override
  Widget build(BuildContext context) {
    final (color, texto) = monEstado(admin);
    final foto = admin.profilePhotoUrl;
    final iniciales = Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(gradient: GemPalette.primaryGradient),
      child: Text(
        admin.iniciales,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: tam * 0.36,
        ),
      ),
    );
    return Semantics(
      label: '${admin.nombre}, $texto',
      child: SizedBox(
        width: tam,
        height: tam,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(tam * 0.3),
              child: SizedBox.expand(
                child: foto == null
                    ? iniciales
                    : Image.network(
                        foto,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => iniciales,
                      ),
              ),
            ),
            Positioned(
              right: -2,
              bottom: -2,
              child: _Punto(
                color: color,
                latido: admin.estado == EstadoAdmin.enLinea,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Punto de estado; el de "en línea" late despacio.
class _Punto extends StatefulWidget {
  const _Punto({required this.color, this.latido = false});
  final Color color;
  final bool latido;

  @override
  State<_Punto> createState() => _PuntoState();
}

class _PuntoState extends State<_Punto> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.latido && !quieto) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final punto = Container(
      width: 13,
      height: 13,
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
        border: Border.all(color: GemPalette.surface, width: 2),
      ),
    );
    if (!widget.latido) return punto;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) => Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: widget.color.withValues(alpha: 0.45 * (1 - _c.value)),
              blurRadius: 2,
              spreadRadius: 5 * _c.value,
            ),
          ],
        ),
        child: child,
      ),
      child: punto,
    );
  }
}

/// Línea chiquita con la actividad por día.
class MonSparkline extends StatelessWidget {
  const MonSparkline({super.key, required this.valores, this.alto = 34});
  final List<int> valores;
  final double alto;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: alto,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparkPainter(
          valores,
          GemPalette.sapphire,
          GemPalette.borderSoft,
        ),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.v, this.color, this.base);
  final List<int> v;
  final Color color;
  final Color base;

  @override
  void paint(Canvas canvas, Size size) {
    final linea = Paint()
      ..color = base
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      linea,
    );
    if (v.isEmpty) return;
    final maxV = v.fold<int>(0, math.max);
    if (maxV == 0) return;
    final paso = v.length == 1 ? 0.0 : size.width / (v.length - 1);
    Offset pt(int i) => Offset(
      v.length == 1 ? size.width / 2 : i * paso,
      size.height - 2 - (v[i] / maxV) * (size.height - 6),
    );
    final camino = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < v.length; i++) {
      camino.lineTo(pt(i).dx, pt(i).dy);
    }
    final area = Path.from(camino)
      ..lineTo(pt(v.length - 1).dx, size.height)
      ..lineTo(pt(0).dx, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      camino,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.v != v || old.color != color || old.base != base;
}

/// Mapa de calor: días de la semana por hora del día. Al tocar una celda se
/// dice cuántas acciones hubo en esa franja.
class MonMapaCalor extends StatefulWidget {
  const MonMapaCalor({super.key, required this.datos});

  /// 7 filas (lunes primero) por 24 horas.
  final List<List<int>> datos;

  @override
  State<MonMapaCalor> createState() => _MonMapaCalorState();
}

class _MonMapaCalorState extends State<MonMapaCalor> {
  static const _dias = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  static const _diasLargo = [
    'Los lunes',
    'Los martes',
    'Los miércoles',
    'Los jueves',
    'Los viernes',
    'Los sábados',
    'Los domingos',
  ];
  static const _margen = 34.0;

  (int, int)? _celda;

  int get _max =>
      widget.datos.expand((f) => f).fold<int>(0, (m, v) => math.max(m, v));

  @override
  Widget build(BuildContext context) {
    final maxV = _max;
    final sel = _celda;
    String pie;
    if (maxV == 0) {
      pie = 'Sin actividad en este periodo.';
    } else if (sel == null) {
      pie = 'Toca una celda para ver el detalle.';
    } else {
      final n = widget.datos[sel.$1][sel.$2];
      pie =
          '${_diasLargo[sel.$1]} de ${sel.$2}:00 a ${sel.$2 + 1}:00: '
          '${monNum(n)} ${n == 1 ? 'acción' : 'acciones'}';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, c) {
            final celda = (c.maxWidth - _margen) / 24;
            final alto = celda * 7 + 18;
            return GestureDetector(
              onTapDown: (d) {
                final x = d.localPosition.dx - _margen;
                final y = d.localPosition.dy;
                if (x < 0 || y < 0 || y > celda * 7) return;
                final h = (x / celda).floor().clamp(0, 23);
                final dia = (y / celda).floor().clamp(0, 6);
                setState(() => _celda = (dia, h));
              },
              child: SizedBox(
                height: alto,
                width: c.maxWidth,
                child: CustomPaint(
                  painter: _CalorPainter(
                    datos: widget.datos,
                    maxV: maxV,
                    dias: _dias,
                    margen: _margen,
                    seleccion: sel,
                    color: GemPalette.sapphire,
                    pico: GemPalette.topaz,
                    vacio: GemPalette.chip,
                    texto: GemPalette.textMuted,
                    borde: GemPalette.textPrimary,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Text(pie, style: TextStyle(color: GemPalette.textMuted, fontSize: 12)),
      ],
    );
  }
}

class _CalorPainter extends CustomPainter {
  _CalorPainter({
    required this.datos,
    required this.maxV,
    required this.dias,
    required this.margen,
    required this.seleccion,
    required this.color,
    required this.pico,
    required this.vacio,
    required this.texto,
    required this.borde,
  });

  final List<List<int>> datos;
  final int maxV;
  final List<String> dias;
  final double margen;
  final (int, int)? seleccion;
  final Color color;
  final Color pico;
  final Color vacio;
  final Color texto;
  final Color borde;

  void _texto(Canvas canvas, String s, Offset o, {bool centro = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: texto,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      centro
          ? Offset(o.dx - tp.width / 2, o.dy)
          : Offset(o.dx, o.dy - tp.height / 2),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final celda = (size.width - margen) / 24;
    final hueco = math.min(2.0, celda * 0.12);
    final p = Paint();
    for (var d = 0; d < 7; d++) {
      _texto(canvas, dias[d], Offset(0, d * celda + celda / 2));
      for (var h = 0; h < 24; h++) {
        final v = d < datos.length && h < datos[d].length ? datos[d][h] : 0;
        final r = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            margen + h * celda + hueco / 2,
            d * celda + hueco / 2,
            celda - hueco,
            celda - hueco,
          ),
          Radius.circular(celda * 0.22),
        );
        if (v == 0 || maxV == 0) {
          p.color = vacio;
        } else {
          final k = v / maxV;
          // De cielo tenue a zafiro, y oro en las horas pico.
          p.color = k > 0.85
              ? Color.lerp(color, pico, (k - 0.85) / 0.15)!
              : color.withValues(alpha: 0.18 + 0.82 * k);
        }
        canvas.drawRRect(r, p);
        if (seleccion == (d, h)) {
          canvas.drawRRect(
            r,
            Paint()
              ..color = borde
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }
      }
    }
    for (final h in const [0, 6, 12, 18, 23]) {
      _texto(
        canvas,
        '$h',
        Offset(margen + h * celda + celda / 2, 7 * celda + 4),
        centro: true,
      );
    }
  }

  @override
  bool shouldRepaint(_CalorPainter old) =>
      old.datos != datos ||
      old.seleccion != seleccion ||
      old.color != color ||
      old.texto != texto;
}

/// Una serie de la gráfica por día.
class MonSerie {
  const MonSerie(this.clave, this.etiqueta, this.color);
  final String clave;
  final String etiqueta;
  final Color color;
}

/// Actividad por día: cambios, ingresos e intentos fallidos.
class MonGraficoDias extends StatelessWidget {
  const MonGraficoDias({super.key, required this.serie, this.alto = 190});
  final List<MonDia> serie;
  final double alto;

  @override
  Widget build(BuildContext context) {
    final series = [
      MonSerie('cambios', 'Cambios', GemPalette.sapphire),
      MonSerie('ingresos', 'Ingresos', GemPalette.emerald),
      MonSerie('fallidos', 'Intentos fallidos', GemPalette.ruby),
    ];
    final n = serie.length;
    var maxY = 1.0;
    for (final d in serie) {
      for (final s in series) {
        maxY = math.max(maxY, d.valor(s.clave).toDouble());
      }
    }
    final paso = math.max(1, (maxY / 4).ceil()).toDouble();
    final cada = n <= 1 ? 1 : math.max(1, (n / 4).ceil());
    final df = DateFormat('d MMM', 'es');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final s in series)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 3,
                    decoration: BoxDecoration(
                      color: s.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    s.etiqueta,
                    style: TextStyle(
                      color: GemPalette.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: alto,
          child: n == 0
              ? Center(
                  child: Text(
                    'Sin datos',
                    style: TextStyle(color: GemPalette.textMuted),
                  ),
                )
              : LineChart(
                  LineChartData(
                    minY: 0,
                    maxY: paso * 4,
                    minX: 0,
                    maxX: math.max(1, n - 1).toDouble(),
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: paso,
                      getDrawingHorizontalLine: (_) => FlLine(
                        color: GemPalette.borderSoft.withValues(alpha: 0.4),
                        strokeWidth: 1,
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      rightTitles: const AxisTitles(),
                      topTitles: const AxisTitles(),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 30,
                          interval: paso,
                          getTitlesWidget: (v, _) => Text(
                            v.toInt().toString(),
                            style: TextStyle(
                              color: GemPalette.textMuted,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 24,
                          interval: cada.toDouble(),
                          getTitlesWidget: (v, _) {
                            final i = v.toInt();
                            if (i < 0 || i >= n) return const SizedBox();
                            return Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                df.format(serie[i].dia),
                                style: TextStyle(
                                  color: GemPalette.textMuted,
                                  fontSize: 10,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipColor: (_) => GemPalette.surfaceElevated,
                        getTooltipItems: (puntos) => [
                          for (final p in puntos)
                            LineTooltipItem(
                              '${p == puntos.first ? '${df.format(serie[p.x.toInt()].dia)}\n' : ''}'
                              '${series[p.barIndex].etiqueta}: ${p.y.toInt()}',
                              TextStyle(
                                color: series[p.barIndex].color,
                                fontWeight: FontWeight.w600,
                                fontSize: 11.5,
                              ),
                            ),
                        ],
                      ),
                    ),
                    lineBarsData: [
                      for (final (i, s) in series.indexed)
                        LineChartBarData(
                          spots: [
                            for (var k = 0; k < n; k++)
                              FlSpot(
                                k.toDouble(),
                                serie[k].valor(s.clave).toDouble(),
                              ),
                          ],
                          isCurved: n > 2,
                          preventCurveOverShooting: true,
                          color: s.color,
                          barWidth: 2.2,
                          dotData: FlDotData(show: n == 1),
                          belowBarData: BarAreaData(
                            show: i == 0,
                            color: s.color.withValues(alpha: 0.12),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

/// Una fila de barra horizontal.
class MonFila {
  const MonFila(
    this.etiqueta,
    this.total, {
    this.color,
    this.icono,
    this.detalle,
  });
  final String etiqueta;
  final int total;
  final Color? color;
  final IconData? icono;
  final String? detalle;
}

/// Barras horizontales con su número.
class MonBarras extends StatelessWidget {
  const MonBarras({
    super.key,
    required this.filas,
    this.vacio = 'Sin datos todavía.',
  });
  final List<MonFila> filas;
  final String vacio;

  @override
  Widget build(BuildContext context) {
    if (filas.isEmpty) {
      return Text(
        vacio,
        style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
      );
    }
    final max = filas.fold<int>(1, (m, f) => math.max(m, f.total));
    return Column(
      children: [
        for (final f in filas)
          Padding(
            padding: const EdgeInsets.only(bottom: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (f.icono != null) ...[
                      Icon(
                        f.icono,
                        size: 16,
                        color: f.color ?? GemPalette.sapphire,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        f.etiqueta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      monNum(f.total),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ),
                if (f.detalle != null)
                  Text(
                    f.detalle!,
                    style: TextStyle(
                      color: GemPalette.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: f.total / max,
                    minHeight: 6,
                    backgroundColor: GemPalette.chip,
                    valueColor: AlwaysStoppedAnimation(
                      f.color ?? GemPalette.sapphire,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Tarjeta de cifra (KPI) compacta.
class MonKpi extends StatelessWidget {
  const MonKpi({
    super.key,
    required this.etiqueta,
    required this.valor,
    required this.color,
    this.sub,
    this.icono,
  });
  final String etiqueta;
  final String valor;
  final Color color;
  final String? sub;
  final IconData? icono;

  @override
  Widget build(BuildContext context) {
    return GemCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      borderGradient: LinearGradient(
        colors: [color, color.withValues(alpha: 0.35)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icono ?? Icons.circle, size: 14, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  etiqueta.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: GemPalette.textMuted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            valor,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          if (sub != null && sub!.isNotEmpty)
            Text(
              sub!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: GemPalette.textMuted, fontSize: 11),
            ),
        ],
      ),
    );
  }
}

/// Cuadrícula de dos columnas para las cifras.
class MonKpis extends StatelessWidget {
  const MonKpis({super.key, required this.items});
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final columnas = c.maxWidth > 560 ? 3 : 2;
        final ancho = (c.maxWidth - 10 * (columnas - 1)) / columnas;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [for (final i in items) SizedBox(width: ancho, child: i)],
        );
      },
    );
  }
}

/// Selector de rango: 7, 30 o 90 días.
class MonRangos extends StatelessWidget {
  const MonRangos({super.key, required this.dias, required this.onCambio});
  final int dias;
  final ValueChanged<int> onCambio;

  static const opciones = {7: '7 días', 30: '30 días', 90: '90 días'};

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final e in opciones.entries)
          ChoiceChip(
            label: Text(e.value),
            selected: dias == e.key,
            onSelected: (_) {
              if (dias != e.key) onCambio(e.key);
            },
          ),
      ],
    );
  }
}

/// Una alerta con su nivel.
class MonAlertaTile extends StatelessWidget {
  const MonAlertaTile({super.key, required this.alerta, this.onTap});
  final MonAlerta alerta;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = monColorNivel(alerta.nivel);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              alerta.nivel == NivelAlerta.baja
                  ? Icons.info_outline
                  : Icons.warning_amber_rounded,
              color: color,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    alerta.titulo,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                  if (alerta.detalle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        alerta.detalle,
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontSize: 12.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      'Prioridad ${monEtiquetaNivel(alerta.nivel).toLowerCase()}',
                      if (alerta.createdAt != null) monHace(alerta.createdAt),
                    ].join(' · '),
                    style: TextStyle(
                      color: color,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, color: GemPalette.textMuted, size: 20),
          ],
        ),
      ),
    );
  }
}

/// Registro de actividad con filtros. La pantalla que lo contiene llama a
/// [MonRegistroState.cargarMas] cuando el desplazamiento llega al final.
class MonRegistro extends StatefulWidget {
  const MonRegistro({
    super.key,
    required this.servicio,
    required this.desde,
    required this.hasta,
    this.admins = const [],
    this.actorFijo,
    this.onAbrirAdmin,
  });

  final MonitoringService servicio;
  final DateTime desde;
  final DateTime hasta;

  /// Para el filtro por administrador (vacío = sin ese filtro).
  final List<MonAdmin> admins;

  /// Registro de una sola cuenta.
  final String? actorFijo;
  final void Function(String id)? onAbrirAdmin;

  @override
  State<MonRegistro> createState() => MonRegistroState();
}

class MonRegistroState extends State<MonRegistro> {
  final List<MonEvento> _items = [];
  late MonFiltro _filtro = MonFiltro(actor: widget.actorFijo);
  String? _siguiente;
  bool _cargando = false;
  bool _fin = false;
  String? _error;
  int _pedido = 0;
  final _busqueda = TextEditingController();

  @override
  void initState() {
    super.initState();
    _reiniciar();
  }

  @override
  void didUpdateWidget(MonRegistro oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.desde != widget.desde ||
        oldWidget.hasta != widget.hasta ||
        oldWidget.actorFijo != widget.actorFijo) {
      _filtro = _filtro.copyWith(
        actor: () => widget.actorFijo ?? _filtro.actor,
      );
      _reiniciar();
    }
  }

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  void _reiniciar() {
    _items.clear();
    _siguiente = null;
    _fin = false;
    _error = null;
    _cargar();
  }

  /// Pide la página siguiente si hay más y no se está pidiendo ya.
  void cargarMas() {
    if (_cargando || _fin || _error != null) return;
    _cargar();
  }

  Future<void> _cargar() async {
    final pedido = ++_pedido;
    setState(() => _cargando = true);
    try {
      final r = await widget.servicio.timeline(
        from: widget.desde,
        to: widget.hasta,
        filtro: _filtro,
        antes: _siguiente,
      );
      if (!mounted || pedido != _pedido) return;
      setState(() {
        _items.addAll(r.items);
        _siguiente = r.siguiente;
        _fin = r.siguiente == null || r.items.isEmpty;
      });
    } catch (e) {
      if (mounted && pedido == _pedido) {
        setState(() => _error = userMessageFor(e));
      }
    } finally {
      if (mounted && pedido == _pedido) setState(() => _cargando = false);
    }
  }

  void _filtrar(MonFiltro f) {
    setState(() => _filtro = f);
    _reiniciar();
  }

  @override
  Widget build(BuildContext context) {
    final cats = monCategorias.where((c) => c.clave != 'otros').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: const Text('Todo'),
                  selected: _filtro.categoria == null,
                  onSelected: (_) =>
                      _filtrar(_filtro.copyWith(categoria: () => null)),
                ),
              ),
              for (final c in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    avatar: Icon(c.icono, size: 16, color: c.color),
                    label: Text(c.etiqueta),
                    selected: _filtro.categoria == c.clave,
                    onSelected: (_) =>
                        _filtrar(_filtro.copyWith(categoria: () => c.clave)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _busqueda,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Buscar en el registro',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _busqueda.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Borrar búsqueda',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _busqueda.clear();
                            _filtrar(_filtro.copyWith(q: () => null));
                          },
                        ),
                ),
                onSubmitted: (v) => _filtrar(
                  _filtro.copyWith(q: () => v.trim().isEmpty ? null : v.trim()),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('Solo alertas'),
              selected: _filtro.soloAlertas,
              onSelected: (v) => _filtrar(_filtro.copyWith(soloAlertas: v)),
            ),
          ],
        ),
        if (widget.actorFijo == null && widget.admins.isNotEmpty) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            initialValue: _filtro.actor,
            isExpanded: true,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Administrador',
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Todos los administradores'),
              ),
              for (final a in widget.admins)
                DropdownMenuItem<String?>(
                  value: a.id,
                  child: Text(
                    '${a.nombre} (@${a.username})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => _filtrar(_filtro.copyWith(actor: () => v)),
          ),
        ],
        const SizedBox(height: 12),
        ..._renglones(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: GemListMessage(
              message: _error!,
              isError: true,
              onRetry: () async {
                setState(() => _error = null);
                await _cargar();
              },
            ),
          )
        else if (_cargando)
          const Padding(
            padding: EdgeInsets.all(18),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'No hay movimientos con estos filtros.',
              textAlign: TextAlign.center,
              style: TextStyle(color: GemPalette.textMuted),
            ),
          )
        else if (!_fin)
          Center(
            child: TextButton(
              onPressed: cargarMas,
              child: const Text('Cargar más'),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No hay más movimientos en este periodo.',
              textAlign: TextAlign.center,
              style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
            ),
          ),
      ],
    );
  }

  List<Widget> _renglones() {
    final out = <Widget>[];
    DateTime? diaActual;
    for (final e in _items) {
      final t = e.createdAt;
      if (t != null) {
        final dia = DateTime(t.year, t.month, t.day);
        if (dia != diaActual) {
          diaActual = dia;
          out.add(
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 8),
              child: Text(
                monTituloDia(dia).toUpperCase(),
                style: TextStyle(
                  color: GemPalette.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
            ),
          );
        }
      }
      out.add(
        _Renglon(
          evento: e,
          mostrarActor: widget.actorFijo == null,
          onAbrirAdmin: widget.onAbrirAdmin,
        ),
      );
    }
    return out;
  }
}

class _Renglon extends StatelessWidget {
  const _Renglon({
    required this.evento,
    required this.mostrarActor,
    this.onAbrirAdmin,
  });
  final MonEvento evento;
  final bool mostrarActor;
  final void Function(String id)? onAbrirAdmin;

  @override
  Widget build(BuildContext context) {
    final e = evento;
    final cat = monCategoria(e.categoria);
    final hora = e.createdAt == null
        ? ''
        : DateFormat('H:mm', 'es').format(e.createdAt!);
    final detalles = <String>[
      if (mostrarActor) e.actorNombre ?? 'Sin cuenta (intento anónimo)',
      if (e.iglesia != null) e.iglesia!.name,
      if (e.navegador != null)
        e.navegador!
      else if (e.dispositivoNombre != null)
        e.dispositivoNombre!,
      if (e.ip != null) e.ip!,
    ];
    final puedeAbrir =
        mostrarActor && e.actorId != null && onAbrirAdmin != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: GemPalette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: e.alerta
              ? GemPalette.ruby.withValues(alpha: 0.55)
              : GemPalette.borderSoft,
        ),
        boxShadow: [
          BoxShadow(
            color: GemPalette.shadow,
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: puedeAbrir ? () => onAbrirAdmin!(e.actorId!) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: cat.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(cat.icono, size: 18, color: cat.color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            e.etiqueta,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        if (e.alerta) ...[
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: GemPalette.ruby,
                            semanticLabel: 'Alerta',
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          hora,
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    if (e.descripcion.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          e.descripcion,
                          style: TextStyle(
                            color: GemPalette.textPrimary.withValues(
                              alpha: 0.86,
                            ),
                            fontSize: 12.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                    if (detalles.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          detalles.join(' · '),
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
