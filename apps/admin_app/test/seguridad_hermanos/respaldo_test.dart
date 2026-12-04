// Copia de seguridad del chat (S13): se cifra con una clave de la copia de
// 8 caracteres o más (Argon2id) que no sale del teléfono, el servidor pide
// la contraseña de la cuenta para guardarla o entregarla, y las copias de la
// versión anterior (PIN de números) se rechazan con un aviso claro.
import 'dart:convert';
import 'dart:math';

import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/chat/chat_engine.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/screens/perfil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';

const yo = '11111111-1111-4111-8111-111111111111';
const beto = '22222222-2222-4222-8222-222222222222';
const c1 = '44444444-4444-4444-8444-444444444444';

ChatResumen _directo() => ChatResumen(
      id: c1,
      kind: 'DIRECT',
      miembros: [
        MiembroChat(id: yo, displayName: 'Ana Pérez', admin: false),
        MiembroChat(id: beto, displayName: 'Beto Ruiz', admin: false),
      ],
      noLeidos: 0,
      soyAdmin: false,
    );

List<MensajeLocal> _mensajes() => [
      MensajeLocal(
        id: '55555555-5555-4555-8555-555555555551',
        chatId: c1,
        autorId: beto,
        mio: false,
        tipo: 'texto',
        texto: 'Nos vemos en la vigilia',
        creado: DateTime(2026, 11, 30, 20),
      ),
      MensajeLocal(
        id: '55555555-5555-4555-8555-555555555552',
        chatId: c1,
        autorId: yo,
        mio: true,
        tipo: 'foto',
        media: {
          'url': 'https://res.cloudinary.com/aienc/raw/authenticated/s--AbCdEf12--/v1/chat-cifrado/f1',
          'clave': base64Encode(List.filled(32, 1)),
          'nonce': base64Encode(List.filled(12, 2)),
          'sha': base64Encode(List.filled(32, 3)),
          'local': '/data/user/0/co.aienc.admin/cache/foto.jpg',
          'name': 'foto.jpg',
        },
        creado: DateTime(2026, 11, 30, 21),
      ),
    ];

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();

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
    // Argon2id liviano en las pruebas (en el teléfono son 64 MiB y 3 pasadas).
    ChatEngine.parametrosRespaldo = (memoria: 64, iteraciones: 1, paralelismo: 1);
  });

  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
    hermano.al('GET', '/m/chat', (_) => <Object>[]);
  });

  group('Motor', () {
    test('guardar pide la contraseña de la cuenta y una clave de la copia de 8 caracteres o más', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [_directo()], mensajes: {c1: _mensajes()});
      Map<String, dynamic>? cuerpo;
      hermano.al('PUT', '/m/chat/backup', (o) {
        cuerpo = (o.data as Map).cast<String, dynamic>();
        return null;
      }, status: 204);

      await expectLater(Locator.chat.respaldar(contrasena: 'cuenta-2026', clave: '123456'), throwsArgumentError);
      await expectLater(Locator.chat.respaldar(contrasena: 'cuenta-2026', clave: '12345678'), throwsArgumentError,
          reason: 'una serie es muy obvia');
      expect(hermano.de('PUT', '/m/chat/backup'), isEmpty);

      await Locator.chat.respaldar(contrasena: 'cuenta-2026', clave: 'vigilia de los jueves');
      expect(cuerpo!['password'], 'cuenta-2026');
      final blob = base64Decode(cuerpo!['blob'] as String);
      expect(ascii.decode(blob.sublist(0, 5)), 'AIENC', reason: 'formato con versión');
      expect(blob[5], 2);
      expect(latin1.decode(blob), isNot(contains('vigilia')), reason: 'ni el texto ni la clave van en claro');
    });

    test('recuperar usa POST con la contraseña, abre con la clave y no trae rutas del teléfono', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [_directo()], mensajes: {c1: _mensajes()});
      String? blob;
      hermano.al('PUT', '/m/chat/backup', (o) {
        blob = (o.data as Map)['blob'] as String;
        return null;
      }, status: 204);
      await Locator.chat.respaldar(contrasena: 'cuenta-2026', clave: 'vigilia de los jueves');

      // Teléfono nuevo: sin mensajes.
      Locator.chat.prepararParaPruebas(yo, chats: [_directo()]);
      Map<String, dynamic>? pedido;
      hermano.al('POST', '/m/chat/backup/descargar', (o) {
        pedido = (o.data as Map).cast<String, dynamic>();
        return {'blob': blob};
      });
      final n = await Locator.chat.restaurar(contrasena: 'cuenta-2026', clave: 'vigilia de los jueves');
      expect(n, 2);
      expect(pedido, {'password': 'cuenta-2026'});
      expect(hermano.de('GET', '/m/chat/backup'), isEmpty, reason: 'la ruta vieja ya no se usa');
      final l = await Locator.chat.mensajes(c1);
      expect(l.first.texto, 'Nos vemos en la vigilia');
      expect(l.last.media!.containsKey('local'), isFalse);

      // Con otra clave no se abre.
      Locator.chat.prepararParaPruebas(yo, chats: [_directo()]);
      await expectLater(
        Locator.chat.restaurar(contrasena: 'cuenta-2026', clave: 'otra clave cualquiera'),
        throwsA(isA<ClaveDeRespaldoIncorrecta>()),
      );
    });

    test('la contraseña equivocada (403) o demasiados intentos (429) llegan como error del servidor', () async {
      Locator.chat.prepararParaPruebas(yo, chats: [_directo()]);
      hermano.falla('POST', '/m/chat/backup/descargar', status: 403, mensaje: 'La contraseña no es correcta.', veces: 1);
      await expectLater(
        Locator.chat.restaurar(contrasena: 'mala', clave: 'vigilia de los jueves'),
        throwsA(isA<MemberApiException>().having((e) => e.status, 'status', 403)),
      );
      hermano.falla('POST', '/m/chat/backup/descargar', status: 429, mensaje: 'Hiciste demasiados intentos. Espera una hora.');
      await expectLater(
        Locator.chat.restaurar(contrasena: 'mala', clave: 'vigilia de los jueves'),
        throwsA(isA<MemberApiException>().having((e) => e.status, 'status', 429)),
      );
    });

    test('una copia de la versión anterior (PIN) se rechaza con un aviso claro', () async {
      final r = Random(7);
      final vieja = base64Encode(List.generate(16 + 12 + 80 + 16, (_) => r.nextInt(256)));
      await expectLater(ChatEngine.descifrarRespaldo(vieja, '123456'), throwsA(isA<RespaldoAntiguo>()));
      expect(const RespaldoAntiguo().toString(), contains('versión anterior'));
    });

    test('si alguien cambia el encabezado (el costo de Argon2id), no se abre', () async {
      final blob = base64Decode(await ChatEngine.cifrarRespaldo({'v': 2, 'chats': {}}, 'vigilia de los jueves'));
      blob[10] = 2; // iteraciones
      await expectLater(
        ChatEngine.descifrarRespaldo(base64Encode(blob), 'vigilia de los jueves'),
        throwsA(isA<ClaveDeRespaldoIncorrecta>()),
      );
    });

    test('reglas de la clave de la copia', () {
      expect(ChatEngine.problemaDeClaveRespaldo('1234567'), isNotNull);
      expect(ChatEngine.problemaDeClaveRespaldo('aaaaaaaa'), isNotNull);
      expect(ChatEngine.problemaDeClaveRespaldo('abcdefgh'), isNotNull);
      expect(ChatEngine.problemaDeClaveRespaldo('password'), isNotNull);
      expect(ChatEngine.problemaDeClaveRespaldo('salmo23x'), isNull, reason: 'letras y números');
      expect(ChatEngine.problemaDeClaveRespaldo('80451937'), isNull, reason: 'solo números, si no son una serie');
      expect(ChatEngine.problemaDeClaveRespaldo('mividaescristo'), isNull, reason: 'solo letras');
    });
  });

  group('Pantalla', () {
    Future<void> abrir(WidgetTester t) async {
      // Teléfono alto: la pantalla entera a la vista, sin desplazarse.
      t.view.physicalSize = const Size(1080, 2640);
      t.view.devicePixelRatio = 2.4;
      addTearDown(t.view.reset);
      Locator.chat.prepararParaPruebas(yo, chats: [_directo()]);
      await t.pumpWidget(envolver(const RespaldoScreen()));
      await t.pump();
    }

    Future<void> escribir(WidgetTester t, {String contrasena = '', String clave = '', String repetir = ''}) async {
      await t.enterText(find.byKey(const ValueKey('respaldo-contrasena')), contrasena);
      await t.enterText(find.byKey(const ValueKey('respaldo-clave')), clave);
      await t.enterText(find.byKey(const ValueKey('respaldo-repetir')), repetir);
    }

    Future<void> tocar(WidgetTester t, String boton) async {
      await t.pump();
      await t.tap(find.text(boton));
      await avanzar(t, const Duration(milliseconds: 400));
    }

    testWidgets('explica que sin la clave la copia no se abre y pide las dos claves', (t) async {
      await abrir(t);
      expect(find.textContaining('Sin esa clave la copia no se puede abrir'), findsOneWidget);
      expect(find.text('Contraseña de tu cuenta'), findsOneWidget);
      expect(find.text('Clave de la copia'), findsOneWidget);
      expect(find.text('Al menos 8 caracteres: letras, números o ambos.'), findsOneWidget);
      expect(find.textContaining('PIN'), findsNothing);
    });

    testWidgets('sin contraseña, con clave corta o si no coinciden, no se manda nada', (t) async {
      await abrir(t);
      await tocar(t, 'Guardar copia ahora');
      expect(find.text('Escribe la contraseña de tu cuenta.'), findsOneWidget);

      await escribir(t, contrasena: 'cuenta-2026', clave: 'corta', repetir: 'corta');
      await tocar(t, 'Guardar copia ahora');
      expect(find.text('La clave de la copia debe tener al menos 8 caracteres.'), findsOneWidget);

      await escribir(t, contrasena: 'cuenta-2026', clave: 'vigilia de los jueves', repetir: 'vigilia de los viernes');
      await tocar(t, 'Guardar copia ahora');
      expect(find.text('Las dos claves de la copia no coinciden.'), findsOneWidget);

      await escribir(t, clave: 'vigilia de los jueves');
      await tocar(t, 'Recuperar mensajes de la copia');
      expect(find.text('Escribe la contraseña de tu cuenta.'), findsOneWidget);
      expect(hermano.pedidos.where((p) => p.path.contains('backup')), isEmpty);
    });

    testWidgets('si la contraseña de la cuenta no es la correcta, lo dice', (t) async {
      await abrir(t);
      hermano.falla('POST', '/m/chat/backup/descargar', status: 403, mensaje: 'Contraseña incorrecta.');
      await escribir(t, contrasena: 'equivocada', clave: 'vigilia de los jueves');
      await tocar(t, 'Recuperar mensajes de la copia');
      await dejarTerminar(t);
      expect(find.text('La contraseña no es correcta.'), findsOneWidget);
      expect((hermano.de('POST', '/m/chat/backup/descargar').single.data as Map)['password'], 'equivocada');
    });

    testWidgets('con demasiados intentos muestra el aviso del servidor', (t) async {
      await abrir(t);
      hermano.falla('POST', '/m/chat/backup/descargar', status: 429, mensaje: 'Hiciste demasiados intentos. Espera una hora.');
      await escribir(t, contrasena: 'otra', clave: 'vigilia de los jueves');
      await tocar(t, 'Recuperar mensajes de la copia');
      await dejarTerminar(t);
      expect(find.text('Hiciste demasiados intentos. Espera una hora.'), findsOneWidget);
    });
  });
}
