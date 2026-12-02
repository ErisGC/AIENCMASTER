// Servidor de chat falso para probar el cifrado de punta a punta entre varios
// "teléfonos" sin la API real: registra teléfonos y sus llaves, entrega los
// paquetes de preclaves (con la fecha de registro de cada teléfono), guarda
// los sobres de cada mensaje y responde 409 si un envío no cubre todos los
// teléfonos del chat, como la API.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:admin_app/member/chat/chat_engine.dart';
import 'package:admin_app/member/chat/chat_storage.dart';
import 'package:admin_app/member/member_api.dart';
import 'package:dio/dio.dart';

class ServidorChat implements HttpClientAdapter {
  /// token → id del hermano.
  final Map<String, String> tokens = {};

  /// token → teléfono registrado con esa sesión.
  final Map<String, String> _dispositivoDeToken = {};

  /// Teléfono → sus datos (dueño, llaves, preclaves, fecha).
  final Map<String, Map<String, dynamic>> dispositivos = {};

  /// Teléfono → sobres por entregar.
  final Map<String, List<Map<String, dynamic>>> bandejas = {};

  /// Chat → sus miembros.
  final Map<String, List<String>> chats = {};

  /// Nombre de cada hermano (para la lista de chats).
  final Map<String, String> nombres = {};

  /// Si se activa, los paquetes salen sin preclave de un solo uso (como
  /// cuando alguien las agotó).
  bool sinPreclaves = false;

  /// Fecha de registro que se le pone al siguiente teléfono nuevo.
  DateTime? fechaDelSiguiente;

  /// Archivos subidos (url → bytes cifrados).
  final Map<String, Uint8List> nube = {};

  /// Pedidos recibidos (método y ruta).
  final List<String> pedidos = [];

  int _n = 0;

  void chat(String id, List<String> miembros) => chats[id] = miembros;

  Map<String, dynamic> _chatJson(String id) => {
        'id': id,
        'kind': chats[id]!.length == 2 ? 'DIRECT' : 'GROUP',
        'title': chats[id]!.length == 2 ? null : 'Grupo $id',
        'role': 'MEMBER',
        'unread': 0,
        'members': [
          for (final m in chats[id]!) {'id': m, 'displayName': nombres[m] ?? m, 'role': 'MEMBER'},
        ],
      };

