// Chat del modo hermano: opciones de cada chat (silenciar, fijar, archivar),
// grupos que se crean con id del teléfono, cambios de administración en el
// acto y los ajustes del chat. Sin cifrado: el motor se prepara sin llaves y
// un texto a un chat sin teléfonos registrados sale sin cifrar nada.
import 'dart:async';
import 'dart:io';

import 'package:admin_app/core/ajustes/ajustes_app.dart';
import 'package:admin_app/core/router.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/indicador_sincronia.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/theme/app_theme.dart';
import 'package:admin_app/core/theme/gem_palette.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/member/chat/chat_engine.dart';
import 'package:admin_app/member/chat/chat_storage.dart';
import 'package:admin_app/member/chat/sonidos_chat.dart';
import 'package:admin_app/member/fondos_chat.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/screens/mensajes.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../soporte/arnes.dart';

const yo = '11111111-1111-4111-8111-111111111111';
const beto = '22222222-2222-4222-8222-222222222222';
const carla = '33333333-3333-4333-8333-333333333333';
const dani = '44444444-4444-4444-8444-444444444444';

MiembroChat _m(String id, String nombre, {bool admin = false}) => MiembroChat(id: id, displayName: nombre, admin: admin);

ChatResumen directo(String id, String otro, String nombre, {bool fijado = false, bool archivado = false}) => ChatResumen(
      id: id,
      kind: 'DIRECT',
      miembros: [_m(yo, 'Ana Pérez'), _m(otro, nombre)],
      noLeidos: 0,
      soyAdmin: false,
      actividad: DateTime.now(),
      fijado: fijado,
      archivado: archivado,
    );

ChatResumen grupo(String id, String titulo, {List<MiembroChat>? miembros}) => ChatResumen(
      id: id,
      kind: 'GROUP',
      title: titulo,
      miembros: miembros ?? [_m(yo, 'Ana Pérez', admin: true), _m(beto, 'Beto Ruiz'), _m(carla, 'Carla Díaz')],
      noLeidos: 0,
      soyAdmin: true,
      actividad: DateTime.now(),
    );

/// Un chat como lo devuelve el servidor (lista o detalle).
Map<String, dynamic> comoServidor(ChatResumen c, {List<String> omitidos = const []}) => {
      'id': c.id,
      'kind': c.kind,
      'title': c.title,
      'role': c.soyAdmin ? 'ADMIN' : 'MEMBER',
      'unread': c.noLeidos,
      'lastMessageAt': c.actividad?.toUtc().toIso8601String(),
      'muted': c.silenciado,
      'mutedUntil': c.silenciadoHasta?.toUtc().toIso8601String(),
      'pinned': c.fijado,
      'archived': c.archivado,
      'members': [
        for (final m in c.miembros)
          {'id': m.id, 'displayName': m.displayName, 'photoUrl': m.photoUrl, 'role': m.admin ? 'ADMIN' : 'MEMBER'},
      ],
      if (omitidos.isNotEmpty) 'skipped': omitidos,
    };

Map<String, dynamic> hermanoJson(String id, String nombre, {bool canMessage = true, bool canAddToGroup = true}) => {
      'id': id,
      'displayName': nombre,
      'churchId': 'i1',
      'churchName': 'Betania',
      'canMessage': canMessage,
      'canAddToGroup': canAddToGroup,
    };

