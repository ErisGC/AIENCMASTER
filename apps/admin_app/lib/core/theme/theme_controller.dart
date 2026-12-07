import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gem_palette.dart';

/// Tonalidad de la app: claro ("Nueva Jerusalén", por defecto) u oscuro.
///
/// La elección se guarda en el teléfono y se puede cambiar desde cualquier
/// pantalla, incluida la de bloqueo (botón de sol y luna).
class ThemeController extends ChangeNotifier {
  static const _kTheme = 'aienc_theme';
  static const _kFondoClaro = 'aienc_fondo_claro';
  static const _kFondoOscuro = 'aienc_fondo_oscuro';
  static const _kAcento = 'aienc_acento';
  static const _kTexto = 'aienc_texto';

  /// Personalización (modo feligrés). Null = colores de la AIENC.
  Color? fondoClaro;
  Color? fondoOscuro;
  Color? acento;
  /// Tamaño de letra: 0.9 a 1.3.
  double escalaTexto = 1.0;

  ThemeMode _mode = ThemeMode.light;

  /// Lo elegido: claro, oscuro o automático (`ThemeMode.system`, el que use
  /// el teléfono).
  ThemeMode get mode => _mode;

  /// Brillo del teléfono, para el modo automático. Las pruebas lo cambian.
  Brightness Function() brilloDelSistema = () =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness;

  /// ¿Se ve oscuro ahora mismo? En automático depende del teléfono.
  bool get isDark => switch (_mode) {
        ThemeMode.dark => true,
        ThemeMode.light => false,
        ThemeMode.system => brilloDelSistema() == Brightness.dark,
      };

  bool get automatico => _mode == ThemeMode.system;

  /// El teléfono cambió entre claro y oscuro (por ejemplo, al anochecer).
  /// Solo importa en automático.
  void brilloCambio() {
    if (_mode != ThemeMode.system) return;
    _apply();
    notifyListeners();
  }

  /// Lee la elección guardada. Se llama antes de pintar la primera pantalla
  /// para que la app no arranque con una tonalidad y salte a la otra.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _mode = switch (prefs.getString(_kTheme)) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      };
      Color? leer(String k) {
        final v = prefs.getInt(k);
        return v == null ? null : Color(v);
      }

      fondoClaro = leer(_kFondoClaro);
      fondoOscuro = leer(_kFondoOscuro);
      acento = leer(_kAcento);
      escalaTexto = (prefs.getDouble(_kTexto) ?? 1.0).clamp(0.9, 1.3);
    } catch (_) {
      _mode = ThemeMode.light;
    }
    _apply();
  }

  Future<void> toggle() => setMode(isDark ? ThemeMode.light : ThemeMode.dark);

  Future<void> setMode(ThemeMode mode) async {
    if (mode == _mode) return;
    _mode = mode;
    _apply();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kTheme, switch (mode) {
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
        ThemeMode.light => 'light',
      });
    } catch (_) {
      // Sin almacenamiento: la elección vale mientras la app siga abierta.
    }
  }

  /// Si el amanecer de fondo está encendido: los textos apagados se afirman
  /// para seguir leyéndose sobre el cielo (lo maneja [AmanecerController]).
  bool _amanecer = false;
  bool get amanecer => _amanecer;

  void usarAmanecer(bool encendido) {
    if (encendido == _amanecer) return;
    _amanecer = encendido;
    _apply();
    notifyListeners();
  }

  /// Colores efectivos para un brillo: con la personalización aplicada y,
  /// si el amanecer está encendido, con los textos apagados más firmes.
  GemColors colorsFor(Brightness b) {
    final base = b == Brightness.dark ? GemColors.dark : GemColors.light;
    final propios = base.personalizado(
      fondo: b == Brightness.dark ? fondoOscuro : fondoClaro,
      acento: acento,
    );
    return _amanecer ? propios.conAmanecer() : propios;
  }

  /// Guarda la personalización. `null` en un color = volver al de la AIENC.
  Future<void> personalizar({
    Color? fondoClaro,
    Color? fondoOscuro,
    Color? acento,
    double? escalaTexto,
    bool limpiarFondoClaro = false,
    bool limpiarFondoOscuro = false,
    bool limpiarAcento = false,
  }) async {
    if (limpiarFondoClaro) this.fondoClaro = null;
    if (limpiarFondoOscuro) this.fondoOscuro = null;
    if (limpiarAcento) this.acento = null;
    if (fondoClaro != null) this.fondoClaro = fondoClaro;
    if (fondoOscuro != null) this.fondoOscuro = fondoOscuro;
    if (acento != null) this.acento = acento;
    if (escalaTexto != null) this.escalaTexto = escalaTexto.clamp(0.9, 1.3);
    _apply();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      Future<void> poner(String k, Color? c) =>
          c == null ? prefs.remove(k) : prefs.setInt(k, c.toARGB32());
      await poner(_kFondoClaro, this.fondoClaro);
      await poner(_kFondoOscuro, this.fondoOscuro);
      await poner(_kAcento, this.acento);
      await prefs.setDouble(_kTexto, this.escalaTexto);
    } catch (_) {
      // Sin almacenamiento la personalización dura hasta cerrar la app.
    }
  }

  void _apply() {
    final colors = colorsFor(isDark ? Brightness.dark : Brightness.light);
    GemPalette.use(colors);
    // Íconos de la barra de estado y de navegación acordes al fondo.
    SystemChrome.setSystemUIOverlayStyle(overlayStyleFor(colors));
  }

  /// Estilo de las barras del sistema para una tonalidad.
  static SystemUiOverlayStyle overlayStyleFor(GemColors colors) {
    final iconos = colors.isDark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: iconos,
      statusBarBrightness: colors.isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: colors.background,
      systemNavigationBarIconBrightness: iconos,
    );
  }
}
