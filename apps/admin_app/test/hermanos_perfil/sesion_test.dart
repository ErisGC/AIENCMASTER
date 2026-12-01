import 'dart:async';
import 'dart:convert';

import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/ajustes_cuenta.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/member_session.dart';
import 'package:admin_app/member/recordatorios.dart';
import 'package:admin_app/member/screens/perfil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

class _MotorFalso implements MotorRecordatorios {
  final programados = <int>{};

  @override
  Future<bool> pedirPermiso() async => true;

  @override
  Future<void> programar(int id, String titulo, String cuerpo, DateTime cuando) async => programados.add(id);

  @override
  Future<void> cancelar(int id) async => programados.remove(id);
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  final motor = _MotorFalso();

  setUpAll(() async {
    await prepararApp(admin: admin, hermano: hermano);
    Recordatorios.usarMotor(motor);
  });
  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  Future<void> guardarCuenta(Map<String, dynamic> j) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('aienc_m_yo', jsonEncode(j));
    await Locator.memberApi.setToken('token-de-prueba');
  }

  testWidgets('al abrir entra con la cuenta guardada sin esperar a la red y luego la actualiza', (t) async {
    await guardarCuenta(yoDePrueba(nombre: 'Guardada'));
    hermano.al('GET', '/m/me', (_) => yoDePrueba(nombre: 'Del servidor'), demora: const Duration(seconds: 2));
    await t.pumpWidget(envolver(const SizedBox()));

    final arranque = Locator.member.bootstrap();
    await t.pump();
    await arranque;
    expect(Locator.member.phase, MemberPhase.active, reason: 'no esperó al servidor');
    expect(Locator.member.yo!.displayName, 'Guardada');
    expect(Locator.member.entroConClave, isFalse, reason: 'sesión restaurada: aplica el bloqueo');

    await avanzar(t, const Duration(milliseconds: 2100));
    expect(Locator.member.yo!.displayName, 'Del servidor');
    Locator.member.pararSondeo();
    await avanzar(t, const Duration(milliseconds: 100));
  });

  testWidgets('si el servidor dice que la sesión ya no sirve, sale aunque hubiera cuenta guardada', (t) async {
    await guardarCuenta(yoDePrueba());
    hermano.falla('GET', '/m/me', status: 401, mensaje: 'Tu sesión terminó.', demora: const Duration(milliseconds: 300));
    await t.pumpWidget(envolver(const SizedBox()));
    await Locator.member.bootstrap();
    expect(Locator.member.phase, MemberPhase.active);
    await avanzar(t, const Duration(milliseconds: 500));
    expect(Locator.member.phase, MemberPhase.signedOut);
    expect(Locator.memberApi.hasToken, isFalse);
    expect((await SharedPreferences.getInstance()).getString('aienc_m_yo'), isNull);
  });

  testWidgets('sin red al abrir se sigue con lo guardado', (t) async {
    await guardarCuenta(yoDePrueba(nombre: 'Sin red'));
    hermano.sinRed = true;
    await t.pumpWidget(envolver(const SizedBox()));
    await Locator.member.bootstrap();
    await avanzar(t, const Duration(milliseconds: 300));
    expect(Locator.member.phase, MemberPhase.active);
    expect(Locator.member.yo!.displayName, 'Sin red');
    Locator.member.pararSondeo();
  });

  testWidgets('cerrar sesión es inmediato, avisa al servidor con el token y quita los recordatorios', (t) async {
    await guardarCuenta(yoDePrueba());
    Locator.member.fijarParaPrueba(yoDePrueba());
    await Recordatorios.programar(
      id: 'e1',
      titulo: 'Vigilia',
      inicio: DateTime.now().add(const Duration(days: 3)),
    );
    expect(motor.programados, isNotEmpty);
    hermano.al('POST', '/m/auth/logout', (_) => null, demora: const Duration(seconds: 5));
    await t.pumpWidget(envolver(const SizedBox()));

    unawaited(Locator.member.logout());
    await avanzar(t, const Duration(milliseconds: 200));
    expect(Locator.member.phase, MemberPhase.signedOut, reason: 'no esperó los 5 s del servidor');
    expect(Locator.member.yo, isNull);
    expect(motor.programados, isEmpty);
    expect(await Recordatorios.tiene('e1'), isFalse);
    final pedido = hermano.de('POST', '/m/auth/logout').single;
    expect(pedido.headers['Authorization'], 'Bearer token-de-prueba', reason: 'la revocación sale con el token');
    await avanzar(t, const Duration(seconds: 5));
  });

  group('Sesión que cambia mientras se confirma el arranque', () {
    testWidgets('si se cierra sesión, la respuesta tardía no la vuelve a abrir', (t) async {
      await guardarCuenta(yoDePrueba(nombre: 'Guardada'));
      hermano.al('GET', '/m/me', (_) => yoDePrueba(nombre: 'Del servidor'), demora: const Duration(seconds: 2));
      hermano.al('POST', '/m/auth/logout', (_) => null);
      await t.pumpWidget(envolver(const SizedBox()));
      await Locator.member.bootstrap();
      expect(Locator.member.phase, MemberPhase.active);

      unawaited(Locator.member.logout());
      await avanzar(t, const Duration(milliseconds: 200));
      expect(Locator.member.phase, MemberPhase.signedOut);

      await avanzar(t, const Duration(seconds: 2));
      expect(Locator.member.phase, MemberPhase.signedOut, reason: 'la respuesta era de la sesión cerrada');
      expect(Locator.member.yo, isNull);
      expect((await SharedPreferences.getInstance()).getString('aienc_m_yo'), isNull,
          reason: 'no vuelve a quedar guardada en el teléfono');
    });

    testWidgets('si entra otra cuenta, no se mezcla con la anterior', (t) async {
      await guardarCuenta(yoDePrueba(nombre: 'Cuenta A'));
      hermano.al('GET', '/m/me', (_) => yoDePrueba(nombre: 'Cuenta A'), demora: const Duration(seconds: 3));
      hermano.al('POST', '/m/auth/logout', (_) => null);
      hermano.al('POST', '/m/auth/login', (_) => {
            'token': 'token-b',
            'member': {...yoDePrueba(nombre: 'Cuenta B'), 'id': 'h2'},
          });
      await t.pumpWidget(envolver(const SizedBox()));
      await Locator.member.bootstrap();

      unawaited(Locator.member.logout());
      await avanzar(t, const Duration(milliseconds: 200));
      final entrada = Locator.member.login('b@ejemplo.co', 'clave-de-b-2026');
      await avanzar(t, const Duration(milliseconds: 200));
      await entrada;
      expect(Locator.member.yo!.displayName, 'Cuenta B');

      // Llega la respuesta del arranque de la cuenta A.
      await avanzar(t, const Duration(seconds: 3));
      expect(Locator.member.phase, MemberPhase.active);
      expect(Locator.member.yo!.id, 'h2');
      expect(Locator.member.yo!.displayName, 'Cuenta B');
      expect(Locator.memberApi.tokenActual, 'token-b');
      final guardada = jsonDecode((await SharedPreferences.getInstance()).getString('aienc_m_yo')!) as Map;
      expect(guardada['id'], 'h2', reason: 'en el teléfono queda la cuenta nueva');
      Locator.member.pararSondeo();
      await avanzar(t, const Duration(milliseconds: 100));
    });
  });

  group('Refresco con cambios locales', () {
    testWidgets('un refresco lento no deshace un ajuste confirmado mientras tanto ni el siguiente envío lo pisa', (t) async {
      Locator.member.fijarParaPrueba(yoDePrueba());
      // El servidor leyó la cuenta antes del cambio y la respuesta llega tarde.
      hermano.al('GET', '/m/me', (_) => yoDePrueba(), demora: const Duration(seconds: 2));
      hermano.al('PUT', '/m/me/settings', (_) => null, demora: const Duration(milliseconds: 300));
      await t.pumpWidget(envolver(const SizedBox()));

      final refresco = Locator.member.refresh();
      await avanzar(t, const Duration(milliseconds: 100));
      unawaited(AjustesCuenta.I.privacidad.cambiar(['messages'], 'NOBODY', queFallo: 'No se cambió quién puede escribirte'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(Locator.member.yo!.privacy.messages, Audiencia.nobody);

      await avanzar(t, const Duration(seconds: 2));
      await refresco;
      expect(Locator.member.yo!.privacy.messages, Audiencia.nobody, reason: 'el servidor ya lo había aceptado');

      unawaited(AjustesCuenta.I.privacidad.cambiar(['readReceipts'], false, queFallo: 'No se cambiaron las confirmaciones de lectura'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(
        hermano.de('PUT', '/m/me/settings').map((p) => p.data).toList(),
        [
          {
            'privacy': {'messages': 'NOBODY'},
          },
          {
            'privacy': {'readReceipts': false},
          },
        ],
        reason: 'cada control envía solo lo suyo: nunca un valor viejo de otro',
      );
      expect(Locator.member.yo!.privacy.messages, Audiencia.nobody);
      expect(Locator.member.yo!.privacy.readReceipts, isFalse);
      Locator.member.pararSondeo();
      await dejarTerminar(t);
    });

    testWidgets('lo que sigue en camino se queda en pantalla y lo demás se toma del servidor', (t) async {
      Locator.member.fijarParaPrueba(yoDePrueba());
      hermano.al('GET', '/m/me', (_) => {...yoDePrueba(), 'bio': 'Escrito en otro teléfono'},
          demora: const Duration(milliseconds: 500));
      hermano.al('PATCH', '/m/me', (_) => <String, dynamic>{}, demora: const Duration(seconds: 2));
      hermano.al('PUT', '/m/me/settings', (_) => null, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const SizedBox()));

      unawaited(guardarPerfil({'displayName': 'Ana María'}));
      unawaited(AjustesCuenta.I.privacidad.cambiar(['directory'], false, queFallo: 'No se cambió si apareces en el directorio'));
      final refresco = Locator.member.refresh();
      await avanzar(t, const Duration(milliseconds: 600));
      await refresco;
      expect(Locator.member.yo!.displayName, 'Ana María', reason: 'el perfil se sigue guardando');
      expect(Locator.member.yo!.privacy.directory, isFalse, reason: 'el ajuste se sigue guardando');
      expect(Locator.member.yo!.bio, 'Escrito en otro teléfono', reason: 'lo que no se tocó viene del servidor');

      await avanzar(t, const Duration(seconds: 2));
      expect(Sincronia.I.fase, FaseSincronia.lista);
      expect(Locator.member.yo!.displayName, 'Ana María');
      expect(Locator.member.yo!.privacy.directory, isFalse);
      Locator.member.pararSondeo();
      await dejarTerminar(t);
    });
  });

  group('Deshacer un cambio que falló', () {
    test('respeta lo editado después en otro campo', () {
      Locator.member.fijarParaPrueba(yoDePrueba());
      final uno = Locator.member.cambiarLocal({'displayName': 'Uno', 'bio': 'Nueva'});
      expect(Locator.member.yo!.displayName, 'Uno');
      // La persona vuelve a cambiar la presentación antes de que falle lo primero.
      Locator.member.cambiarLocal({'bio': 'Otra'});
      Locator.member.deshacerCambio(uno);
      expect(Locator.member.yo!.displayName, 'Ana Pérez');
      expect(Locator.member.yo!.bio, 'Otra', reason: 'no se deshace lo más nuevo');
    });

    test('si fallan dos ediciones del mismo campo, queda lo que tiene el servidor', () {
      Locator.member.fijarParaPrueba(yoDePrueba());
      final a = Locator.member.cambiarLocal({'displayName': 'Anna'});
      final b = Locator.member.cambiarLocal({'displayName': 'Ana María'});
      Locator.member.deshacerCambio(a);
      expect(Locator.member.yo!.displayName, 'Ana María', reason: 'lo más nuevo sigue en camino');
      Locator.member.deshacerCambio(b);
      expect(Locator.member.yo!.displayName, 'Ana Pérez', reason: '"Anna" nunca se guardó');
    });

    test('si falla la más nueva, se ve la anterior mientras siga en camino', () {
      Locator.member.fijarParaPrueba(yoDePrueba());
      final a = Locator.member.cambiarLocal({'displayName': 'Anna'});
      final b = Locator.member.cambiarLocal({'displayName': 'Ana María'});
      Locator.member.deshacerCambio(b);
      expect(Locator.member.yo!.displayName, 'Anna', reason: 'todavía se puede guardar');
      Locator.member.deshacerCambio(a);
      expect(Locator.member.yo!.displayName, 'Ana Pérez');
    });

    test('lo confirmado más nuevo manda', () {
      Locator.member.fijarParaPrueba(yoDePrueba());
      final a = Locator.member.cambiarLocal({'displayName': 'Anna'});
      final b = Locator.member.cambiarLocal({'displayName': 'Ana María'});
      Locator.member.confirmarCambio(b);
      Locator.member.deshacerCambio(a);
      expect(Locator.member.yo!.displayName, 'Ana María');
      final c = Locator.member.cambiarLocal({'displayName': 'Otra'});
      Locator.member.deshacerCambio(c);
      expect(Locator.member.yo!.displayName, 'Ana María', reason: 'vuelve a lo último guardado');
    });

    test('un ajuste dentro de un grupo vuelve solo él', () {
      Locator.member.fijarParaPrueba(yoDePrueba());
      final hora = Locator.member.cambiarLocal({'notificationPrefs.quietHours.start': '21:00'});
      Locator.member.cambiarLocal({'notificationPrefs.quietHours.enabled': true});
      expect(Locator.member.yo!.prefs.quietStart, '21:00');
      Locator.member.deshacerCambio(hora);
      expect(Locator.member.yo!.prefs.quietStart, '22:00');
      expect(Locator.member.yo!.prefs.quietEnabled, isTrue);
      expect(Locator.member.yo!.prefs.quietEnd, '06:00', reason: 'el resto del grupo no se toca');
    });
  });
}
