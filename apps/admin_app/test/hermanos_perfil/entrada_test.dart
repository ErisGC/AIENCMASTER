import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/member_widgets.dart' show avisoNoEsCanalFormal;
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

  testWidgets('registro: la invitación se revisa con un círculo en el campo y trae el nombre de quien la recibe', (t) async {
    hermano.al(
      'POST',
      '/m/auth/check-code',
      (_) => {'churchId': 'c1', 'churchName': 'Betania', 'displayName': 'Ana Pérez', 'emailHint': 'an•••@ejemplo.co'},
      demora: const Duration(seconds: 1),
    );
    await t.pumpWidget(envolverConRutas(const MemberRegisterScreen()));
    await t.enterText(find.widgetWithText(TextField, 'Código de la invitación'), 'ABCD-EFGH-IJKL');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.descendant(of: find.byType(TextField).first, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Invitación de Betania'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.text('Ana Pérez'), findsOneWidget, reason: 'el nombre llega con la invitación');
    expect(find.textContaining('an•••@ejemplo.co'), findsOneWidget, reason: 'la pista del correo invitado');
  });

  testWidgets('registro: si el código cambia mientras se revisa, no queda marcado con la iglesia del anterior', (t) async {
    hermano.al(
      'POST',
      '/m/auth/check-code',
      (o) => (o.data as Map)['code'] == 'AAAA-AAAA-AAAA'
          ? {'churchId': 'c1', 'churchName': 'Betania', 'displayName': 'Ana'}
          : {'churchId': 'c2', 'churchName': 'Shalom', 'displayName': 'Ana'},
      demora: const Duration(seconds: 1),
    );
    await t.pumpWidget(envolverConRutas(const MemberRegisterScreen()));
    final campo = find.widgetWithText(TextField, 'Código de la invitación');
    await t.enterText(campo, 'AAAA-AAAA-AAAA');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await avanzar(t, const Duration(milliseconds: 300));

    // Lo corrige y sale del campo mientras se revisa el primero.
    await t.enterText(campo, 'BBBB-BBBB-BBBB');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Invitación de Betania'), findsNothing, reason: 'esa respuesta era de otro código');
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);

    // El código nuevo se revisa solo.
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Invitación de Shalom'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(
      hermano.de('POST', '/m/auth/check-code').map((p) => (p.data as Map)['code']).toList(),
      ['AAAA-AAAA-AAAA', 'BBBB-BBBB-BBBB'],
    );
  });

  testWidgets('registro: sin autorizar el tratamiento de datos no se envía nada', (t) async {
    hermano.al('POST', '/m/auth/check-code', (_) => {'churchId': 'c1', 'churchName': 'Betania', 'displayName': 'Ana'});
    await t.pumpWidget(envolverConRutas(const MemberRegisterScreen()));
    await t.enterText(find.widgetWithText(TextField, 'Código de la invitación'), 'ABCD-EFGH-IJKL');
    await t.enterText(find.widgetWithText(TextField, 'Nombre completo'), 'Ana Pérez');
    await t.enterText(find.widgetWithText(TextField, 'Correo'), 'ana@ejemplo.co');
    await t.enterText(find.widgetWithText(TextField, 'Contraseña'), 'clave-buena-2026');
    await t.ensureVisible(find.text('Soy mayor de 18 años'));
    await t.tap(find.text('Soy mayor de 18 años'));
    await t.pump();
    await t.ensureVisible(find.text('Entrar al área de miembros'));
    await t.tap(find.text('Entrar al área de miembros'));
    await t.pump();
    expect(find.text('Para entrar debes autorizar el tratamiento de tus datos.'), findsOneWidget);
    expect(hermano.de('POST', '/m/auth/register'), isEmpty);
    expect(find.text(avisoNoEsCanalFormal), findsOneWidget, reason: 'el aviso fijo está en el registro');
    await dejarTerminar(t);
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
