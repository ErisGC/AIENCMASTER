import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gem_palette.dart';
import 'theme_controller.dart';

/*
 * Amanecer de fondo del panel (el mismo de la web; ver
 * docs/PANEL_AMANECER_Y_MONITOREO.md). El cielo va del alba a la salida del
 * sol y a una mañana clara, y vuelve; el sol sube por detrás de dos
 * cordilleras con su resplandor y unos rayos que giran despacio, y cruzan
 * tres nubes finas. Se apaga o se enciende dejando presionado el botón de sol
 * y luna, o desde Seguridad.
 */

/// Preferencia del amanecer. Arranca encendido salvo que el sistema pida
/// reducir el movimiento o que la persona lo haya apagado.
class AmanecerController extends ChangeNotifier {
  AmanecerController(this._tema);

  static const clave = 'aienc_amanecer';

  final ThemeController _tema;
  bool _encendido = false;
  bool get encendido => _encendido;

  /// Se llama antes de pintar la primera pantalla, como la tonalidad.
  Future<void> load() async {
    bool? guardado;
    try {
      final prefs = await SharedPreferences.getInstance();
      guardado = prefs.getBool(clave);
    } catch (_) {
      // Sin almacenamiento: se decide por el sistema.
    }
    final reducir = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    _encendido = guardado ?? !reducir;
    _tema.usarAmanecer(_encendido);
  }

  /// Lo enciende o lo apaga. Devuelve el estado nuevo.
  Future<bool> alternar() async {
    await establecer(!_encendido);
    return _encendido;
  }

  Future<void> establecer(bool valor) async {
    if (valor == _encendido) return;
    _encendido = valor;
    notifyListeners();
    // Con el amanecer los textos apagados se afirman (ver GemColors).
    _tema.usarAmanecer(valor);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(clave, valor);
    } catch (_) {
      // Vale mientras la app siga abierta.
    }
  }
}

/// Un instante del ciclo: cuánto pesa cada capa del cielo y dónde va el sol.
@immutable
class CuadroAmanecer {
  const CuadroAmanecer({
    required this.salida,
    required this.manana,
    required this.solY,
    required this.resplandor,
    required this.rayos,
  });

  /// Opacidad de la capa de la salida del sol sobre el alba.
  final double salida;

  /// Opacidad de la capa de la mañana sobre las otras dos.
  final double manana;

  /// Centro del sol, en fracción del alto de la pantalla.
  final double solY;

  /// Intensidad del resplandor (multiplica el alfa de su color).
  final double resplandor;

  /// Intensidad de los rayos.
  final double rayos;

  /// Duración de una vuelta completa.
  static const duracion = Duration(seconds: 48);

  static const _t = [0.0, 0.30, 0.55, 0.80, 1.0];
  static const _salida = [0.0, 1.0, 0.0, 0.0, 0.0];
  static const _manana = [0.0, 0.0, 1.0, 1.0, 0.0];
  static const _solY = [1.04, 0.76, 0.54, 0.52, 1.04];
  static const _resplandor = [0.35, 1.0, 0.75, 0.7, 0.35];
  static const _rayos = [0.0, 0.9, 0.5, 0.4, 0.0];

  /// El cuadro del momento `t` (0 a 1; fuera de ese rango da la vuelta).
  /// Entre dos puntos de la tabla se pasa con ease-in-out.
  static CuadroAmanecer en(double t) {
    var x = t - t.floorToDouble();
    if (x.isNaN) x = 0;
    var i = 0;
    while (i < _t.length - 2 && x > _t[i + 1]) {
      i++;
    }
    final local = ((x - _t[i]) / (_t[i + 1] - _t[i])).clamp(0.0, 1.0);
    final k = Curves.easeInOut.transform(local);
    double v(List<double> xs) => xs[i] + (xs[i + 1] - xs[i]) * k;
    return CuadroAmanecer(
      salida: v(_salida),
      manana: v(_manana),
      solY: v(_solY),
      resplandor: v(_resplandor),
      rayos: v(_rayos),
    );
  }

  /// Cuadro fijo cuando el sistema pide no animar: la mañana clara.
  static final CuadroAmanecer fijo = en(0.675);
}

/// Colores del amanecer para una tonalidad.
@immutable
class PaletaAmanecer {
  const PaletaAmanecer({
    required this.alba,
    required this.salida,
    required this.manana,
    required this.nucleo,
    required this.resplandor,
    required this.rayos,
    required this.lejana,
    required this.cercana,
    required this.nubes,
  });

  /// Cielo arriba, en medio y en el horizonte.
  final List<Color> alba;
  final List<Color> salida;
  final List<Color> manana;

  final Color nucleo;

  /// Resplandor con su alfa base (el del cuadro lo multiplica).
  final Color resplandor;
  final Color rayos;
  final Color lejana;
  final Color cercana;
  final Color nubes;