  ResponseBody _json(Object? cuerpo, [int status = 200]) => ResponseBody.fromString(
        cuerpo == null ? '' : jsonEncode(cuerpo),
        status,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
      );

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? cuerpo, Future<void>? cancelar) async {
    if (cuerpo != null) await cuerpo.drain<void>();
    final metodo = o.method.toUpperCase();
    final ruta = o.path;
    pedidos.add('$metodo $ruta');
    final auth = o.headers['Authorization'] as String?;
    final token = auth?.replaceFirst('Bearer ', '');
    final yo = tokens[token];
    if (yo == null) return _json({'statusCode': 401, 'message': 'Tu sesión terminó.'}, 401);
    final miDev = _dispositivoDeToken[token];
    final datos = o.data is Map ? (o.data as Map).cast<String, dynamic>() : const <String, dynamic>{};

    if (metodo == 'PUT' && ruta == '/m/chat/device') {
      final dev = miDev ?? 'd${++_n}-${yo.substring(0, 4)}';
      _dispositivoDeToken[token!] = dev;
      final ya = dispositivos[dev];
      final spk = (datos['signedPreKey'] as Map).cast<String, dynamic>();
      dispositivos[dev] = {
        'memberId': yo,
        'identityKey': ya?['identityKey'] ?? datos['identityKey'],
        'signingKey': ya?['signingKey'] ?? datos['signingKey'],
        'signedPreKeyId': spk['id'],
        'signedPreKey': spk['publicKey'],
        'signedPreKeySignature': spk['signature'],
        'opks': [...?(ya?['opks'] as List?), ...(datos['oneTimePreKeys'] as List? ?? const [])],
        'createdAt': ya?['createdAt'] ?? (fechaDelSiguiente ?? DateTime.now()).toUtc().toIso8601String(),
      };
      fechaDelSiguiente = null;
      return _json({'deviceId': dev, 'oneTimePreKeys': (dispositivos[dev]!['opks'] as List).length});
    }
    if (metodo == 'POST' && ruta == '/m/chat/device/prekeys') {
      (dispositivos[miDev]!['opks'] as List).addAll(datos['oneTimePreKeys'] as List);
      return _json(null, 204);
    }
    final devs = RegExp(r'^/m/chat/members/([^/]+)/devices$').firstMatch(ruta);
    if (metodo == 'GET' && devs != null) {
      final quien = devs.group(1)!;
      return _json([
        for (final e in dispositivos.entries)
          if (e.value['memberId'] == quien && e.key != miDev) _paquete(e.key, e.value),
      ]);
    }
    if (metodo == 'GET' && ruta == '/m/chat') {
      return _json([for (final c in chats.keys) if (chats[c]!.contains(yo)) _chatJson(c)]);
    }
    if (metodo == 'GET' && ruta == '/m/chat/inbox') return _json(<Object>[]);
    if (metodo == 'POST' && ruta == '/m/chat/inbox/ack') return _json(null, 204);
    if (metodo == 'POST' && ruta == '/m/chat/media') {
      final url = 'https://res.cloudinary.com/aienc/raw/authenticated/s--AbCdEf12--/v1/chat-cifrado/a${++_n}';
      return _json({'url': url});
    }
    final enviar = RegExp(r'^/m/chat/([^/]+)/messages$').firstMatch(ruta);
    if (metodo == 'POST' && enviar != null) {
      final chatId = enviar.group(1)!;
      final sobres = (datos['envelopes'] as List).cast<Map>();
      // Como la API: el envío debe cubrir todos los teléfonos del chat.
      final esperados = {
        for (final e in dispositivos.entries)
          if (chats[chatId]!.contains(e.value['memberId']) && e.key != miDev) e.key,
      };
      final dados = {for (final s in sobres) s['deviceId'] as String};
      if (!esperados.containsAll(dados) || !dados.containsAll(esperados)) {
        return _json({'statusCode': 409, 'code': 'DEVICES_MISMATCH', 'message': 'Cambió la lista de teléfonos.'}, 409);
      }
      final creado = DateTime.now().toUtc().toIso8601String();
      for (final s in sobres) {
        (bandejas[s['deviceId'] as String] ??= []).add({
          'messageId': datos['id'],
          'chatId': chatId,
          'senderId': yo,
          'senderDeviceId': miDev,
          'createdAt': creado,
          'ciphertext': s['ciphertext'],
        });
      }
      return _json({'id': datos['id'], 'createdAt': creado});
    }
    final detalle = RegExp(r'^/m/chat/([^/]+)$').firstMatch(ruta);
    if (metodo == 'GET' && detalle != null && chats.containsKey(detalle.group(1))) {
      return _json(_chatJson(detalle.group(1)!));
    }
    return _json({'statusCode': 404, 'message': 'No programado: $metodo $ruta'}, 404);
  }

  Map<String, dynamic> _paquete(String dev, Map<String, dynamic> d) {
    final opks = d['opks'] as List;
    final opk = sinPreclaves || opks.isEmpty ? null : (opks.removeAt(0) as Map);
    return {
      'deviceId': dev,
      'memberId': d['memberId'],
      'identityKey': d['identityKey'],
      'signingKey': d['signingKey'],
      'signedPreKeyId': d['signedPreKeyId'],
      'signedPreKey': d['signedPreKey'],
      'signedPreKeySignature': d['signedPreKeySignature'],
      'createdAt': d['createdAt'],
      'oneTimePreKeyId': opk?['id'],
      'oneTimePreKey': opk?['publicKey'],
    };
  }

  @override
  void close({bool force = false}) {}
}

/// Un "teléfono" de prueba: su cliente, su motor y su carpeta cifrada.
class Telefono {
  Telefono(this.id, this.api, this.motor);
  final String id;
  final MemberApi api;
  final ChatEngine motor;

  String get dispositivo => motor.miDispositivo!;

  static Future<Telefono> nuevo(ServidorChat s, String memberId, String token, Directory base) async {
    final api = await MemberApi.create();
    api.dio.httpClientAdapter = s;
    s.tokens[token] = memberId;
    await api.setToken(token);
    final dir = Directory('${base.path}${Platform.pathSeparator}$token');
    final motor = ChatEngine(
      api,
      abrirAlmacen: (_) => ChatStorage.enCarpeta(dir, List.generate(32, (i) => i)),
    );
    await motor.iniciar(memberId);
    // Sin conexión en vivo: los sobres se entregan a mano en cada prueba.
    motor.detener();
    return Telefono(memberId, api, motor);
  }

  /// Manda un texto y espera a que el servidor lo reciba. Devuelve su id.
  Future<String> escribir(ServidorChat s, String chatId, String texto, {String tipo = 'texto', Map<String, dynamic>? media}) async {
    final antes = (await motor.mensajes(chatId)).map((m) => m.id).toSet();
    await motor.enviar(chatId, tipo: tipo, texto: texto, media: media);
    final m = (await motor.mensajes(chatId)).firstWhere((m) => !antes.contains(m.id));
    final fin = DateTime.now().add(const Duration(seconds: 20));
    while (m.estado == EstadoMensaje.enviando) {
      if (DateTime.now().isAfter(fin)) throw StateError('No salió a tiempo.');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return m.id;
  }
}

/// El sobre de [mensajeId] para el teléfono [dev].
Map<String, dynamic> sobreDe(ServidorChat s, String dev, String mensajeId) =>
    Map.of(s.bandejas[dev]!.lastWhere((e) => e['messageId'] == mensajeId));
