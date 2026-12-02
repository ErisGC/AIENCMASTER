import 'dart:convert';
import 'dart:typed_data';

import 'package:admin_app/member/chat/e2e.dart';
import 'package:flutter_test/flutter_test.dart';

/// Dos dispositivos de prueba: Ana (escribe primero) y Beto (recibe).
class _Dispositivo {
  _Dispositivo(this.id, this.identidad, this.spk, this.spkFirma, this.opks);
  final String id;
  final Identidad identidad;
  final ParDh spk;
  final Uint8List spkFirma;
  final Map<int, ParDh> opks;

  static Future<_Dispositivo> nuevo(String id) async {
    final ident = await Identidad.nueva();
    final spk = await ParDh.nuevo();
    final firma = await ident.firmar(spk.publica);
    return _Dispositivo(id, ident, spk, firma, {7: await ParDh.nuevo()});
  }

  PaqueteDePreclaves paquete({bool conOpk = true}) => PaqueteDePreclaves(
        deviceId: id,
        identidadDh: identidad.dh.publica,
        identidadFirma: identidad.firmaPublica,
        spkId: 1,
        spk: spk.publica,
        spkFirma: spkFirma,
        opkId: conOpk ? 7 : null,
        opk: conOpk ? opks[7]!.publica : null,
      );
}

Future<String> _abrir(SesionRatchet s, Sobre sobre) async =>
    utf8.decode(await s.descifrar(sobre.h, sobre.c));

Future<Sobre> _cerrar(SesionRatchet s, String texto) async {
  final (h, c) = await s.cifrar(utf8.encode(texto));
  return Sobre(h: h, c: c);
}

