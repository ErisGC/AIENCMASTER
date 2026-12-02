// Piezas comunes de las pruebas de seguridad del panel.
import 'dart:convert';

import 'package:admin_app/core/api/api_client.dart';
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/services/auth_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Derivación del PIN rápida para pruebas (la de verdad es Argon2id y tarda
/// casi un segundo por intento en el modo de pruebas).
Future<List<int>> derivarRapido(String pin, List<int> sal) async =>
    sha256.convert([...sal, ...utf8.encode('prueba:$pin')]).bytes;

/// Cuenta de administración tal como la manda la API.
Map<String, dynamic> cuentaApi({String id = 'cuenta-1'}) => {
  'id': id,
  'username': 'pastor',
  'displayName': 'Pastor de Prueba',
  'role': 'ADMIN',
  'isActive': true,
  'globalPermissions': <String>[],
  'churchAssignments': <Object>[],
};

SessionResponse sesionActiva() => SessionResponse(
  status: 'ACTIVE',
  account: AdminAccount.fromJson(cuentaApi()),
);

/// Huella del teléfono de mentira (canal de local_auth). [responde] decide
/// si la persona pasa la huella; cuenta las veces que se pidió.
class HuellaFalsa {
  bool disponible = false;
  bool responde = false;
  int pedidas = 0;

  void instalar() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/local_auth'),
          (call) async {
            switch (call.method) {
              case 'isDeviceSupported':
                return disponible;
              case 'getAvailableBiometrics':
                return disponible ? <String>['fingerprint'] : <String>[];
              case 'authenticate':
                pedidas++;
                return responde;
              case 'stopAuthentication':
                return true;
            }
            return null;
          },
        );
  }
}

/// Servidor de sesiones de mentira para AuthState.
class AuthFalsa implements AuthService {
  bool sinRed = false;
  SessionResponse respuesta = sesionActiva();
  int consultas = 0;

  @override
  Future<SessionResponse> getSession() async {
    consultas++;
    if (sinRed) throw ApiException(0, 'Sin conexión (prueba)');
    return respuesta;
  }

  @override
  Future<void> logout() async {
    await ApiClient.I.clearCookies();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
