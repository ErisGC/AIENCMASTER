import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../member_api.dart';
import 'chat_storage.dart';
import 'e2e.dart';

/* ───────────────────────── Modelos ───────────────────────── */

enum EstadoMensaje { enviando, enviado, entregado, leido, fallido }

EstadoMensaje _estadoDe(String? s) => switch (s) {
      'enviado' => EstadoMensaje.enviado,
      'entregado' => EstadoMensaje.entregado,
      'leido' => EstadoMensaje.leido,
      'fallido' => EstadoMensaje.fallido,
      _ => EstadoMensaje.enviando,
    };

/// Tipos de mensaje: texto, foto, audio (nota de voz), archivo, sistema.
class MensajeLocal {
  MensajeLocal({
    required this.id,
    required this.chatId,
    required this.autorId,
    required this.mio,
    required this.tipo,
    this.texto,
    this.media,
    required this.creado,
    this.estado = EstadoMensaje.enviado,
    this.leido = false,
    this.leidoPor = const [],
  });

  final String id;
  final String chatId;
  final String autorId;
  final bool mio;
  final String tipo;
  final String? texto;
  Map<String, dynamic>? media;
  DateTime creado;
  EstadoMensaje estado;

  /// En los que me llegan: si ya lo vi.
  bool leido;

  /// En grupos: quiénes ya leyeron lo mío.
  List<String> leidoPor;

  String get vistaPrevia => switch (tipo) {
        'foto' => texto?.isNotEmpty == true ? 'Foto: $texto' : 'Foto',
        'audio' => 'Nota de voz',
        'archivo' => 'Archivo: ${media?['name'] ?? ''}',
        'sistema' || 'error' => texto ?? '',
        _ => texto ?? '',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'c': chatId,
        'a': autorId,
        'mio': mio,
        't': tipo,
        if (texto != null) 'x': texto,
        if (media != null) 'm': media,
        'f': creado.toUtc().toIso8601String(),
        'e': estado.name,
        'l': leido,
        if (leidoPor.isNotEmpty) 'lp': leidoPor,
      };

  factory MensajeLocal.fromJson(Map<String, dynamic> j) => MensajeLocal(
        id: j['id'] as String,
        chatId: j['c'] as String,
        autorId: j['a'] as String,
        mio: j['mio'] as bool? ?? false,
        tipo: j['t'] as String? ?? 'texto',
        texto: j['x'] as String?,
        media: (j['m'] as Map?)?.cast<String, dynamic>(),
        creado: DateTime.parse(j['f'] as String).toLocal(),
        estado: _estadoDe(j['e'] as String?),
        leido: j['l'] as bool? ?? false,
        leidoPor: ((j['lp'] as List?) ?? const []).cast<String>(),
      );
}

class MiembroChat {
  MiembroChat({required this.id, required this.displayName, this.photoUrl, required this.admin});
  final String id;
  final String displayName;
  final String? photoUrl;
  final bool admin;
}

class ChatResumen {
  ChatResumen({
    required this.id,
    required this.kind,
    this.title,
    required this.miembros,
    this.ultimo,
    required this.noLeidos,
    required this.soyAdmin,
    this.actividad,
  });

  final String id;
  final String kind; // DIRECT, GROUP, CHANNEL
  final String? title;
  final List<MiembroChat> miembros;
  MensajeLocal? ultimo;
  int noLeidos;
  final bool soyAdmin;
  final DateTime? actividad;

  bool get directo => kind == 'DIRECT';

  /// En un directo: la otra persona.
  MiembroChat? otro(String yo) => directo ? miembros.where((m) => m.id != yo).firstOrNull : null;

  String nombre(String yo) => directo ? (otro(yo)?.displayName ?? 'Hermano') : (title ?? 'Grupo');
}

/* ───────────────────────── Motor ───────────────────────── */

/// El chat cifrado del lado del teléfono.
class ChatEngine extends ChangeNotifier {
  ChatEngine(this.api, {this.abrirAlmacen});
  final MemberApi api;

  /// Para pruebas: dónde guardar (por defecto, la carpeta de la app).
  final Future<ChatStorage> Function(String memberId)? abrirAlmacen;

  static const _uuid = Uuid();
  static const _minPreclaves = 20;
  static const _loteDePreclaves = 50;

