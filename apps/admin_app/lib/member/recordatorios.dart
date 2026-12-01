import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Quien programa y cancela los avisos en el teléfono. Las pruebas ponen uno
/// falso (no hay notificaciones del sistema en una prueba).
abstract class MotorRecordatorios {
  Future<bool> pedirPermiso();
  Future<void> programar(int id, String titulo, String cuerpo, DateTime cuando);
  Future<void> cancelar(int id);
}

class _MotorDelTelefono implements MotorRecordatorios {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _listo = false;

  Future<void> _iniciar() async {
    if (_listo) return;
    tzdata.initializeTimeZones();
    // Las horas de los eventos son de Colombia.
    tz.setLocalLocation(tz.getLocation('America/Bogota'));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    _listo = true;
  }

  @override
  Future<bool> pedirPermiso() async {
    await _iniciar();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await a?.requestNotificationsPermission() ?? true;
    }
    final i = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await i?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
  }

  static const _detalles = NotificationDetails(
    android: AndroidNotificationDetails(
      'events',
      'Recordatorios de eventos',
      channelDescription: 'Avisos de los eventos que marcaste para recordar.',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  Future<void> programar(int id, String titulo, String cuerpo, DateTime cuando) async {
    await _iniciar();
    await _plugin.zonedSchedule(
      id: id,
      title: titulo,
      body: cuerpo,
      scheduledDate: tz.TZDateTime.from(cuando, tz.local),
      notificationDetails: _detalles,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> cancelar(int id) async {
    await _iniciar();
    await _plugin.cancel(id: id);
  }
}

/// Recordatorios de eventos en el propio teléfono: el día anterior y una hora
/// antes. No dependen del servidor ni de internet una vez programados.
///
/// El índice (qué eventos tienen recordatorio) se lee una sola vez y queda en
/// memoria: cada tarjeta de evento pregunta y antes se releía todo el disco
/// por cada una (y el ícono parpadeaba).
class Recordatorios {
  Recordatorios._();

  static const _k = 'aienc_recordatorios';
  static MotorRecordatorios _motor = _MotorDelTelefono();
  static Map<String, List<int>>? _indice;

  /// Para pruebas: un motor falso y el índice vacío.
  @visibleForTesting
  static void usarMotor(MotorRecordatorios m) {
    _motor = m;
    _indice = null;
  }

  static Future<Map<String, List<int>>> _leer() async {
    final i = _indice;
    if (i != null) return i;
    Map<String, List<int>> m;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_k);
      m = raw == null
          ? {}
          : (jsonDecode(raw) as Map<String, dynamic>).map(
              (k, v) => MapEntry(k, (v as List).map((e) => (e as num).toInt()).toList()),
            );
    } catch (_) {
      m = {};
    }
    // Si otra lectura ya dejó el índice (y quizá un cambio), gana ese.
    return _indice ??= m;
  }

  static Future<void> _guardar(Map<String, List<int>> m) async {
    _indice = m;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_k, jsonEncode(m));
    } catch (_) {}
  }

  /// Ids de los eventos con recordatorio, si ya se leyeron (para pintar sin
  /// esperar). Null mientras no se haya leído el índice.
  static Set<String>? get conocidos => _indice?.keys.toSet();

  static Future<Set<String>> ids() async => (await _leer()).keys.toSet();

  static Future<bool> tiene(String eventoId) async => (await _leer()).containsKey(eventoId);

  /// Programa los avisos. Devuelve false si no hay permiso de notificaciones.
  static Future<bool> programar({
    required String id,
    required String titulo,
    required DateTime inicio,
    String? lugar,
  }) async {
    if (!await _motor.pedirPermiso()) return false;
    final base = id.hashCode.abs() % 100000000;
    final avisos = <(int, Duration, String)>[
      (base * 2, const Duration(days: 1), 'Mañana: $titulo'),
      (base * 2 + 1, const Duration(hours: 1), 'En una hora: $titulo'),
    ];
    final programados = <int>[];
    final ahora = DateTime.now();
    for (final (nid, antes, texto) in avisos) {
      final cuando = inicio.subtract(antes);
      if (!cuando.isAfter(ahora)) continue;
      await _motor.programar(nid, texto, lugar ?? 'Te esperamos.', cuando);
      programados.add(nid);
    }
    final m = Map<String, List<int>>.of(await _leer());
    m[id] = programados;
    await _guardar(m);
    return true;
  }

  static Future<void> quitar(String eventoId) async {
    final m = Map<String, List<int>>.of(await _leer());
    final avisos = m.remove(eventoId) ?? const <int>[];
    await _guardar(m);
    for (final n in avisos) {
      await _motor.cancelar(n);
    }
  }

  /// Al cerrar sesión: se cancelan todos (son de la cuenta que sale).
  static Future<void> quitarTodos() async {
    final m = await _leer();
    if (m.isEmpty) return;
    final avisos = m.values.expand((l) => l).toList();
    await _guardar({});
    for (final n in avisos) {
      try {
        await _motor.cancelar(n);
      } catch (_) {
        // Si uno no se pudo cancelar, se sigue con los demás.
      }
    }
  }
}
