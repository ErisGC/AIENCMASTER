import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat/almacen_seguro.dart';
import 'member_api.dart';
import 'member_models.dart';
import 'recordatorios.dart';
import 'muro_almacen.dart';

enum MemberPhase { loading, signedOut, pending, mustChangePassword, active }

/// Un cambio de la cuenta hecho en el teléfono que el servidor todavía no
/// confirma. Lo devuelve [MemberSession.cambiarLocal]; con él se confirma
/// ([MemberSession.confirmarCambio]) o se deshace
/// ([MemberSession.deshacerCambio]) cuando responde el servidor.
class CambioLocal {
  CambioLocal._(this._orden, this._sesion, this.valores);

  /// Cuándo se hizo, en el reloj de cambios de la sesión: sirve para saber
  /// cuál de dos cambios del mismo campo es el más nuevo.
  final int _orden;

  /// La sesión en la que se hizo. Si la persona salió o entró con otra
  /// cuenta, la respuesta ya no toca nada.
  final int _sesion;

  /// Valor nuevo de cada campo. La ruta va con puntos para lo que vive
  /// dentro de un grupo: 'displayName', 'privacy.messages',
  /// 'notificationPrefs.quietHours.start'.
  final Map<String, Object?> valores;

  bool _terminado = false;
}

/// Estado de la cuenta del hermano en el teléfono.
class MemberSession extends ChangeNotifier {
  MemberSession(this.api) {
    api.onSessionInvalid = () => unawaited(_cerrarLocal());
  }

  static const _kYo = 'aienc_m_yo';

  final MemberApi api;
  MemberPhase phase = MemberPhase.loading;
  Yo? yo;

  /// Lo último que dijo el servidor de la cuenta, tal cual (con los cambios
  /// locales que todavía se están guardando). Es lo que se guarda en el
  /// teléfono y lo que se parcha al editar, para no perder campos que el
  /// modelo no conozca.
  Map<String, dynamic>? _yoJson;

  /// El [Yo] que corresponde a [_yoJson]. Si alguien cambió [yo] por otro
  /// camino, el JSON ya no sirve y se reconstruye desde [yo].
  Yo? _yoDelJson;

  /// Notificaciones sin leer (para la campanita).
  int unread = 0;
  Timer? _sondeo;

  /// Lo que hay que limpiar al cerrar sesión (el chat cifrado).
  Future<void> Function()? alCerrar;

  /// La persona entró con su contraseña en esta apertura de la app (no se
  /// restauró una sesión guardada). El bloqueo del modo hermano no se pide
  /// justo después de escribir la contraseña.
  bool entroConClave = false;

  /// Foto elegida que todavía se está subiendo: se muestra el archivo del
  /// teléfono mientras el servidor no confirme la nueva.
  String? fotoLocal;

  /// Cambia cada vez que se entra o se sale. Lo que el servidor conteste
  /// para una sesión anterior (un pedido lento que salió antes de cerrar o
  /// de entrar con otra cuenta) se descarta en vez de volver a ponerla.
  int _sesion = 0;

  /// Reloj de los cambios locales: sube con cada cambio y con cada
  /// confirmación. Ordena los cambios entre sí y frente a los refrescos.
  int _reloj = 0;

  /// Cambios locales que el servidor no ha confirmado, en el orden en que se
  /// hicieron.
  final _enCamino = <CambioLocal>[];

  /// Por campo, lo último que el servidor aceptó y de qué cambio vino. Si un
  /// cambio falla se vuelve a esto (o a un cambio anterior que siga en
  /// camino), nunca a otro cambio que tampoco se guardó.
  final _confirmado = <String, ({Object? valor, int orden})>{};

  /// Por campo, en qué momento del [_reloj] se confirmó por última vez. Un
  /// refresco que salió antes de esa confirmación puede traer el valor viejo.
  final _confirmadoEn = <String, int>{};

