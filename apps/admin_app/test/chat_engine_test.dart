// Chat cifrado de punta a punta entre "teléfonos" simulados contra la API
// local. Necesita la API en marcha, el área de miembros en la etapa 4 y una
// invitación personal por teléfono (siete en total), como "correo|código"
// separadas por comas:
//   flutter test test/chat_engine_test.dart --dart-define=AIENC_API_BASE_URL=http://localhost:3001 \
//     --dart-define=INVITACIONES_PRUEBA=ana@prueba.co|XXXX-XXXX-XXXX,beto@prueba.co|YYYY-YYYY-YYYY,...
// Sin las siete invitaciones, las pruebas se saltan.
@Tags(['api'])
library;

import 'dart:io';

import 'package:admin_app/member/chat/chat_engine.dart';
import 'package:admin_app/member/chat/chat_storage.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:flutter_test/flutter_test.dart';

const _invitaciones = String.fromEnvironment('INVITACIONES_PRUEBA');

/// Las invitaciones que quedan por usar, en orden: cada teléfono toma una.
final _pendientes = [
  for (final par in _invitaciones.split(','))
    if (par.contains('|')) (correo: par.split('|').first.trim(), codigo: par.split('|').last.trim()),
];

/// Sin las siete invitaciones no hay con qué registrar los teléfonos.
final _saltar = _pendientes.length < 7 ? 'Necesita la API local e INVITACIONES_PRUEBA (ver arriba).' : null;

class Telefono {
  Telefono(this.nombre, this.api, this.id, this.motor);
  final String nombre;
  final MemberApi api;
  final String id;
  final ChatEngine motor;

  static Future<Telefono> nuevo(String nombre, Directory base) async {
    final api = await MemberApi.create();
    final sufijo = DateTime.now().microsecondsSinceEpoch;
    final inv = _pendientes.removeAt(0);
    final r = await api.post<Map<String, dynamic>>('/m/auth/register', {
      'displayName': nombre,
      'email': inv.correo,
      'password': 'Clave2026segura',
      'adult': true,
      'acceptTerms': true,
      'code': inv.codigo,
    });
    await api.setToken(r['token'] as String);
    final id = (r['member'] as Map)['id'] as String;
    final motor = ChatEngine(
      api,
      abrirAlmacen: (m) => ChatStorage.enCarpeta(
        Directory('${base.path}/$nombre-$sufijo'),
        List.generate(32, (i) => i),
      ),
    );
    await motor.iniciar(id);
    return Telefono(nombre, api, id, motor);
  }
}

