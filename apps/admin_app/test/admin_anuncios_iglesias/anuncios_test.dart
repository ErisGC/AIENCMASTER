// Anuncios del panel: se ven al instante (memoria del teléfono), publicar y
// editar cierran el editor enseguida, borrar pliega la tarjeta, y cualquier
// rechazo del servidor deja todo como estaba y ofrece recuperar lo escrito.
import 'package:admin_app/core/models/domain.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/announcements/announcement_edit_screen.dart';
import 'package:admin_app/features/announcements/announcements_screen.dart';
import 'package:admin_app/features/announcements/anuncios_almacen.dart';
import 'package:admin_app/features/churches/church_announcements_screen.dart';
import 'package:admin_app/features/churches/lista_viva.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

Map<String, dynamic> anuncio(
  String id,
  String titulo, {
  String? churchId,
  List<Map<String, dynamic>> adjuntos = const [],
}) =>
    {
      'id': id,
      'title': titulo,
      'description': 'Detalles de $titulo',
      'author': 'Ana Pérez',
      'authorPosition': churchId == null ? 'Secretaria' : null,
      'createdAt': '2026-09-01T12:00:00Z',
      'attachments': adjuntos,
      'churchId': churchId,
    };

const _seg = Duration(seconds: 1);

void main() {
  // Si algo se queda esperando, que falle pronto y no a los diez minutos.
  (TestWidgetsFlutterBinding.ensureInitialized() as AutomatedTestWidgetsFlutterBinding)
      .defaultTestTimeout = const Timeout(Duration(seconds: 60));
  final admin = ServidorFalso();

  setUpAll(() async {
    await prepararApp(admin: admin);
    // Los adjuntos no se leen del disco en las pruebas.
    lectorDeArchivos = (ruta, nombre) async =>
        MultipartFile.fromBytes(const [1, 2, 3], filename: nombre);
  });

  setUp(() {
    admin.limpiar();
    Sincronia.I.reiniciar();
    Anuncios.olvidar();
  });

  // La memoria del teléfono se vuelve a abrir dentro de cada prueba: la que
  // quedó abierta en la anterior pertenece a otro reloj falso y esperarla
  // dejaría la primera lectura colgada.
  Future<void> entrar([AdminAccount? cuenta]) async {
    await CacheLocal.admin.olvidar();
    await entrarComoAdmin(cuenta);
  }

  Future<void> entrarRoot() async {
    await entrar();
    Locator.authState.activeChurchId = null;
  }

  // Mientras se borra, la tarjeta ya no tiene su contenido (se pliega):
  // se la busca por la clave de su elemento.
  MarcaPendiente marcaPorId(WidgetTester t, String id) => t.widget<MarcaPendiente>(
        find.descendant(of: find.byKey(ValueKey<String>(id)), matching: find.byType(MarcaPendiente)).first,
      );

  MarcaPendiente marcaDe(WidgetTester t, String texto) => t.widget<MarcaPendiente>(
        find.ancestor(of: find.text(texto), matching: find.byType(MarcaPendiente)),
      );

  Future<void> abrirAnuncios(WidgetTester t) async {
    await t.pumpWidget(envolver(const Scaffold(body: AnnouncementsScreen())));
    await t.pump();
  }

  testWidgets('la segunda vez se ven al instante desde el teléfono y la esquina gira', (t) async {
    await entrarRoot();
    var version = 1;
    admin.al('GET', '/admin/announcements', (_) => [anuncio('a1', 'Culto v$version')], demora: _seg);

    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(Esqueleto), findsOneWidget, reason: 'la primera vez: silueta, no rueda');
    expect(
      find.descendant(of: find.byType(AnnouncementsScreen), matching: find.byType(CircularProgressIndicator)),
      findsNothing,
    );
    await avanzar(t, _seg);
    expect(find.text('Culto v1'), findsOneWidget);
    await dejarTerminar(t);

    // Se cierra y se olvida lo de la memoria de la app, como al volver a
    // abrirla: queda lo guardado en el teléfono.
    await t.pumpWidget(const SizedBox());
    Anuncios.olvidar();
    version = 2;
    await abrirAnuncios(t);
    await t.pump();
    expect(find.text('Culto v1'), findsOneWidget, reason: 'lo guardado sale antes que el servidor');
    expect(find.byType(Esqueleto), findsNothing);
    expect(indicadorGirando(), isTrue, reason: 'mientras se actualiza gira la esquina');
    await avanzar(t, const Duration(milliseconds: 1100));
    expect(find.text('Culto v2'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('sin red con datos guardados: se quedan y se avisa arriba', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements', (_) => [anuncio('a1', 'Culto')]);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));
    await t.pumpWidget(const SizedBox());
    Anuncios.olvidar();

    admin.sinRed = true;
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Culto'), findsOneWidget);
    expect(find.byType(AvisoSinConexion), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing, reason: 'sin pantalla de error encima de los datos');
    await dejarTerminar(t);
  });

  testWidgets('publicar cierra el editor enseguida y la tarjeta aparece como Publicando…', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements', (_) => [anuncio('a1', 'Culto')]);
    admin.al(
      'POST',
      '/admin/announcements',
      (_) => {...anuncio('srv-1', 'Ayuno'), 'createdAt': DateTime.now().toIso8601String()},
      demora: const Duration(seconds: 2),
    );
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));

    await t.tap(find.text('Nuevo anuncio'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.enterText(find.widgetWithText(TextField, 'Título'), 'Ayuno');
    await t.enterText(find.widgetWithText(TextField, 'Quién firma (nombre completo)'), 'Ana Pérez');
    await t.enterText(find.widgetWithText(TextField, 'Cargo de quien firma'), 'Secretaria');
    await t.enterText(find.widgetWithText(TextField, 'Descripción'), 'Detalles de Ayuno');
    await t.ensureVisible(find.text('Publicar anuncio'));
    await t.tap(find.text('Publicar anuncio'));
    await t.pump();
    await avanzar(t, const Duration(milliseconds: 400));

    expect(find.byType(AnnouncementEditScreen), findsNothing, reason: 'no espera al servidor');
    expect(find.text('Ayuno'), findsOneWidget);
    expect(find.text('Publicando…'), findsOneWidget);
    expect(marcaDe(t, 'Ayuno').pendiente, isTrue);
    expect(indicadorGirando(), isTrue);
    // Mientras no exista en el servidor no se puede editar ni borrar.
    final editar = find
        .ancestor(of: find.text('Editar').first, matching: find.byWidgetPredicate((w) => w is TextButton))
        .first;
    expect(t.widget<TextButton>(editar).onPressed, isNull);

    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('Publicando…'), findsNothing);
    expect(find.text('Ayuno'), findsOneWidget);
    expect(marcaDe(t, 'Ayuno').pendiente, isFalse);
    expect(Sincronia.I.fase, FaseSincronia.lista, reason: 'chulito en la esquina');
    final post = admin.de('POST', '/admin/announcements').single;
    final campos = {for (final f in (post.data as FormData).fields) f.key: f.value};
    expect(campos['title'], 'Ayuno');
    expect(campos['authorPosition'], 'Secretaria');
    expect(admin.de('GET', '/admin/announcements'), hasLength(1), reason: 'no recarga toda la lista');
    await dejarTerminar(t);

    // Lo confirmado queda en el teléfono: al volver a abrir ya está.
    final guardado = await CacheLocal.admin.leer(CacheLocal.claveDe('/admin/announcements'));
    expect((guardado as List).map((e) => (e as Map)['title']), ['Ayuno', 'Culto']);
  });

  testWidgets('publicar rechazado: la tarjeta se va, avisa, refresca y Revisar devuelve lo escrito', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements', (_) => [anuncio('a1', 'Culto')]);
    admin.falla('POST', '/admin/announcements', status: 400, demora: _seg);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));

    await t.tap(find.text('Nuevo anuncio'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.enterText(find.widgetWithText(TextField, 'Título'), 'Ayuno');
    await t.enterText(find.widgetWithText(TextField, 'Quién firma (nombre completo)'), 'Ana Pérez');
    await t.enterText(find.widgetWithText(TextField, 'Cargo de quien firma'), 'Secretaria');
    await t.enterText(find.widgetWithText(TextField, 'Descripción'), 'Traigan agua');
    await t.ensureVisible(find.text('Publicar anuncio'));
    await t.tap(find.text('Publicar anuncio'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Publicando…'), findsOneWidget);

    await avanzar(t, const Duration(milliseconds: 800));
    expect(find.text('Ayuno'), findsNothing, reason: 'el servidor no lo aceptó');
    expect(find.text('Culto'), findsOneWidget);
    expect(find.text('No se publicó "Ayuno". Datos inválidos.'), findsOneWidget);
    expect(admin.de('GET', '/admin/announcements'), hasLength(2),
        reason: 'crear no es idempotente: se refresca por si sí quedó');

    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(AnnouncementEditScreen), findsOneWidget);
    expect(find.text('Ayuno'), findsOneWidget);
    expect(find.text('Traigan agua'), findsOneWidget);
    expect(find.text('Secretaria'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('Revisar también devuelve los archivos elegidos', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements', (_) => []);
    admin.falla('POST', '/admin/announcements', status: 413);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));

    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    guardarAnuncio(
      BorradorAnuncio(
        churchId: null,
        existente: null,
        titulo: 'Programa',
        descripcion: 'Adjunto el programa',
        autor: 'Ana Pérez',
        cargo: 'Secretaria',
        archivos: [PlatformFile(name: 'programa.pdf', size: 2048, path: 'C:/tmp/programa.pdf')],
      ),
      nav: nav,
    );
    await t.pump();
    expect(find.text('programa.pdf'), findsOneWidget, reason: 'el adjunto se ve como archivo del teléfono');
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.textContaining('Archivo demasiado grande'), findsOneWidget);

    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(AnnouncementEditScreen), findsOneWidget);
    expect(find.text('programa.pdf'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    await dejarTerminar(t);
  });

  testWidgets('editar cambia la tarjeta al instante; si se rechaza vuelve exacta', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements', (_) => [anuncio('a1', 'Culto'), anuncio('a2', 'Vigilia')]);
    admin.al('PATCH', '/admin/announcements/a2', (o) => {...anuncio('a2', 'Vigilia de oración')},
        demora: const Duration(seconds: 2), veces: 1);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));

    await t.tap(find.text('Editar').at(1));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.enterText(find.widgetWithText(TextField, 'Título'), 'Vigilia de oración');
    await t.ensureVisible(find.text('Guardar cambios'));
    await t.tap(find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(AnnouncementEditScreen), findsNothing);
    expect(find.text('Vigilia de oración'), findsOneWidget);
    expect(find.text('Vigilia'), findsNothing);
    expect(marcaDe(t, 'Vigilia de oración').pendiente, isTrue);
    await avanzar(t, const Duration(seconds: 2));
    expect(marcaDe(t, 'Vigilia de oración').pendiente, isFalse);
    await dejarTerminar(t);

    // Ahora el servidor rechaza: vuelve el título anterior, en su lugar.
    admin.falla('PATCH', '/admin/announcements/a2', status: 403, demora: _seg);
    await t.tap(find.text('Editar').at(1));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.enterText(find.widgetWithText(TextField, 'Título'), 'Otra cosa');
    await t.ensureVisible(find.text('Guardar cambios'));
    await t.tap(find.text('Guardar cambios'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Otra cosa'), findsOneWidget);
    await avanzar(t, _seg);
    expect(find.text('Otra cosa'), findsNothing);
    final titulos = t
        .widgetList<Text>(find.descendant(of: find.byType(ListView), matching: find.byType(Text)))
        .map((w) => w.data)
        .where((d) => d == 'Culto' || d == 'Vigilia de oración')
        .toList();
    expect(titulos, ['Culto', 'Vigilia de oración'], reason: 'mismo lugar, mismos datos');
    expect(find.textContaining('No se guardó el cambio en "Otra cosa"'), findsOneWidget);
    await t.tap(find.text('Revisar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Otra cosa'), findsOneWidget, reason: 'el editor vuelve con lo escrito');
    await dejarTerminar(t);
  });

  testWidgets('eliminar pliega la tarjeta; si se rechaza vuelve a su lugar', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements',
        (_) => [anuncio('a1', 'Culto'), anuncio('a2', 'Vigilia'), anuncio('a3', 'Retiro')]);
    admin.falla('DELETE', '/admin/announcements/a2', status: 403, demora: _seg);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));

    await t.tap(find.text('Eliminar').at(1));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.textContaining('Esta acción no se puede deshacer'), findsOneWidget, reason: 'la confirmación sigue');
    await t.tap(find.text('Eliminar').last);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(marcaPorId(t, 'a2').borrando, isTrue, reason: 'se pliega sin esperar');
    expect(indicadorGirando(), isTrue);

    await avanzar(t, _seg);
    expect(marcaPorId(t, 'a2').borrando, isFalse);
    expect(find.textContaining('No se eliminó "Vigilia"'), findsOneWidget);
    final orden = Anuncios.de(null).items.map((a) => a.title).toList();
    expect(orden, ['Culto', 'Vigilia', 'Retiro']);
    await dejarTerminar(t);

    // Ahora sí se borra.
    admin.al('DELETE', '/admin/announcements/a2', (_) => {'deleted': true}, demora: _seg);
    await t.tap(find.text('Eliminar').at(1));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Eliminar').last);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(marcaPorId(t, 'a2').borrando, isTrue);
    await avanzar(t, _seg);
    expect(find.text('Vigilia'), findsNothing);
    expect(Anuncios.de(null).items.map((a) => a.title), ['Culto', 'Retiro']);
    await dejarTerminar(t);
  });

  testWidgets('borrar algo que ya no existe cuenta como hecho', (t) async {
    await entrarRoot();
    admin.al('GET', '/admin/announcements', (_) => [anuncio('a1', 'Culto')]);
    admin.falla('DELETE', '/admin/announcements/a1', status: 404);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));
    await t.tap(find.text('Eliminar'));
    await avanzar(t, const Duration(milliseconds: 300));
    await t.tap(find.text('Eliminar').last);
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Culto'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    await dejarTerminar(t);
  });

  testWidgets('un adjunto con nombre largo no se sale de la tarjeta ni del editor', (t) async {
    // Teléfono angosto: ahí es donde el nombre no cabe.
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await entrarRoot();
    const nombre = 'WhatsApp Image 2026-11-30 at 10.15.32 AM (1).jpeg';
    admin.al('GET', '/admin/announcements', (_) => [
          anuncio('a1', 'Culto', adjuntos: [
            {
              'id': 'f1',
              'url': 'https://res.cloudinary.com/demo/image/upload/v1/f1.jpeg',
              'name': nombre,
              'format': 'jpeg',
            },
          ]),
        ]);
    await abrirAnuncios(t);
    await avanzar(t, const Duration(milliseconds: 200));
    // Un desborde llega como excepción de la prueba.
    expect(t.takeException(), isNull, reason: 'la tarjeta no se desborda');
    expect(find.text(nombre), findsOneWidget);
    expect(t.getRect(find.text(nombre)).right, lessThanOrEqualTo(360));

    await t.ensureVisible(find.text('Editar'));
    await t.tap(find.text('Editar'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.byType(AnnouncementEditScreen), findsOneWidget);
    expect(find.text('Adjuntos actuales'), findsOneWidget);
    expect(t.takeException(), isNull, reason: 'el editor tampoco se desborda');
    expect(t.getRect(find.text(nombre)).right, lessThanOrEqualTo(360));
    await dejarTerminar(t);
  });

  testWidgets('Mi iglesia y Anuncios de la iglesia comparten lo publicado', (t) async {
    await entrar(cuentaDePrueba(
      role: 'ADMIN',
      iglesias: [
        ChurchAssignment(
          id: 'as-1',
          churchId: 'c1',
          churchName: 'Betania',
          permissions: const [ChurchPermission.MANAGE_CHURCH_ANNOUNCEMENTS],
        ),
      ],
    ));
    Locator.authState.activeChurchId = 'c1';
    admin.al('GET', '/admin/announcements', (_) => []);
    admin.al('GET', '/admin/churches/c1/announcements', (_) => [anuncio('l1', 'Vigilia', churchId: 'c1')]);
    admin.al('POST', '/admin/churches/c1/announcements',
        (_) => anuncio('l2', 'Retiro', churchId: 'c1'), demora: const Duration(seconds: 2));

    await t.pumpWidget(envolver(const ChurchAnnouncementsScreen(churchId: 'c1', churchName: 'Betania')));
    await avanzar(t, const Duration(milliseconds: 200));
    expect(find.text('Vigilia'), findsOneWidget);
    await t.tap(find.text('Nuevo anuncio'));
    await avanzar(t, const Duration(milliseconds: 400));
    await t.enterText(find.widgetWithText(TextField, 'Título'), 'Retiro');
    await t.enterText(find.widgetWithText(TextField, 'Autor (pastor / equipo)'), 'Pastor Ruiz');
    await t.enterText(find.widgetWithText(TextField, 'Descripción'), 'Sábado temprano');
    await t.ensureVisible(find.text('Publicar anuncio'));
    await t.tap(find.text('Publicar anuncio'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Retiro'), findsOneWidget);
    expect(find.textContaining('Publicando…'), findsOneWidget);

    // La pestaña "Mi iglesia" de Anuncios ve lo mismo, sin recargar.
    await t.pumpWidget(envolver(const Scaffold(body: AnnouncementsScreen())));
    await avanzar(t, const Duration(milliseconds: 100));
    await t.tap(find.text('Mi iglesia'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.text('Retiro'), findsOneWidget);
    expect(find.text('Publicando…'), findsOneWidget);
    await avanzar(t, const Duration(seconds: 2));
    expect(find.text('Publicando…'), findsNothing);
    expect(find.text('Retiro'), findsOneWidget);
    expect(admin.de('POST', '/admin/churches/c1/announcements'), hasLength(1));
    await dejarTerminar(t);
  });

  testWidgets('Anuncios de la iglesia: la segunda vez al instante y sin rueda al refrescar', (t) async {
    await entrarRoot();
    var titulo = 'Vigilia';
    admin.al('GET', '/admin/churches/c1/announcements', (_) => [anuncio('l1', titulo, churchId: 'c1')],
        demora: _seg);
    await t.pumpWidget(envolver(const ChurchAnnouncementsScreen(churchId: 'c1', churchName: 'Betania')));
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.byType(Esqueleto), findsOneWidget);
    await avanzar(t, _seg);
    expect(find.text('Vigilia'), findsOneWidget);
    await dejarTerminar(t);

    // Tirar hacia abajo no cambia la lista por una rueda.
    titulo = 'Vigilia de jóvenes';
    await t.fling(find.text('Betania'), const Offset(0, 400), 1000);
    await t.pump();
    await avanzar(t, const Duration(milliseconds: 300));
    expect(find.text('Vigilia'), findsOneWidget, reason: 'lo que se veía se queda mientras llega lo nuevo');
    await avanzar(t, _seg);
    expect(find.text('Vigilia de jóvenes'), findsOneWidget);
    await dejarTerminar(t);

    await t.pumpWidget(const SizedBox());
    Anuncios.olvidar();
    await t.pumpWidget(envolver(const ChurchAnnouncementsScreen(churchId: 'c1', churchName: 'Betania')));
    await t.pump();
    await t.pump();
    expect(find.text('Vigilia de jóvenes'), findsOneWidget);
    expect(indicadorGirando(), isTrue);
    await avanzar(t, const Duration(milliseconds: 1100));
    await dejarTerminar(t);
  });

  testWidgets('sin permiso sobre los anuncios de su iglesia, ni los pide', (t) async {
    await entrar(cuentaDePrueba(
      role: 'ADMIN',
      iglesias: [
        ChurchAssignment(id: 'as-1', churchId: 'c1', churchName: 'Betania', permissions: const []),
      ],
    ));
    Locator.authState.activeChurchId = 'c1';
    admin.al('GET', '/admin/announcements', (_) => []);
    await abrirAnuncios(t);
    await t.tap(find.text('Mi iglesia'));
    await avanzar(t, const Duration(milliseconds: 400));
    expect(find.textContaining('no tiene permiso'), findsOneWidget);
    expect(admin.de('GET', '/admin/churches/c1/announcements'), isEmpty);
    await dejarTerminar(t);
  });
}
