import '../core/state/locator.dart';
import '../core/sync/sincronia.dart';
import 'member_session.dart';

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
  /// cuando termina el primero. Así el servidor los recibe en el orden en
  /// que se tocaron y el último toque de un mismo control es el que queda.
  /// Cuando la fila se vacía, se suelta: el siguiente sale directo.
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

/// Un grupo de ajustes de la cuenta ('privacy' o 'notificationPrefs').
///
/// Cada control envía solo lo que cambió (el servidor lo mezcla con lo que
/// ya tiene). Enviar el grupo entero hacía que un control llevara el valor
/// viejo de otro si la cuenta en pantalla se había quedado atrás, y el
/// servidor deshacía en silencio un ajuste que ya había aceptado.
///
/// Lo que está en pantalla, lo confirmado y cómo se deshace un fallo lo
/// lleva la sesión ([MemberSession.cambiarLocal]), igual que el perfil.
class _FilaAjuste {
  _FilaAjuste(this.clave, this._duena);

  /// 'privacy' o 'notificationPrefs' (como los espera PUT /m/me/settings).
  final String clave;
  final AjustesCuenta _duena;

  /// Valor guardado en [ruta] dentro del grupo.
  Object? valor(List<String> ruta) {
    Object? x = Locator.member.yoJson?[clave];
    for (final parte in ruta) {
      if (x is! Map) return null;
      x = x[parte];
    }
    return x;
  }

  /// Cambia un control. [ruta] es la ubicación del valor dentro del grupo,
  /// por ejemplo `['quietHours', 'start']`.
  Future<bool> cambiar(List<String> ruta, Object? nuevo, {required String queFallo}) async {
    if (Locator.member.yo == null) return false;
    final valor = nuevo is Set ? nuevo.toList() : nuevo;
    CambioLocal? cambio;
    return Sincronia.I.optimista<void>(
      aplicar: () => cambio = Locator.member.cambiarLocal({[clave, ...ruta].join('.'): valor}),
      tarea: () => _duena._enFila(
        () => Locator.memberApi.put<void>('/m/me/settings', {clave: _anidado(ruta, valor)}),
      ),
      confirmar: (_) => Locator.member.confirmarCambio(cambio),
      revertir: (_) => Locator.member.deshacerCambio(cambio),
      queFallo: queFallo,
      accion: 'Reintentar',
      alAccion: () => cambiar(ruta, nuevo, queFallo: queFallo),
    );
  }

  /// `['quietHours', 'start']` y '22:00' → `{'quietHours': {'start': '22:00'}}`.
  static Map<String, dynamic> _anidado(List<String> ruta, Object? valor) {
    Object? x = valor;
    for (final parte in ruta.reversed) {
      x = <String, dynamic>{parte: x};
    }
    return x as Map<String, dynamic>;
  }
}
