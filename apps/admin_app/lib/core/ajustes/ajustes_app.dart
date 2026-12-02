import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferencias de uso guardadas en el teléfono (no viajan al servidor).
///
/// Las de privacidad y notificaciones del modo hermano viven en el servidor
/// porque las tiene que respetar él; estas solo cambian cómo se comporta la
/// app en este teléfono.
class Ajustes extends ChangeNotifier {
  Ajustes();

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static Ajustes I = Ajustes();

  static const _p = 'aienc_aj_';

  // ── Generales (los dos modos) ──

  /// Quita las animaciones de la app (transiciones, apariciones).
  bool reducirAnimaciones = false;

  /// Vibración corta al confirmar una acción.
  bool vibracion = true;

  /// Letra más gruesa en toda la app.
  bool negrita = false;

  // ── Modo hermano ──

  /// Pestaña con la que abre la app: muro, mensajes, iglesia, hermanos.
  String pestanaInicial = 'muro';

  /// En el chat, la tecla Enter envía (si no, hace un salto de línea).
  bool enterEnvia = false;

  /// Sonido corto al enviar y al recibir con el chat abierto.
  bool sonidosChat = true;

  /// Calidad de las fotos que se envían: normal (más liviana) o alta.
  String calidadFotos = 'normal';

  /// Ahorro de datos: fotos del muro más livianas y los archivos del chat se
  /// bajan solo al tocarlos.
  bool ahorroDatos = false;

  /// Velocidad de las notas de voz: 1, 1.5 o 2.
  double velocidadVoz = 1.0;

  /// Fondo de las conversaciones (identificador de [fondosChat]).
  String fondoChat = 'liso';

  /// A quién se dirige una publicación nueva, si la persona no elige:
  /// CHURCH (mi iglesia) o ASSOCIATION (toda la asociación).
  String audienciaPorDefecto = 'CHURCH';

  /// Bloquear el modo hermano con la huella o el bloqueo del teléfono.
  bool bloqueoHermanos = false;

  /// Segundos fuera de la app antes de pedir el desbloqueo (0 = siempre).
  int bloqueoHermanosTras = 60;

  // ── Modo administración ──

  /// Segundos fuera de la app antes de pedir el PIN o la huella. Solo se
  /// permite acortarlo: dos minutos es el máximo.
  int adminBloqueoTras = 120;

  static const adminBloqueoOpciones = [30, 60, 120];
  static const bloqueoHermanosOpciones = [0, 60, 300, 1800];