  /// Arranque. Si hay una cuenta guardada en el teléfono se entra con ella de
  /// inmediato y se confirma con el servidor por detrás: la app abre sin
  /// esperar a la red. Sin nada guardado, sí se espera la respuesta.
  Future<void> bootstrap() async {
    if (!api.hasToken) {
      _poner(MemberPhase.signedOut);
      return;
    }
    final guardado = await _leerYoGuardado();
    if (guardado != null) {
      try {
        _ponerYoJson(guardado);
        unawaited(_confirmarArranque());
        return;
      } catch (_) {
        // Lo guardado no se pudo leer: se espera al servidor.
      }
    }
    final sesion = _sesion;
    try {
      await refresh();
    } on MemberApiException catch (e) {
      if (sesion != _sesion) return;
      if (_sesionRechazada(e)) {
        await _cerrarLocal();
        return;
      }
      _poner(MemberPhase.signedOut);
    } catch (_) {
      if (sesion == _sesion) _poner(MemberPhase.signedOut);
    }
  }

  /// Se confirma la cuenta con el servidor después de entrar con lo guardado.
  /// Si la sesión ya no sirve se cierra; sin red se sigue con lo guardado.
  ///
  /// Corre por detrás con la app ya en uso: si mientras tanto la persona
  /// salió o entró con otra cuenta, un rechazo que llegue tarde es de la
  /// sesión anterior y no cierra la nueva.
  Future<void> _confirmarArranque() async {
    final sesion = _sesion;
    try {
      await refresh();
    } on MemberApiException catch (e) {
      if (_sesionRechazada(e) && sesion == _sesion) await _cerrarLocal();
    } catch (_) {
      // Sin conexión: se sigue con lo último que se supo.
    }
  }

  /// La sesión ya no sirve. Una cuenta pendiente o que debe cambiar la
  /// contraseña temporal recibe 403 en casi todo, pero su sesión sigue
  /// siendo válida: cerrarla la dejaría sin poder cambiarla.
  static bool _sesionRechazada(MemberApiException e) =>
      e.status == 401 ||
      e.status == 403 && e.code != 'MEMBER_PENDING' && e.code != 'MEMBER_MUST_CHANGE_PASSWORD';

  /// Trae la cuenta del servidor.
  ///
  /// Si la persona salió o entró con otra cuenta mientras se esperaba, la
  /// respuesta se descarta: es de la sesión anterior. Los campos que se
  /// cambiaron en el teléfono y el servidor quizá no refleja todavía (en
  /// camino, o confirmados después de que salió este pedido) se quedan como
  /// están en pantalla: así un refresco lento no deshace un ajuste ya
  /// guardado ni hace que el siguiente envío lleve el valor viejo.
  Future<void> refresh() async {
    final sesion = _sesion;
    final desde = _reloj;
    final j = await api.get<Map<String, dynamic>>('/m/me');
    if (sesion != _sesion) return;
    final cuenta = _conCambiosLocales(j, desde);
    _ponerYoJson(cuenta);
    unawaited(_guardarYo(cuenta));
  }

  /// [j] (lo que trajo el servidor) con los campos que el teléfono cambió y
  /// que ese pedido pudo no ver: los que siguen en camino y los que se
  /// confirmaron después de [desde].
  Map<String, dynamic> _conCambiosLocales(Map<String, dynamic> j, int desde) {
    final rutas = <String>{
      for (final c in _enCamino) ...c.valores.keys,
      for (final e in _confirmadoEn.entries)
        if (e.value > desde) e.key,
    };
    final local = rutas.isEmpty ? null : yoJson;
    if (local == null) return j;
    final r = _copia(j);
    for (final ruta in rutas) {
      _ponerRuta(r, ruta, _copiaValor(_leerRuta(local, ruta)));
    }
    return r;
  }

  void _ponerYoJson(Map<String, dynamic> j) {
    final y = Yo.fromJson(j);
    _yoJson = _copia(j);
    _yoDelJson = y;
    _ponerYo(y);
  }