  static const claro = PaletaAmanecer(
    alba: [Color(0xFFDCE5F3), Color(0xFFE8E3F2), Color(0xFFF6E7DE)],
    salida: [Color(0xFFCFE0F6), Color(0xFFF7E6D8), Color(0xFFFFD9AE)],
    manana: [Color(0xFFBFDAF7), Color(0xFFE2EFFB), Color(0xFFFFF6E4)],
    nucleo: Color(0xE6FFF3C4), // 90 %
    resplandor: Color(0x8CFFD27A), // 55 %
    rayos: Color(0x47FFD68C), // 28 %
    lejana: Color(0x80B9C8E0), // 50 %
    cercana: Color(0x738FA6C8), // 45 %
    nubes: Color(0x59FFFFFF), // 35 %
  );

  static const oscuro = PaletaAmanecer(
    alba: [Color(0xFF060C1A), Color(0xFF0D1630), Color(0xFF1D1838)],
    salida: [Color(0xFF0A1630), Color(0xFF24204A), Color(0xFF4A2C48)],
    manana: [Color(0xFF0C2142), Color(0xFF13305A), Color(0xFF1A3B5E)],
    // Halo, rayos y núcleo tenues a propósito: más fuertes, el texto blanco
    // que pasa por encima bajaba de 4,5:1.
    nucleo: Color(0x4DFFE3A0), // 30 %
    resplandor: Color(0x2EE8B65A), // 18 %
    rayos: Color(0x14E8C46B), // 8 %
    lejana: Color(0xCC0F1E36), // 80 %
    cercana: Color(0xE60A1528), // 90 %
    nubes: Color(0x148FA3C8), // 8 %
  );

  static PaletaAmanecer para(Brightness b) =>
      b == Brightness.dark ? oscuro : claro;

  /// Cielo de un cuadro: el alba con la salida y la mañana encima.
  List<Color> cielo(CuadroAmanecer c) => [
    for (var i = 0; i < 3; i++)
      Color.lerp(
        Color.lerp(alba[i], salida[i], c.salida),
        manana[i],
        c.manana,
      )!,
  ];
}

Color _alfa(Color c, double factor) =>
    c.withValues(alpha: (c.a * factor).clamp(0.0, 1.0));

/// Horizonte: cima de la cordillera cercana, en fracción del alto.
const _horizonte = 0.80;

/// Cordillera lejana (picos), en fracciones del ancho y del alto.
const _lejana = <Offset>[
  Offset(0, 0.74),
  Offset(0.06, 0.71),
  Offset(0.12, 0.68),
  Offset(0.17, 0.70),
  Offset(0.24, 0.645),
  Offset(0.29, 0.665),
  Offset(0.34, 0.615),
  Offset(0.38, 0.635),
  Offset(0.44, 0.67),
  Offset(0.52, 0.65),
  Offset(0.58, 0.69),
  Offset(0.63, 0.665),
  Offset(0.70, 0.70),
  Offset(0.78, 0.67),
  Offset(0.84, 0.625),
  Offset(0.88, 0.645),
  Offset(0.93, 0.68),
  Offset(1, 0.71),
];

/// Cordillera cercana (lomas suaves).
const _cercana = <Offset>[
  Offset(0, 0.84),
  Offset(0.08, 0.815),
  Offset(0.16, 0.795),
  Offset(0.25, 0.82),
  Offset(0.33, 0.80),
  Offset(0.42, 0.835),
  Offset(0.52, 0.81),
  Offset(0.60, 0.785),
  Offset(0.68, 0.80),
  Offset(0.76, 0.83),
  Offset(0.85, 0.805),
  Offset(0.93, 0.79),
  Offset(1, 0.80),
];

/// Las nubes: alto, ancho (fracción del ancho), grosor (fracción del alto),
/// segundos en cruzar y desfase inicial.
const _nubes = <(double, double, double, double, double)>[
  (0.16, 0.34, 0.045, 110, 0.10),
  (0.27, 0.26, 0.035, 140, 0.55),
  (0.10, 0.42, 0.050, 170, 0.80),
];

/// Pinta un cuadro del amanecer. `reloj` son segundos corridos: con ellos se
/// saca el momento del ciclo, el giro de los rayos y el paso de las nubes.
class PintorAmanecer extends CustomPainter {
  PintorAmanecer({required this.reloj, required this.paleta, this.fijo})
    : super(repaint: reloj);

  final ValueListenable<double> reloj;
  final PaletaAmanecer paleta;

  /// Si se da, siempre se pinta ese cuadro (sin animación).
  final CuadroAmanecer? fijo;

  static Size? _tamCache;
  static Path? _lejanaCache;
  static Path? _cercanaCache;

