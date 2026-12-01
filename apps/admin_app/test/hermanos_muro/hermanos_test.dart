import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/member/muro_almacen.dart';
import 'package:admin_app/member/screens/hermanos.dart';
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

  void directorioCon(
    List<Map<String, dynamic>> Function(Map<String, dynamic> q) items, {
    Duration? demora,
    bool hasMore = false,
    List<Map<String, dynamic>> cumples = const [],
  }) {
    hermano.al('GET', '/m/directory', (o) => pagina(items(o.queryParameters), hasMore: hasMore), demora: demora);
    hermano.al('GET', '/m/birthdays', (_) => cumples, demora: demora);
  }

  Future<void> abrirDirectorio(WidgetTester t) async {
    await t.pumpWidget(appHermano(inicio: '/hermanos'));
    await avanzar(t, const Duration(milliseconds: 300));
  }

  Finder enDirectorio(Finder f) => find.descendant(of: find.byType(DirectoryTab), matching: f);

  group('Directorio', () {
    testWidgets('la primera vez hay esqueleto; la segunda sale lo guardado al instante y gira la esquina', (t) async {
      await abrirMemoria();
      var version = 1;
      directorioCon(
        (_) => [hermanoJson('h1', 'Ana López v$version')],
        demora: const Duration(seconds: 1),
        cumples: [hermanoJson('h9', 'Marta Díaz', birthday: '12-01', daysUntil: 0)],
      );
      await abrirDirectorio(t);
      expect(enDirectorio(find.byType(Esqueleto)), findsOneWidget);
      expect(enDirectorio(find.byType(CircularProgressIndicator)), findsNothing);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Ana López v1'), findsOneWidget);
      expect(find.text('Hoy'), findsOneWidget, reason: 'sin signos de admiración');
      await dejarTerminar(t);

      version = 2;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(appHermano(inicio: '/hermanos'));
      await t.pump();
      await t.pump();
      expect(find.text('Ana López v1'), findsOneWidget, reason: 'lo guardado se ve al instante');
      expect(find.text('Marta'), findsOneWidget, reason: 'también los cumpleaños');
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Ana López v2'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('al escribir se filtra al instante y una respuesta vieja no pisa la nueva', (t) async {
      await abrirMemoria();
      directorioCon((_) => [
            hermanoJson('h1', 'Ana López'),
            hermanoJson('h2', 'Bruno Díaz'),
            hermanoJson('h3', 'Ana Suárez'),
          ]);
      await abrirDirectorio(t);
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Bruno Díaz'), findsOneWidget);

      // Lo de "an" tarda; lo de "ana" llega antes y es lo que vale.
      hermano.al('GET', '/m/directory', (_) => pagina([hermanoJson('h1', 'Ana López'), hermanoJson('h3', 'Ana Suárez')]),
          demora: const Duration(seconds: 2), veces: 1);
      await t.enterText(enDirectorio(find.byType(TextField)), 'an');
      await t.pump();
      expect(find.text('Bruno Díaz'), findsNothing, reason: 'se filtra sin esperar al servidor');
      expect(find.text('Ana López'), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 400));
      hermano.al('GET', '/m/directory', (_) => pagina([hermanoJson('h1', 'Ana López')]),
          demora: const Duration(milliseconds: 300), veces: 1);
      await t.enterText(enDirectorio(find.byType(TextField)), 'ana');
      await avanzar(t, const Duration(milliseconds: 800));
      expect(find.text('Ana López'), findsOneWidget);
      expect(find.text('Ana Suárez'), findsNothing);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Ana Suárez'), findsNothing, reason: 'la respuesta vieja se descarta');
      expect(hermano.de('GET', '/m/directory').map((o) => o.queryParameters['q']).toList(), [null, 'an', 'ana']);
      await dejarTerminar(t);
    });

    testWidgets('"Ver más" no pide dos veces la misma página', (t) async {
      await abrirMemoria();
      directorioCon(
        (q) => (q['offset'] as int? ?? 0) == 0 ? [hermanoJson('h1', 'Ana López')] : [hermanoJson('h2', 'Bruno Díaz')],
        hasMore: true,
      );
      await abrirDirectorio(t);
      await avanzar(t, const Duration(milliseconds: 200));
      hermano.al('GET', '/m/directory', (_) => pagina([hermanoJson('h2', 'Bruno Díaz')]), demora: const Duration(seconds: 1));
      await t.tap(find.text('Ver más hermanos'));
      await t.pump();
      expect(find.text('Ver más hermanos'), findsNothing, reason: 'mientras carga no se puede volver a tocar');
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Bruno Díaz'), findsOneWidget);
      expect(hermano.de('GET', '/m/directory').where((o) => o.queryParameters['offset'] == 1), hasLength(1));
      await dejarTerminar(t);
    });
  });

  group('Perfil', () {
    testWidgets('la cabecera sale al instante con lo del directorio; sin permiso para escribir se explica', (t) async {
      await abrirMemoria();
      directorioCon((_) => [hermanoJson('h1', 'Ana López', iglesiaId: 'otra', iglesia: 'Getsemaní', canMessage: false)]);
      hermano.al('GET', '/m/members/h1',
          (_) => hermanoJson('h1', 'Ana López', iglesiaId: 'otra', iglesia: 'Getsemaní', canMessage: false),
          demora: const Duration(seconds: 2));
      hermano.al('GET', '/m/members/h1/posts', (_) => pagina([postJson('p1', body: 'Algo de Ana', autorId: 'h1', autor: 'Ana López')]),
          demora: const Duration(seconds: 1));
      await abrirDirectorio(t);
      await avanzar(t, const Duration(milliseconds: 200));
      await t.tap(find.text('Ana López'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.byType(MemberProfileScreen), findsOneWidget);
      expect(find.text('Getsemaní'), findsOneWidget, reason: 'sin esperar al servidor');
      expect(find.text('Algo de Ana'), findsNothing);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Algo de Ana'), findsOneWidget, reason: 'las publicaciones no esperan al perfil');
      await avanzar(t, const Duration(seconds: 1));
      final boton = t.widget<FilledButton>(find.ancestor(of: find.text('Mensaje'), matching: find.byWidgetPredicate((w) => w is FilledButton)));
      expect(boton.onPressed, isNull);
      expect(find.text('No recibe mensajes nuevos de otras iglesias.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('silenciar en el muro cambia enseguida y vuelve si el servidor no lo acepta', (t) async {
      await abrirMemoria();
      hermano.al('GET', '/m/members/h1', (_) => hermanoJson('h1', 'Ana López'));
      hermano.al('GET', '/m/members/h1/posts', (_) => pagina([postJson('p1', body: 'Algo de Ana', autorId: 'h1', autor: 'Ana López')]));
      hermano.falla('PUT', '/m/members/h1/mute', mensaje: 'No lo encontramos.', status: 404, demora: const Duration(seconds: 1));
      await t.pumpWidget(appHermano(inicio: '/m/hermano/h1'));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.tap(find.byTooltip('Opciones'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Silenciar en el muro'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Silenciado en tu muro'), findsOneWidget);
      expect(find.text('Algo de Ana'), findsOneWidget, reason: 'en su perfil se sigue viendo');
      expect(MuroAlmacen.I.silenciado('h1'), isTrue);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Silenciado en tu muro'), findsNothing);
      expect(MuroAlmacen.I.silenciado('h1'), isFalse);
      expect(find.text('No se silenció a Ana López. No lo encontramos.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('bloquear cierra el perfil y lo saca del directorio al instante', (t) async {
      await abrirMemoria();
      directorioCon((_) => [hermanoJson('h1', 'Ana López'), hermanoJson('h2', 'Bruno Díaz')]);
      hermano.al('GET', '/m/members/h1', (_) => hermanoJson('h1', 'Ana López'));
      hermano.al('GET', '/m/members/h1/posts', (_) => pagina([]));
      hermano.al('PUT', '/m/members/h1/block', (_) => null, demora: const Duration(seconds: 2));
      await abrirDirectorio(t);
      await avanzar(t, const Duration(milliseconds: 200));
      await t.tap(find.text('Ana López'));
      await avanzar(t, const Duration(milliseconds: 500));
      await t.tap(find.byTooltip('Opciones'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Bloquear'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Bloquear'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.byType(MemberProfileScreen), findsNothing, reason: 'se cierra sin esperar');
      expect(find.text('Ana López'), findsNothing);
      expect(find.text('Bruno Díaz'), findsOneWidget);
      expect(find.text('Bloqueaste a Ana López.'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 2));
      expect(hermano.de('PUT', '/m/members/h1/block'), hasLength(1));
      await dejarTerminar(t);
    });

    testWidgets('desbloquear cambia el menú enseguida y luego trae sus publicaciones', (t) async {
      await abrirMemoria();
      var bloqueado = true;
      hermano.al('GET', '/m/members/h1', (_) => {...hermanoJson('h1', 'Ana López'), 'blockedByMe': bloqueado});
      hermano.al('GET', '/m/members/h1/posts',
          (_) => pagina(bloqueado ? [] : [postJson('p1', body: 'Algo de Ana', autorId: 'h1', autor: 'Ana López')]));
      hermano.al('DELETE', '/m/members/h1/block', (_) {
        bloqueado = false;
        return null;
      }, demora: const Duration(seconds: 1));
      await t.pumpWidget(appHermano(inicio: '/m/hermano/h1'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Lo bloqueaste. Desbloquéalo para escribirle.'), findsOneWidget);
      await t.tap(find.byTooltip('Opciones'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Desbloquear'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Lo bloqueaste. Desbloquéalo para escribirle.'), findsNothing, reason: 'cambia al toque');
      await t.tap(find.byTooltip('Opciones'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Bloquear'), findsOneWidget);
      await t.tapAt(const Offset(10, 10));
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Algo de Ana'), findsOneWidget, reason: 'al confirmarse llegan sus publicaciones');
      await dejarTerminar(t);
    });

    testWidgets('las publicaciones del perfil se pueden seguir viendo con "Ver más"', (t) async {
      await abrirMemoria();
      hermano.al('GET', '/m/members/h1', (_) => hermanoJson('h1', 'Ana López'));
      hermano.al('GET', '/m/members/h1/posts', (o) {
        final antes = o.queryParameters['before'];
        return antes == null
            ? pagina([postJson('p1', body: 'Reciente', autorId: 'h1', autor: 'Ana López')], hasMore: true)
            : pagina([postJson('p0', body: 'Más vieja', autorId: 'h1', autor: 'Ana López', creada: DateTime(2026, 1, 1))]);
      });
      await t.pumpWidget(appHermano(inicio: '/m/hermano/h1'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Reciente'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Ver más publicaciones'), 200);
      await t.tap(find.text('Ver más publicaciones'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Más vieja'), findsOneWidget);
      expect(find.text('Ver más publicaciones'), findsNothing);
      await dejarTerminar(t);
    });

    testWidgets('lo que se borra en el perfil también desaparece del muro', (t) async {
      await abrirMemoria();
      hermano.al('GET', '/m/feed', (_) => pagina([postJson('p1', body: 'Mía', mine: true)]));
      hermano.al('GET', '/m/prayers/urgent', (_) => <Object>[]);
      hermano.al('GET', '/m/members/$yoId', (_) => hermanoJson(yoId, 'Rubén Prueba'));
      hermano.al('GET', '/m/members/$yoId/posts', (_) => pagina([postJson('p1', body: 'Mía', mine: true)]));
      hermano.al('DELETE', '/m/posts/p1', (_) => null, demora: const Duration(seconds: 2));
      await t.pumpWidget(appHermano());
      await avanzar(t, const Duration(milliseconds: 300));
      await irA(t, '/m/hermano/$yoId');
      final tarjeta = find.ancestor(of: find.text('Mía'), matching: find.byType(PostCard)).first;
      await t.tap(find.descendant(of: tarjeta, matching: find.byTooltip('Más opciones')));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Borrar'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Borrar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Mía'), findsNothing);
      await volver(t);
      expect(find.text('Mía'), findsNothing, reason: 'el muro ya no la muestra');
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Mía'), findsNothing);
      await dejarTerminar(t);
    });
  });
}