  void _ponerYo(Yo y) {
    yo = y;
    _poner(switch (y.status) {
      'PENDING' => MemberPhase.pending,
      _ when y.mustChangePassword => MemberPhase.mustChangePassword,
      _ => MemberPhase.active,
    });
    if (phase == MemberPhase.active) {
      // Un refresco no reinicia el sondeo que ya corre (se ahorra un pedido).
      if (_sondeo == null || !_sondeo!.isActive) _arrancarSondeo();
    } else {
      _sondeo?.cancel();
    }
  }

  void _poner(MemberPhase p) {
    phase = p;
    notifyListeners();
  }

  Future<void> login(String email, String password, {String? deviceName}) async {
    final r = await api.post<Map<String, dynamic>>('/m/auth/login', {
      'email': email.trim(),
      'password': password,
      'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      'deviceName': ?deviceName,
    });
    await _entrar(r);
  }

  Future<bool> register({
    required String displayName,
    required String email,
    required String password,
    String? phone,
    String? churchId,
    String? code,
    String? deviceName,
  }) async {
    final r = await api.post<Map<String, dynamic>>('/m/auth/register', {
      'displayName': displayName.trim(),
      'email': email.trim(),
      'password': password,
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      'churchId': ?churchId,
      if (code != null && code.trim().isNotEmpty) 'code': code.trim(),
      'adult': true,
      'acceptTerms': true,
      'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      'deviceName': ?deviceName,
    });
    await _entrar(r);
    return r['joinedWithCode'] as bool? ?? false;
  }

  Future<void> _entrar(Map<String, dynamic> r) async {
    // Sesión nueva: lo que siga en camino de la anterior ya no aplica.
    _nuevaSesion();
    await api.setToken(r['token'] as String);
    entroConClave = true;
    final j = (r['member'] as Map).cast<String, dynamic>();
    _ponerYoJson(j);
    unawaited(_guardarYo(j));
  }

  Future<void> changePassword(String actual, String nueva) async {
    await api.post<void>('/m/me/password', {
      'currentPassword': actual,
      'newPassword': nueva,
    });
    entroConClave = true;
    await refresh();
  }

  /// Cierra la sesión. En el teléfono se cierra al instante; el aviso al
  /// servidor (que revoca la sesión) sale primero y termina por detrás, así
  /// la persona no espera a la red para salir.
  Future<void> logout() async {
    // El pedido lleva su propio token: así sale bien aunque el del teléfono
    // se borre enseguida, y la persona no espera al servidor para salir.
    final token = api.tokenActual;
    final revocar = token == null
        ? Future<void>.value()
        : api.postConToken<void>('/m/auth/logout', token).catchError((Object _) {
            // Sin conexión: la sesión vence sola en el servidor.
          });
    await _cerrarLocal();
    unawaited(revocar);
  }

  Future<void> deleteAccount(String password) async {
    await api.delete<void>('/m/me', {'password': password});
    await _cerrarLocal();
  }

  Future<void> _cerrarLocal() async {
    // Antes de cualquier espera: una respuesta que llegue mientras se
    // limpia ya no debe volver a poner esta cuenta.
    _nuevaSesion();
    _sondeo?.cancel();
    try {
      await alCerrar?.call();
    } catch (_) {}
    // Los recordatorios de eventos son de esta cuenta: no deben sonarle a
    // quien entre después en el mismo teléfono.
    try {
      await Recordatorios.quitarTodos();
    } catch (_) {}
    await api.setToken(null);
    yo = null;
    // Lo que el muro tenía en memoria era de esta cuenta.
    MuroAlmacen.I.limpiar();
    _yoJson = null;
    _yoDelJson = null;
    fotoLocal = null;
    entroConClave = false;
    unread = 0;
    await _borrarYoGuardado();
    _poner(MemberPhase.signedOut);
  }

  /* ───────────── Cambios locales mientras el servidor confirma ───────────── */