/// App mínima con las rutas del chat y el navegador de toda la app (para
/// "Revisar" desde un aviso).
Widget app(Widget inicio) {
  final router = GoRouter(
    navigatorKey: navegadorRaiz,
    routes: [
      GoRoute(path: '/', builder: (_, _) => inicio),
      GoRoute(path: '/m', builder: (_, _) => const Scaffold(body: ChatsTab())),
      GoRoute(path: '/m/chat/:id', builder: (_, s) => ChatScreen(chatId: s.pathParameters['id']!)),
      GoRoute(path: '/m/chat/:id/info', builder: (_, s) => ChatInfoScreen(chatId: s.pathParameters['id']!)),
      GoRoute(path: '/m/hermano/:id', builder: (_, s) => Scaffold(body: Text('perfil ${s.pathParameters['id']}'))),
    ],
  );
  return MaterialApp.router(
    theme: AppTheme.build(GemColors.light),
    scaffoldMessengerKey: Sincronia.avisos,
    locale: const Locale('es', 'CO'),
    supportedLocales: const [Locale('es', 'CO'), Locale('es')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    builder: (context, child) => Stack(
      fit: StackFit.expand,
      children: [child ?? const SizedBox.shrink(), const IndicadorSincronia()],
    ),
    routerConfig: router,
  );
}

const lista = Scaffold(body: ChatsTab());
const _medio = Duration(milliseconds: 500);

/// Pantalla de teléfono alto: la información del grupo entera a la vista.
void telefonoAlto(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2640);
  t.view.devicePixelRatio = 2.4;
  addTearDown(t.view.reset);
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();
  final sonidos = <String>[];

  setUpAll(() async {
    await prepararApp(admin: admin, hermano: hermano);
    Locator.member.yo = Yo.fromJson({
      'id': yo,
      'displayName': 'Ana Pérez',
      'email': 'ana@prueba.co',
      'churchId': 'i1',
      'churchName': 'Betania',
      'status': 'ACTIVE',
      'area': areaAbierta,
    });
  });

  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
    SonidosChat.reiniciar();
    sonidos.clear();
    SonidosChat.reproducir = (a) async => sonidos.add(a);
    Ajustes.I
      ..enterEnvia = false
      ..sonidosChat = true
      ..ahorroDatos = false
      ..velocidadVoz = 1.0
      ..fondoChat = 'liso'
      ..calidadFotos = 'normal';
    // Lo que se manda a un chat sin teléfonos registrados sale sin cifrar nada.
    hermano.al('GET', RegExp(r'/m/chat/members/[^/]+/devices'), (_) => <Object>[]);
    hermano.al('POST', RegExp(r'/m/chat/[^/]+/messages'), (o) => {
          'id': (o.data as Map)['id'],
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        });
  });

  group('Lista de chats', () {
    testWidgets('fijados arriba con su ícono, el silenciado con el suyo y la fila de Archivados', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [
        directo('c1', beto, 'Beto Ruiz', fijado: true),
        grupo('g1', 'Alabanza')..silenciado = true,
        directo('c3', carla, 'Carla Díaz', archivado: true),
      ]);
      await t.pumpWidget(app(lista));
      await t.pump();

      expect(find.text('Archivados'), findsOneWidget);
      expect(find.text('Carla Díaz'), findsNothing, reason: 'lo archivado no sale en la lista');
      expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
      expect(find.byIcon(Icons.notifications_off_rounded), findsOneWidget);
      expect(t.getTopLeft(find.text('Beto Ruiz')).dy, lessThan(t.getTopLeft(find.text('Alabanza')).dy));

      await t.tap(find.text('Archivados'));
      await avanzar(t, _medio);
      expect(find.text('Carla Díaz'), findsOneWidget);
      expect(find.textContaining('vuelve a tu lista'), findsOneWidget);
    });

    testWidgets('la primera vez se ve la silueta; sin señal, la lista se queda con un aviso', (t) async {
      Locator.chat.prepararParaPruebas(yo);
      Locator.chat.chatsCargados = false;
      hermano.al('GET', '/m/chat', (_) => [comoServidor(directo('c1', beto, 'Beto Ruiz'))], demora: const Duration(seconds: 1));
      await t.pumpWidget(app(lista));
      unawaited(Locator.chat.cargarChats());
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byType(Esqueleto), findsOneWidget);
      expect(find.descendant(of: find.byType(ChatsTab), matching: find.byType(CircularProgressIndicator)), findsNothing,
          reason: 'nada de ruedas en el centro');

      await avanzar(t, const Duration(milliseconds: 900));
      expect(find.text('Beto Ruiz'), findsOneWidget);

      hermano.sinRed = true;
      unawaited(Locator.chat.cargarChats());
      await t.pump();
      expect(indicadorGirando(), isTrue, reason: 'con la lista a la vista, se actualiza en la esquina');
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Beto Ruiz'), findsOneWidget, reason: 'sin señal se queda lo que había');
      expect(find.byType(AvisoSinConexion), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('silenciar se ve en el acto, gira la esquina y el servidor lo confirma', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      final hasta = DateTime.now().add(const Duration(hours: 8));
      hermano.al('PUT', '/m/chat/c1/mute', (_) => {'muted': true, 'mutedUntil': hasta.toUtc().toIso8601String()},
          demora: const Duration(seconds: 2));
      await t.pumpWidget(app(lista));
      await t.longPress(find.text('Beto Ruiz'));
      await avanzar(t, _medio);
      await t.tap(find.text('Silenciar'));
      await avanzar(t, _medio);
      await t.tap(find.text('8 horas'));
      await t.pump();

      expect(find.byIcon(Icons.notifications_off_rounded), findsOneWidget, reason: 'sin esperar al servidor');
      await t.pump(const Duration(milliseconds: 100));
      expect(indicadorGirando(), isTrue);
      expect(hermano.de('PUT', '/m/chat/c1/mute').single.data, {'duration': '8h'});

      await avanzar(t, const Duration(seconds: 2));
      expect(Sincronia.I.fase, FaseSincronia.lista);
      final c = Locator.chat.chat('c1')!;
      expect(c.silenciadoAhora, isTrue);
      expect(c.silenciadoHasta!.difference(hasta).inSeconds.abs(), lessThan(2));
      await dejarTerminar(t);
    });

    testWidgets('silenciar: si el servidor no lo acepta, vuelve como estaba y avisa', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      hermano.falla('PUT', '/m/chat/c1/mute', status: 500, mensaje: 'Algo falló en el servidor.', demora: const Duration(seconds: 1));
      await t.pumpWidget(app(lista));
      await t.longPress(find.text('Beto Ruiz'));
      await avanzar(t, _medio);
      await t.tap(find.text('Silenciar'));
      await avanzar(t, _medio);
      await t.tap(find.text('Siempre'));
      await t.pump();
      expect(find.byIcon(Icons.notifications_off_rounded), findsOneWidget);

      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.byIcon(Icons.notifications_off_rounded), findsNothing);
      expect(Locator.chat.chat('c1')!.silenciado, isFalse);
      expect(find.text('No se pudo silenciar el chat. Algo falló en el servidor.'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('fijar sube el chat de primero; si el servidor dice que ya hay tres, vuelve a su lugar', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz'), directo('c2', carla, 'Carla Díaz')]);
      hermano.falla('PUT', '/m/chat/c2/pin', status: 400, mensaje: 'Puedes fijar hasta 3 chats.', demora: const Duration(seconds: 1));
      await t.pumpWidget(app(lista));
      await t.longPress(find.text('Carla Díaz'));
      await avanzar(t, _medio);
      await t.tap(find.text('Fijar'));
      await t.pump();
      expect(Locator.chat.chats.map((c) => c.id), ['c2', 'c1']);
      // Que se cierre la hoja de opciones (también dice "Carla Díaz").
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
      expect(t.getTopLeft(find.text('Carla Díaz')).dy, lessThan(t.getTopLeft(find.text('Beto Ruiz')).dy));

      await avanzar(t, const Duration(milliseconds: 700));
      expect(Locator.chat.chats.map((c) => c.id), ['c1', 'c2'], reason: 'vuelve exactamente a su lugar');
      expect(find.byIcon(Icons.push_pin_rounded), findsNothing);
      expect(find.text('No se pudo fijar el chat. Puedes fijar hasta 3 chats.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('con tres fijados, fijar otro avisa sin ir al servidor', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [
        directo('c1', beto, 'Beto Ruiz', fijado: true),
        directo('c2', carla, 'Carla Díaz', fijado: true),
        directo('c3', dani, 'Dani Gómez', fijado: true),
        grupo('g1', 'Alabanza'),
      ]);
      await t.pumpWidget(app(lista));
      await t.longPress(find.text('Alabanza'));
      await avanzar(t, _medio);
      await t.tap(find.text('Fijar'));
      await t.pump();
      expect(find.text('Puedes fijar hasta 3 chats.'), findsOneWidget);
      expect(hermano.de('PUT', RegExp(r'/m/chat/.+/pin')), isEmpty);
      await avanzar(t, _medio);
    });

    testWidgets('archivar lo pliega en el acto, pasa a Archivados y Deshacer lo devuelve', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz'), directo('c2', carla, 'Carla Díaz')]);
      hermano.al('PUT', '/m/chat/c1/archive', (_) => {'archived': true}, demora: const Duration(seconds: 1));
      hermano.al('DELETE', '/m/chat/c1/archive', (_) => {'archived': false}, demora: const Duration(seconds: 1));
      await t.pumpWidget(app(lista));
      await t.longPress(find.text('Beto Ruiz'));
      await avanzar(t, _medio);
      await t.tap(find.text('Archivar'));
      await t.pump();
      expect(Locator.chat.chat('c1')!.archivado, isTrue);
      expect(find.text('Archivados'), findsOneWidget);
      expect(find.text('Chat archivado.'), findsOneWidget);
      // Que se cierre la hoja de opciones (también dice "Beto Ruiz").
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Beto Ruiz'), findsNothing, reason: 'se plegó sin esperar al servidor');
      await avanzar(t, const Duration(milliseconds: 700));
      expect(Locator.chat.chat('c1')!.archivado, isTrue);
      expect(find.text('Beto Ruiz'), findsNothing);

      await t.tap(find.text('Deshacer'));
      await t.pump();
      expect(find.text('Beto Ruiz'), findsOneWidget, reason: 'vuelve en el acto');
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(hermano.de('DELETE', '/m/chat/c1/archive'), hasLength(1));
      expect(Locator.chat.chat('c1')!.archivado, isFalse);
      expect(find.text('Archivados'), findsNothing);
      await dejarTerminar(t);
    });

    testWidgets('archivar: si el servidor no lo acepta, el chat vuelve a la lista', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      hermano.falla('PUT', '/m/chat/c1/archive', status: 404, mensaje: 'Ese chat no existe o ya no estás en él.', demora: const Duration(milliseconds: 600));
      await t.pumpWidget(app(lista));
      await t.longPress(find.text('Beto Ruiz'));
      await avanzar(t, _medio);
      await t.tap(find.text('Archivar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Beto Ruiz'), findsNothing);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Beto Ruiz'), findsOneWidget, reason: 'vuelve a la lista');
      // El aviso "Chat archivado." se retira y entra el que explica el fallo.
      await avanzar(t, const Duration(milliseconds: 500));
      expect(find.textContaining('No se pudo archivar el chat'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('un mensaje nuevo de otra persona saca el chat de Archivados', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz', archivado: true)]);
      await t.pumpWidget(app(lista));
      expect(find.text('Beto Ruiz'), findsNothing);
      await Locator.chat.simularLlegada(MensajeLocal(
        id: 'r1', chatId: 'c1', autorId: beto, mio: false, tipo: 'texto', texto: '¿Vienes el sábado?', creado: DateTime.now(),
      ));
      await t.pump();
      expect(find.text('Beto Ruiz'), findsOneWidget);
      expect(find.text('¿Vienes el sábado?'), findsOneWidget);
      expect(Locator.chat.chat('c1')!.noLeidos, 1);
      expect(find.text('Archivados'), findsNothing);
    });
  });

  group('Grupos', () {
    testWidgets('crear: entra de una vez con el id del teléfono, lo escrito espera y avisa de los omitidos', (t) async {
      Locator.chat.prepararParaPruebas(yo);
      hermano.al('GET', '/m/directory', (_) => {
            'items': [
              hermanoJson(beto, 'Beto Ruiz'),
              hermanoJson(carla, 'Carla Díaz', canAddToGroup: false),
              hermanoJson(dani, 'Dani Gómez'),
            ],
            'hasMore': false,
          });
      hermano.al('POST', '/m/chat/groups', (o) {
        final b = o.data as Map;
        // Dani no permite que lo añadan: el servidor no lo mete y lo dice.
        return comoServidor(
          grupo(b['id'] as String, b['title'] as String, miembros: [_m(yo, 'Ana Pérez', admin: true), _m(beto, 'Beto Ruiz')]),
          omitidos: [dani],
        );
      }, demora: const Duration(seconds: 2));

      await t.pumpWidget(app(lista));
      await t.tap(find.text('Nuevo mensaje'));
      await avanzar(t, _medio);
      await t.tap(find.text('Nuevo grupo'));
      await avanzar(t, _medio);
      await t.enterText(find.byType(TextField), 'Jóvenes Betania');
      await t.tap(find.text('Agregar hermanos'));
      await avanzar(t, _medio);

      // Carla no se puede marcar y se dice por qué.
      expect(find.text('Por su privacidad, no se puede añadir a grupos'), findsOneWidget);
      await t.tap(find.text('Carla Díaz'));
      await t.pump();
      expect(find.text('Listo (0)'), findsOneWidget);
      await t.tap(find.text('Beto Ruiz'));
      await t.tap(find.text('Dani Gómez'));
      await t.pump();
      await t.tap(find.text('Listo (2)'));
      await avanzar(t, _medio);

      await t.tap(find.text('Crear'));
      await avanzar(t, _medio);
      final id = Locator.chat.chats.single.id;
      expect(find.text('Jóvenes Betania'), findsOneWidget, reason: 'ya dentro del grupo');
      expect(find.text('Creando el grupo…'), findsOneWidget);
      final pedido = hermano.de('POST', '/m/chat/groups').single.data as Map;
      expect(pedido['id'], id, reason: 'el id lo puso el teléfono');
      expect(pedido['memberIds'], [beto, dani]);

      // Lo que se escribe mientras tanto queda con el reloj y sale después.
      await t.enterText(find.widgetWithText(TextField, 'Mensaje'), 'Bienvenidos');
      await t.pump();
      await t.tap(find.byTooltip('Enviar'));
      await t.pump();
      expect(find.text('Bienvenidos'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(hermano.de('POST', RegExp(r'/m/chat/[^/]+/messages')), isEmpty, reason: 'espera a que el grupo exista');

      await avanzar(t, const Duration(milliseconds: 1300));
      expect(find.text('Creando el grupo…'), findsNothing);
      expect(find.text('2 miembros'), findsOneWidget);
      expect(find.text('Una persona no permite que la añadan a grupos.'), findsOneWidget);
      expect(hermano.de('POST', '/m/chat/$id/messages'), hasLength(1));
      expect(find.byIcon(Icons.done_rounded), findsOneWidget, reason: 'un chulito: salió');
      expect(sonidos, [SonidosChat.enviado]);
      await dejarTerminar(t);
    });

    testWidgets('crear: si el servidor lo rechaza, el grupo se quita y Revisar trae lo escrito con el mismo id', (t) async {
      Locator.chat.prepararParaPruebas(yo);
      hermano.falla('POST', '/m/chat/groups', status: 400, mensaje: 'Revisa el nombre del grupo.', demora: _medio, veces: 1);
      await t.pumpWidget(app(lista));
      await t.tap(find.text('Nuevo mensaje'));
      await avanzar(t, _medio);
      await t.tap(find.text('Nuevo grupo'));
      await avanzar(t, _medio);
      await t.enterText(find.byType(TextField), 'Jóvenes');
      await t.tap(find.text('Crear'));
      await t.pump();
      final id = Locator.chat.chats.single.id;
      await avanzar(t, const Duration(seconds: 1));

      expect(Locator.chat.chats, isEmpty);
      expect(find.text('Tus mensajes'), findsOneWidget, reason: 'la conversación se cerró sola');
      expect(find.text('No se pudo crear el grupo. Revisa el nombre del grupo.'), findsOneWidget);

      hermano.al('POST', '/m/chat/groups', (o) => comoServidor(grupo((o.data as Map)['id'] as String, 'Jóvenes Betania')));
      await t.tap(find.text('Revisar'));
      await avanzar(t, _medio);
      expect(find.widgetWithText(TextField, 'Jóvenes'), findsOneWidget, reason: 'lo escrito no se pierde');
      await t.enterText(find.byType(TextField), 'Jóvenes Betania');
      await t.tap(find.text('Crear'));
      await avanzar(t, _medio);
      final pedidos = hermano.de('POST', '/m/chat/groups');
      expect(pedidos, hasLength(2));
      expect((pedidos.last.data as Map)['id'], id, reason: 'el mismo id: el servidor no lo duplica');
      expect(Locator.chat.chat(id)?.creando, isFalse);
      await dejarTerminar(t);
    });

    testWidgets('crear: si lo rechaza con la información abierta, se cierran la información y la conversación', (t) async {
      Locator.chat.prepararParaPruebas(yo);
      hermano.falla('POST', '/m/chat/groups', status: 400, mensaje: 'Revisa el nombre del grupo.', demora: const Duration(seconds: 2));
      await t.pumpWidget(app(lista));
      await t.tap(find.text('Nuevo mensaje'));
      await avanzar(t, _medio);
      await t.tap(find.text('Nuevo grupo'));
      await avanzar(t, _medio);
      await t.enterText(find.byType(TextField), 'Jóvenes');
      await t.tap(find.text('Crear'));
      await avanzar(t, _medio);
      expect(find.text('Creando el grupo…'), findsOneWidget);

      // Mientras el servidor trabaja, se abre la información del grupo.
      await t.tap(find.text('Jóvenes'));
      await avanzar(t, _medio);
      expect(find.byType(ChatInfoScreen), findsOneWidget);

      await avanzar(t, const Duration(milliseconds: 1500));
      expect(Locator.chat.chats, isEmpty);
      expect(find.byType(ChatInfoScreen), findsNothing);
      expect(find.byType(ChatScreen), findsNothing, reason: 'la conversación de un grupo que no existe no queda abierta');
      expect(find.text('Tus mensajes'), findsOneWidget);
      expect(find.text('No se pudo crear el grupo. Revisa el nombre del grupo.'), findsOneWidget);
      expect(find.text('Revisar'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('cambiar el nombre: se ve en el acto; si el servidor no deja, vuelve el anterior', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [grupo('g1', 'Alabanza')]);
      hermano.falla('PATCH', '/m/chat/g1', status: 403, mensaje: 'Solo un administrador del grupo puede cambiar el nombre.',
          demora: const Duration(seconds: 1));
      telefonoAlto(t);
      await t.pumpWidget(app(const ChatInfoScreen(chatId: 'g1')));
      await t.tap(find.text('Cambiar el nombre'));
      await avanzar(t, _medio);
      await t.enterText(find.byType(TextField), 'A');
      await t.tap(find.text('Guardar'));
      await t.pump();
      expect(find.text('Escribe al menos dos letras.'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Alabanza Betania');
      await t.tap(find.text('Guardar'));
      await avanzar(t, const Duration(milliseconds: 300));

      expect(find.text('Alabanza Betania'), findsOneWidget);
      expect(hermano.de('PATCH', '/m/chat/g1').single.data, {'title': 'Alabanza Betania'});
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Alabanza'), findsOneWidget);
      expect(find.text('No se pudo cambiar el nombre. Solo un administrador del grupo puede cambiar el nombre.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('agregar: aparecen en el acto y quien no permite grupos se quita con el aviso', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [
        grupo('g1', 'Alabanza', miembros: [_m(yo, 'Ana Pérez', admin: true), _m(beto, 'Beto Ruiz')]),
      ]);
      hermano.al('GET', '/m/directory', (_) => {
            'items': [hermanoJson(beto, 'Beto Ruiz'), hermanoJson(carla, 'Carla Díaz'), hermanoJson(dani, 'Dani Gómez')],
            'hasMore': false,
          });
      hermano.al('POST', '/m/chat/g1/members', (_) => comoServidor(
            grupo('g1', 'Alabanza', miembros: [_m(yo, 'Ana Pérez', admin: true), _m(beto, 'Beto Ruiz'), _m(carla, 'Carla Díaz')]),
            omitidos: [dani],
          ), demora: const Duration(seconds: 1));
      telefonoAlto(t);
      await t.pumpWidget(app(const ChatInfoScreen(chatId: 'g1')));
      await t.tap(find.text('Agregar hermanos'));
      await avanzar(t, _medio);
      expect(find.text('Beto Ruiz'), findsNothing, reason: 'los que ya están no se ofrecen');
      await t.tap(find.text('Carla Díaz'));
      await t.tap(find.text('Dani Gómez'));
      await t.pump();
      await t.tap(find.text('Listo (2)'));
      await avanzar(t, _medio);

      expect(find.text('Agregando…'), findsNWidgets(2));
      expect(find.text('4 miembros'), findsOneWidget);
      await avanzar(t, const Duration(seconds: 1));
      expect(find.text('Agregando…'), findsNothing);
      expect(find.text('Dani Gómez'), findsNothing);
      expect(find.text('3 miembros'), findsOneWidget);
      expect(find.text('Una persona no permite que la añadan a grupos.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('sacar a alguien lo pliega y, si falla, vuelve a su lugar; el rol cambia en el acto', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [grupo('g1', 'Alabanza')]);
      hermano.falla('DELETE', '/m/chat/g1/members/$beto', status: 403, mensaje: 'Ya no eres administrador.',
          demora: const Duration(seconds: 1));
      hermano.al('PUT', '/m/chat/g1/members/$carla/role', (_) => null, demora: const Duration(seconds: 1));
      telefonoAlto(t);
      await t.pumpWidget(app(const ChatInfoScreen(chatId: 'g1')));

      await t.tap(find.descendant(of: find.byKey(const ValueKey('miembro-$beto')), matching: find.byTooltip('Opciones')));
      await avanzar(t, _medio);
      await t.tap(find.text('Sacar del grupo'));
      await avanzar(t, _medio);
      await t.tap(find.text('Sacar'));
      await t.pump();
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Beto Ruiz'), findsNothing);
      expect(find.text('2 miembros'), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 800));
      expect(find.text('Beto Ruiz'), findsOneWidget);
      expect(find.text('3 miembros'), findsOneWidget);
      expect(find.text('No se pudo sacar a Beto Ruiz del grupo. Ya no eres administrador.'), findsOneWidget);
      await dejarTerminar(t);

      await t.tap(find.descendant(of: find.byKey(const ValueKey('miembro-$carla')), matching: find.byTooltip('Opciones')));
      await avanzar(t, _medio);
      await t.tap(find.text('Hacer administrador'));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.descendant(of: find.byKey(const ValueKey('miembro-$carla')), matching: find.text('Administrador')), findsOneWidget);
      expect(hermano.de('PUT', '/m/chat/g1/members/$carla/role').single.data, {'role': 'ADMIN'});
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(Locator.chat.chat('g1')!.miembros.firstWhere((m) => m.id == carla).admin, isTrue);
      await dejarTerminar(t);
    });

    testWidgets('salir: el grupo desaparece en el acto y, si falla, vuelve a la lista', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [grupo('g1', 'Alabanza'), directo('c1', beto, 'Beto Ruiz')]);
      hermano.falla('DELETE', '/m/chat/g1/members/$yo', status: 500, mensaje: 'Algo falló en el servidor.', demora: const Duration(seconds: 1));
      telefonoAlto(t);
      await t.pumpWidget(app(const ChatInfoScreen(chatId: 'g1')));
      await t.tap(find.text('Salir del grupo'));
      await avanzar(t, _medio);
      await t.tap(find.widgetWithText(FilledButton, 'Salir'));
      await avanzar(t, _medio);

      expect(Locator.chat.chats.map((c) => c.id), ['c1']);
      expect(find.text('Beto Ruiz'), findsOneWidget, reason: 'de vuelta en la lista');
      expect(find.text('Alabanza'), findsNothing);
      await avanzar(t, const Duration(milliseconds: 700));
      expect(Locator.chat.chats.map((c) => c.id), ['g1', 'c1'], reason: 'vuelve a su mismo lugar');
      expect(find.text('Alabanza'), findsOneWidget);
      expect(find.text('No se pudo salir del grupo. Algo falló en el servidor.'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('silenciar y fijar también desde la información del chat', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [grupo('g1', 'Alabanza')]);
      hermano.al('PUT', '/m/chat/g1/mute', (_) => {'muted': true, 'mutedUntil': null}, demora: const Duration(seconds: 1));
      hermano.al('PUT', '/m/chat/g1/pin', (_) => {'pinned': true}, demora: const Duration(seconds: 1));
      telefonoAlto(t);
      await t.pumpWidget(app(const ChatInfoScreen(chatId: 'g1')));
      await t.tap(find.widgetWithText(SwitchListTile, 'Silenciar'));
      await avanzar(t, _medio);
      await t.tap(find.text('Siempre'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Siempre'), findsOneWidget, reason: 'el subtítulo cambia sin esperar');
      expect(hermano.de('PUT', '/m/chat/g1/mute').single.data, {'duration': 'always'});
      await t.tap(find.widgetWithText(SwitchListTile, 'Fijar arriba'));
      await t.pump();
      expect(t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Fijar arriba')).value, isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      final c = Locator.chat.chat('g1')!;
      expect(c.silenciadoAhora, isTrue);
      expect(c.silenciadoHasta, isNull);
      expect(c.fijado, isTrue);
      await dejarTerminar(t);
    });
  });

  group('Chat directo', () {
    testWidgets('a quien no acepta mensajes nuevos no se le ofrece; con chat ya abierto se entra sin esperar', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c9', dani, 'Dani Gómez')]);
      hermano.al('GET', '/m/directory', (_) => {
            'items': [
              hermanoJson(beto, 'Beto Ruiz', canMessage: false),
              hermanoJson(carla, 'Carla Díaz'),
              hermanoJson(dani, 'Dani Gómez', canMessage: false),
            ],
            'hasMore': false,
          });
      hermano.al('POST', '/m/chat/direct/$carla', (_) => comoServidor(directo('c2', carla, 'Carla Díaz')), demora: const Duration(seconds: 1));
      await t.pumpWidget(app(lista));
      await t.tap(find.byType(ListTile).first);
      await avanzar(t, _medio);
      expect(find.byType(ChatScreen), findsOneWidget, reason: 'el chat de la lista abre directo');
      await t.tap(find.byType(BackButton));
      await avanzar(t, _medio);

      unawaited(nuevoChat(t.element(find.byType(ChatsTab))));
      await avanzar(t, _medio);
      await t.tap(find.text('Mensaje a un hermano'));
      await avanzar(t, _medio);
      expect(find.text('Por su privacidad, no puedes iniciarle un chat'), findsOneWidget);
      await t.tap(find.text('Beto Ruiz'));
      await t.pump();
      expect(hermano.de('POST', RegExp(r'/m/chat/direct/.+')), isEmpty);

      // Con Dani ya hay chat: aunque hoy no reciba mensajes nuevos, se entra.
      await t.tap(find.text('Dani Gómez'));
      await avanzar(t, _medio);
      expect(hermano.de('POST', RegExp(r'/m/chat/direct/.+')), isEmpty);
      expect(find.byType(ChatScreen), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await avanzar(t, _medio);

      unawaited(nuevoChat(t.element(find.byType(ChatsTab))));
      await avanzar(t, _medio);
      await t.tap(find.text('Mensaje a un hermano'));
      await avanzar(t, _medio);
      await t.tap(find.text('Carla Díaz'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.descendant(of: find.byType(ElegirHermanos), matching: find.byType(CircularProgressIndicator)), findsOneWidget,
          reason: 'la fila muestra que se está abriendo');
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1500));
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(Locator.chat.directoCon(carla), 'c2');
      await dejarTerminar(t);
    });
  });

  group('Ajustes del chat', () {
    final hoy = DateTime.now();
    MensajeLocal nota() => MensajeLocal(
          id: 'a1',
          chatId: 'c1',
          autorId: beto,
          mio: false,
          tipo: 'audio',
          media: {'url': 'https://nube.prueba/a1', 'duracion': 12000, 'size': 85000, 'clave': 'x', 'nonce': 'y'},
          creado: hoy,
        );
    MensajeLocal foto() => MensajeLocal(
          id: 'f1',
          chatId: 'c1',
          autorId: beto,
          mio: false,
          tipo: 'foto',
          media: {'url': 'https://nube.prueba/f1', 'size': 340000, 'clave': 'x', 'nonce': 'y'},
          creado: hoy,
        );

    testWidgets('con "Enter envía", Enter manda y Mayús+Enter hace salto de línea', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      Ajustes.I.enterEnvia = true;
      await t.pumpWidget(app(const ChatScreen(chatId: 'c1')));
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Mensaje'), 'Hola');
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      final campo = t.widget<TextField>(find.byType(TextField));
      expect(campo.controller!.text, 'Hola\n');
      expect(Locator.chat.mensajesCargados('c1'), isEmpty);

      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(Locator.chat.mensajesCargados('c1').single.texto, 'Hola');
      expect(campo.controller!.text, isEmpty);
      expect(sonidos, [SonidosChat.enviado]);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.done_rounded), findsOneWidget);

      // El botón "Enviar" del teclado de la pantalla también manda.
      await t.enterText(find.widgetWithText(TextField, 'Mensaje'), 'Otra');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      expect(Locator.chat.mensajesCargados('c1').map((m) => m.texto), ['Hola', 'Otra']);
      await avanzar(t, const Duration(milliseconds: 300));
    });

    testWidgets('sin "Enter envía", Enter no manda nada', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      await t.pumpWidget(app(const ChatScreen(chatId: 'c1')));
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Mensaje'), 'Hola');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(Locator.chat.mensajesCargados('c1'), isEmpty);
      final campo = t.widget<TextField>(find.byType(TextField));
      expect(campo.keyboardType, TextInputType.multiline);
      expect(campo.textInputAction, TextInputAction.newline);
    });

    testWidgets('suena al recibir con ese chat abierto, no con otro, y nada si está apagado', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz'), directo('c2', carla, 'Carla Díaz')]);
      await t.pumpWidget(app(const ChatScreen(chatId: 'c1')));
      await t.pump();
      MensajeLocal de(String id, String chat) => MensajeLocal(
            id: id, chatId: chat, autorId: chat == 'c1' ? beto : carla, mio: false, tipo: 'texto', texto: 'Hola $id', creado: DateTime.now(),
          );
      await Locator.chat.simularLlegada(de('r1', 'c1'));
      await t.pump();
      expect(find.text('Hola r1'), findsOneWidget);
      expect(sonidos, [SonidosChat.recibido]);

      SonidosChat.reiniciar();
      await Locator.chat.simularLlegada(de('r2', 'c2'));
      await t.pump();
      expect(sonidos, hasLength(1), reason: 'otro chat: no suena aquí');

      Ajustes.I.sonidosChat = false;
      SonidosChat.reiniciar();
      await Locator.chat.simularLlegada(de('r3', 'c1'));
      await t.pump();
      expect(sonidos, hasLength(1));
      await avanzar(t, const Duration(milliseconds: 200));
    });

    testWidgets('velocidad de las notas de voz: el botón pasa 1x, 1,5x, 2x y se guarda', (t) async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')], mensajes: {'c1': [nota()]});
      await t.pumpWidget(app(const ChatScreen(chatId: 'c1')));
      await t.pump();
      final boton = find.byKey(const ValueKey('velocidad-voz'));
      expect(find.descendant(of: boton, matching: find.text('1x')), findsOneWidget);
      await t.tap(boton);
      await t.pump();
      expect(find.descendant(of: boton, matching: find.text('1,5x')), findsOneWidget);
      expect(Ajustes.I.velocidadVoz, 1.5);
      await t.tap(boton);
      await t.pump();
      expect(Ajustes.I.velocidadVoz, 2.0);
      await t.tap(boton);
      await t.pump();
      expect(Ajustes.I.velocidadVoz, 1.0);
      expect(find.descendant(of: boton, matching: find.text('1x')), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 100));
    });

    testWidgets('ahorro de datos: la foto recibida espera a que la toquen y dice cuánto pesa', (t) async {
      Ajustes.I.ahorroDatos = true;
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')], mensajes: {'c1': [foto(), nota()]});
      await t.pumpWidget(app(const ChatScreen(chatId: 'c1')));
      await t.pump();
      await t.pump();
      expect(find.text('Toca para ver la foto'), findsOneWidget);
      expect(find.text('333 KB'), findsOneWidget);
      expect(find.text('0:12 · 84 KB'), findsOneWidget, reason: 'la nota de voz también dice su peso');
      await avanzar(t, const Duration(milliseconds: 100));
    });

    testWidgets('el fondo de la conversación es el elegido', (t) async {
      Ajustes.I.fondoChat = 'olivo';
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      await t.pumpWidget(app(const ChatScreen(chatId: 'c1')));
      await t.pump();
      final fondo = t.widget<DecoratedBox>(find.byKey(const ValueKey('fondo-chat')));
      expect(fondo.decoration, fondoDeChat('olivo', oscuro: false));
    });

    test('calidad de las fotos que se envían', () {
      expect(parametrosDeFoto('normal'), (ancho: 1600.0, calidad: 80));
      expect(parametrosDeFoto('alta'), (ancho: 2560.0, calidad: 92));
      Ajustes.I.calidadFotos = 'alta';
      expect(parametrosDeFoto().calidad, 92);
    });
  });

  group('Cambios seguidos sobre lo mismo', () {
    // Esperas largas entre reintentos: el segundo toque cae con holgura
    // mientras el primero espera para reintentar.
    setUp(() {
      final antes = Sincronia.reintentosRed;
      Sincronia.reintentosRed = const [Duration(milliseconds: 300), Duration(milliseconds: 300)];
      addTearDown(() => Sincronia.reintentosRed = antes);
    });

    /// El primer pedido no alcanza a llegar al servidor; los demás se anotan
    /// en [orden] y responden [respuesta].
    void primeroSinLlegar(String metodo, String ruta, List<String> orden, Object respuesta) {
      var primera = true;
      hermano.al(metodo, ruta, (o) {
        if (primera) {
          primera = false;
          throw DioException(requestOptions: o, type: DioExceptionType.connectionError, error: const SocketException('sin red (prueba)'));
        }
        orden.add(metodo);
        return respuesta;
      });
    }

    /// El siguiente toque de la persona: el cambio anterior ya salió.
    Future<void> unMomento() => Future<void>.delayed(const Duration(milliseconds: 100));

    test('con la señal inestable, el reintento de archivar no sale después de Deshacer', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      final orden = <String>[];
      primeroSinLlegar('PUT', '/m/chat/c1/archive', orden, {'archived': true});
      hermano.al('DELETE', '/m/chat/c1/archive', (_) {
        orden.add('DELETE');
        return {'archived': false};
      });
      final archivar = Locator.chat.archivar('c1', true);
      await unMomento();
      expect(hermano.de('PUT', '/m/chat/c1/archive'), hasLength(1), reason: 'el primer intento ya salió y espera para reintentar');
      expect(await Locator.chat.archivar('c1', false), isTrue);
      await archivar;
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(orden, ['DELETE'], reason: 'lo último que pidió la persona llega de último');
      expect(hermano.de('PUT', '/m/chat/c1/archive'), hasLength(1), reason: 'el reintento de archivar ya no sale');
      expect(Locator.chat.chat('c1')!.archivado, isFalse);
      expect(Locator.chat.cambiando('c1'), isFalse);
    });

    test('lo mismo con silenciar y volver a activar los avisos', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      final orden = <String>[];
      primeroSinLlegar('PUT', '/m/chat/c1/mute', orden, {'muted': true, 'mutedUntil': null});
      hermano.al('DELETE', '/m/chat/c1/mute', (_) {
        orden.add('DELETE');
        return {'muted': false};
      });
      final silenciar = Locator.chat.silenciar('c1', 'always');
      await unMomento();
      expect(await Locator.chat.dejarDeSilenciar('c1'), isTrue);
      await silenciar;
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(orden, ['DELETE'], reason: 'el servidor no deja sin avisos un chat que aquí se ve con avisos');
      expect(Locator.chat.chat('c1')!.silenciadoAhora, isFalse);
    });

    test('sin señal, si fallan el cambio y el que lo deshace, queda lo que tiene el servidor', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz'), directo('c2', carla, 'Carla Díaz')]);
      hermano.sinRed = true;
      final primeros = [
        Locator.chat.archivar('c1', true),
        Locator.chat.silenciar('c1', 'always'),
        Locator.chat.fijar('c2', true),
      ];
      await unMomento();
      final ultimos = [
        Locator.chat.archivar('c1', false),
        Locator.chat.dejarDeSilenciar('c1'),
        Locator.chat.fijar('c2', false),
      ];
      expect(await Future.wait(ultimos), everyElement(isFalse), reason: 'ninguno se guardó');
      await Future.wait(primeros);

      final c1 = Locator.chat.chat('c1')!;
      expect(c1.archivado, isFalse, reason: 'el servidor nunca lo archivó');
      expect(c1.silenciado, isFalse, reason: 'el servidor nunca lo silenció: le siguen llegando avisos');
      expect(Locator.chat.chat('c2')!.fijado, isFalse);
      expect(Locator.chat.chats.map((c) => c.id), ['c1', 'c2'], reason: 'cada uno en su lugar de antes');
      expect(Locator.chat.cambiando('c1'), isFalse);
      expect(Locator.chat.cambiando('c2'), isFalse);
      expect(hermano.de('PUT', '/m/chat/c1/archive'), hasLength(1), reason: 'archivar no se reintenta: ya lo había reemplazado Deshacer');
    });

    test('si el servidor aceptó el primero y rechaza el último, queda el que aceptó', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [directo('c1', beto, 'Beto Ruiz')]);
      hermano.falla('PUT', '/m/chat/c1/archive', status: 500, mensaje: 'Algo falló en el servidor.');
      hermano.al('PUT', '/m/chat/c1/archive', (_) => {'archived': true}, demora: const Duration(milliseconds: 300), veces: 1);
      hermano.al('DELETE', '/m/chat/c1/archive', (_) => {'archived': false});
      // Archivar; mientras va en camino, Deshacer y volver a archivar.
      final a = Locator.chat.archivar('c1', true);
      await unMomento();
      final b = Locator.chat.archivar('c1', false);
      await unMomento();
      final c = Locator.chat.archivar('c1', true);

      expect(await Future.wait([a, b, c]), [true, true, false]);
      expect(hermano.de('DELETE', '/m/chat/c1/archive'), isEmpty, reason: 'Deshacer ya estaba reemplazado cuando le tocaba salir');
      expect(hermano.de('PUT', '/m/chat/c1/archive'), hasLength(2));
      expect(Locator.chat.chat('c1')!.archivado, isTrue, reason: 'el servidor lo tiene archivado por el primero');
      expect(Locator.chat.cambiando('c1'), isFalse);
    });
  });

  test('al cerrar sesión con la lista en camino, la cuenta que entra no ve ni guarda los chats de la anterior', () async {
    const luis = '55555555-5555-4555-8555-555555555555';
    final dir = await Directory.systemTemp.createTemp('aienc_cuentas_');
    Future<ChatStorage> almacen(String id) =>
        ChatStorage.enCarpeta(Directory('${dir.path}${Platform.pathSeparator}$id'), List.generate(32, (i) => i));
    final motor = ChatEngine(Locator.memberApi, abrirAlmacen: almacen);

    // Ana: su lista tarda y cierra sesión antes de que llegue.
    motor.prepararParaPruebas(yo);
    motor.chatsCargados = false;
    hermano.al('GET', '/m/chat', (_) => [comoServidor(grupo('g9', 'Grupo privado de Ana'))],
        demora: const Duration(milliseconds: 300), veces: 1);
    final lista = motor.cargarChats();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await motor.olvidar();
    await lista;
    expect(motor.chats, isEmpty);
    expect(motor.chatsCargados, isFalse);

    // Entra Luis en el mismo teléfono; su lista no llega.
    hermano.al('PUT', '/m/chat/device', (_) => {'deviceId': 'dev-luis', 'oneTimePreKeys': 50});
    hermano.al('GET', '/m/chat/inbox', (_) => <Object>[]);
    hermano.falla('GET', '/m/chat', status: 503, mensaje: 'Servicio no disponible.');
    final vistos = <String>{};
    void mirar() {
      if (motor.listo && motor.chatsCargados) vistos.addAll(motor.chats.map((c) => c.id));
    }

    motor.addListener(mirar);
    await motor.iniciar(luis);
    // Le escriben desde un chat suyo que no estaba en la lista: se trae y la
    // lista se guarda en su almacén.
    hermano.al('GET', '/m/chat/x1', (_) => comoServidor(directo('x1', dani, 'Dani Gómez')));
    await motor.simularLlegada(MensajeLocal(
      id: 'r1', chatId: 'x1', autorId: dani, mio: false, tipo: 'texto', texto: 'Hola, Luis', creado: DateTime.now(),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    motor.removeListener(mirar);
    motor.detener();

    expect(vistos, isNot(contains('g9')), reason: 'Luis nunca ve la lista de Ana');
    expect(motor.chats.map((c) => c.id), ['x1']);

    // La próxima vez que abre, lo guardado tampoco tiene nada de Ana.
    final otraVez = ChatEngine(Locator.memberApi, abrirAlmacen: almacen);
    await otraVez.iniciar(luis);
    expect(otraVez.chats.map((c) => c.id), ['x1']);
    otraVez.detener();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('la lista de chats queda guardada (cifrada) y la próxima vez sale sin esperar al servidor', () async {
    final dir = await Directory.systemTemp.createTemp('aienc_chats_');
    Future<ChatStorage> almacen(String _) => ChatStorage.enCarpeta(dir, List.generate(32, (i) => i));
    hermano.al('PUT', '/m/chat/device', (_) => {'deviceId': 'dev-1', 'oneTimePreKeys': 50});
    hermano.al('GET', '/m/chat/inbox', (_) => <Object>[]);
    hermano.al('GET', '/m/chat', (_) => [
          comoServidor(directo('c1', beto, 'Beto Ruiz')..fijado = true),
          comoServidor(grupo('g1', 'Alabanza')..silenciado = true),
        ]);

    final primero = ChatEngine(Locator.memberApi, abrirAlmacen: almacen);
    await primero.iniciar(yo);
    expect(primero.chats.map((c) => c.id), ['c1', 'g1']);
    primero.detener();
    await Future<void>.delayed(const Duration(milliseconds: 900));

    // Segunda apertura: el servidor tarda, pero la lista sale de una vez.
    hermano.al('GET', '/m/chat', (_) => [comoServidor(directo('c1', beto, 'Beto Ruiz'))], demora: const Duration(seconds: 2));
    final segundo = ChatEngine(Locator.memberApi, abrirAlmacen: almacen);
    await segundo.iniciar(yo);
    expect(segundo.listo, isTrue, reason: 'con llaves guardadas no espera el registro');
    expect(segundo.chats.map((c) => c.id), ['c1', 'g1']);
    expect(segundo.chats.first.fijado, isTrue);
    expect(segundo.chats.last.silenciado, isTrue);
    expect(Sincronia.I.ocupada, isTrue, reason: 'mientras se actualiza, gira la esquina');
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(segundo.chats.map((c) => c.id), ['c1']);
    segundo.detener();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
