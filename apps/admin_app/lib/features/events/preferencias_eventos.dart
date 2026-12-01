import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferencias del cronograma en este teléfono: con qué día empieza la
/// semana del calendario y a qué hora arranca un evento nuevo. No viajan al
/// servidor; cada administrador las ajusta a su costumbre desde Ajustes.
class PreferenciasEventos extends ChangeNotifier {
  PreferenciasEventos();

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static PreferenciasEventos I = PreferenciasEventos();

  static const _p = 'aienc_ev_';

  static const horaPorDefecto = TimeOfDay(hour: 19, minute: 0);
  static const duracionPorDefecto = 120;

  /// Duraciones que se ofrecen, en minutos.
  static const duraciones = [60, 90, 120, 180, 240];

  /// La semana del calendario empieza el lunes (si no, el domingo, como
  /// venía).
  bool semanaEnLunes = false;

  /// Hora de inicio con la que abre un evento nuevo.
  TimeOfDay horaInicio = horaPorDefecto;

  /// Cuánto dura un evento nuevo, en minutos.
  int duracionMinutos = duracionPorDefecto;

  Future<void>? _cargando;

  /// Lee lo guardado una sola vez; las llamadas siguientes esperan la misma
  /// lectura.
  Future<void> cargar() => _cargando ??= _leer();

  Future<void> _leer() async {
    try {
      final p = await SharedPreferences.getInstance();
      semanaEnLunes = p.getBool('${_p}lunes') ?? semanaEnLunes;
      final h = p.getInt('${_p}hora');
      if (h != null && h >= 0 && h < 24 * 60) {
        horaInicio = TimeOfDay(hour: h ~/ 60, minute: h % 60);
      }
      final d = p.getInt('${_p}duracion');
      if (d != null && duraciones.contains(d)) duracionMinutos = d;
    } catch (_) {
      // Sin almacenamiento: valen las de fábrica.
    }
    notifyListeners();
  }

  /// Fin de un evento nuevo que empieza a [inicio]: puede caer al día
  /// siguiente si la duración pasa la medianoche.
  ({TimeOfDay fin, bool otroDia}) finPara(TimeOfDay inicio) {
    final total = inicio.hour * 60 + inicio.minute + duracionMinutos;
    final m = total % (24 * 60);
    return (fin: TimeOfDay(hour: m ~/ 60, minute: m % 60), otroDia: total >= 24 * 60);
  }

  Future<void> _guardar(void Function(SharedPreferences p) escribir) async {
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      escribir(p);
    } catch (_) {
      // Sin almacenamiento, el cambio dura mientras la app esté abierta.
    }
  }

  Future<void> setSemanaEnLunes(bool v) {
    semanaEnLunes = v;
    return _guardar((p) => p.setBool('${_p}lunes', v));
  }

  Future<void> setHoraInicio(TimeOfDay v) {
    horaInicio = v;
    return _guardar((p) => p.setInt('${_p}hora', v.hour * 60 + v.minute));
  }

  Future<void> setDuracion(int minutos) {
    duracionMinutos = duraciones.contains(minutos) ? minutos : duracionPorDefecto;
    return _guardar((p) => p.setInt('${_p}duracion', duracionMinutos));
  }

  /// Vuelve a como venía de fábrica.
  Future<void> restablecer() {
    semanaEnLunes = false;
    horaInicio = horaPorDefecto;
    duracionMinutos = duracionPorDefecto;
    return _guardar((p) {
      p.remove('${_p}lunes');
      p.remove('${_p}hora');
      p.remove('${_p}duracion');
    });
  }
}