  /// La cuenta como JSON (copia), con los cambios locales aplicados.
  Map<String, dynamic>? get yoJson {
    final y = yo;
    if (y == null) return null;
    if (_yoJson == null || !identical(_yoDelJson, y)) {
      _yoJson = _jsonDe(y);
      _yoDelJson = y;
    }
    return _copia(_yoJson!);
  }

  /// Cambia datos de la cuenta en pantalla al instante (antes de que el
  /// servidor confirme) y los deja guardados en el teléfono. [valores] va
  /// por campo, con puntos para lo que vive dentro de un grupo
  /// (`{'privacy.messages': 'NOBODY'}`).
  ///
  /// El cambio queda en camino hasta que se llame [confirmarCambio] o
  /// [deshacerCambio] con lo que devuelve; mientras tanto, un refresco de la
  /// cuenta no lo pisa.
  CambioLocal cambiarLocal(Map<String, Object?> valores) {
    final c = CambioLocal._(++_reloj, _sesion, {
      for (final e in valores.entries) e.key: _copiaValor(e.value),
    });
    final actual = yoJson;
    if (actual == null) {
      c._terminado = true;
      return c;
    }
    for (final ruta in c.valores.keys) {
      // Sin otro cambio en camino en este campo, lo que se ve ahora es lo que
      // tiene el servidor: a eso se vuelve si este cambio falla.
      if (!_enCamino.any((o) => o.valores.containsKey(ruta))) {
        _confirmado[ruta] = (valor: _copiaValor(_leerRuta(actual, ruta)), orden: 0);
      }
    }
    _enCamino.add(c);
    _aplicar(actual, c.valores);
    return c;
  }

  /// El servidor aceptó [c]: sus valores pasan a ser lo confirmado.
  void confirmarCambio(CambioLocal? c) {
    if (c == null || c._terminado) return;
    c._terminado = true;
    _enCamino.remove(c);
    if (c._sesion != _sesion) return;
    final marca = ++_reloj;
    for (final e in c.valores.entries) {
      final previo = _confirmado[e.key];
      // Si ya se confirmó un cambio más nuevo del mismo campo, ese manda.
      if (previo == null || previo.orden < c._orden) {
        _confirmado[e.key] = (valor: e.value, orden: c._orden);
      }
      _confirmadoEn[e.key] = marca;
    }
  }

  /// El servidor no aceptó [c]. Cada campo vuelve al cambio anterior que
  /// siga en camino (todavía se puede guardar) o, si no hay, a lo último que
  /// el servidor confirmó. Nunca a otro cambio que también falló: así dos
  /// ediciones fallidas seguidas no dejan un valor que el servidor no tiene.
  /// Si la persona cambió ese campo otra vez después, gana lo nuevo.
  void deshacerCambio(CambioLocal? c) {
    if (c == null || c._terminado) return;
    c._terminado = true;
    _enCamino.remove(c);
    if (c._sesion != _sesion) return;
    final actual = yoJson;
    if (actual == null) return;
    final volver = <String, Object?>{};
    for (final ruta in c.valores.keys) {
      final confirmado = _confirmado[ruta];
      if (confirmado != null && confirmado.orden > c._orden) continue;
      CambioLocal? anterior;
      var hayNuevo = false;
      for (final o in _enCamino) {
        if (!o.valores.containsKey(ruta)) continue;
        if (o._orden > c._orden) {
          hayNuevo = true;
          break;
        }
        if (anterior == null || o._orden > anterior._orden) anterior = o;
      }
      if (hayNuevo) continue;
      if (anterior != null) {
        volver[ruta] = anterior.valores[ruta];
      } else if (confirmado != null) {
        volver[ruta] = confirmado.valor;
      }
    }
    if (volver.isNotEmpty) _aplicar(actual, volver);
  }

  /// Pone [valores] sobre [actual] (una copia de la cuenta) y avisa.
  void _aplicar(Map<String, dynamic> actual, Map<String, Object?> valores) {
    for (final e in valores.entries) {
      _ponerRuta(actual, e.key, _copiaValor(e.value));
    }
    final y = Yo.fromJson(actual);
    _yoJson = actual;
    _yoDelJson = y;
    yo = y;
    notifyListeners();
    unawaited(_guardarYo(actual));
  }

