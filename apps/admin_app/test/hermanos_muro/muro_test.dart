import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/member_widgets.dart';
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

  /// Muro con lo que se pase y sin urgentes.
  void muroCon(List<Map<String, dynamic>> Function() items, {Duration? demora}) {
    hermano.al('GET', '/m/feed', (_) => pagina(items()), demora: demora);
    hermano.al('GET', '/m/prayers/urgent', (_) => <Object>[], demora: demora);
  }

  Future<void> abrirMuro(WidgetTester t) async {
    await t.pumpWidget(appHermano());
    await avanzar(t, const Duration(milliseconds: 300));
  }

  Future<void> abrirMenu(WidgetTester t, String texto) async {
    final tarjeta = find.ancestor(of: find.text(texto), matching: find.byType(PostCard)).first;
    await t.tap(find.descendant(of: tarjeta, matching: find.byTooltip('Más opciones')));
    await avanzar(t, const Duration(milliseconds: 400));
  }

  group('Muro: carga', () {
    testWidgets('la primera vez hay esqueleto y no rueda; la segunda sale lo guardado y gira la esquina', (t) async {
      await abrirMemoria();
      var version = 1;
      muroCon(() => [postJson('p1', body: 'Hola v$version')], demora: const Duration(seconds: 1));
      await t.pumpWidget(appHermano());
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byType(Esqueleto), findsOneWidget);
      expect(
        find.descendant(of: find.byType(FeedTab), matching: find.byType(CircularProgressIndicator)),
        findsNothing,
        reason: 'la primera carga no muestra una rueda en el centro',
      );
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Hola v1'), findsOneWidget);
      await dejarTerminar(t);

      version = 2;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(appHermano());
      await t.pump();
      await t.pump();
      expect(find.text('Hola v1'), findsOneWidget, reason: 'lo guardado se ve al instante');
      expect(find.byType(Esqueleto), findsNothing);
      expect(indicadorGirando(), isTrue, reason: 'mientras llega lo nuevo gira la esquina');
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Hola v2'), findsOneWidget);
      expect(find.text('Hola v1'), findsNothing);
      await dejarTerminar(t);
    });

    testWidgets('si refrescar falla sin red, se queda lo que había con el aviso', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Lo de antes')]);
      await abrirMuro(t);
      expect(find.text('Lo de antes'), findsOneWidget);
      hermano.sinRed = true;
      final estado = t.state<FeedTabState>(find.byType(FeedTab));
      final r = estado.recargar();
      await avanzar(t, const Duration(milliseconds: 600));
      await r;
      expect(find.text('Lo de antes'), findsOneWidget);
      expect(find.byType(AvisoSinConexion), findsOneWidget);
      expect(find.text('No pudimos cargar el muro'), findsNothing);
      await dejarTerminar(t);
    });

    testWidgets('al cambiar de filtro se ve al instante lo que encaja, sin vaciar la lista', (t) async {
      await abrirMemoria();
      hermano.al('GET', '/m/feed', (o) {
        final f = o.queryParameters['filter'];
        return pagina([
          if (f != 'posts') postJson('o1', body: 'Una petición', kind: 'PRAYER'),
          if (f != 'prayers') postJson('p1', body: 'Una foto del culto'),
        ]);
      }, demora: const Duration(seconds: 2));
      hermano.al('GET', '/m/prayers/urgent', (_) => <Object>[]);
      await abrirMuro(t);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Una petición'), findsOneWidget);
      await t.tap(find.text('Oración'));
      await t.pump();
      expect(find.text('Una petición'), findsOneWidget, reason: 'lo que ya había y encaja sigue a la vista');
      expect(find.text('Una foto del culto'), findsNothing);
      expect(find.byType(Esqueleto), findsNothing);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Una petición'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  group('Publicar', () {
    testWidgets('se cierra enseguida, sale arriba como "Publicando…" y se confirma', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Lo de antes')]);
      hermano.al(
        'POST',
        '/m/posts',
        (o) => postJson(campo(o, 'id')!, body: 'Recién escrito', mine: true, creada: DateTime.now()),
        demora: const Duration(seconds: 2),
      );
      await abrirMuro(t);
      await irA(t, '/m/publicar');
      await t.enterText(find.byType(TextField), 'Recién escrito');
      await t.tap(find.widgetWithText(FilledButton, 'Publicar'));
      await avanzar(t, const Duration(milliseconds: 500));

      expect(find.byType(ComposeScreen), findsNothing, reason: 'la pantalla se cierra sin esperar al servidor');
      expect(find.text('Recién escrito'), findsOneWidget);
      expect(find.textContaining('Publicando'), findsOneWidget);
      expect(marcaDe(t, find.text('Recién escrito')).pendiente, isTrue);
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.textContaining('Publicando'), findsNothing);
      expect(find.text('Recién escrito'), findsOneWidget, reason: 'no se duplica al confirmarse');
      expect(marcaDe(t, find.text('Recién escrito')).pendiente, isFalse);
      final envios = hermano.de('POST', '/m/posts');
      expect(envios, hasLength(1));
      expect(campo(envios.single, 'id'), matches(uuidV4), reason: 'lleva un id del teléfono');
      await dejarTerminar(t);
      expect(find.text('Recién escrito'), findsOneWidget, reason: 'el refresco de después la conserva');
    });

    testWidgets('si el servidor la rechaza, se quita y "Revisar" la reabre con todo; el mismo contenido reusa el id', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Lo de antes')]);
      hermano.falla('POST', '/m/posts', mensaje: 'Cada foto puede pesar hasta 10 MB.', demora: const Duration(seconds: 1), veces: 1);
      await abrirMuro(t);
      await irA(t, '/m/publicar');
      await t.tap(find.text('Petición de oración'));
      await t.pump();
      await t.tap(find.text('Mi iglesia'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Toda la asociación').last);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.enterText(find.byType(TextField), 'Por la salud de mi mamá');
      await t.tap(find.text('Pedir que sea urgente'));
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Publicar'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.text('Por la salud de mi mamá'), findsOneWidget);
      expect(find.text('Urgencia en revisión'), findsOneWidget);

      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Por la salud de mi mamá'), findsNothing, reason: 'se quita del muro');
      expect(find.text('No se publicó. Cada foto puede pesar hasta 10 MB.'), findsOneWidget);
      final primerId = campo(hermano.de('POST', '/m/posts').single, 'id');

      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.byType(ComposeScreen), findsOneWidget);
      expect(find.text('Pedir oración'), findsOneWidget, reason: 'vuelve como petición');
      expect(find.widgetWithText(TextField, 'Por la salud de mi mamá'), findsOneWidget);
      expect(find.text('Toda la asociación'), findsOneWidget);
      expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
      expect(find.textContaining('no se alcanzó a publicar'), findsOneWidget);

      hermano.al('POST', '/m/posts', (o) => postJson(campo(o, 'id')!, body: 'Por la salud de mi mamá', kind: 'PRAYER', mine: true, creada: DateTime.now()));
      await t.tap(find.widgetWithText(FilledButton, 'Publicar'));
      await avanzar(t, const Duration(milliseconds: 600));
      final envios = hermano.de('POST', '/m/posts');
      expect(envios, hasLength(2));
      expect(campo(envios.last, 'id'), primerId, reason: 'lo mismo que ya se intentó no se duplica');
      expect(campo(envios.last, 'requestUrgent'), 'true');
      expect(campo(envios.last, 'visibility'), 'ASSOCIATION');
      expect(find.text('Publicada. El pastor revisará si la marca como urgente.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('la audiencia por defecto viene de los ajustes', (t) async {
      await abrirMemoria();
      Ajustes.I.audienciaPorDefecto = 'ASSOCIATION';
      muroCon(() => []);
      await abrirMuro(t);
      await irA(t, '/m/publicar');
      expect(find.text('Toda la asociación'), findsOneWidget);
      expect(find.text('Mi iglesia'), findsNothing);
      await dejarTerminar(t);
    });
  });

  group('Tarjeta', () {
    testWidgets('Orar responde al toque, se ajusta a los números del servidor y varios toques envían solo lo último', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('o1', body: 'Por mi trabajo', kind: 'PRAYER', prayerCount: 3)]);
      hermano.al('PUT', '/m/posts/o1/pray', (_) => {'prayerCount': 9, 'amenCount': 0, 'iPrayed': true, 'iAmen': false},
          demora: const Duration(seconds: 1));
      hermano.al('DELETE', '/m/posts/o1/pray', (_) => {'prayerCount': 8, 'amenCount': 0, 'iPrayed': false, 'iAmen': false},
          demora: const Duration(seconds: 1));
      await abrirMuro(t);
      await t.tap(find.text('Orar · 3'));
      await t.pump();
      expect(find.text('Orando · 4'), findsOneWidget, reason: 'cambia al toque');
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Orando · 9'), findsOneWidget, reason: 'se ajusta a lo que dice el servidor');

      // Tres toques seguidos: va uno, y al volver se manda solo el estado final.
      await t.tap(find.text('Orando · 9'));
      await t.pump();
      await t.tap(find.text('Orar · 8'));
      await t.pump();
      await t.tap(find.text('Orando · 9'));
      await t.pump();
      expect(find.text('Orar · 8'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 3));
      expect(hermano.de('PUT', '/m/posts/o1/pray'), hasLength(1));
      expect(hermano.de('DELETE', '/m/posts/o1/pray'), hasLength(1));
      expect(find.text('Orar · 8'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('si Amén falla, vuelve como estaba y avisa', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Testimonio', amenCount: 2)]);
      hermano.falla('PUT', '/m/posts/p1/amen', mensaje: 'No tienes permiso para hacer esto.', demora: const Duration(milliseconds: 500));
      await abrirMuro(t);
      await t.tap(find.text('Amén · 2'));
      await t.pump();
      expect(find.text('Amén · 3'), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.text('Amén · 2'), findsOneWidget);
      expect(find.text('No se guardó tu amén. No tienes permiso para hacer esto.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('editar cambia el texto enseguida; si falla vuelve el anterior y "Revisar" trae lo escrito', (t) async {
      await abrirMemoria();
      var enServidor = 'Texto original';
      muroCon(() => [postJson('p1', body: enServidor, mine: true)]);
      hermano.al('PATCH', '/m/posts/p1', (o) {
        enServidor = (o.data as Map)['body'] as String;
        return {...postJson('p1', body: enServidor, mine: true), 'edited': true};
      }, demora: const Duration(seconds: 2), veces: 1);
      await abrirMuro(t);
      await abrirMenu(t, 'Texto original');
      await t.tap(find.text('Editar'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Texto nuevo');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Texto nuevo'), findsOneWidget);
      expect(find.textContaining('editado'), findsOneWidget);
      expect(marcaDe(t, find.text('Texto nuevo')).pendiente, isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Texto nuevo'), findsOneWidget);
      expect(marcaDe(t, find.text('Texto nuevo')).pendiente, isFalse);
      await dejarTerminar(t);

      hermano.falla('PATCH', '/m/posts/p1', mensaje: 'La publicación no puede quedar vacía.', demora: const Duration(seconds: 1));
      await abrirMenu(t, 'Texto nuevo');
      await t.tap(find.text('Editar'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Otra versión');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Otra versión'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Texto nuevo'), findsOneWidget, reason: 'vuelve exactamente lo de antes');
      expect(find.text('Otra versión'), findsNothing);
      expect(find.text('No se guardó el cambio. La publicación no puede quedar vacía.'), findsOneWidget);
      await t.tap(find.text('Revisar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.widgetWithText(TextField, 'Otra versión'), findsOneWidget, reason: 'lo escrito no se pierde');
      await t.tap(find.text('Cancelar'));
      await dejarTerminar(t);
    });

    testWidgets('borrar se pliega enseguida; si falla vuelve a su sitio; si se confirma desaparece', (t) async {
      await abrirMemoria();
      muroCon(() => [
            postJson('p0', body: 'Primera'),
            postJson('p1', body: 'Mía para borrar', mine: true),
            postJson('p2', body: 'Tercera'),
          ]);
      hermano.falla('DELETE', '/m/posts/p1', mensaje: 'El servidor tuvo un problema. Intenta más tarde.', status: 500,
          demora: const Duration(seconds: 1), veces: 1);
      await abrirMuro(t);
      await abrirMenu(t, 'Mía para borrar');
      await t.tap(find.text('Borrar'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Borrar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Mía para borrar'), findsNothing, reason: 'se pliega al instante');
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Mía para borrar'), findsOneWidget, reason: 'vuelve si el servidor no la borra');
      final textos = t.widgetList<Text>(find.descendant(of: find.byType(PostCard), matching: find.byType(Text))).map((x) => x.data).toList();
      expect(textos.indexOf('Primera') < textos.indexOf('Mía para borrar'), isTrue);
      expect(textos.indexOf('Mía para borrar') < textos.indexOf('Tercera'), isTrue, reason: 'en el mismo lugar');
      expect(find.textContaining('No se borró la publicación'), findsOneWidget);
      await dejarTerminar(t);

      hermano.al('DELETE', '/m/posts/p1', (_) => null, demora: const Duration(seconds: 1));
      await abrirMenu(t, 'Mía para borrar');
      await t.tap(find.text('Borrar'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Borrar'));
      await avanzar(t, const Duration(milliseconds: 1200));
      expect(find.text('Mía para borrar'), findsNothing);
      await dejarTerminar(t);
    });

    testWidgets('silenciar a alguien quita al instante todo lo suyo del muro y vuelve si falla', (t) async {
      await abrirMemoria();
      muroCon(() => [
            postJson('p1', body: 'De Ana uno'),
            postJson('p2', body: 'De Luis', autorId: 'a2', autor: 'Luis Gómez'),
            postJson('p3', body: 'De Ana dos'),
          ]);
      hermano.falla('PUT', '/m/members/a1/mute', mensaje: 'No lo encontramos.', status: 404, demora: const Duration(seconds: 1));
      await abrirMuro(t);
      await abrirMenu(t, 'De Ana uno');
      await t.tap(find.text('Silenciar a Ana Pérez en el muro'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('De Ana uno'), findsNothing);
      expect(find.text('De Ana dos'), findsNothing);
      expect(find.text('De Luis'), findsOneWidget);
      expect(find.text('Ya no verás las publicaciones de Ana Pérez en el muro.'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('De Ana uno'), findsOneWidget, reason: 'el servidor no lo aceptó: vuelve');
      expect(find.text('De Ana dos'), findsOneWidget);
      expect(find.text('No se silenció a Ana Pérez. No lo encontramos.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('bloquear oculta todo lo de esa persona al instante', (t) async {
      await abrirMemoria();
      muroCon(() => [
            postJson('p1', body: 'De Ana uno'),
            postJson('p2', body: 'De Luis', autorId: 'a2', autor: 'Luis Gómez'),
            postJson('p3', body: 'De Ana dos'),
          ]);
      hermano.al('PUT', '/m/members/a1/block', (_) => null, demora: const Duration(seconds: 2));
      await abrirMuro(t);
      await abrirMenu(t, 'De Ana dos');
      await t.tap(find.text('Bloquear a Ana Pérez'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Bloquear'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('De Ana uno'), findsNothing);
      expect(find.text('De Ana dos'), findsNothing);
      expect(find.text('Bloqueaste a Ana Pérez.'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('De Ana uno'), findsNothing);
      expect(find.text('De Luis'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('denunciar agradece de una vez aunque el servidor tarde', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Algo feo')]);
      hermano.al('POST', '/m/reports', (_) => null, demora: const Duration(seconds: 2));
      await abrirMuro(t);
      await abrirMenu(t, 'Algo feo');
      await t.tap(find.text('Denunciar esta publicación'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Publicidad o spam'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Gracias. El pastor de esa iglesia lo revisará.'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(hermano.de('POST', '/m/reports'), hasLength(1));
      await dejarTerminar(t);
    });
  });

  group('Detalle', () {
    testWidgets('se abre al instante con lo del muro y los comentarios llegan después', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Culto del domingo', commentCount: 1)]);
      hermano.al('GET', '/m/posts/p1',
          (_) => postJson('p1', body: 'Culto del domingo', commentCount: 1, comments: [comentarioJson('c1', 'Qué bendición')]),
          demora: const Duration(seconds: 2));
      await abrirMuro(t);
      await t.tap(find.text('Culto del domingo'));
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.byType(PostDetailScreen), findsOneWidget);
      expect(find.text('Culto del domingo'), findsOneWidget, reason: 'sin esperar al servidor');
      expect(find.text('Qué bendición'), findsNothing);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Qué bendición'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('comentar: aparece con reloj, luego chulito que se va; si falla se quita y el texto vuelve', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Culto del domingo')]);
      hermano.al('GET', '/m/posts/p1', (_) => postJson('p1', body: 'Culto del domingo'));
      hermano.al(
        'POST',
        '/m/posts/p1/comments',
        (o) => {...comentarioJson((o.data as Map)['id'] as String, 'Amén, hermanos', mine: true)},
        demora: const Duration(seconds: 1),
        veces: 1,
      );
      await abrirMuro(t);
      await irA(t, '/m/post/p1');
      await t.enterText(find.byType(TextField), 'Amén, hermanos');
      await t.tap(find.byTooltip('Enviar'));
      await t.pump();
      expect(find.text('Amén, hermanos'), findsOneWidget);
      expect(find.text('Enviando…'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
      expect(find.text('Comentar · 1'), findsOneWidget, reason: 'el número sube de una vez');
      await avanzar(t, const Duration(seconds: 1));
      expect(find.byIcon(Icons.done_rounded), findsOneWidget, reason: 'chulito al confirmarse');
      final envio = hermano.de('POST', '/m/posts/p1/comments').single;
      expect((envio.data as Map)['id'], matches(uuidV4));
      await avanzar(t, const Duration(seconds: 2));
      expect(find.byIcon(Icons.done_rounded), findsNothing, reason: 'el chulito desaparece');

      hermano.falla('POST', '/m/posts/p1/comments', mensaje: 'Escribe el comentario.', demora: const Duration(seconds: 1));
      await t.enterText(find.byType(TextField), 'Este no llega');
      await t.tap(find.byTooltip('Enviar'));
      await t.pump();
      expect(find.text('Este no llega'), findsOneWidget);
      expect(find.text('Comentar · 2'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Comentar · 1'), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'Este no llega', reason: 'lo escrito vuelve a la caja');
      expect(find.text('No se publicó tu comentario. Escribe el comentario.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('borrar un comentario se pliega y vuelve a su sitio si falla', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Mi petición', mine: true, commentCount: 2)]);
      hermano.al(
        'GET',
        '/m/posts/p1',
        (_) => postJson('p1', body: 'Mi petición', mine: true, commentCount: 2, comments: [
          comentarioJson('c1', 'Primero'),
          comentarioJson('c2', 'Segundo'),
        ]),
      );
      hermano.falla('DELETE', '/m/comments/c1', mensaje: 'No puedes borrar ese comentario.', status: 403, demora: const Duration(seconds: 1));
      await abrirMuro(t);
      await irA(t, '/m/post/p1');
      final menu = find.descendant(
        of: find.ancestor(of: find.text('Primero'), matching: find.byType(Row)).first,
        matching: find.byTooltip('Opciones'),
      );
      await t.tap(menu.first);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Borrar').last);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.widgetWithText(FilledButton, 'Borrar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Primero'), findsNothing, reason: 'se pliega al instante');
      expect(find.text('Comentar · 1'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Primero'), findsOneWidget, reason: 'vuelve si el servidor no lo borra');
      final textos = t.widgetList<Text>(find.byType(Text)).map((x) => x.data).toList();
      expect(textos.indexOf('Primero') < textos.indexOf('Segundo'), isTrue, reason: 'en su mismo lugar');
      expect(find.text('Comentar · 2'), findsOneWidget);
      expect(find.text('No se borró el comentario. No puedes borrar ese comentario.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('una actualización de la petición aparece de una vez en el detalle y en el muro', (t) async {
      await abrirMemoria();
      muroCon(() => [postJson('p1', body: 'Por mi examen', kind: 'PRAYER', mine: true)]);
      hermano.al('GET', '/m/posts/p1', (_) => postJson('p1', body: 'Por mi examen', kind: 'PRAYER', mine: true));
      hermano.al(
        'POST',
        '/m/posts/p1/updates',
        (o) => postJson((o.data as Map)['id'] as String,
            body: 'Lo pasé', kind: 'UPDATE', mine: true, parentId: 'p1', parentSummary: 'Por mi examen', creada: DateTime.now()),
        demora: const Duration(seconds: 2),
      );
      await abrirMuro(t);
      await irA(t, '/m/post/p1');
      await t.tap(find.text('Publicar una actualización'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Lo pasé');
      await t.tap(find.widgetWithText(FilledButton, 'Publicar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Lo pasé'), findsOneWidget);
      expect(find.text('Publicando…'), findsOneWidget);
      expect(marcaDe(t, find.text('Lo pasé')).pendiente, isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Publicando…'), findsNothing);
      expect(find.text('Actualización publicada. Les avisamos a quienes oraban.'), findsOneWidget);
      await volver(t);
      expect(find.text('Lo pasé'), findsOneWidget, reason: 'también arriba del muro');
      await dejarTerminar(t);
    });
  });

  group('Fotos y ahorro de datos', () {
    testWidgets('con ahorro de datos, avatares y fotos piden la versión liviana', (t) async {
      await abrirMemoria();
      Ajustes.I.ahorroDatos = true;
      const foto = 'https://res.cloudinary.com/demo/image/upload/v1/aienc/foto.jpg';
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            const Avatar(name: 'Ana', url: foto),
            const SizedBox(width: 300, child: FotosPublicacion(urls: [foto])),
          ]),
        ),
      ));
      final urls = t.widgetList<Image>(find.byType(Image)).map((i) => (i.image as NetworkImage).url).toList();
      expect(urls, contains(contains('w_200,')));
      expect(urls, contains(contains('w_1080,')));
    });

    testWidgets('una foto recién elegida se muestra desde el teléfono', (t) async {
      await abrirMemoria();
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: SizedBox(width: 300, child: FotosPublicacion(urls: ['/datos/cache/foto1.jpg']))),
      ));
      final img = t.widget<Image>(find.byType(Image));
      expect(img.image, isA<ResizeImage>());
      expect((img.image as ResizeImage).imageProvider, isA<FileImage>());
    });
  });

  group('Estado compartido', () {
    test('una respuesta vieja no pisa un cambio hecho después en el teléfono', () {
      final a = MuroAlmacen.I;
      final antes = DateTime.now().subtract(const Duration(seconds: 5));
      a.unificar([Publicacion.fromJson(postJson('x1', body: 'Uno'))], pedidoEn: antes);
      a.sumarComentario('x1', 1);
      final viejo = a.unificar([Publicacion.fromJson(postJson('x1', body: 'Uno'))], pedidoEn: antes);
      expect(viejo.single.commentCount, 1, reason: 'el pedido salió antes del cambio');
      final nuevo = a.unificar(
        [Publicacion.fromJson(postJson('x1', body: 'Uno', commentCount: 4))],
        pedidoEn: DateTime.now().add(const Duration(seconds: 1)),
      );
      expect(nuevo.single.commentCount, 4, reason: 'lo que salió después manda');
    });

    test('lo guardado en el teléfono no pisa lo que ya se conoce en la sesión', () {
      final a = MuroAlmacen.I;
      a.unificar([Publicacion.fromJson(postJson('x2', body: 'Editado'))], pedidoEn: DateTime.now());
      final guardado = a.unificar([Publicacion.fromJson(postJson('x2', body: 'Viejo'))]);
      expect(guardado.single.body, 'Editado');
    });

    test('un bloqueo confirmado se olvida si el servidor vuelve a mostrar a esa persona', () async {
      final a = MuroAlmacen.I;
      hermano.al('PUT', '/m/members/a9/block', (_) => null);
      await a.bloquear('a9', on: true, nombre: 'Eva');
      expect(a.bloqueado('a9'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      a.unificar([Publicacion.fromJson(postJson('x3', autorId: 'a9', autor: 'Eva'))], pedidoEn: DateTime.now());
      expect(a.bloqueado('a9'), isFalse, reason: 'se desbloqueó en otra parte');
    });
  });
}
