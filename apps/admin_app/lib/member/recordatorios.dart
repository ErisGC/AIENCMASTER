import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Recordatorios de eventos en el propio teléfono: el día anterior y una hora
/// antes. No dependen del servidor ni de internet una vez programados.
class Recordatorios {
  Recordatorios._();

  static const _k = 'aienc_recordatorios';
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _listo = false;

  static Future<void> _iniciar() async {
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

  static Future<bool> _pedirPermiso() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await a?.requestNotificationsPermission() ?? true;
    }
    final i = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await i?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
  }

  static Future<Map<String, List<int>>> _leer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_k);
      if (raw == null) return {};
      return (jsonDecode(raw) as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, (v as List).map((e) => (e as num).toInt()).toList()),
      );
    } catch (_) {
      return {};
    }
  }

  static Future<void> _guardar(Map<String, List<int>> m) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_k, jsonEncode(m));
    } catch (_) {}
  }

  static Future<bool> tiene(String eventoId) async => (await _leer()).containsKey(eventoId);

  /// Programa los avisos. Devuelve false si no hay permiso de notificaciones.
  static Future<bool> programar({
    required String id,
    required String titulo,
    required DateTime inicio,
    String? lugar,
  }) async {
    await _iniciar();
    if (!await _pedirPermiso()) return false;

    const detalles = NotificationDetails(
      android: AndroidNotificationDetails(
        'events',
        'Recordatorios de eventos',
        channelDescription: 'Avisos de los eventos que marcaste para recordar.',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );
    final base = id.hashCode.abs() % 100000000;
    final avisos = <(int, Duration, String)>[
      (base * 2, const Duration(days: 1), 'Mañana: $titulo'),
      (base * 2 + 1, const Duration(hours: 1), 'En una hora: $titulo'),
    ];
    final ids = <int>[];
    final ahora = DateTime.now();
    for (final (nid, antes, texto) in avisos) {
      final cuando = inicio.subtract(antes);
      if (!cuando.isAfter(ahora)) continue;
      await _plugin.zonedSchedule(
        id: nid,
        title: texto,
        body: lugar ?? 'Te esperamos.',
        scheduledDate: tz.TZDateTime.from(cuando, tz.local),
        notificationDetails: detalles,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      ids.add(nid);
    }
    final m = await _leer();
    m[id] = ids;
    await _guardar(m);
    return true;
  }

  static Future<void> quitar(String eventoId) async {
    await _iniciar();
    final m = await _leer();
    for (final n in m.remove(eventoId) ?? const <int>[]) {
      await _plugin.cancel(id: n);
    }
    await _guardar(m);
  }
}
