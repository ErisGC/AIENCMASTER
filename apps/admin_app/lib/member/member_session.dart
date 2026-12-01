import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'member_api.dart';
import 'member_models.dart';
import 'recordatorios.dart';
import 'muro_almacen.dart';

enum MemberPhase { loading, signedOut, pending, mustChangePassword, active }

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
    try {
      await refresh();
    } on MemberApiException catch (e) {
      if (_sesionRechazada(e)) {
        await _cerrarLocal();
        return;
      }
      _poner(MemberPhase.signedOut);
    } catch (_) {
      _poner(MemberPhase.signedOut);
    }
  }

  /// Se confirma la cuenta con el servidor después de entrar con lo guardado.
  /// Si la sesión ya no sirve se cierra; sin red se sigue con lo guardado.
  Future<void> _confirmarArranque() async {
    try {
      await refresh();
    } on MemberApiException catch (e) {
      if (_sesionRechazada(e)) await _cerrarLocal();
    } catch (_) {
      // Sin conexión: se sigue con lo último que se supo.
    }
  }

  static bool _sesionRechazada(MemberApiException e) =>
      e.status == 401 || e.status == 403 && e.code != 'MEMBER_PENDING';

  Future<void> refresh() async {
    final j = await api.get<Map<String, dynamic>>('/m/me');
    _ponerYoJson(j);
    unawaited(_guardarYo(j));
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
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kYo);
    } catch (_) {}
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
  /// servidor confirme) y los deja guardados en el teléfono. Devuelve cómo
  /// estaban esos mismos campos, para deshacer si el servidor no acepta.
  Map<String, dynamic> aplicarLocal(Map<String, dynamic> cambios) {
    final actual = yoJson;
    if (actual == null) return const {};
    final antes = <String, dynamic>{
      for (final k in cambios.keys) k: _copiaValor(actual[k]),
    };
    actual.addAll(_copia(cambios));
    final y = Yo.fromJson(actual);
    _yoJson = actual;
    _yoDelJson = y;
    yo = y;
    notifyListeners();
    unawaited(_guardarYo(actual));
    return antes;
  }

  /// Deshace un cambio local, pero solo en los campos que siguen como los
  /// dejó ese cambio: si la persona volvió a editarlos después, gana lo nuevo.
  void deshacerLocal(Map<String, dynamic> cambios, Map<String, dynamic> antes) {
    final actual = yoJson;
    if (actual == null) return;
    final volver = <String, dynamic>{};
    for (final k in cambios.keys) {
      if (!antes.containsKey(k)) continue;
      if (jsonEncode(actual[k]) == jsonEncode(cambios[k])) volver[k] = antes[k];
    }
    if (volver.isNotEmpty) aplicarLocal(volver);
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

  Future<void> _guardarYo(Map<String, dynamic> j) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kYo, jsonEncode(j));
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> _leerYoGuardado() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final s = prefs.getString(_kYo);
      if (s == null) return null;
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
