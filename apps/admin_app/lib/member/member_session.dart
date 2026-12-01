import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'member_api.dart';
import 'member_models.dart';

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

  /// Notificaciones sin leer (para la campanita).
  int unread = 0;
  Timer? _sondeo;

  /// Lo que hay que limpiar al cerrar sesión (el chat cifrado).
  Future<void> Function()? alCerrar;

  Future<void> bootstrap() async {
    if (!api.hasToken) {
      _poner(MemberPhase.signedOut);
      return;
    }
    try {
      await refresh();
    } on MemberApiException catch (e) {
      if (e.status == 401 || e.status == 403 && e.code != 'MEMBER_PENDING') {
        await _cerrarLocal();
        return;
      }
      // Sin conexión: se entra con lo último que se supo de la cuenta.
      final guardado = await _leerYoGuardado();
      if (guardado != null) {
        _ponerYo(guardado);
      } else {
        _poner(MemberPhase.signedOut);
      }
    }
  }

  Future<void> refresh() async {
    final j = await api.get<Map<String, dynamic>>('/m/me');
    _ponerYo(Yo.fromJson(j));
    unawaited(_guardarYo(j));
  }

  void _ponerYo(Yo y) {
    yo = y;
    _poner(switch (y.status) {
      'PENDING' => MemberPhase.pending,
      _ when y.mustChangePassword => MemberPhase.mustChangePassword,
      _ => MemberPhase.active,
    });
    if (phase == MemberPhase.active) {
      _arrancarSondeo();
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
    final j = (r['member'] as Map).cast<String, dynamic>();
    _ponerYo(Yo.fromJson(j));
    unawaited(_guardarYo(j));
  }

  Future<void> changePassword(String actual, String nueva) async {
    await api.post<void>('/m/me/password', {
      'currentPassword': actual,
      'newPassword': nueva,
    });
    await refresh();
  }

  Future<void> logout() async {
    try {
      await api.post<void>('/m/auth/logout');
    } catch (_) {
      // Aunque no haya conexión, en el teléfono se cierra igual.
    }
    await _cerrarLocal();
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
    await api.setToken(null);
    yo = null;
    unread = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kYo);
    } catch (_) {}
    _poner(MemberPhase.signedOut);
  }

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

  Future<Yo?> _leerYoGuardado() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final s = prefs.getString(_kYo);
      return s == null ? null : Yo.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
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