  static Path _cordillera(List<Offset> puntos, Size s, {required bool suave}) {
    final p = Path()..moveTo(0, s.height);
    final pts = [
      for (final o in puntos) Offset(o.dx * s.width, o.dy * s.height),
    ];
    p.lineTo(pts.first.dx, pts.first.dy);
    if (!suave) {
      for (final o in pts.skip(1)) {
        p.lineTo(o.dx, o.dy);
      }
    } else {
      // Curvas por los puntos medios: lomas redondeadas.
      for (var i = 1; i < pts.length - 1; i++) {
        final medio = Offset(
          (pts[i].dx + pts[i + 1].dx) / 2,
          (pts[i].dy + pts[i + 1].dy) / 2,
        );
        p.quadraticBezierTo(pts[i].dx, pts[i].dy, medio.dx, medio.dy);
      }
      p.lineTo(pts.last.dx, pts.last.dy);
    }
    p
      ..lineTo(s.width, s.height)
      ..close();
    return p;
  }

  static void _prepararCordilleras(Size s) {
    if (_tamCache == s && _lejanaCache != null) return;
    _tamCache = s;
    _lejanaCache = _cordillera(_lejana, s, suave: false);
    _cercanaCache = _cordillera(_cercana, s, suave: true);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final seg = reloj.value;
    final c =
        fijo ?? CuadroAmanecer.en(seg / CuadroAmanecer.duracion.inSeconds);
    final w = size.width;
    final h = size.height;
    final todo = Offset.zero & size;
    final lienzo = Paint();

    // Cielo.
    final cielo = paleta.cielo(c);
    lienzo.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [cielo[0], cielo[1], cielo[2], cielo[2]],
      stops: const [0, 0.48, _horizonte, 1],
    ).createShader(todo);
    canvas.drawRect(todo, lienzo);

    final sol = Offset(0.72 * w, c.solY * h);
    final mayor = math.max(w, h);

    // Rayos: cuñas finas alrededor del sol, una vuelta cada 160 s.
    if (c.rayos > 0.01) {
      final largo = 1.1 * mayor;
      final giro = (seg / 160) * 2 * math.pi;
      const cantidad = 14;
      const media = 0.028;
      final rayos = Path();
      for (var i = 0; i < cantidad; i++) {
        final a = giro + i * 2 * math.pi / cantidad;
        rayos
          ..moveTo(sol.dx, sol.dy)
          ..lineTo(
            sol.dx + largo * math.cos(a - media),
            sol.dy + largo * math.sin(a - media),
          )
          ..lineTo(
            sol.dx + largo * math.cos(a + media),
            sol.dy + largo * math.sin(a + media),
          )
          ..close();
      }
      final color = _alfa(paleta.rayos, c.rayos);
      lienzo.shader = RadialGradient(
        colors: [color, _alfa(color, 0.4), color.withValues(alpha: 0)],
        stops: const [0, 0.35, 1],
      ).createShader(Rect.fromCircle(center: sol, radius: largo));
      canvas.drawPath(rayos, lienzo);
    }

    // Resplandor.
    final radio = 0.38 * mayor;
    final brillo = _alfa(paleta.resplandor, c.resplandor);
    lienzo.shader = RadialGradient(
      colors: [
        brillo,
        _alfa(brillo, 0.55),
        _alfa(brillo, 0.18),
        brillo.withValues(alpha: 0),
      ],
      stops: const [0, 0.18, 0.5, 1],
    ).createShader(Rect.fromCircle(center: sol, radius: radio));
    canvas.drawCircle(sol, radio, lienzo);

    // Núcleo del sol (9 % del lado menor), con el borde apenas fundido.
    final r = 0.045 * math.min(w, h);
    final borde = r * 1.2;
    lienzo.shader = RadialGradient(
      colors: [
        paleta.nucleo,
        paleta.nucleo,
        paleta.nucleo.withValues(alpha: 0),
      ],
      stops: const [0, 1 / 1.2, 1],
    ).createShader(Rect.fromCircle(center: sol, radius: borde));
    canvas.drawCircle(sol, borde, lienzo);

    // Nubes.
    for (final (alto, ancho, grosor, periodo, desfase) in _nubes) {
      final cw = ancho * w;
      final avance = (seg / periodo + desfase) % 1;
      final cx = avance * (w + cw) - cw / 2;
      _nube(canvas, lienzo, Offset(cx, alto * h), cw, grosor * h);
    }

