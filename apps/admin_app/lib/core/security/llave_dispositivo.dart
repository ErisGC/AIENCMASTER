import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Dónde se guarda la llave del teléfono. La app usa el almacén seguro del
/// sistema; las pruebas ponen uno en memoria.
abstract class AlmacenSeguro {
  Future<String?> leer(String clave);
  Future<void> escribir(String clave, String valor);
  Future<void> borrar(String clave);
}

/// Keystore de Android / Keychain de iPhone (flutter_secure_storage).
///
/// En iPhone se marca "solo este dispositivo": la llave no viaja en copias
/// de seguridad ni pasa a un teléfono nuevo. En Android el valor va cifrado
/// con una llave del Keystore que nunca sale del hardware.
class AlmacenDelSistema implements AlmacenSeguro {
  const AlmacenDelSistema();

  static const _seguro = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<String?> leer(String clave) => _seguro.read(key: clave);

  @override
  Future<void> escribir(String clave, String valor) =>
      _seguro.write(key: clave, value: valor);

  @override
  Future<void> borrar(String clave) => _seguro.delete(key: clave);
}

/// Llave aleatoria de 32 bytes que solo existe en este teléfono.
///
/// Cifra las cookies de la sesión de administración en reposo (modos huella
/// y sin protección) y se mezcla con el PIN en el modo PIN. Quien copie los
/// archivos de la app (teléfono con root, extracción forense, copia de un
/// teléfono a otro) no tiene esta llave: está guardada en el almacén seguro
/// del sistema, no junto a los archivos.
///
/// Si el almacén falla, [obtener] devuelve null y la app sigue como antes
/// (no se inventa una llave en un sitio menos seguro).
class LlaveDispositivo {
  LlaveDispositivo({AlmacenSeguro? almacen})
    : almacen = almacen ?? _almacenPredeterminado();

  /// Instancia de la app. Las pruebas pueden poner una propia.
  static LlaveDispositivo I = LlaveDispositivo();

  static const clave = 'aienc_cookie_dev_key';

  AlmacenSeguro almacen;
  List<int>? _cache;

  /// En `flutter test` no hay almacén del sistema (y llamarlo deja esperas
  /// colgadas en el reloj falso): sin almacén, la app se porta como antes.
  static AlmacenSeguro _almacenPredeterminado() {
    try {
      if (Platform.environment['FLUTTER_TEST'] == 'true') {
        return _SinAlmacen();
      }
    } catch (_) {
      // Sin acceso al entorno: se usa el del sistema.
    }
    return const AlmacenDelSistema();
  }

  /// La llave guardada; la crea la primera vez. Null si el almacén no
  /// responde: en ese caso NO se crea otra, porque la de antes podría seguir
  /// ahí y pisarla dejaría las cookies ilegibles.
  Future<List<int>?> obtener() async {
    final enMemoria = _cache;
    if (enMemoria != null) return enMemoria;
    String? guardada;
    try {
      guardada = await almacen.leer(clave);
    } catch (_) {
      return null;
    }
    if (guardada != null) {
      try {
        final bytes = base64Decode(guardada);
        if (bytes.length == 32) return _cache = bytes;
      } catch (_) {
        // Valor dañado: se reemplaza abajo.
      }
    }
    final nueva = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    try {
      await almacen.escribir(clave, base64Encode(nueva));
      // Se relee para confirmar que quedó guardada de verdad.
      final confirmada = await almacen.leer(clave);
      if (confirmada != base64Encode(nueva)) return null;
    } catch (_) {
      return null;
    }
    return _cache = nueva;
  }

  /// Olvida la copia en memoria (pruebas, o tras cambiar de almacén).
  void olvidarCache() => _cache = null;
}

class _SinAlmacen implements AlmacenSeguro {
  @override
  Future<String?> leer(String clave) async =>
      throw UnsupportedError('sin almacén seguro');

  @override
  Future<void> escribir(String clave, String valor) async =>
      throw UnsupportedError('sin almacén seguro');

  @override
  Future<void> borrar(String clave) async {}
}

/// Almacén en memoria para pruebas.
class AlmacenEnMemoria implements AlmacenSeguro {
  final Map<String, String> valores = {};
  bool falla = false;

  @override
  Future<String?> leer(String clave) async {
    if (falla) throw StateError('almacén caído (prueba)');
    return valores[clave];
  }

  @override
  Future<void> escribir(String clave, String valor) async {
    if (falla) throw StateError('almacén caído (prueba)');
    valores[clave] = valor;
  }

  @override
  Future<void> borrar(String clave) async => valores.remove(clave);
}
