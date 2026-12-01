import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/screens/entrada.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

/// Entrar, registrarse y cambiar la clave necesitan la respuesta del
/// servidor: se espera, pero con progreso inmediato y sin repetir solo.
void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  setUpAll(() => prepararApp(admin: admin, hermano: hermano));
  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  testWidgets('entrar: progreso en el botón al instante, error en la pantalla y un solo intento', (t) async {
    hermano.falla('POST', '/m/auth/login', status: 401, mensaje: 'Correo o contraseña incorrectos.', demora: const Duration(seconds: 1));
    await t.pumpWidget(envolverConRutas(const MemberLoginScreen()));
    await t.enterText(find.widgetWithText(TextField, 'Correo'), 'ana@ejemplo.co');
    await t.enterText(find.widgetWithText(TextField, 'Contraseña'), 'clave-mala-123');
    await t.tap(find.text('Entrar'));
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsWidgets, reason: 'el botón responde de una vez');
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Correo o contraseña incorrectos.'), findsOneWidget);
    expect(hermano.de('POST', '/m/auth/login'), hasLength(1), reason: 'nunca se repite solo');
    await dejarTerminar(t);
  });

  testWidgets('registro: si la lista de iglesias falla se puede reintentar', (t) async {
    // Las programadas después tienen prioridad: primero falla una vez.
    hermano.al('GET', '/m/auth/churches', (_) => [
          {'id': 'c1', 'name': 'Betania', 'city': 'Valledupar'},
        ]);
    hermano.falla('GET', '/m/auth/churches', status: 500, mensaje: 'Falló', veces: 1);
    await t.pumpWidget(envolverConRutas(const MemberRegisterScreen()));
    await t.tap(find.text('Elegir iglesia'));
    await avanzar(t, const Duration(milliseconds: 200));
    expect(find.text('No pudimos traer la lista de iglesias.'), findsOneWidget);
    await t.tap(find.text('Reintentar'));
    await avanzar(t, const Duration(milliseconds: 200));
    expect(find.text('No pudimos traer la lista de iglesias.'), findsNothing);
    expect(hermano.de('GET', '/m/auth/churches'), hasLength(2));
  });

  testWidgets('registro: el código se revisa con un círculo en el campo y queda un chulito', (t) async {
    hermano.al('GET', '/m/auth/churches', (_) => <Object>[]);
    hermano.al('POST', '/m/auth/check-code', (_) => {'churchId': 'c1', 'churchName': 'Betania'},
        demora: const Duration(seconds: 1));
    await t.pumpWidget(envolverConRutas(const MemberRegisterScreen()));
    await t.enterText(find.widgetWithText(TextField, 'Código de tu iglesia'), 'ABCD-EFGH-IJKL');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.descendant(of: find.byType(TextField).first, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Código de Betania'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  testWidgets('registro: si el código cambia mientras se revisa, no queda marcado con la iglesia del anterior', (t) async {
    hermano.al('GET', '/m/auth/churches', (_) => <Object>[]);
    hermano.al(
      'POST',
      '/m/auth/check-code',
      (o) => (o.data as Map)['code'] == 'AAAA-AAAA-AAAA'
          ? {'churchId': 'c1', 'churchName': 'Betania'}
          : {'churchId': 'c2', 'churchName': 'Shalom'},
      demora: const Duration(seconds: 1),
    );
    await t.pumpWidget(envolverConRutas(const MemberRegisterScreen()));
    final campo = find.widgetWithText(TextField, 'Código de tu iglesia');
    await t.enterText(campo, 'AAAA-AAAA-AAAA');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await avanzar(t, const Duration(milliseconds: 300));

    // Lo corrige y sale del campo mientras se revisa el primero.
    await t.enterText(campo, 'BBBB-BBBB-BBBB');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Código de Betania'), findsNothing, reason: 'esa respuesta era de otro código');
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);

    // El código nuevo se revisa solo.
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Código de Shalom'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(
      hermano.de('POST', '/m/auth/check-code').map((p) => (p.data as Map)['code']).toList(),
      ['AAAA-AAAA-AAAA', 'BBBB-BBBB-BBBB'],
    );
  });

  test('la regla de la contraseña es la misma en todas partes (acepta tildes y ñ)', () {
    expect(problemaDeClave('corta1'), isNotNull);
    expect(problemaDeClave('sinnumerosaqui'), isNotNull);
    expect(problemaDeClave('1234567890'), isNotNull);
    expect(problemaDeClave('ñáéíóú12345'), isNull);
    expect(problemaDeClave('clave-buena-2026'), isNull);
    expect(Locator.member, isNotNull);
  });
}