  /// Fondos posibles del chat: identificador y nombre visible.
  static const fondosChat = {
    'liso': 'Liso',
    'cielo': 'Cielo',
    'olivo': 'Olivo',
    'arena': 'Arena',
    'lavanda': 'Lavanda',
    'noche': 'Noche',
  };

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      reducirAnimaciones = p.getBool('${_p}anim') ?? reducirAnimaciones;
      vibracion = p.getBool('${_p}vibra') ?? vibracion;
      negrita = p.getBool('${_p}negrita') ?? negrita;
      pestanaInicial = _uno(p.getString('${_p}inicio'), const ['muro', 'mensajes', 'iglesia', 'hermanos'], pestanaInicial);
      enterEnvia = p.getBool('${_p}enter') ?? enterEnvia;
      sonidosChat = p.getBool('${_p}sonidos') ?? sonidosChat;
      calidadFotos = _uno(p.getString('${_p}fotos'), const ['normal', 'alta'], calidadFotos);
      ahorroDatos = p.getBool('${_p}ahorro') ?? ahorroDatos;
      final v = p.getDouble('${_p}voz');
      if (v == 1.0 || v == 1.5 || v == 2.0) velocidadVoz = v!;
      fondoChat = _uno(p.getString('${_p}fondo'), fondosChat.keys.toList(), fondoChat);
      audienciaPorDefecto = _uno(p.getString('${_p}audiencia'), const ['CHURCH', 'ASSOCIATION'], audienciaPorDefecto);
      bloqueoHermanos = p.getBool('${_p}bloqueo') ?? bloqueoHermanos;
      final bt = p.getInt('${_p}bloqueo_tras');
      if (bt != null && bloqueoHermanosOpciones.contains(bt)) bloqueoHermanosTras = bt;
      final at = p.getInt('${_p}admin_tras');
      if (at != null && adminBloqueoOpciones.contains(at)) adminBloqueoTras = at;
    } catch (_) {
      // Sin almacenamiento: valen los de fábrica.
    }
    notifyListeners();
  }

  static String _uno(String? v, List<String> validos, String porDefecto) =>
      v != null && validos.contains(v) ? v : porDefecto;

  Future<void> _guardar(void Function(SharedPreferences p) escribir) async {
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      escribir(p);
    } catch (_) {
      // Sin almacenamiento, el cambio dura mientras la app esté abierta.
    }
  }

  Future<void> setReducirAnimaciones(bool v) {
    reducirAnimaciones = v;
    return _guardar((p) => p.setBool('${_p}anim', v));
  }

  Future<void> setVibracion(bool v) {
    vibracion = v;
    if (v) HapticFeedback.selectionClick();
    return _guardar((p) => p.setBool('${_p}vibra', v));
  }

  Future<void> setNegrita(bool v) {
    negrita = v;
    return _guardar((p) => p.setBool('${_p}negrita', v));
  }

  Future<void> setPestanaInicial(String v) {
    pestanaInicial = v;
    return _guardar((p) => p.setString('${_p}inicio', v));
  }

  Future<void> setEnterEnvia(bool v) {
    enterEnvia = v;
    return _guardar((p) => p.setBool('${_p}enter', v));
  }

  Future<void> setSonidosChat(bool v) {
    sonidosChat = v;
    return _guardar((p) => p.setBool('${_p}sonidos', v));
  }

  Future<void> setCalidadFotos(String v) {
    calidadFotos = v;
    return _guardar((p) => p.setString('${_p}fotos', v));
  }

  Future<void> setAhorroDatos(bool v) {
    ahorroDatos = v;
    return _guardar((p) => p.setBool('${_p}ahorro', v));
  }

  Future<void> setVelocidadVoz(double v) {
    velocidadVoz = v;
    return _guardar((p) => p.setDouble('${_p}voz', v));
  }

  Future<void> setFondoChat(String v) {
    fondoChat = v;
    return _guardar((p) => p.setString('${_p}fondo', v));
  }

  Future<void> setAudienciaPorDefecto(String v) {
    audienciaPorDefecto = v;
    return _guardar((p) => p.setString('${_p}audiencia', v));
  }

  Future<void> setBloqueoHermanos(bool v) {
    bloqueoHermanos = v;
    return _guardar((p) => p.setBool('${_p}bloqueo', v));
  }

  Future<void> setBloqueoHermanosTras(int segundos) {
    bloqueoHermanosTras = segundos;
    return _guardar((p) => p.setInt('${_p}bloqueo_tras', segundos));
  }

  Future<void> setAdminBloqueoTras(int segundos) {
    // Nunca más de dos minutos: es una protección del panel.
    adminBloqueoTras = adminBloqueoOpciones.contains(segundos) ? segundos : 120;
    return _guardar((p) => p.setInt('${_p}admin_tras', adminBloqueoTras));
  }

  /// Vibración leve al confirmar una acción, si la persona la quiere.
  void tocar() {
    if (!vibracion) return;
    try {
      HapticFeedback.selectionClick();
    } catch (_) {
      // Sin vibrador: nada que hacer.
    }
  }

  /// Anchos que se piden a Cloudinary con el ahorro de datos.
  static const anchosPermitidos = [200, 400, 900, 1600];

  /// URL de una foto de Cloudinary más liviana cuando el ahorro de datos está
  /// encendido (ancho máximo y calidad automática). Otras URL quedan igual.
  String foto(String url, {int ancho = 900}) {
    if (!ahorroDatos) return url;
    const marca = '/image/upload/';
    final i = url.indexOf(marca);
    if (i < 0 || !url.contains('res.cloudinary.com')) return url;
    final resto = url.substring(i + marca.length);
    // Si ya trae una transformación, no se toca.
    if (resto.startsWith('w_') || resto.startsWith('c_') || resto.startsWith('q_')) return url;
    // Solo unos pocos anchos fijos: con las transformaciones estrictas de
    // Cloudinary encendidas, cada variante tiene que estar permitida en la
    // consola (w_200, w_400, w_900 y w_1600 con c_limit,q_auto:eco,f_auto).
    final fijo = anchosPermitidos.firstWhere((a) => a >= ancho, orElse: () => anchosPermitidos.last);
    return '${url.substring(0, i + marca.length)}w_$fijo,c_limit,q_auto:eco,f_auto/$resto';
  }

  /// Vuelve todo a como venía de fábrica (no toca la sesión ni los datos).
  Future<void> restablecer() async {
    final limpio = Ajustes();
    reducirAnimaciones = limpio.reducirAnimaciones;
    vibracion = limpio.vibracion;
    negrita = limpio.negrita;
    pestanaInicial = limpio.pestanaInicial;
    enterEnvia = limpio.enterEnvia;
    sonidosChat = limpio.sonidosChat;
    calidadFotos = limpio.calidadFotos;
    ahorroDatos = limpio.ahorroDatos;
    velocidadVoz = limpio.velocidadVoz;
    fondoChat = limpio.fondoChat;
    audienciaPorDefecto = limpio.audienciaPorDefecto;
    // El bloqueo no se apaga solo: es seguridad y se cambia a propósito.
    await _guardar((p) {
      for (final k in p.getKeys().where((k) => k.startsWith(_p)).toList()) {
        if (k == '${_p}bloqueo' || k == '${_p}bloqueo_tras' || k == '${_p}admin_tras') continue;
        p.remove(k);
      }
      // Filtros y vistas recordados dentro de las pantallas del panel.
      const otras = ['aienc_informes_', 'aienc_nuevo_informe_', 'aienc_panel_', 'aienc_estadisticas_'];
      for (final k in p.getKeys().where((k) => otras.any(k.startsWith)).toList()) {
        p.remove(k);
      }
    });
  }
}