Future<void> esperar(bool Function() listo, {int segundos = 15, String que = ''}) async {
  final fin = DateTime.now().add(Duration(seconds: segundos));
  while (DateTime.now().isBefore(fin)) {
    if (listo()) return;
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  fail('No pasó a tiempo: $que');
}

void main() {
  late Directory base;

  setUpAll(() async {
    base = await Directory.systemTemp.createTemp('aienc_chat_');
  });

  tearDownAll(() async {
    await base.delete(recursive: true);
  });

  test('chat directo: llega cifrado, se lee y los chulitos cambian', () async {
    final ana = await Telefono.nuevo('Ana', base);
    final beto = await Telefono.nuevo('Beto', base);
    await esperar(() => ana.motor.conectado && beto.motor.conectado, que: 'conectar');

    final chat = await ana.motor.abrirDirecto(beto.id);
    await ana.motor.enviar(chat, tipo: 'texto', texto: 'Hola Beto, ¿cómo sigue tu mamá?');
    final mio = ana.motor.mensajesCargados(chat).last;
    expect(mio.mio, isTrue);

    await esperar(() => beto.motor.mensajesCargados(chat).any((m) => m.texto == 'Hola Beto, ¿cómo sigue tu mamá?'),
        que: 'que Beto reciba y descifre');
    await esperar(() => mio.estado == EstadoMensaje.entregado, que: 'dos chulitos grises');

    beto.motor.chatAbierto = chat;
    await beto.motor.marcarLeido(chat);
    await esperar(() => mio.estado == EstadoMensaje.leido, que: 'chulitos azules');

    await beto.motor.enviar(chat, tipo: 'texto', texto: 'Mejor, gracias por orar');
    await esperar(() => ana.motor.mensajesCargados(chat).any((m) => m.texto == 'Mejor, gracias por orar'),
        que: 'la respuesta');
    for (var i = 0; i < 5; i++) {
      await ana.motor.enviar(chat, tipo: 'texto', texto: 'a$i');
      await beto.motor.enviar(chat, tipo: 'texto', texto: 'b$i');
    }
    await esperar(() => beto.motor.mensajesCargados(chat).where((m) => m.texto?.startsWith('a') == true).length == 5,
        que: 'varios seguidos');
    await esperar(() => ana.motor.mensajesCargados(chat).where((m) => m.texto?.startsWith('b') == true).length == 5,
        que: 'varios de vuelta');
    expect(beto.motor.mensajesCargados(chat).where((m) => m.tipo == 'error'), isEmpty);

    // El mismo número de seguridad en los dos teléfonos.
    final n1 = await ana.motor.numeroDeSeguridadCon(beto.id);
    final n2 = await beto.motor.numeroDeSeguridadCon(ana.id);
    expect(n1, isNotNull);
    expect(n1, n2);
    ana.motor.detener();
    beto.motor.detener();
  }, skip: _saltar, timeout: const Timeout(Duration(minutes: 3)));

  test('si los dos escriben por primera vez al mismo tiempo, igual se entienden', () async {
    final dani = await Telefono.nuevo('Dani', base);
    final eva = await Telefono.nuevo('Eva', base);
    await esperar(() => dani.motor.conectado && eva.motor.conectado, que: 'conectar');
    final chat = await dani.motor.abrirDirecto(eva.id);
    await eva.motor.cargarChats();
    await Future.wait([
      dani.motor.enviar(chat, tipo: 'texto', texto: 'de Dani'),
      eva.motor.enviar(chat, tipo: 'texto', texto: 'de Eva'),
    ]);
    await esperar(() => eva.motor.mensajesCargados(chat).any((m) => m.texto == 'de Dani'), que: 'Eva recibe');
    await esperar(() => dani.motor.mensajesCargados(chat).any((m) => m.texto == 'de Eva'), que: 'Dani recibe');
    await dani.motor.enviar(chat, tipo: 'texto', texto: 'segundo de Dani');
    await eva.motor.enviar(chat, tipo: 'texto', texto: 'segundo de Eva');
    await esperar(() => eva.motor.mensajesCargados(chat).any((m) => m.texto == 'segundo de Dani'), que: 'después');
    await esperar(() => dani.motor.mensajesCargados(chat).any((m) => m.texto == 'segundo de Eva'), que: 'después 2');
    expect(dani.motor.mensajesCargados(chat).where((m) => m.tipo == 'error'), isEmpty);
    expect(eva.motor.mensajesCargados(chat).where((m) => m.tipo == 'error'), isEmpty);
    dani.motor.detener();
    eva.motor.detener();
  }, skip: _saltar, timeout: const Timeout(Duration(minutes: 3)));

  test('grupo de tres, mensajes desconectado y respaldo con PIN', () async {
    final fer = await Telefono.nuevo('Fer', base);
    final gabi = await Telefono.nuevo('Gabi', base);
    final hugo = await Telefono.nuevo('Hugo', base);
    await esperar(() => fer.motor.conectado && gabi.motor.conectado && hugo.motor.conectado, que: 'conectar');

    final g = await fer.motor.crearGrupo('Alabanza', [gabi.id, hugo.id]);
    await fer.motor.enviar(g, tipo: 'texto', texto: 'Ensayo el sábado');
    await esperar(() => gabi.motor.mensajesCargados(g).any((m) => m.texto == 'Ensayo el sábado'), que: 'Gabi');
    await esperar(() => hugo.motor.mensajesCargados(g).any((m) => m.texto == 'Ensayo el sábado'), que: 'Hugo');
    final mio = fer.motor.mensajesCargados(g).last;
    await esperar(() => mio.estado == EstadoMensaje.entregado, que: 'entregado a todos');

    // Hugo se desconecta; lo que llega mientras tanto lo recibe al volver.
    hugo.motor.detener();
    await gabi.motor.enviar(g, tipo: 'texto', texto: 'Yo llevo la guitarra');
    await esperar(() => fer.motor.mensajesCargados(g).any((m) => m.texto == 'Yo llevo la guitarra'), que: 'Fer');
    final motorHugo2 = ChatEngine(hugo.api, abrirAlmacen: hugo.motor.abrirAlmacen);
    await motorHugo2.iniciar(hugo.id);
    await esperar(() => motorHugo2.mensajesCargados(g).any((m) => m.texto == 'Yo llevo la guitarra'),
        que: 'Hugo al reconectar');

    // Respaldo con la contraseña de la cuenta y una clave propia: sale, y con
    // otra clave (o sin la contraseña correcta) no se abre.
    await fer.motor.respaldar(contrasena: 'Clave2026segura', clave: 'monte-sion-48');
    await expectLater(
      fer.motor.restaurar(contrasena: 'Clave2026segura', clave: 'otra-clave-99'),
      throwsA(anything),
    );
    await expectLater(
      fer.motor.restaurar(contrasena: 'NoEsLaClave1', clave: 'monte-sion-48'),
      throwsA(anything),
    );
    expect(await fer.motor.restaurar(contrasena: 'Clave2026segura', clave: 'monte-sion-48'), 0);

    fer.motor.detener();
    gabi.motor.detener();
    motorHugo2.detener();
  }, skip: _saltar, timeout: const Timeout(Duration(minutes: 4)));
}