    // Cordilleras (tapan el sol cuando está bajo).
    _prepararCordilleras(size);
    lienzo.shader = null;
    lienzo.color = paleta.lejana;
    canvas.drawPath(_lejanaCache!, lienzo);
    lienzo.color = paleta.cercana;
    canvas.drawPath(_cercanaCache!, lienzo);
  }

  void _nube(
    Canvas canvas,
    Paint lienzo,
    Offset centro,
    double ancho,
    double alto,
  ) {
    final color = paleta.nubes;
    // Tres bultos ovalados que se funden entre sí.
    for (final (dx, dy, escala) in const [
      (0.0, 0.0, 1.0),
      (-0.28, 0.18, 0.62),
      (0.3, 0.12, 0.7),
    ]) {
      final rx = ancho / 2 * escala;
      final ry = alto * escala;
      canvas.save();
      canvas.translate(centro.dx + dx * ancho, centro.dy + dy * alto);
      canvas.scale(rx / ry, 1);
      lienzo.shader = RadialGradient(
        colors: [color, _alfa(color, 0.6), color.withValues(alpha: 0)],
        stops: const [0, 0.45, 1],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: ry));
      canvas.drawCircle(Offset.zero, ry, lienzo);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(PintorAmanecer old) =>
      old.paleta != paleta || old.fijo != fijo || old.reloj != reloj;
}

/// Segundos corridos del reloj de pared: todas las pantallas que muestran el
/// amanecer van en el mismo momento del ciclo, así no salta al cambiar.
double segundosAhora() => DateTime.now().millisecondsSinceEpoch / 1000;

/// Fondo con el amanecer. Va detrás del contenido (en un Stack o como fondo
/// de un Scaffold transparente). Apagado, pinta [apagado] o el fondo liso de
/// la tonalidad.
class AmanecerFondo extends StatefulWidget {
  const AmanecerFondo({super.key, this.apagado, this.controller});

  /// Cómo se ve con el amanecer apagado.
  final Decoration? apagado;

  /// Por defecto el de toda la app ([AmanecerFondo.global]).
  final AmanecerController? controller;

  /// Controlador compartido; lo asigna el Locator al arrancar.
  static AmanecerController? global;

  @override
  State<AmanecerFondo> createState() => _AmanecerFondoState();
}

class _AmanecerFondoState extends State<AmanecerFondo>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_alTic);
  final _reloj = ValueNotifier<double>(segundosAhora());
  Duration _ultimo = Duration.zero;
  bool _primerPlano = true;
  bool _quieto = false;

  AmanecerController? get _ctrl => widget.controller ?? AmanecerFondo.global;
  bool get _encendido => _ctrl?.encendido ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl?.addListener(_alCambiar);
  }

  @override
  void didUpdateWidget(AmanecerFondo oldWidget) {
    super.didUpdateWidget(oldWidget);
    final antes = oldWidget.controller ?? AmanecerFondo.global;
    if (antes != _ctrl) {
      antes?.removeListener(_alCambiar);
      _ctrl?.addListener(_alCambiar);
      _ajustarReloj();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _ajustarReloj();
  }

  @override
  void dispose() {
    _ctrl?.removeListener(_alCambiar);
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _reloj.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // En segundo plano no se gasta nada.
    _primerPlano = state == AppLifecycleState.resumed;
    _ajustarReloj();
  }

  void _alCambiar() {
    if (!mounted) return;
    setState(_ajustarReloj);
  }

  void _ajustarReloj() {
    final correr = _encendido && _primerPlano && !_quieto;
    if (correr && !_ticker.isActive) {
      _ultimo = Duration.zero;
      _reloj.value = segundosAhora();
      _ticker.start();
    } else if (!correr && _ticker.isActive) {
      _ticker.stop();
    }
  }

  /// Unos 30 cuadros por segundo bastan: todo se mueve muy despacio.
  void _alTic(Duration pasado) {
    if (pasado - _ultimo < const Duration(milliseconds: 33)) return;
    _ultimo = pasado;
    _reloj.value = segundosAhora();
  }

  @override
  Widget build(BuildContext context) {
    final Widget fondo;
    if (_encendido) {
      fondo = RepaintBoundary(
        key: const ValueKey('amanecer'),
        child: CustomPaint(
          size: Size.infinite,
          painter: PintorAmanecer(
            reloj: _reloj,
            paleta: PaletaAmanecer.para(GemPalette.current.brightness),
            fijo: _quieto ? CuadroAmanecer.fijo : null,
          ),
        ),
      );
    } else {
      fondo = DecoratedBox(
        key: const ValueKey('liso'),
        decoration:
            widget.apagado ?? BoxDecoration(color: GemPalette.background),
        child: const SizedBox.expand(),
      );
    }
    return AnimatedSwitcher(
      duration: Duration(milliseconds: _quieto ? 0 : 600),
      child: fondo,
    );
  }
}

/// Pone el amanecer detrás de [child], que suele ser un Scaffold con fondo
/// transparente.
class ConAmanecer extends StatelessWidget {
  const ConAmanecer({super.key, required this.child, this.apagado});

  final Widget child;

  /// Cómo se ve con el amanecer apagado (por defecto, el fondo liso).
  final Decoration? apagado;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: AmanecerFondo(apagado: apagado)),
        child,
      ],
    );
  }
}