  /// Empieza una sesión nueva (al entrar o al salir): lo que quede en camino
  /// de la anterior ya no toca la cuenta.
  void _nuevaSesion() {
    _sesion++;
    // Lo que quedó escribiéndose de la sesión anterior ya no detiene a la
    // nueva (y su resultado se borra si se cerró sesión).
    if (_filaYo != null) _filaAnterior = _filaYo;
    _filaYo = null;
    _enCamino.clear();
    _confirmado.clear();
    _confirmadoEn.clear();
  }

  static Object? _leerRuta(Map<String, dynamic> m, String ruta) {
    Object? x = m;
    for (final parte in ruta.split('.')) {
      if (x is! Map) return null;
      x = x[parte];
    }
    return x;
  }

  static void _ponerRuta(Map<String, dynamic> m, String ruta, Object? valor) {
    final partes = ruta.split('.');
    var g = m;
    for (final parte in partes.take(partes.length - 1)) {
      final hijo = g[parte];
      final copia = hijo is Map ? Map<String, dynamic>.from(hijo) : <String, dynamic>{};
      g[parte] = copia;
      g = copia;
    }
    g[partes.last] = valor;
  }

  /// Muestra (o deja de mostrar) la foto elegida mientras se sube.
  void ponerFotoLocal(String? ruta) {
    if (fotoLocal == ruta) return;
    fotoLocal = ruta;
    notifyListeners();
  }

  static Map<String, dynamic> _copia(Map<String, dynamic> m) =>
      (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();

  static Object? _copiaValor(Object? v) => v == null ? null : jsonDecode(jsonEncode(v));

  static Map<String, dynamic> _jsonDe(Yo y) => {
        'id': y.id,
        'displayName': y.displayName,
        'email': y.email,
        'phone': y.phone,
        'bio': y.bio,
        'photoUrl': y.photoUrl,
        'birthday': y.birthday,
        'churchId': y.churchId,
        'churchName': y.churchName,
        'status': y.status,
        'mustChangePassword': y.mustChangePassword,
        'privacy': y.privacy.toJson(),
        'notificationPrefs': y.prefs.toJson(),
      };

  /* ───────────── Notificaciones sin leer ───────────── */

  void _arrancarSondeo() {
    _sondeo?.cancel();
    unawaited(refreshUnread());
    _sondeo = Timer.periodic(const Duration(seconds: 60), (_) => refreshUnread());
  }

  Future<void> refreshUnread() async {
    if (phase != MemberPhase.active) return;
    try {
      final r = await api.get<Map<String, dynamic>>('/m/me/notifications/unread-count');
      final n = (r['unread'] as num?)?.toInt() ?? 0;
      if (n != unread) {
        unread = n;
        notifyListeners();
      }
    } catch (_) {
      // Sin conexión: se intenta en el siguiente ciclo.
    }
  }

  void setUnread(int n) {
    if (n == unread) return;
    unread = n;
    notifyListeners();
  }

  /* ───────────── Caché de la cuenta ───────────── */

  // La cuenta guardada (correo, celular, cumpleaños) va en el almacén seguro
  // del sistema, no en las preferencias. Si el teléfono no lo permite, no se
  // guarda: al abrir se espera al servidor.

  /// Escrituras de la cuenta en fila: la última que se pidió es la que queda,
  /// y una que se pidió antes de cerrar sesión ya no escribe después. Null
  /// cuando no hay nada escribiéndose.
  Future<void>? _filaYo;

  /// La fila de la sesión anterior, si quedó algo escribiéndose al cambiar.
  Future<void>? _filaAnterior;

  Future<void> _enFilaYo(Future<void> Function() f) {
    late final Future<void> esta;
    esta = (_filaYo ?? Future<void>.value()).then((_) => f()).catchError((Object _) {}).whenComplete(() {
      if (identical(_filaYo, esta)) _filaYo = null;
    });
    _filaYo = esta;
    return esta;
  }

  Future<void> _guardarYo(Map<String, dynamic> j) {
    final sesion = _sesion;
    final texto = jsonEncode(j);
    return _enFilaYo(() async {
      if (sesion != _sesion) return;
      await AlmacenSeguro.I.write(key: _kYo, value: texto);
    });
  }

  Future<void> _borrarYoGuardado() async {
    Future<void> borrar() async {
      try {
        await AlmacenSeguro.I.delete(key: _kYo);
      } catch (_) {}
      await _quitarYoDePreferencias();
    }

    await _enFilaYo(borrar);
    // Si al cerrar sesión una escritura ya había salido, se borra otra vez
    // cuando termine: no debe quedar guardada la cuenta que se cerró.
    final anterior = _filaAnterior;
    _filaAnterior = null;
    if (anterior != null) unawaited(anterior.then((_) => borrar()).catchError((Object _) {}));
  }

  static Future<void> _quitarYoDePreferencias() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kYo);
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> _leerYoGuardado() async {
    String? s;
    var leido = false;
    try {
      s = await AlmacenSeguro.I.read(key: _kYo);
      leido = true;
    } catch (_) {}
    // Una versión anterior la dejaba en las preferencias: se pasa una vez al
    // almacén seguro (si se puede) y se borra de ahí.
    try {
      final prefs = await SharedPreferences.getInstance();
      final vieja = prefs.getString(_kYo);
      if (vieja != null) {
        if (s == null) {
          s = vieja;
          if (leido) {
            try {
              await AlmacenSeguro.I.write(key: _kYo, value: vieja);
            } catch (_) {}
          }
        }
        await prefs.remove(_kYo);
      }
    } catch (_) {}
    if (s == null) return null;
    try {
      final j = (jsonDecode(s) as Map).cast<String, dynamic>();
      Yo.fromJson(j);
      return j;
    } catch (_) {
      return null;
    }
  }

