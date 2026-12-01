import 'dart:async';
import 'dart:convert';

import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/member_session.dart';
import 'package:admin_app/member/recordatorios.dart';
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

  test('aplicar y deshacer cambios locales respeta lo editado después', () {
    Locator.member.fijarParaPrueba(yoDePrueba());
    final antes = Locator.member.aplicarLocal({'displayName': 'Uno', 'bio': 'Nueva'});
    expect(Locator.member.yo!.displayName, 'Uno');
    // La persona vuelve a cambiar la presentación antes de que falle lo primero.
    Locator.member.aplicarLocal({'bio': 'Otra'});
    Locator.member.deshacerLocal({'displayName': 'Uno', 'bio': 'Nueva'}, antes);
    expect(Locator.member.yo!.displayName, 'Ana Pérez');
    expect(Locator.member.yo!.bio, 'Otra', reason: 'no se deshace lo más nuevo');
  });
}
