// Cierre de sesión y cambio de cuenta en el mismo teléfono: lo que la cuenta
// anterior dejó en camino (una publicación subiendo, un reintento, un
// borrador fallido, un bloqueo) no le aparece ni se le aplica a quien entra
// después.
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/muro_almacen.dart';
import 'package:admin_app/member/screens/muro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'apoyo.dart';

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin, hermano: hermano));
  setUp(() => prepararHermano(admin, hermano));

  const motivo = 'Motivo confidencial de A';

  void muroVacio() {
    hermano.al('GET', '/m/feed', (_) => pagina(const []));
    hermano.al('GET', '/m/prayers/urgent', (_) => <Object>[]);
  }

  /// Lo que hace el cierre de sesión con el muro (ver MemberSession._cerrarLocal).
  Future<void> cerrarSesion(WidgetTester t) async {
    Locator.member.yo = null;
    MuroAlmacen.I.limpiar();
    // Las pantallas de la cuenta se cierran.
    await t.pumpWidget(const SizedBox());
  }

  void entraOtraCuenta() {
    Locator.member.yo = Yo.fromJson({
      'id': 'otra-cuenta',
      'displayName': 'Beatriz Otra',
      'email': 'b@prueba.co',
      'churchId': miIglesia,
      'churchName': 'Betania',
      'status': 'ACTIVE',
      'area': areaAbierta,
    });
  }

  Future<void> publicarComoA(WidgetTester t) async {
    await t.pumpWidget(appHermano());
    await avanzar(t, const Duration(milliseconds: 300));
    await irA(t, '/m/publicar');
    await t.tap(find.text('Petición de oración'));
    await t.pump();
    await t.enterText(find.byType(TextField), motivo);
    await t.tap(find.widgetWithText(FilledButton, 'Publicar'));
    // Lo que tarda en cerrarse la pantalla de publicar.
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.text(motivo), findsOneWidget, reason: 'sale arriba mientras sube');
  }

  testWidgets('lo que se confirma después de cerrar sesión no le aparece a quien entra después', (t) async {
    await abrirMemoria();
    muroVacio();
    hermano.al(
      'POST',
      '/m/posts',
      (o) => postJson(campo(o, 'id')!, body: motivo, kind: 'PRAYER', mine: true, creada: DateTime.now()),
      demora: const Duration(seconds: 3),
    );
    await publicarComoA(t);
    final id = campo(hermano.de('POST', '/m/posts').single, 'id')!;

    await cerrarSesion(t);
    // La subida termina con la sesión ya cerrada.
    await avanzar(t, const Duration(seconds: 3));
    entraOtraCuenta();
    await t.pumpWidget(appHermano());
    await avanzar(t, const Duration(milliseconds: 600));

    expect(find.text(motivo), findsNothing, reason: 'no sale en el muro de otra cuenta');
    expect(MuroAlmacen.I.buscar(id), isNull);
    expect(MuroAlmacen.I.recientes((_) => true), isEmpty);
    await dejarTerminar(t);
  });

  testWidgets('si falla después de cerrar sesión, el reintento no sale y el borrador no pasa a otra cuenta', (t) async {
    // Reintentos de red largos, para cerrar la sesión en medio.
    Sincronia.reintentosRed = const [Duration(seconds: 1), Duration(seconds: 1)];
    addTearDown(() => Sincronia.reintentosRed = const [Duration(milliseconds: 50), Duration(milliseconds: 50)]);
    await abrirMemoria();
    muroVacio();
    hermano.al('POST', '/m/posts', (o) => postJson(campo(o, 'id')!, body: motivo, kind: 'PRAYER', mine: true));
    hermano.sinRed = true;
    await publicarComoA(t);
    expect(hermano.de('POST', '/m/posts'), hasLength(1), reason: 'el primer intento no llegó y espera para reintentar');

    await cerrarSesion(t);
    hermano.sinRed = false;
    entraOtraCuenta();
    await t.pumpWidget(appHermano());
    await avanzar(t, const Duration(seconds: 3));

    expect(hermano.de('POST', '/m/posts'), hasLength(1), reason: 'el reintento no sale con la sesión de otra cuenta');
    expect(find.text(motivo), findsNothing);
    expect(find.text('No se publicó. Se cerró la sesión antes de terminar.'), findsOneWidget);
    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 600));
    expect(find.byType(ComposeScreen), findsNothing, reason: '"Revisar" no abre lo de la cuenta anterior');

    await irA(t, '/m/publicar');
    expect(find.byType(ComposeScreen), findsOneWidget);
    expect(find.textContaining('no se alcanzó a publicar'), findsNothing);
    expect(find.text(motivo), findsNothing, reason: 'la caja está vacía');
    expect(MuroAlmacen.I.tomarBorrador(), isNull);
    await dejarTerminar(t);
  });

  test('al cambiar de cuenta se olvida lo decidido por la anterior, aunque no se haya cerrado la sesión', () async {
    final a = MuroAlmacen.I;
    hermano.al('PUT', '/m/members/a9/block', (_) => null);
    a.recordarHermanos([Hermano.fromJson(hermanoJson('h1', 'Ana López'))]);
    await a.bloquear('a9', on: true, nombre: 'Eva');
    expect(a.bloqueado('a9'), isTrue);
    expect(a.hermano('h1'), isNotNull);

    entraOtraCuenta();
    expect(a.bloqueado('a9'), isFalse, reason: 'el bloqueo era de la otra cuenta');
    expect(a.hermano('h1'), isNull);
  });

  test('lo que responde tarde de la cuenta anterior no toca lo de la cuenta nueva', () async {
    final a = MuroAlmacen.I;
    const lento = Duration(milliseconds: 200);
    hermano.al('PUT', '/m/members/a9/block', (_) => null);
    hermano.falla('DELETE', '/m/members/a9/block', status: 500, mensaje: 'El servidor tuvo un problema.', demora: lento);
    hermano.falla('PATCH', '/m/posts/x1', status: 500, mensaje: 'El servidor tuvo un problema.', demora: lento);
    hermano.al(
      'POST',
      '/m/posts/x1/updates',
      (o) => postJson((o.data as Map)['id'] as String,
          body: 'Ya salió del hospital', kind: 'UPDATE', mine: true, parentId: 'x1', creada: DateTime.now()),
      demora: lento,
    );
    final p = a
        .unificar([Publicacion.fromJson(postJson('x1', body: 'Por mi papá', kind: 'PRAYER', mine: true))], pedidoEn: DateTime.now())
        .single;
    await a.bloquear('a9', on: true, nombre: 'Eva');
    // Tres cosas en camino cuando se cierra la sesión: desbloquear y editar
    // (fallarán y querrán deshacer) y una actualización (se confirmará).
    final pendientes = [
      a.bloquear('a9', on: false, nombre: 'Eva'),
      a.editar(p, 'Por mi papá, que sigue en cuidados', revisar: (_) {}),
      a.publicarActualizacion(p, 'Ya salió del hospital', revisar: (_, _) {}),
    ];

    Locator.member.yo = null;
    a.limpiar();
    entraOtraCuenta();
    a.unificar(const []); // la primera lectura de la cuenta nueva
    await Future.wait(pendientes);

    expect(a.bloqueado('a9'), isFalse, reason: 'deshacer el desbloqueo no le pone el bloqueo de A');
    expect(a.bloqueadoLocal('a9'), isNull);
    expect(a.buscar('x1'), isNull, reason: 'deshacer la edición no le pone la publicación de A');
    expect(a.recientes((_) => true), isEmpty, reason: 'la actualización confirmada tarde no sale en su muro');
    expect(a.actualizacionesNuevas('x1'), isEmpty);
    expect(hermano.de('POST', '/m/posts/x1/updates'), hasLength(1));
  });
}