void main() {
  late _Dispositivo ana;
  late _Dispositivo beto;
  late SesionRatchet sa;
  late SesionRatchet sb;

  Future<void> conversar({bool conOpk = true}) async {
    ana = await _Dispositivo.nuevo('ana');
    beto = await _Dispositivo.nuevo('beto');
    final (s, x) = await X3dh.iniciar(ana.identidad, beto.paquete(conOpk: conOpk));
    sa = s;
    final primero = await _cerrar(sa, 'Hola Beto');
    final viaje = Sobre(x3dh: x, h: primero.h, c: primero.c);
    // Por el servidor: texto plano de ida y vuelta.
    final recibido = Sobre.decodificar(viaje.codificar());
    sb = await X3dh.responder(
      beto.identidad,
      beto.spk,
      recibido.x3dh!.opkId == null ? null : beto.opks[recibido.x3dh!.opkId],
      recibido.x3dh!,
    );
    expect(await _abrir(sb, recibido), 'Hola Beto');
  }

  test('X3DH con y sin preclave de un solo uso, y respuesta', () async {
    await conversar();
    expect(await _abrir(sa, await _cerrar(sb, 'Hola Ana')), 'Hola Ana');
    await conversar(conOpk: false);
    expect(await _abrir(sa, await _cerrar(sb, 'Sin preclave también')), 'Sin preclave también');
  });

  test('muchos mensajes en los dos sentidos, con cambios de turno', () async {
    await conversar();
    for (var ronda = 0; ronda < 5; ronda++) {
      for (var i = 0; i < 3; i++) {
        expect(await _abrir(sb, await _cerrar(sa, 'a$ronda$i')), 'a$ronda$i');
      }
      for (var i = 0; i < 2; i++) {
        expect(await _abrir(sa, await _cerrar(sb, 'b$ronda$i')), 'b$ronda$i');
      }
    }
  });

  test('mensajes que llegan en desorden', () async {
    await conversar();
    final m1 = await _cerrar(sa, 'uno');
    final m2 = await _cerrar(sa, 'dos');
    final m3 = await _cerrar(sa, 'tres');
    expect(await _abrir(sb, m3), 'tres');
    expect(await _abrir(sb, m1), 'uno');
    // Beto responde en medio y luego llega el que faltaba.
    expect(await _abrir(sa, await _cerrar(sb, 'ok')), 'ok');
    expect(await _abrir(sb, m2), 'dos');
  });

  test('un mensaje alterado no se abre y no daña la sesión', () async {
    await conversar();
    final m = await _cerrar(sa, 'importante');
    final roto = Sobre(h: m.h, c: Uint8List.fromList([...m.c]..[3] ^= 0x01));
    await expectLater(_abrir(sb, roto), throwsA(anything));
    expect(await _abrir(sb, m), 'importante');
  });

  test('un mensaje repetido no se puede volver a abrir', () async {
    await conversar();
    final m = await _cerrar(sa, 'una vez');
    expect(await _abrir(sb, m), 'una vez');
    await expectLater(_abrir(sb, m), throwsA(anything));
  });

  test('si la clave prefirmada no está firmada por la identidad, no se abre la sesión', () async {
    ana = await _Dispositivo.nuevo('ana');
    beto = await _Dispositivo.nuevo('beto');
    final otro = await Identidad.nueva();
    final falsa = PaqueteDePreclaves(
      deviceId: 'beto',
      identidadDh: beto.identidad.dh.publica,
      identidadFirma: otro.firmaPublica,
      spkId: 1,
      spk: beto.spk.publica,
      spkFirma: beto.spkFirma,
    );
    await expectLater(X3dh.iniciar(ana.identidad, falsa), throwsStateError);
  });

  test('la sesión sobrevive a guardarse y leerse', () async {
    await conversar();
    final guardada = SesionRatchet.fromJson(jsonDecode(jsonEncode(sb.toJson())) as Map<String, dynamic>);
    expect(await _abrir(guardada, await _cerrar(sa, 'tras reiniciar')), 'tras reiniciar');
    final identidad = Identidad.fromJson(jsonDecode(jsonEncode(ana.identidad.toJson())) as Map<String, dynamic>);
    expect(identidad.dh.publica, ana.identidad.dh.publica);
  });

  test('el contexto (chat, id, autor, teléfono) queda autenticado', () async {
    await conversar();
    final ctx = contextoDeMensaje(chatId: 'c1', mensajeId: 'm1', autorId: 'ana', dispositivoId: 'd1');
    final (h, c) = await sa.cifrar(utf8.encode('en c1'), contexto: ctx);
    // Otro chat, otro id, otro autor u otro teléfono: no se abre, y la sesión no cambia.
    for (final otro in [
      contextoDeMensaje(chatId: 'g1', mensajeId: 'm1', autorId: 'ana', dispositivoId: 'd1'),
      contextoDeMensaje(chatId: 'c1', mensajeId: 'm2', autorId: 'ana', dispositivoId: 'd1'),
      contextoDeMensaje(chatId: 'c1', mensajeId: 'm1', autorId: 'carla', dispositivoId: 'd1'),
      contextoDeMensaje(chatId: 'c1', mensajeId: 'm1', autorId: 'ana', dispositivoId: 'd9'),
      const <int>[],
    ]) {
      await expectLater(sb.descifrar(h, c, contexto: otro), throwsA(anything));
    }
    expect(utf8.decode(await sb.descifrar(h, c, contexto: ctx)), 'en c1');
    // Los campos no se pueden correr de uno a otro.
    expect(
      contextoDeMensaje(chatId: 'ab', mensajeId: 'c', autorId: 'x', dispositivoId: 'y'),
      isNot(contextoDeMensaje(chatId: 'a', mensajeId: 'bc', autorId: 'x', dispositivoId: 'y')),
    );
  });

  test('un mensaje falso no gasta la clave guardada de uno que llegó en desorden', () async {
    await conversar();
    final m1 = await _cerrar(sa, 'uno');
    final m2 = await _cerrar(sa, 'dos');
    expect(await _abrir(sb, m2), 'dos');
    expect(sb.saltadas, hasLength(1));
    final falso = Sobre(h: m1.h, c: Uint8List.fromList([...m1.c]..[0] ^= 0x01));
    await expectLater(_abrir(sb, falso), throwsA(anything));
    expect(sb.saltadas, hasLength(1), reason: 'la clave sigue ahí');
    expect(await _abrir(sb, m1), 'uno');
    expect(sb.saltadas, isEmpty);
  });

  test('número de seguridad con todos los teléfonos', () async {
    final a1 = (await Identidad.nueva()).dh.publica;
    final a2 = (await Identidad.nueva()).dh.publica;
    final b1 = (await Identidad.nueva()).dh.publica;
    final soloUno = await numeroDeSeguridadDeTodos(miId: 'a', misIdentidades: [a1], suId: 'b', susIdentidades: [b1]);
    expect(soloUno, await numeroDeSeguridad(miId: 'a', miIdentidad: a1, suId: 'b', suIdentidad: b1));
    final dos = await numeroDeSeguridadDeTodos(miId: 'a', misIdentidades: [a1, a2], suId: 'b', susIdentidades: [b1]);
    expect(dos, isNot(soloUno), reason: 'un teléfono de más cambia el número');
    // El orden no importa y los dos teléfonos ven lo mismo.
    expect(await numeroDeSeguridadDeTodos(miId: 'b', misIdentidades: [b1], suId: 'a', susIdentidades: [a2, a1]), dos);
  });

  test('archivos cifrados y número de seguridad', () async {
    final datos = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final c = await cifrarArchivo(datos);
    expect(c.datos, isNot(equals(datos)));
    expect(await descifrarArchivo(c.datos, clave: c.clave, nonce: c.nonce, sha: c.sha), datos);
    final alterado = Uint8List.fromList([...c.datos]..[10] ^= 1);
    await expectLater(descifrarArchivo(alterado, clave: c.clave, nonce: c.nonce, sha: c.sha), throwsStateError);

    final a = await Identidad.nueva();
    final b = await Identidad.nueva();
    final n1 = await numeroDeSeguridad(miId: 'a', miIdentidad: a.dh.publica, suId: 'b', suIdentidad: b.dh.publica);
    final n2 = await numeroDeSeguridad(miId: 'b', miIdentidad: b.dh.publica, suId: 'a', suIdentidad: a.dh.publica);
    expect(n1, n2);
    expect(n1.replaceAll(' ', '').length, 60);
  });
}
