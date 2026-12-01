import 'dart:convert';

import '../core/state/locator.dart';
import '../core/sync/sincronia.dart';

/// Privacidad y avisos de la cuenta (viven en el servidor porque los tiene
/// que respetar él). Cada control cambia en pantalla al tocarlo y se guarda
/// por detrás; si el servidor no lo acepta, ese control vuelve a como estaba
/// y se avisa con la opción de reintentar.
///
/// Vive fuera de las pantallas: si la persona cierra Ajustes antes de que el
/// servidor responda, igual se confirma o se deshace en la cuenta.
class AjustesCuenta {
  AjustesCuenta._();

  static final AjustesCuenta I = AjustesCuenta._();

  late final privacidad = _FilaAjuste('privacy', this);

  late final avisos = _FilaAjuste('notificationPrefs', this);

  /// Envíos en fila: si se tocan dos controles seguidos, el segundo sale
  /// cuando termina el primero, con el estado de ese momento (el último
  /// gana). Cuando la fila se vacía, se suelta: el siguiente sale directo.
  Future<void>? _cola;

  Future<void> _enFila(Future<void> Function() envio) {
    final previa = _cola;
    final esta = previa == null ? envio() : previa.catchError((Object _) {}).then((_) => envio());
    _cola = esta;
    esta.whenComplete(() {
      if (identical(_cola, esta)) _cola = null;
    }).catchError((Object _) {});
    return esta;
  }
}

/// Un grupo de ajustes que se envía completo (el servidor recibe el objeto
/// entero). Lo confirmado es lo último que el servidor aceptó; cada control
/// lleva su propia versión para no deshacer un cambio más nuevo del mismo
/// control.
class _FilaAjuste {
  _FilaAjuste(this.clave, this._duena);

  /// 'privacy' o 'notificationPrefs' (como los espera PUT /m/me/settings).
  final String clave;
  final AjustesCuenta _duena;

  Map<String, dynamic>? _confirmado;
  int _enVuelo = 0;
  final _version = <String, int>{};

  Map<String, dynamic> _actual() {
    final yo = Locator.member.yoJson;
    final v = yo?[clave];
    return v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// Valor guardado en [ruta] dentro del grupo.
  Object? valor(List<String> ruta) => _leer(_actual(), ruta);

  /// Cambia un control. [ruta] es la ubicación del valor dentro del grupo,
  /// por ejemplo `['quietHours', 'start']`.
  Future<bool> cambiar(List<String> ruta, Object? nuevo, {required String queFallo}) async {
    if (Locator.member.yo == null) return false;
    final k = ruta.join('.');
    final v = (_version[k] ?? 0) + 1;
    _version[k] = v;
    // Lo confirmado es lo que había antes del primer cambio en curso.
    if (_enVuelo == 0) _confirmado = _actual();
    _enVuelo++;
    Map<String, dynamic>? enviado;
    try {
      return await Sincronia.I.optimista<void>(
        aplicar: () => _poner(ruta, nuevo),
        tarea: () => _duena._enFila(() {
          // Se envía todo el grupo como está al salir el envío (incluye los
          // demás cambios recientes): el último envío gana.
          final j = _actual();
          enviado = j;
          return Locator.memberApi.put<void>('/m/me/settings', {clave: j});
        }),
        confirmar: (_) => _confirmado = enviado,
        revertir: (_) {
          // Si la persona volvió a tocar este mismo control, gana lo nuevo.
          if (_version[k] != v) return;
          final base = _confirmado;
          if (base == null) return;
          // Si un envío posterior ya dejó guardado este valor, no se deshace.
          if (jsonEncode(_leer(base, ruta)) == jsonEncode(nuevo)) return;
          _poner(ruta, _leer(base, ruta));
        },
        queFallo: queFallo,
        accion: 'Reintentar',
        alAccion: () => cambiar(ruta, nuevo, queFallo: queFallo),
      );
    } finally {
      _enVuelo--;
    }
  }

  void _poner(List<String> ruta, Object? nuevo) {
    final g = _actual();
    Map<String, dynamic> m = g;
    for (final parte in ruta.take(ruta.length - 1)) {
      final hijo = m[parte];
      final copia = hijo is Map ? hijo.cast<String, dynamic>() : <String, dynamic>{};
      m[parte] = copia;
      m = copia;
    }
    m[ruta.last] = nuevo is Set ? nuevo.toList() : nuevo;
    Locator.member.aplicarLocal({clave: g});
  }

  static Object? _leer(Map<String, dynamic> g, List<String> ruta) {
    Object? x = g;
    for (final parte in ruta) {
      if (x is! Map) return null;
      x = x[parte];
    }
    return x;
  }
}