  /* ───────────── Pruebas ───────────── */

  /// Entra con una cuenta sin pasar por el servidor ni arrancar el sondeo.
  @visibleForTesting
  void fijarParaPrueba(Map<String, dynamic> j, {bool conClave = false}) {
    _nuevaSesion();
    final y = Yo.fromJson(j);
    _yoJson = _copia(j);
    _yoDelJson = y;
    yo = y;
    entroConClave = conClave;
    fotoLocal = null;
    phase = switch (y.status) {
      'PENDING' => MemberPhase.pending,
      _ when y.mustChangePassword => MemberPhase.mustChangePassword,
      _ => MemberPhase.active,
    };
    notifyListeners();
  }

  /// Detiene el sondeo de no leídas (las pruebas no admiten relojes vivos).
  @visibleForTesting
  void pararSondeo() {
    _sondeo?.cancel();
    _sondeo = null;
  }

  @override
  void dispose() {
    _sondeo?.cancel();
    super.dispose();
  }
}

enum AppMode { member, admin }

/// Con qué modo se abre la app. Se recuerda entre aperturas.
class AppModeController extends ChangeNotifier {
  static const _k = 'aienc_modo';
  AppMode? mode;

  Future<void> load({required bool tieneAdmin}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      mode = switch (prefs.getString(_k)) {
        'member' => AppMode.member,
        'admin' => AppMode.admin,
        // Quien ya usaba la app de administración sigue entrando ahí.
        _ => tieneAdmin ? AppMode.admin : null,
      };
    } catch (_) {
      mode = tieneAdmin ? AppMode.admin : null;
    }
  }

  Future<void> set(AppMode? m) async {
    mode = m;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (m == null) {
        await prefs.remove(_k);
      } else {
        await prefs.setString(_k, m == AppMode.member ? 'member' : 'admin');
      }
    } catch (_) {}
  }
}
