// Seguridad del chat cifrado entre teléfonos simulados (S12, S36, S37, S65):
// el servidor no puede mover un mensaje de chat, cambiarle el autor ni el id,
// ni repetir un mensaje inicial; la clave prefirmada se renueva; un teléfono
// nuevo de alguien se avisa en sus chats; y lo que manda otra persona no
// puede hacerse pasar por un aviso del sistema ni apuntar a archivos del
// teléfono o a direcciones ajenas.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:admin_app/member/chat/chat_engine.dart';
import 'package:admin_app/member/chat/e2e.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'servidor_chat.dart';

const ana = '11111111-1111-4111-8111-111111111111';
const beto = '22222222-2222-4222-8222-222222222222';
const carla = '33333333-3333-4333-8333-333333333333';

const _tiempo = Timeout(Duration(minutes: 3));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory base;
  late ServidorChat s;
  late Telefono a;
  late Telefono b;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    base = await Directory.systemTemp.createTemp('aienc_seguridad_chat_');
    s = ServidorChat()
      ..nombres.addAll({ana: 'Ana Pérez', beto: 'Beto Ruiz', carla: 'Carla Díaz'})
      ..chat('c1', [ana, beto])
      ..chat('g1', [ana, beto, carla]);
    a = await Telefono.nuevo(s, ana, 'tok-ana', base);
    b = await Telefono.nuevo(s, beto, 'tok-beto', base);
  });

  tearDown(() async {
    a.motor.detener();
    b.motor.detener();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    try {
      await base.delete(recursive: true);
    } catch (_) {}
  });

  Future<MensajeLocal?> recibido(Telefono t, String chatId, String id) async =>
      (await t.motor.mensajes(chatId)).where((m) => m.id == id).firstOrNull;

  group('S37: el mensaje va atado a su chat, su id y su autor', () {
    test('un mensaje normal llega y se lee', () async {
      final id = await a.escribir(s, 'c1', 'Hola Beto');
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, id));
      final m = await recibido(b, 'c1', id);
      expect(m!.tipo, 'texto');
      expect(m.texto, 'Hola Beto');
      expect(m.autorId, ana);
    }, timeout: _tiempo);

    test('movido a otro chat por el servidor: no se abre, y el verdadero sigue sirviendo', () async {
      final id = await a.escribir(s, 'c1', 'Sí, de acuerdo');
      final movido = sobreDe(s, b.dispositivo, id)..['chatId'] = 'g1';
      await b.motor.recibirParaPruebas(movido);
      final enGrupo = await recibido(b, 'g1', id);
      expect(enGrupo!.tipo, 'error');
      expect(enGrupo.texto, 'No se pudo descifrar este mensaje.');

      // El estado del cifrado no cambió: el sobre verdadero se abre.
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, id));
      expect((await recibido(b, 'c1', id))!.texto, 'Sí, de acuerdo');
    }, timeout: _tiempo);

    test('con otro autor (mismo teléfono de Ana) no se abre', () async {
      final primero = await a.escribir(s, 'c1', 'Primero');
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, primero));
      final id = await a.escribir(s, 'c1', 'Esto lo escribí yo');
      final falso = sobreDe(s, b.dispositivo, id)..['senderId'] = carla;
      await b.motor.recibirParaPruebas(falso);
      final m = await recibido(b, 'c1', id);
      expect(m!.tipo, 'error');
      expect(m.autorId, carla, reason: 'se ve el aviso, nunca el texto atribuido a Carla');
      expect(m.texto, isNot(contains('Esto lo escribí yo')));
    }, timeout: _tiempo);

    test('el primer mensaje con otro autor tampoco se abre (y no deja sesión a nombre de nadie)', () async {
      final id = await a.escribir(s, 'c1', 'Hola');
      final falso = sobreDe(s, b.dispositivo, id)..['senderId'] = carla;
      await b.motor.recibirParaPruebas(falso);
      expect((await recibido(b, 'c1', id))!.tipo, 'error');
      expect(b.motor.sesionParaPruebas(a.dispositivo), isNull);
    }, timeout: _tiempo);

    test('repetido con otro id de mensaje no se abre', () async {
      final id = await a.escribir(s, 'c1', 'Una sola vez');
      final sobre = sobreDe(s, b.dispositivo, id);
      await b.motor.recibirParaPruebas(sobre);
      const otroId = '9b2d3c4e-5f60-4a7b-8c9d-0e1f2a3b4c5d';
      await b.motor.recibirParaPruebas(Map.of(sobre)..['messageId'] = otroId);
      expect((await recibido(b, 'c1', otroId))!.tipo, 'error');
    }, timeout: _tiempo);

    test('un sobre alterado se rechaza, no gasta la clave y el verdadero reemplaza el aviso', () async {
      final primero = await a.escribir(s, 'c1', 'Hola');
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, primero));
      // Dos mensajes: el segundo llega primero, así la clave del primero
      // queda guardada como "saltada".
      final id = await a.escribir(s, 'c1', 'Importante');
      final despues = await a.escribir(s, 'c1', 'Después');
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, despues));
      final sobre = sobreDe(s, b.dispositivo, id);
      final j = jsonDecode(sobre['ciphertext'] as String) as Map<String, dynamic>;
      final c = base64Decode(j['c'] as String)..[2] ^= 0x01;
      final alterado = Map.of(sobre)..['ciphertext'] = jsonEncode({...j, 'c': base64Encode(c)});
      await b.motor.recibirParaPruebas(alterado);
      expect((await recibido(b, 'c1', id))!.tipo, 'error');
      await b.motor.recibirParaPruebas(sobre);
      final m = await recibido(b, 'c1', id);
      expect(m!.tipo, 'texto', reason: 'la clave saltada no se gastó con el falso');
      expect(m.texto, 'Importante');
    }, timeout: _tiempo);
  });

  group('S65: mensajes iniciales repetidos y clave prefirmada', () {
    test('un mensaje inicial sin preclave repetido por el servidor no rehace la sesión', () async {
      s.sinPreclaves = true;
      final m1 = await a.escribir(s, 'c1', 'Primero');
      final sobre1 = sobreDe(s, b.dispositivo, m1);
      await b.motor.recibirParaPruebas(sobre1);
      final ek1 = b64(Sobre.decodificar(sobre1['ciphertext'] as String).x3dh!.efimera);

      // Ana pierde su sesión y abre otra (otro mensaje inicial).
      a.motor.olvidarSesionParaPruebas(b.dispositivo);
      final m2 = await a.escribir(s, 'c1', 'Segundo');
      final sobre2 = sobreDe(s, b.dispositivo, m2);
      await b.motor.recibirParaPruebas(sobre2);
      final ek2 = b64(Sobre.decodificar(sobre2['ciphertext'] as String).x3dh!.efimera);
      expect(ek2, isNot(ek1));
      expect(b.motor.sesionParaPruebas(a.dispositivo)!['ek'], ek2);

      // El servidor repite el primero: se rechaza y la sesión sigue siendo la nueva.
      await b.motor.recibirParaPruebas(sobre1);
      expect(b.motor.sesionParaPruebas(a.dispositivo)!['ek'], ek2, reason: 'la sesión viva no se reemplaza');
      final m3 = await a.escribir(s, 'c1', 'Tercero');
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, m3));
      expect((await recibido(b, 'c1', m3))!.texto, 'Tercero');
    }, timeout: _tiempo);

    test('la clave prefirmada se cambia cada semana; la anterior sirve un tiempo y luego no', () async {
      // Ana toma el paquete de Beto (clave prefirmada 1) antes del cambio.
      await a.escribir(s, 'c1', 'Hola');
      expect(b.motor.clavesPrefirmadasVigentes, [1]);
      final ahora = DateTime.now();
      expect(await b.motor.rotarSiToca(ahora: ahora), isFalse, reason: 'todavía no toca');
      b.motor.fecharClavePrefirmada(ahora.subtract(const Duration(days: 8)));
      expect(await b.motor.rotarSiToca(ahora: ahora), isTrue);
      expect(b.motor.clavesPrefirmadasVigentes, [2, 1]);

      // Un mensaje inicial hecho con la clave 1 todavía se abre.
      final m1 = (s.bandejas[b.dispositivo]!).last;
      expect(Sobre.decodificar(m1['ciphertext'] as String).x3dh!.spkId, 1);
      await b.motor.recibirParaPruebas(m1);
      expect((await recibido(b, 'c1', m1['messageId'] as String))!.texto, 'Hola');

      // Pasado el tiempo de gracia, la 1 se olvida.
      expect(await b.motor.rotarSiToca(ahora: ahora.add(const Duration(days: 40))), isTrue);
      expect(b.motor.clavesPrefirmadasVigentes, isNot(contains(1)));
      a.motor.olvidarSesionParaPruebas(b.dispositivo);
      final tarde = await a.escribir(s, 'c1', 'Con la clave vieja');
      final sobre = sobreDe(s, b.dispositivo, tarde);
      expect(Sobre.decodificar(sobre['ciphertext'] as String).x3dh!.spkId, 1, reason: 'el servidor aún tenía la vieja');
      await b.motor.recibirParaPruebas(sobre);
      expect((await recibido(b, 'c1', tarde))!.tipo, 'error');
    }, timeout: _tiempo);
  });

  group('S12: teléfono nuevo de alguien', () {
    test('la primera vez no avisa; un teléfono nuevo de Ana avisa en sus chats y en su propia cuenta', () async {
      final m1 = await b.escribir(s, 'c1', 'Hola Ana');
      expect((await b.motor.mensajes('c1')).where((m) => m.tipo == 'sistema'), isEmpty, reason: 'primer contacto: se confía');
      await a.motor.recibirParaPruebas(sobreDe(s, a.dispositivo, m1));
      final antes = await b.motor.numeroDeSeguridadCon(ana);

      // Alguien entra como Ana en otro teléfono (después de que se registró el suyo).
      s.fechaDelSiguiente = DateTime.now().add(const Duration(minutes: 10));
      final a2 = await Telefono.nuevo(s, ana, 'tok-ana-2', base);
      addTearDown(a2.motor.detener);

      // Beto le escribe: el servidor dice que la lista cambió y aparece el aviso.
      await b.escribir(s, 'c1', '¿Me lees?');
      await esperarQue(() async => (await b.motor.mensajes('g1')).any((m) => m.tipo == 'sistema'), que: 'el aviso');
      final avisos = (await b.motor.mensajes('c1')).where((m) => m.tipo == 'sistema').toList();
      expect(avisos, hasLength(1));
      expect(avisos.single.texto, 'Cambió el código de seguridad de Ana Pérez. Toca para verificar.');
      expect(avisos.single.aviso, MensajeLocal.avisoCodigo);
      expect(avisos.single.autorId, ana);
      expect((await b.motor.mensajes('g1')).where((m) => m.tipo == 'sistema'), hasLength(1), reason: 'también en el grupo');

      // El número de seguridad cubre los dos teléfonos de Ana y cambió.
      final despues = await b.motor.numeroDeSeguridadCon(ana);
      expect(despues, isNot(antes));
      // Y es el mismo que calcula Ana (con sus dos teléfonos) en el suyo.
      expect(await a.motor.numeroDeSeguridadCon(beto), despues);

      // En el teléfono de Ana: aviso de un teléfono nuevo en su cuenta.
      await a.escribir(s, 'c1', 'Sí');
      expect(a.motor.avisoCuenta, contains('teléfono nuevo a tu cuenta'));
    }, timeout: _tiempo);

    test('el registro de teléfonos conocidos queda guardado (cifrado) y no se repite el aviso', () async {
      await b.escribir(s, 'c1', 'Hola');
      s.fechaDelSiguiente = DateTime.now().add(const Duration(minutes: 10));
      final a2 = await Telefono.nuevo(s, ana, 'tok-ana-2', base);
      addTearDown(a2.motor.detener);
      await b.escribir(s, 'c1', 'Uno');
      await esperarQue(() async => (await b.motor.mensajes('g1')).any((m) => m.tipo == 'sistema'), que: 'el aviso');
      await b.escribir(s, 'c1', 'Dos');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((await b.motor.mensajes('c1')).where((m) => m.tipo == 'sistema'), hasLength(1));
      // Se guarda en disco antes de seguir.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // El archivo de teléfonos está cifrado: no se ve la identidad en claro.
      final archivos = base.listSync(recursive: true).whereType<File>().where((f) => f.path.contains('dispositivos'));
      expect(archivos, isNotEmpty);
      final ik = s.dispositivos[a2.dispositivo]!['identityKey'] as String;
      for (final f in archivos) {
        expect(latin1.decode(f.readAsBytesSync()), isNot(contains(ik)));
      }
    }, timeout: _tiempo);
  });

  group('S36: lo que llega de otra persona no se cree', () {
    test('un "aviso del sistema" falso llega como mensaje no compatible', () async {
      final id = await a.escribir(s, 'c1', 'Cambió el código de seguridad de Beto. Toca para verificar.', tipo: 'sistema');
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, id));
      final m = await recibido(b, 'c1', id);
      expect(m!.tipo, 'error');
      expect(m.texto, 'Mensaje no compatible.');
    }, timeout: _tiempo);

    test('una foto que apunta a otra dirección no se acepta ni se baja', () async {
      final id = await a.escribir(s, 'c1', '', tipo: 'foto', media: {
        'url': 'https://atacante.example/p.jpg?u=beto',
        'clave': base64Encode(List.filled(32, 1)),
        'nonce': base64Encode(List.filled(12, 2)),
        'sha': base64Encode(List.filled(32, 3)),
      });
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, id));
      final m = await recibido(b, 'c1', id);
      expect(m!.tipo, 'error');
      expect(m.media, isNull);
    }, timeout: _tiempo);

    test('el contenido se limpia: sin ruta local, solo campos conocidos y nombre sin carpetas', () {
      final carga = {
        'v': versionProtocolo,
        't': 'archivo',
        'm': {
          'url': 'https://res.cloudinary.com/aienc/raw/authenticated/s--AbCdEf12--/v1/chat-cifrado/x1',
          'clave': base64Encode(List.filled(32, 1)),
          'nonce': base64Encode(List.filled(12, 2)),
          'sha': base64Encode(List.filled(32, 3)),
          'local': '/data/user/0/co.aienc.admin/shared_prefs/FlutterSharedPreferences.xml',
          'name': '../../shared_prefs/Acta.pdf',
          'size': 1200,
          'otro': 'x',
        },
      };
      final m = ChatEngine.mensajeRecibido(
        id: 'm1', chatId: 'c1', autorId: ana, mio: false, creado: DateTime.now(), carga: carga,
      );
      expect(m.tipo, 'archivo');
      expect(m.media!.containsKey('local'), isFalse);
      expect(m.media!.containsKey('otro'), isFalse);
      expect(m.media!['name'], 'Acta.pdf');
      expect(m.media!['size'], 1200);

      // Versión vieja del protocolo, tipo desconocido o adjunto incompleto: error.
      MensajeLocal con(Map<String, dynamic> x) => ChatEngine.mensajeRecibido(
            id: 'm1', chatId: 'c1', autorId: ana, mio: false, creado: DateTime.now(), carga: x,
          );
      expect(con({...carga, 'v': 1}).tipo, 'error');
      expect(con({...carga, 't': 'sistema'}).tipo, 'error');
      expect(con({...carga, 'm': {...(carga['m'] as Map), 'sha': null}}).tipo, 'error');
      expect(con({...carga, 'm': {...(carga['m'] as Map), 'url': 'http://192.168.1.1/x'}}).tipo, 'error');
      expect(ChatEngine.nombreSeguro(r'..\..\x<y>.pdf'), 'xy.pdf');
      expect(ChatEngine.nombreSeguro('...'), 'Documento');
    });

    test('ids raros (con barras o puntos) no se guardan en el teléfono', () async {
      final id = await a.escribir(s, 'c1', 'Hola');
      final sobre = sobreDe(s, b.dispositivo, id)..['chatId'] = '../../llaves';
      await b.motor.recibirParaPruebas(sobre);
      expect(b.motor.mensajesCargados('../../llaves'), isEmpty);
    }, timeout: _tiempo);

    test('una ruta local en un mensaje ajeno no se lee; en uno propio sí', () async {
      final f = File('${base.path}${Platform.pathSeparator}secreto.txt')..writeAsStringSync('secreto');
      final ajeno = MensajeLocal(
        id: 'r1', chatId: 'c1', autorId: ana, mio: false, tipo: 'archivo',
        media: {'local': f.path, 'name': 'Acta.pdf'}, creado: DateTime.now(),
      );
      await expectLater(b.motor.archivo(ajeno), throwsStateError);
      expect(await b.motor.archivoEnTelefono(ajeno), isFalse);
      final propio = MensajeLocal(
        id: 'p1', chatId: 'c1', autorId: beto, mio: true, tipo: 'archivo',
        media: {'local': f.path, 'name': 'Acta.pdf'}, creado: DateTime.now(),
      );
      expect(utf8.decode(await b.motor.archivo(propio)), 'secreto');
    }, timeout: _tiempo);

    test('una dirección ajena no se pide nunca', () async {
      final pedidos = _Registro();
      b.api.dioArchivos.httpClientAdapter = pedidos;
      final m = MensajeLocal(
        id: 'r2', chatId: 'c1', autorId: ana, mio: false, tipo: 'foto',
        media: {
          'url': 'http://192.168.1.1/admin',
          'clave': base64Encode(List.filled(32, 1)),
          'nonce': base64Encode(List.filled(12, 2)),
          'sha': base64Encode(List.filled(32, 3)),
        },
        creado: DateTime.now(),
      );
      await expectLater(b.motor.archivo(m), throwsStateError);
      await expectLater(b.api.bytes('https://atacante.example/x'), throwsStateError);
      expect(pedidos.urls, isEmpty);
    });
  });

  group('S36: descarga de adjuntos', () {
    const url = 'https://res.cloudinary.com/aienc/raw/authenticated/s--AbCdEf12--/v1/chat-cifrado/x1';

    test('solo la nube de la AIENC, por https y en la carpeta del chat', () {
      expect(urlOk(url), isTrue);
      expect(urlOk('https://res.cloudinary.com/aienc/raw/upload/v17/chat-cifrado/x1.bin'), isTrue);
      expect(urlOk('http://res.cloudinary.com/aienc/raw/upload/chat-cifrado/x1'), isFalse);
      expect(urlOk('https://res.cloudinary.com.atacante.example/aienc/raw/upload/chat-cifrado/x1'), isFalse);
      expect(urlOk('https://res.cloudinary.com/aienc/raw/upload/otra-carpeta/x1'), isFalse);
      expect(urlOk('https://res.cloudinary.com/aienc/raw/upload/chat-cifrado/x1?u=beto'), isFalse);
      expect(urlOk('https://res.cloudinary.com/aienc/raw/fetch/chat-cifrado/x1'), isFalse);
      expect(urlOk('https://usuario@res.cloudinary.com/aienc/raw/upload/chat-cifrado/x1'), isFalse);
      expect(urlOk('https://res.cloudinary.com/aienc/raw/upload/chat-cifrado/..%2F..%2Fx'), isFalse);
    });

    test('no sigue redirecciones, corta lo que pesa de más y no manda el token', () async {
      final r = _Registro();
      b.api.dioArchivos.httpClientAdapter = r;

      r.respuesta = (_) => ResponseBody.fromBytes([1, 2, 3], 200);
      expect(await b.api.bytes(url), [1, 2, 3]);
      expect(r.encabezados.last['Authorization'], isNull, reason: 'la nube no recibe el token de la sesión');

      r.respuesta = (_) => ResponseBody.fromString('', 302, headers: {
            'location': ['https://atacante.example/x'],
          });
      await expectLater(b.api.bytes(url), throwsStateError);
      expect(r.urls.where((u) => u.contains('atacante')), isEmpty);

      r.respuesta = (_) => ResponseBody.fromBytes(Uint8List(10), 200, headers: {
            Headers.contentLengthHeader: ['${30 * 1024 * 1024}'],
          });
      await expectLater(b.api.bytes(url), throwsStateError);

      r.respuesta = (_) => ResponseBody(Stream.fromIterable(List.generate(5, (_) => Uint8List(1000))), 200);
      await expectLater(b.api.bytes(url, maxBytes: 3000), throwsStateError);
    });
  });

  group('S60: una foto o nota de voz enviada no se queda sin cifrar', () {
    test('al subirla se borra la copia temporal y se sigue viendo desde la copia cifrada', () async {
      final nota = File('${base.path}${Platform.pathSeparator}nota_123.m4a')..writeAsBytesSync(List.generate(4000, (i) => i % 251));
      final id = await a.escribir(s, 'c1', '', tipo: 'audio', media: {'local': nota.path, 'name': 'nota.m4a', 'duracion': 1500});
      expect(nota.existsSync(), isFalse, reason: 'el audio en claro se borró');
      final m = (await a.motor.mensajes('c1')).firstWhere((x) => x.id == id);
      expect(m.estado, isNot(EstadoMensaje.fallido));
      expect(m.media!.containsKey('local'), isFalse);
      expect(await a.motor.archivoEnTelefono(m), isTrue, reason: 'queda la copia cifrada');
      expect(await a.motor.archivo(m), List.generate(4000, (i) => i % 251));
      // Y Beto la recibe con una dirección válida.
      await b.motor.recibirParaPruebas(sobreDe(s, b.dispositivo, id));
      expect((await recibido(b, 'c1', id))!.tipo, 'audio');
    }, timeout: _tiempo);
  });
}

bool urlOk(String u) => MemberApi.urlDeArchivoPermitida(u);

/// Espera (con tiempo real) a que se cumpla [listo].
Future<void> esperarQue(Future<bool> Function() listo, {String que = ''}) async {
  final fin = DateTime.now().add(const Duration(seconds: 10));
  while (!await listo()) {
    if (DateTime.now().isAfter(fin)) fail('No pasó a tiempo: $que');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Registra lo que se pide a la nube y responde lo que se le diga.
class _Registro implements HttpClientAdapter {
  final urls = <String>[];
  final encabezados = <Map<String, dynamic>>[];
  ResponseBody Function(RequestOptions o) respuesta = (_) => ResponseBody.fromBytes(const [], 404);

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? cuerpo, Future<void>? cancelar) async {
    urls.add(o.uri.toString());
    encabezados.add(Map.of(o.headers));
    return respuesta(o);
  }

  @override
  void close({bool force = false}) {}
}
