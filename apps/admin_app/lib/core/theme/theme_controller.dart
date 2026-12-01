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
  ThemeMode get mode => _mode;
  bool get isDark => _mode == ThemeMode.dark;

  /// Lee la elección guardada. Se llama antes de pintar la primera pantalla
  /// para que la app no arranque con una tonalidad y salte a la otra.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _mode = prefs.getString(_kTheme) == 'dark'
          ? ThemeMode.dark
          : ThemeMode.light;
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
    _mode = mode == ThemeMode.dark ? ThemeMode.dark : ThemeMode.light;
    _apply();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kTheme, isDark ? 'dark' : 'light');
    } catch (_) {
      // Sin almacenamiento: la elección vale mientras la app siga abierta.
    }
  }

  /// Colores efectivos para un brillo, con la personalización aplicada.
  GemColors colorsFor(Brightness b) {
    final base = b == Brightness.dark ? GemColors.dark : GemColors.light;
    return base.personalizado(
      fondo: b == Brightness.dark ? fondoOscuro : fondoClaro,
      acento: acento,
    );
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