  ChatStorage? _st;
  String? _yo;
  String? _miDispositivo;
  Identidad? _identidad;
  ({int id, ParDh par, Uint8List firma})? _spk;
  final Map<int, ParDh> _opks = {};
  int _siguienteOpk = 1;

  /// deviceId → estado de la sesión con ese teléfono.
  final Map<String, Map<String, dynamic>> _sesiones = {};

  /// memberId → sus teléfonos conocidos.
  final Map<String, List<String>> _dispositivos = {};

  final Map<String, List<MensajeLocal>> _mensajes = {};
  final Map<String, MensajeLocal> _ultimos = {};
  List<ChatResumen> chats = [];
  final Set<String> _pendientes = {};

  bool listo = false;
  bool conectado = false;
  String? error;
  String? chatAbierto;

  CancelToken? _corte;
  Timer? _reintento;
  Timer? _revision;
  Future<void> _cola = Future.value();
  bool _activo = false;

  /// Todo lo que toca claves y sesiones pasa en fila, uno a la vez.
  Future<T> _enCola<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _cola = _cola.then((_) async {
      try {
        c.complete(await f());
      } catch (e, s) {
        c.completeError(e, s);
      }
    });
    return c.future;
  }

  /* ───────────── Arranque ───────────── */

  Future<void> iniciar(String memberId) async {
    if (_activo && _yo == memberId) return;
    _activo = true;
    _yo = memberId;
    try {
      _st = await (abrirAlmacen ?? ChatStorage.abrir)(memberId);
      await _cargarLocal();
      await _registrarDispositivo();
      listo = true;
      error = null;
      notifyListeners();
      await cargarChats();
      unawaited(_conectar());
    } catch (e) {
      error = e is MemberApiException ? e.message : 'No se pudo preparar el chat.';
      notifyListeners();
      _programarReintento();
    }
  }

  void detener() {
    _activo = false;
    _corte?.cancel();
    _reintento?.cancel();
    _revision?.cancel();
    conectado = false;
  }

  /// Al cerrar sesión: se borran las claves y mensajes de este teléfono.
  Future<void> olvidar() async {
    detener();
    await _st?.borrarTodo();
    _sesiones.clear();
    _dispositivos.clear();
    _mensajes.clear();
    _ultimos.clear();
    chats = [];
    listo = false;
    _yo = null;
    _identidad = null;
  }

  Future<void> _cargarLocal() async {
    final st = _st!;
    final k = await st.leer('llaves');
    if (k != null) {
      _identidad = Identidad.fromJson((k['identidad'] as Map).cast<String, dynamic>());
      final s = (k['spk'] as Map).cast<String, dynamic>();
      _spk = (
        id: (s['id'] as num).toInt(),
        par: ParDh.fromJson((s['par'] as Map).cast<String, dynamic>()),
        firma: unb64(s['firma'] as String),
      );
      _opks
        ..clear()
        ..addAll(((k['opks'] as Map?) ?? {}).map(
          (id, v) => MapEntry(int.parse(id as String), ParDh.fromJson((v as Map).cast<String, dynamic>())),
        ));
      _siguienteOpk = (k['sig'] as num?)?.toInt() ?? 1;
      _miDispositivo = k['dev'] as String?;
    }
    final s = await st.leer('sesiones');
    _sesiones
      ..clear()
      ..addAll(((s?['s'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, (v as Map).cast<String, dynamic>())));
    final d = await st.leer('dispositivos');
    _dispositivos
      ..clear()
      ..addAll(((d?['d'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, (v as List).cast<String>())));
    final i = await st.leer('indice');
    _ultimos
      ..clear()
      ..addAll(((i?['u'] as Map?) ?? {}).map(
        (k, v) => MapEntry(k as String, MensajeLocal.fromJson((v as Map).cast<String, dynamic>())),
      ));
    _pendientes
      ..clear()
      ..addAll(((i?['p'] as List?) ?? const []).cast<String>());
  }

  Future<void> _guardarLlaves() => _st!.escribir('llaves', {
        'identidad': _identidad!.toJson(),
        'spk': {'id': _spk!.id, 'par': _spk!.par.toJson(), 'firma': b64(_spk!.firma)},
        'opks': _opks.map((k, v) => MapEntry('$k', v.toJson())),
        'sig': _siguienteOpk,
        'dev': _miDispositivo,
      });

  Future<void> _guardarSesiones() => _st!.escribir('sesiones', {'s': _sesiones});
  Future<void> _guardarDispositivos() => _st!.escribir('dispositivos', {'d': _dispositivos});
  Future<void> _guardarIndice() => _st!.escribir('indice', {
        'u': _ultimos.map((k, v) => MapEntry(k, v.toJson())),
        'p': _pendientes.toList(),
      });

  Future<List<Map<String, dynamic>>> _nuevasPreclaves(int n) async {
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < n; i++) {
      final id = _siguienteOpk++;
      final par = await ParDh.nuevo();
      _opks[id] = par;
      out.add({'id': id, 'publicKey': b64(par.publica)});
    }
    return out;
  }

  Future<void> _registrarDispositivo() => _enCola(() async {
        final nuevo = _identidad == null;
        if (nuevo) {
          _identidad = await Identidad.nueva();
          final par = await ParDh.nuevo();
          _spk = (id: 1, par: par, firma: await _identidad!.firmar(par.publica));
        }
        final preclaves = nuevo ? await _nuevasPreclaves(_loteDePreclaves) : <Map<String, dynamic>>[];
        await _guardarLlaves();
        final r = await api.put<Map<String, dynamic>>('/m/chat/device', {
          'identityKey': b64(_identidad!.dh.publica),
          'signingKey': b64(_identidad!.firmaPublica),
          'signedPreKey': {'id': _spk!.id, 'publicKey': b64(_spk!.par.publica), 'signature': b64(_spk!.firma)},
          'oneTimePreKeys': preclaves,
        });
        _miDispositivo = r['deviceId'] as String;
        await _guardarLlaves();
        final quedan = (r['oneTimePreKeys'] as num?)?.toInt() ?? 0;
        if (quedan < _minPreclaves) {
          await api.post<void>('/m/chat/device/prekeys', {'oneTimePreKeys': await _nuevasPreclaves(_loteDePreclaves)});
          await _guardarLlaves();
        }
      });

  /* ───────────── Chats ───────────── */

  Future<void> cargarChats() async {
    try {
      final l = await api.get<List<dynamic>>('/m/chat');
      chats = l.map((e) => _resumen((e as Map).cast<String, dynamic>())).toList();
      notifyListeners();
    } catch (_) {
      // Sin conexión se queda la lista anterior.
    }
  }

  ChatResumen _resumen(Map<String, dynamic> j) {
    final miembros = ((j['members'] as List?) ?? const [])
        .map((m) => (m as Map).cast<String, dynamic>())
        .map((m) => MiembroChat(
              id: m['id'] as String,
              displayName: m['displayName'] as String? ?? '',
              photoUrl: m['photoUrl'] as String?,
              admin: m['role'] == 'ADMIN',
            ))
        .toList();
    final id = j['id'] as String;
    return ChatResumen(
      id: id,
      kind: j['kind'] as String? ?? 'DIRECT',
      title: j['title'] as String?,
      miembros: miembros,
      ultimo: _ultimos[id],
      noLeidos: (j['unread'] as num?)?.toInt() ?? 0,
      soyAdmin: j['role'] == 'ADMIN',
      actividad: DateTime.tryParse(j['lastMessageAt'] as String? ?? '')?.toLocal(),
    );
  }

  ChatResumen? chat(String id) => chats.where((c) => c.id == id).firstOrNull;

  Future<String> abrirDirecto(String memberId) async {
    final r = await api.post<Map<String, dynamic>>('/m/chat/direct/$memberId');
    final c = _resumen(r);
    chats.removeWhere((x) => x.id == c.id);
    chats.insert(0, c);
    notifyListeners();
    return c.id;
  }

  Future<String> crearGrupo(String titulo, List<String> ids, {bool canal = false}) async {
    final r = await api.post<Map<String, dynamic>>('/m/chat/groups', {
      'title': titulo,
      'memberIds': ids,
      'kind': canal ? 'CHANNEL' : 'GROUP',
    });
    final c = _resumen(r);
    chats.insert(0, c);
    notifyListeners();
    return c.id;
  }

  Future<void> refrescarChat(String id) async {
    try {
      final r = await api.get<Map<String, dynamic>>('/m/chat/$id');
      final c = _resumen(r);
      final i = chats.indexWhere((x) => x.id == id);
      if (i >= 0) {
        chats[i] = c;
      } else {
        chats.insert(0, c);
      }
      notifyListeners();
    } catch (_) {}
  }

  /* ───────────── Mensajes en el teléfono ───────────── */

  Future<List<MensajeLocal>> mensajes(String chatId) async {
    final ya = _mensajes[chatId];
    if (ya != null) return ya;
    final j = await _st?.leer('chat_$chatId');
    final l = ((j?['m'] as List?) ?? const [])
        .map((e) => MensajeLocal.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
    _mensajes[chatId] = l;
    return l;
  }

  List<MensajeLocal> mensajesCargados(String chatId) => _mensajes[chatId] ?? const [];

  Future<void> _guardarChat(String chatId) async {
    final l = _mensajes[chatId] ?? const <MensajeLocal>[];
    // Se guardan los últimos 3000 de cada chat.
    final recorte = l.length > 3000 ? l.sublist(l.length - 3000) : l;
    await _st?.escribir('chat_$chatId', {'m': recorte.map((m) => m.toJson()).toList()});
  }

  Future<void> _agregar(MensajeLocal m) async {
    final l = await mensajes(m.chatId);
    if (l.any((x) => x.id == m.id)) return;
    l.add(m);
    l.sort((a, b) => a.creado.compareTo(b.creado));
    _ultimos[m.chatId] = l.last;
    final c = chat(m.chatId);
    if (c != null) {
      c.ultimo = l.last;
      if (!m.mio && chatAbierto != m.chatId) c.noLeidos++;
      chats
        ..remove(c)
        ..insert(0, c);
    } else {
      unawaited(refrescarChat(m.chatId));
    }
    await _guardarChat(m.chatId);
    await _guardarIndice();
    notifyListeners();
  }

  /* ───────────── Enviar ───────────── */

  /// El mensaje aparece de una vez (con el reloj) y sale por detrás.
  Future<void> enviar(String chatId, {required String tipo, String? texto, Map<String, dynamic>? media}) async {
    final m = MensajeLocal(
      id: _uuid.v4(),
      chatId: chatId,
      autorId: _yo!,
      mio: true,
      tipo: tipo,
      texto: texto,
      media: media,
      creado: DateTime.now(),
      estado: EstadoMensaje.enviando,
    );
    await _agregar(m);
    _pendientes.add('$chatId/${m.id}');
    await _guardarIndice();
    unawaited(_despachar(m));
  }

  Future<void> reintentar(MensajeLocal m) async {
    m.estado = EstadoMensaje.enviando;
    notifyListeners();
    await _despachar(m);
  }

  Future<void> _despachar(MensajeLocal m) async {
    try {
      // Archivo: se cifra y se sube primero (una sola vez).
      if (m.media != null && m.media!['url'] == null) {
        final ruta = m.media!['local'] as String?;
        if (ruta == null) throw StateError('Falta el archivo.');
        final c = await cifrarArchivo(await File(ruta).readAsBytes());
        final form = FormData.fromMap({'file': MultipartFile.fromBytes(c.datos, filename: 'cifrado.bin')});
        final r = await api.upload<Map<String, dynamic>>('/m/chat/media', form);
        m.media = {...m.media!, 'url': r['url'], 'clave': c.clave, 'nonce': c.nonce, 'sha': c.sha};
        await _guardarChat(m.chatId);
      }
      final carga = utf8.encode(jsonEncode({
        'v': 1,
        't': m.tipo,
        if (m.texto != null) 'x': m.texto,
        if (m.media != null) 'm': Map.of(m.media!)..remove('local'),
      }));
      final r = await _enCola(() => _enviarCifrado(m.chatId, m.id, carga));
      m.creado = DateTime.parse(r['createdAt'] as String).toLocal();
      if (m.estado == EstadoMensaje.enviando || m.estado == EstadoMensaje.fallido) {
        m.estado = EstadoMensaje.enviado;
      }
      _pendientes.remove('${m.chatId}/${m.id}');
    } on MemberApiException catch (e) {
      // Sin conexión: queda en cola y sale solo al reconectar.
      m.estado = e.status == 0 ? EstadoMensaje.enviando : EstadoMensaje.fallido;
      if (e.status != 0) _pendientes.remove('${m.chatId}/${m.id}');
    } catch (_) {
      m.estado = EstadoMensaje.fallido;
      _pendientes.remove('${m.chatId}/${m.id}');
    }
    await _guardarChat(m.chatId);
    await _guardarIndice();
    notifyListeners();
  }

  /// Cifra para cada teléfono de cada miembro (incluidos mis otros teléfonos)
  /// y lo manda. Si el servidor dice que la lista cambió, se ajusta y repite.
  Future<Map<String, dynamic>> _enviarCifrado(String chatId, String id, List<int> carga) async {
    var c = chat(chatId);
    if (c == null) {
      await refrescarChat(chatId);
      c = chat(chatId);
    }
    if (c == null) throw StateError('Chat desconocido.');
    final miembros = c.miembros.map((m) => m.id).toSet()..add(_yo!);
    for (final mid in miembros) {
      if (!_dispositivos.containsKey(mid)) await _traerDispositivos(mid);
    }
    for (var intento = 0; intento < 3; intento++) {
      final sobres = <Map<String, dynamic>>[];
      for (final mid in miembros) {
        for (final dev in _dispositivos[mid] ?? const <String>[]) {
          if (dev == _miDispositivo) continue;
          final s = await _cifrarPara(dev, carga);
          if (s != null) sobres.add({'deviceId': dev, 'ciphertext': s});
        }
      }
      await _guardarSesiones();
      try {
        return await api.post<Map<String, dynamic>>('/m/chat/$chatId/messages', {'id': id, 'envelopes': sobres});
      } on MemberApiException catch (e) {
        if (e.status != 409) rethrow;
        // La lista de teléfonos cambió: se pide de nuevo la de cada miembro.
        for (final mid in miembros) {
          await _traerDispositivos(mid);
        }
      }
    }
    throw StateError('No se pudo enviar.');
  }

  Future<void> _traerDispositivos(String memberId) async {
    final l = await api.get<List<dynamic>>('/m/chat/members/$memberId/devices');
    final ids = <String>[];
    for (final e in l) {
      final p = PaqueteDePreclaves.fromJson((e as Map).cast<String, dynamic>());
      ids.add(p.deviceId);
      final actual = _sesiones[p.deviceId];
      // Sesión nueva solo si no hay una o si cambió la identidad de ese teléfono.
      if (actual == null || actual['ik'] != b64(p.identidadDh)) {
        final (sesion, x) = await X3dh.iniciar(_identidad!, p);
        _sesiones[p.deviceId] = {
          's': sesion.toJson(),
          'm': memberId,
          'ik': b64(p.identidadDh),
          'is': b64(p.identidadFirma),
          'x': x.toJson(),
        };
      }
    }
    _dispositivos[memberId] = ids;
    await _guardarSesiones();
    await _guardarDispositivos();
  }

  Future<String?> _cifrarPara(String deviceId, List<int> carga) async {
    final e = _sesiones[deviceId];
    if (e == null) return null;
    final s = SesionRatchet.fromJson((e['s'] as Map).cast<String, dynamic>());
    final (h, c) = await s.cifrar(carga);
    e['s'] = s.toJson();
    final x = e['x'] == null ? null : EncabezadoX3dh.fromJson((e['x'] as Map).cast<String, dynamic>());
    return Sobre(x3dh: x, h: h, c: c).codificar();
  }

  /* ───────────── Recibir ───────────── */

  Future<void> _conectar() async {
    if (!_activo) return;
    try {
      await _sincronizar();
      _corte = CancelToken();
      final r = await api.stream('/m/chat/stream', cancel: _corte);
      conectado = true;
      notifyListeners();
      // Red de seguridad: si algún aviso en vivo se pierde, el mensaje igual
      // llega en la siguiente revisión de la bandeja.
      _revision?.cancel();
      _revision = Timer.periodic(const Duration(seconds: 20), (_) {
        if (_activo) unawaited(_sincronizar().catchError((_) {}));
      });
      unawaited(_reenviarPendientes());
      unawaited(_ponerseAlDia());
      var evento = '';
      final datos = StringBuffer();
      final lineas = r.data!.stream.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
      await for (final linea in lineas) {
        if (!_activo) break;
        if (linea.startsWith('event:')) {
          evento = linea.substring(6).trim();
        } else if (linea.startsWith('data:')) {
          datos.write(linea.substring(5).trim());
        } else if (linea.isEmpty && datos.isNotEmpty) {
          final d = jsonDecode(datos.toString()) as Map<String, dynamic>;
          datos.clear();
          unawaited(_evento(evento, d).catchError((Object e) {
            debugPrint('Chat: no se pudo procesar "$evento": $e');
          }));
          evento = '';
        }
      }
    } catch (_) {
      // Se corta la conexión: se reintenta.
    }
    _revision?.cancel();
    conectado = false;
    notifyListeners();
    _programarReintento();
  }

  void _programarReintento() {
    _reintento?.cancel();
    if (!_activo) return;
    _reintento = Timer(Duration(seconds: 3 + Random().nextInt(5)), () {
      if (!listo) {
        final yo = _yo;
        _activo = false;
        if (yo != null) unawaited(iniciar(yo));
      } else {
        unawaited(_conectar());
      }
    });
  }

  Future<void> _evento(String tipo, Map<String, dynamic> d) async {
    switch (tipo) {
      case 'envelope':
        await _recibir(d);
      case 'receipt':
        await _aplicarEstado(d);
      case 'chat':
        if (d['removed'] == true) {
          chats.removeWhere((c) => c.id == d['chatId']);
          notifyListeners();
        } else {
          await refrescarChat(d['chatId'] as String);
          // Si cambiaron los miembros, la lista de teléfonos se vuelve a pedir al enviar.
        }
    }
  }

  /// Lo que llegó mientras no había conexión.
  Future<void> _sincronizar() async {
    final l = await api.get<List<dynamic>>('/m/chat/inbox');
    for (final e in l) {
      await _recibir((e as Map).cast<String, dynamic>(), confirmar: false);
    }
    if (l.isNotEmpty) {
      await api.post<void>('/m/chat/inbox/ack', {
        'messageIds': l.map((e) => (e as Map)['messageId']).toList(),
      });
    }
  }

  Future<void> _recibir(Map<String, dynamic> d, {bool confirmar = true}) async {
    final id = d['messageId'] as String;
    final chatId = d['chatId'] as String;
    final autor = d['senderId'] as String;
    final dev = d['senderDeviceId'] as String;
    final creado = DateTime.parse(d['createdAt'] as String).toLocal();
    final texto = d['ciphertext'] as String?;
    if (texto == null) return;
    MensajeLocal m;
    try {
      final carga = await _enCola(() => _descifrar(autor, dev, Sobre.decodificar(texto)));
      final j = jsonDecode(utf8.decode(carga)) as Map<String, dynamic>;
      m = MensajeLocal(
        id: id,
        chatId: chatId,
        autorId: autor,
        mio: autor == _yo,
        tipo: j['t'] as String? ?? 'texto',
        texto: j['x'] as String?,
        media: (j['m'] as Map?)?.cast<String, dynamic>(),
        creado: creado,
        estado: EstadoMensaje.enviado,
        leido: autor == _yo,
      );
    } catch (_) {
      m = MensajeLocal(
        id: id,
        chatId: chatId,
        autorId: autor,
        mio: autor == _yo,
        tipo: 'error',
        texto: 'No se pudo descifrar este mensaje.',
        creado: creado,
      );
    }
    await _agregar(m);
    if (confirmar) {
      try {
        await api.post<void>('/m/chat/inbox/ack', {'messageIds': [id]});
      } catch (_) {}
    }
    if (chatAbierto == chatId) unawaited(marcarLeido(chatId));
  }

  Future<List<int>> _descifrar(String autor, String dev, Sobre sobre) async {
    final e = _sesiones[dev];
    final x = sobre.x3dh;
    if (x != null) {
      final ek = b64(x.efimera);
      if (e != null && e['ek'] == ek) return _abrirYGuardar(e, sobre);
      final alt = (e?['alt'] as Map?)?.cast<String, dynamic>();
      if (alt != null && alt['ek'] == ek) {
        final plano = await _abrir(alt, sobre);
        e!['alt'] = alt;
        await _guardarSesiones();
        return plano;
      }
      // Primer mensaje de ese teléfono (o reinició la conversación).
      if (x.spkId != _spk!.id) throw StateError('Clave prefirmada desconocida.');
      final opk = x.opkId == null ? null : _opks[x.opkId];
      if (x.opkId != null && opk == null) throw StateError('Preclave ya usada.');
      final sesion = await X3dh.responder(_identidad!, _spk!.par, opk, x);
      final nueva = <String, dynamic>{
        's': sesion.toJson(),
        'm': autor,
        'ik': b64(x.identidadDh),
        'is': b64(x.identidadFirma),
        'ek': ek,
      };
      final plano = await _abrir(nueva, sobre);
      // Los dos escribieron por primera vez a la vez: el teléfono con el id
      // menor conserva la sesión que abrió y guarda esta aparte solo para
      // descifrar; el otro adopta esta. Así terminan en la misma sesión.
      final yoGano = e != null && e['x'] != null && (_miDispositivo ?? '').compareTo(dev) < 0;
      final anterior = e?['ik'];
      if (yoGano) {
        e['alt'] = {'s': nueva['s'], 'ek': ek};
      } else {
        _sesiones[dev] = nueva;
      }
      if (x.opkId != null) {
        _opks.remove(x.opkId);
        await _guardarLlaves();
      }
      final lista = _dispositivos[autor] ??= [];
      if (!lista.contains(dev)) lista.add(dev);
      await _guardarDispositivos();
      await _guardarSesiones();
      if (anterior != null && anterior != nueva['ik']) {
        unawaited(_avisoSistema(autor, 'Cambió el código de seguridad de este hermano (nuevo teléfono o reinstalación).'));
      }
      return plano;
    }
    if (e == null) throw StateError('Sin sesión con ese teléfono.');
    try {
      final plano = await _abrirYGuardar(e, sobre);
      // Ya respondió: los siguientes mensajes no necesitan el encabezado inicial.
      if (e.remove('x') != null) await _guardarSesiones();
      return plano;
    } catch (_) {
      final alt = (e['alt'] as Map?)?.cast<String, dynamic>();
      if (alt == null) rethrow;
      final plano = await _abrir(alt, sobre);
      e['alt'] = alt;
      await _guardarSesiones();
      return plano;
    }
  }

  Future<List<int>> _abrirYGuardar(Map<String, dynamic> e, Sobre sobre) async {
    final plano = await _abrir(e, sobre);
    await _guardarSesiones();
    return plano;
  }

  Future<List<int>> _abrir(Map<String, dynamic> e, Sobre sobre) async {
    final s = SesionRatchet.fromJson((e['s'] as Map).cast<String, dynamic>());
    final plano = await s.descifrar(sobre.h, sobre.c);
    e['s'] = s.toJson();
    return plano;
  }

  Future<void> _avisoSistema(String memberId, String texto) async {
    for (final c in chats.where((c) => c.miembros.any((m) => m.id == memberId))) {
      await _agregar(MensajeLocal(
        id: _uuid.v4(),
        chatId: c.id,
        autorId: memberId,
        mio: false,
        tipo: 'sistema',
        texto: texto,
        creado: DateTime.now(),
        leido: true,
      ));
    }
  }

  /* ───────────── Estados (chulitos) ───────────── */

  Future<void> _aplicarEstado(Map<String, dynamic> d) async {
    final chatId = d['chatId'] as String?;
    if (chatId == null) return;
    final l = await mensajes(chatId);
    final m = l.where((x) => x.id == d['messageId']).firstOrNull;
    if (m == null || !m.mio) return;
    final nuevo = switch (d['status']) {
      'read' => EstadoMensaje.leido,
      'delivered' => EstadoMensaje.entregado,
      _ => EstadoMensaje.enviado,
    };
    if (nuevo.index > m.estado.index || m.estado == EstadoMensaje.fallido) m.estado = nuevo;
    m.leidoPor = ((d['readBy'] as List?) ?? const []).cast<String>();
    await _guardarChat(chatId);
    if (_ultimos[chatId]?.id == m.id) await _guardarIndice();
    notifyListeners();
  }

  Future<void> _ponerseAlDia() async {
    try {
      final l = await api.get<List<dynamic>>('/m/chat/statuses');
      for (final s in l) {
        await _aplicarEstado((s as Map).cast<String, dynamic>());
      }
    } catch (_) {}
  }

  Future<void> _reenviarPendientes() async {
    for (final p in _pendientes.toList()) {
      final [chatId, id] = p.split('/');
      final m = (await mensajes(chatId)).where((x) => x.id == id).firstOrNull;
      if (m == null) {
        _pendientes.remove(p);
        continue;
      }
      await _despachar(m);
    }
  }

  /// Al abrir un chat: todo lo recibido queda leído (y se avisa a quien lo mandó).
  Future<void> marcarLeido(String chatId) async {
    final l = await mensajes(chatId);
    final sinLeer = l.where((m) => !m.mio && !m.leido && m.tipo != 'sistema').toList();
    final c = chat(chatId);
    if (c != null && c.noLeidos != 0) {
      c.noLeidos = 0;
      notifyListeners();
    }
    if (sinLeer.isEmpty) return;
    for (final m in sinLeer) {
      m.leido = true;
    }
    await _guardarChat(chatId);
    try {
      await api.post<void>('/m/chat/$chatId/read', {'upTo': sinLeer.last.id});
    } catch (_) {}
  }

  /* ───────────── Archivos ───────────── */

  Future<Uint8List> archivo(Map<String, dynamic> media, String mensajeId) async {
    final local = media['local'] as String?;
    if (local != null && await File(local).exists()) return File(local).readAsBytes();
    final cache = _st!.cacheMedia(mensajeId);
    final Uint8List cifrado;
    if (await cache.exists()) {
      cifrado = await cache.readAsBytes();
    } else {
      cifrado = Uint8List.fromList(await api.bytes(media['url'] as String));
      await cache.writeAsBytes(cifrado, flush: true);
    }
    return descifrarArchivo(cifrado,
        clave: media['clave'] as String, nonce: media['nonce'] as String, sha: media['sha'] as String?);
  }

  /* ───────────── Número de seguridad ───────────── */

  Future<String?> numeroDeSeguridadCon(String memberId) async {
    final suya = _sesiones.values.where((e) => e['m'] == memberId).firstOrNull;
    if (suya == null || _identidad == null) return null;
    return numeroDeSeguridad(
      miId: _yo!,
      miIdentidad: _identidad!.dh.publica,
      suId: memberId,
      suIdentidad: unb64(suya['ik'] as String),
    );
  }

  /* ───────────── Respaldo con PIN ───────────── */

  static Future<SecretKey> _claveDePin(String pin, List<int> sal) => Argon2id(
        memory: 19456,
        parallelism: 1,
        iterations: 2,
        hashLength: 32,
      ).deriveKey(secretKey: SecretKey(utf8.encode(pin)), nonce: sal);

  /// Sube una copia cifrada con el PIN de los mensajes (no de las claves: un
  /// teléfono nuevo tiene claves nuevas). Sin el PIN nadie la puede abrir.
  Future<void> respaldar(String pin) async {
    final todo = <String, dynamic>{};
    for (final c in chats) {
      todo[c.id] = (await mensajes(c.id)).where((m) => m.tipo != 'error').map((m) {
        final j = m.toJson();
        (j['m'] as Map?)?.remove('local');
        return j;
      }).toList();
    }
    final sal = List.generate(16, (_) => Random.secure().nextInt(256));
    final aes = AesGcm.with256bits();
    final nonce = aes.newNonce();
    final box = await aes.encrypt(utf8.encode(jsonEncode(todo)),
        secretKey: await _claveDePin(pin, sal), nonce: nonce);
    await api.put<void>('/m/chat/backup', {
      'blob': base64Encode([...sal, ...nonce, ...box.cipherText, ...box.mac.bytes]),
    });
  }

  /// Trae la copia y la mezcla con lo que haya. Falla si el PIN no es el correcto.
  Future<int> restaurar(String pin) async {
    final r = await api.get<Map<String, dynamic>>('/m/chat/backup');
    final b = base64Decode(r['blob'] as String);
    final aes = AesGcm.with256bits();
    final plano = await aes.decrypt(
      SecretBox(
        b.sublist(28, b.length - 16),
        nonce: b.sublist(16, 28),
        mac: Mac(b.sublist(b.length - 16)),
      ),
      secretKey: await _claveDePin(pin, b.sublist(0, 16)),
    );
    final todo = jsonDecode(utf8.decode(plano)) as Map<String, dynamic>;
    var n = 0;
    for (final e in todo.entries) {
      final l = await mensajes(e.key);
      for (final j in e.value as List) {
        final m = MensajeLocal.fromJson((j as Map).cast<String, dynamic>());
        if (l.any((x) => x.id == m.id)) continue;
        l.add(m);
        n++;
      }
      l.sort((a, b) => a.creado.compareTo(b.creado));
      if (l.isNotEmpty) _ultimos[e.key] = l.last;
      await _guardarChat(e.key);
    }
    await _guardarIndice();
    await cargarChats();
    return n;
  }
}
