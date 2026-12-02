import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// El almacén de secretos del sistema: Keystore en Android, Keychain en
/// iPhone. Aquí van la clave maestra del chat, el token de la sesión del
/// hermano y su cuenta guardada; nunca en las preferencias de la app, que
/// quedan en texto plano dentro del teléfono.
class AlmacenSeguro {
  AlmacenSeguro._();

  /// Para pruebas: un almacén falso (o uno que falla).
  @visibleForTesting
  static FlutterSecureStorage instancia = const FlutterSecureStorage();

  static FlutterSecureStorage get I => instancia;
}
