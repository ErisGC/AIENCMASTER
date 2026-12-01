import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/sync/sincronia.dart';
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

  /// Cambia en el acto al nombrarlo o quitarlo de administrador; si el
  /// servidor no lo acepta, vuelve a como estaba.
  bool admin;

  /// Recién agregado en este teléfono, sin confirmar todavía.
  bool agregando = false;

  /// Su rol cambió en este teléfono y el servidor aún no lo confirma.
  bool cambiandoRol = false;

  /// Se está sacando del grupo: la fila se pliega mientras el servidor confirma.
  bool saliendo = false;

  bool get pendiente => agregando || cambiandoRol;

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': displayName,
        if (photoUrl != null) 'f': photoUrl,
        'a': admin,
      };

  factory MiembroChat.fromJson(Map<String, dynamic> j) => MiembroChat(
        id: j['id'] as String,
        displayName: j['n'] as String? ?? '',
        photoUrl: j['f'] as String?,
        admin: j['a'] as bool? ?? false,
      );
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
    this.silenciado = false,
    this.silenciadoHasta,
    this.fijado = false,
    this.archivado = false,
    this.creando = false,
  });

  final String id;
  final String kind; // DIRECT, GROUP, CHANNEL

  // Lo que se puede cambiar desde el teléfono no es final: el cambio se ve en
  // el acto y, si el servidor lo rechaza, se devuelve.
  String? title;
  List<MiembroChat> miembros;
  MensajeLocal? ultimo;
  int noLeidos;
  bool soyAdmin;
  final DateTime? actividad;

  /// Sin avisos de este chat hasta [silenciadoHasta] (null: siempre).
  bool silenciado;
  DateTime? silenciadoHasta;

  /// Fijado arriba de la lista.
  bool fijado;

  /// Guardado en Archivados (sale de la lista principal).
  bool archivado;

  /// Grupo o canal recién creado en este teléfono que el servidor aún no
  /// confirma. Se puede entrar y escribir: los mensajes esperan.
  bool creando;

  bool get directo => kind == 'DIRECT';
  bool get canal => kind == 'CHANNEL';

  /// ¿Silenciado ahora mismo? Un silencio de 8 horas se vence solo.
  bool get silenciadoAhora =>
      silenciado && (silenciadoHasta == null || silenciadoHasta!.isAfter(DateTime.now()));

  /// Con qué fecha se ordena en la lista.
  DateTime get fecha => ultimo?.creado ?? actividad ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// En un directo: la otra persona.
  MiembroChat? otro(String yo) => directo ? miembros.where((m) => m.id != yo).firstOrNull : null;

  String nombre(String yo) => directo ? (otro(yo)?.displayName ?? 'Hermano') : (title ?? 'Grupo');

  /// Para la copia de la lista guardada en el teléfono (cifrada).
  Map<String, dynamic> toJson() => {
        'id': id,
        'k': kind,
        if (title != null) 't': title,
        'm': miembros.map((m) => m.toJson()).toList(),
        'u': noLeidos,
        'a': soyAdmin,
        if (actividad != null) 'f': actividad!.toUtc().toIso8601String(),
        's': silenciado,
        if (silenciadoHasta != null) 'sh': silenciadoHasta!.toUtc().toIso8601String(),
        'p': fijado,
        'ar': archivado,
      };

  factory ChatResumen.fromJson(Map<String, dynamic> j) => ChatResumen(
        id: j['id'] as String,
        kind: j['k'] as String? ?? 'DIRECT',
        title: j['t'] as String?,
        miembros: ((j['m'] as List?) ?? const [])
            .map((m) => MiembroChat.fromJson((m as Map).cast<String, dynamic>()))
            .toList(),
        noLeidos: (j['u'] as num?)?.toInt() ?? 0,
        soyAdmin: j['a'] as bool? ?? false,
        actividad: DateTime.tryParse(j['f'] as String? ?? '')?.toLocal(),
        silenciado: j['s'] as bool? ?? false,
        silenciadoHasta: DateTime.tryParse(j['sh'] as String? ?? '')?.toLocal(),
        fijado: j['p'] as bool? ?? false,
        archivado: j['ar'] as bool? ?? false,
      );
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

  /// Cuántos chats se pueden fijar (el servidor pone el mismo límite).
  static const maxFijados = 3;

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

  /// Ya hay una lista de chats para mostrar (la guardada en el teléfono o la
  /// del servidor). Antes de eso la pantalla muestra la silueta.
  bool chatsCargados = false;

  /// La última actualización de la lista no llegó por falta de conexión.
  bool sinRed = false;

  CancelToken? _corte;
  Timer? _reintento;
  Timer? _revision;
  Timer? _guardarLista;
  Future<void> _cola = Future.value();
  bool _activo = false;

  /// El servidor ya tiene las llaves de este teléfono en esta sesión.
  bool _registrado = false;

  /// Cambios hechos en el teléfono que el servidor todavía no confirma, por
  /// 'chatId|campo'. Si llega una lista nueva mientras tanto, se vuelven a
  /// aplicar encima para que nada salte atrás.
  final Map<String, (int, void Function(ChatResumen c))> _enVuelo = {};
  final Map<String, Future<void>> _filasDeCambios = {};
  int _turno = 0;

  /// Por 'chatId|campo', los cambios que el servidor todavía no ha aceptado,
  /// en el orden en que se hicieron, con cómo deshacer cada uno. Si el último
  /// falla se deshacen todos, del último hacia atrás: así queda lo que de
  /// verdad tiene el servidor y no el paso intermedio de un cambio que nunca
  /// le llegó.
  final Map<String, List<(int, void Function(ChatResumen c))>> _sinAceptar = {};

  /// Lo que devuelve un cambio que ya no se mandó porque otro lo reemplazó.
  static final Object _omitido = Object();

  /// Sube al cerrar sesión o al entrar otra cuenta. Lo que el servidor
  /// responda después para la sesión anterior ya no se pinta ni se guarda:
  /// la lista de una cuenta no debe aparecer en la de otra.
  int _sesion = 0;

  /// Chats de los que se está saliendo: no deben reaparecer con una
  /// actualización antes de que el servidor confirme.
  final Set<String> _ocultos = {};

  /// Grupos que se están creando: lo que se escribe mientras tanto espera aquí.
  final Map<String, Completer<void>> _creaciones = {};

  /// Avisos de lectura que no alcanzaron a llegar (chatId → hasta qué mensaje).
  final Map<String, String> _lecturasPendientes = {};

  final StreamController<MensajeLocal> _llegadas = StreamController<MensajeLocal>.broadcast();

  /// Mensajes de otros que acaban de llegar (para el sonido con el chat abierto).
  Stream<MensajeLocal> get llegadas => _llegadas.stream;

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
    if (_yo != memberId) {
      // Otra cuenta (o la misma después de cerrar sesión): se empieza de cero,
      // sin nada de la anterior en memoria ni en camino.
      detener();
      _st = null;
      _vaciar();
    }
    final sesion = _sesion;
    _activo = true;
    _yo = memberId;
    _registrado = false;
    try {
      final st = await (abrirAlmacen ?? ChatStorage.abrir)(memberId);
      // Se cerró la sesión mientras se abría: no se carga nada.
      if (sesion != _sesion) return;
      _st = st;
      await _cargarLocal();
      if (sesion != _sesion) return;
      if (_identidad != null && _miDispositivo != null) {
        // Este teléfono ya tiene sus llaves: lo guardado se ve de una vez y el
        // registro con el servidor sigue por detrás (al conectar). Lo que se
        // escriba mientras tanto espera en la fila de las llaves.
        listo = true;
        error = null;
        notifyListeners();
        unawaited(cargarChats());
        unawaited(_conectar());
        return;
      }
      // Primera vez en este teléfono: sin llaves registradas no hay con qué cifrar.
      await _registrarDispositivo();
      if (sesion != _sesion) return;
      _registrado = true;
      listo = true;
      error = null;
      notifyListeners();
      await cargarChats();
      unawaited(_conectar());
    } catch (e) {
      if (sesion != _sesion) return;
      error = e is MemberApiException ? e.message : 'No se pudo preparar el chat.';
      notifyListeners();
      _programarReintento();
    }
  }

  /// "Reintentar" en la pantalla de error: vuelve a empezar aunque ya se
  /// esté intentando por detrás.
  Future<void> reintentarInicio() async {
    final yo = _yo;
    if (yo == null) return;
    _reintento?.cancel();
    _activo = false;
    await iniciar(yo);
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
    // Primero se suelta todo (y se descarta lo que esté en camino): una
    // respuesta que llegue mientras se borra el disco ya no se pinta ni se
    // escribe en ningún lado.
    final st = _st;
    _st = null;
    _vaciar();
    _yo = null;
    await st?.borrarTodo();
  }

  /// Deja el motor sin nada de la cuenta que estaba (en memoria). Al subir
  /// [_sesion], lo que siga en camino para ella se descarta al llegar.
  void _vaciar() {
    _sesion++;
    _guardarLista?.cancel();
    _sesiones.clear();
    _dispositivos.clear();
    _mensajes.clear();
    _ultimos.clear();
    _pendientes.clear();
    _enVuelo.clear();
    _sinAceptar.clear();
    _filasDeCambios.clear();
    _ocultos.clear();
    _creaciones.clear();
    _lecturasPendientes.clear();
    chats = [];
    chatsCargados = false;
    sinRed = false;
    listo = false;
    _registrado = false;
    _identidad = null;
    _spk = null;
    _opks.clear();
    _siguienteOpk = 1;
    _miDispositivo = null;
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
    // La lista de chats de la última vez, para mostrarla sin esperar al servidor.
    try {
      final l = await st.leer('chats');
      if (l != null) {
        chats = ((l['l'] as List?) ?? const [])
            .map((e) => ChatResumen.fromJson((e as Map).cast<String, dynamic>()))
            .toList();
        for (final c in chats) {
          c.ultimo = _ultimos[c.id];
        }
        chatsCargados = true;
      }
    } catch (_) {
      // Una copia dañada no impide nada: llega la del servidor.
    }
  }

  Future<void> _guardarLlaves() => _st!.escribir('llaves', {
        'identidad': _identidad!.toJson(),
        'spk': {'id': _spk!.id, 'par': _spk!.par.toJson(), 'firma': b64(_spk!.firma)},
        'opks': _opks.map((k, v) => MapEntry('$k', v.toJson())),
        'sig': _siguienteOpk,
        'dev': _miDispositivo,
      });

  Future<void> _guardarSesiones() => _st?.escribir('sesiones', {'s': _sesiones}) ?? Future.value();
  Future<void> _guardarDispositivos() => _st?.escribir('dispositivos', {'d': _dispositivos}) ?? Future.value();
  Future<void> _guardarIndice() => _st?.escribir('indice', {
        'u': _ultimos.map((k, v) => MapEntry(k, v.toJson())),
        'p': _pendientes.toList(),
      }) ?? Future.value();

  /// La lista se guarda cifrada para mostrarla al instante la próxima vez.
  /// Los cambios seguidos se juntan en una sola escritura.
  void _guardarChatsLuego() {
    if (_st == null) return;
    _guardarLista?.cancel();
    _guardarLista = Timer(const Duration(milliseconds: 600), () => unawaited(_guardarChats()));
  }

  Future<void> _guardarChats() async {
    final st = _st;
    if (st == null) return;
    // Lo que todavía se está creando no se guarda: si la app se cierra antes,
    // el servidor dirá si quedó.
    await st.escribir('chats', {
      'l': chats.where((c) => !c.creando).map((c) => c.toJson()).toList(),
    });
  }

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
    final sesion = _sesion;
    final pedido = api.get<List<dynamic>>('/m/chat');
    try {
      // Con la lista ya a la vista, se actualiza por detrás con el indicador
      // de la esquina (sin alerta si no hay señal: lo de antes sigue sirviendo).
      final l = chatsCargados ? await Sincronia.I.seguir(pedido, silencioso: true) : await pedido;
      // Se cerró la sesión mientras llegaba: esa lista ya no es de quien está.
      if (sesion != _sesion) return;
      final nuevos = <ChatResumen>[];
      for (final e in l) {
        final c = _resumen((e as Map).cast<String, dynamic>());
        if (_ocultos.contains(c.id)) continue;
        nuevos.add(_conCambiosEnVuelo(c));
      }
      // Lo que se está creando en este teléfono sigue a la vista hasta que el
      // servidor lo confirme.
      final creando = chats.where((c) => c.creando && !nuevos.any((x) => x.id == c.id)).toList();
      chats = nuevos;
      for (final c in creando) {
        _alInicio(c);
      }
      _ordenarFijados();
      chatsCargados = true;
      sinRed = false;
      notifyListeners();
      _guardarChatsLuego();
    } catch (e) {
      if (sesion != _sesion) return;
      // Sin conexión se queda la lista anterior (con un aviso discreto).
      final red = Sincronia.esDeRed(e);
      if (!chatsCargados || sinRed != red) {
        chatsCargados = true;
        sinRed = red;
        notifyListeners();
      }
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
      silenciado: j['muted'] as bool? ?? false,
      silenciadoHasta: DateTime.tryParse(j['mutedUntil'] as String? ?? '')?.toLocal(),
      fijado: j['pinned'] as bool? ?? false,
      archivado: j['archived'] as bool? ?? false,
    );
  }

  ChatResumen? chat(String id) => chats.where((c) => c.id == id).firstOrNull;

  /// El chat directo que ya existe con esa persona, si está en la lista.
  String? directoCon(String memberId) {
    final yo = _yo;
    if (yo == null) return null;
    return chats.where((c) => c.directo && c.otro(yo)?.id == memberId).firstOrNull?.id;
  }

  /// ¿Se puede fijar uno más? (el servidor lo vuelve a revisar).
  bool get puedeFijarOtro => chats.where((c) => c.fijado).length < maxFijados;

  /// ¿Hay un cambio sin confirmar sobre [campo] de ese chat?
  bool enVuelo(String chatId, String campo) => _enVuelo.containsKey('$chatId|$campo');

  /// ¿El chat tiene algún cambio de la lista sin confirmar (silencio, fijado,
  /// archivo, nombre)?
  bool cambiando(String chatId) =>
      const ['silencio', 'fijado', 'archivo', 'titulo'].any((c) => enVuelo(chatId, c));

  /// Fijados arriba (en el orden en que vienen), luego el resto.
  void _ordenarFijados() {
    if (!chats.any((c) => c.fijado)) return;
    chats = [...chats.where((c) => c.fijado), ...chats.where((c) => !c.fijado)];
  }

  /// Arriba de la lista: de primero si está fijado; si no, justo después de
  /// los fijados.
  void _alInicio(ChatResumen c) {
    chats.remove(c);
    chats.insert(c.fijado ? 0 : chats.where((x) => x.fijado).length, c);
  }

  /// En su lugar: fijado, de primero; si no, después de los fijados según la
  /// fecha de su último mensaje.
  void _colocar(ChatResumen c) {
    chats.remove(c);
    if (c.fijado) {
      chats.insert(0, c);
      return;
    }
    final f = c.fecha;
    var i = chats.indexWhere((x) => !x.fijado && !x.fecha.isAfter(f));
    if (i < 0) i = chats.length;
    chats.insert(i, c);
  }

  ChatResumen _conCambiosEnVuelo(ChatResumen c) {
    final prefijo = '${c.id}|';
    for (final e in _enVuelo.entries) {
      if (e.key.startsWith(prefijo)) e.value.$2(c);
    }
    return c;
  }

  /// Pone la versión del servidor de un chat en su lugar (o arriba si es
  /// nuevo), sin perder lo que se está cambiando en el teléfono.
  ChatResumen _poner(ChatResumen c) {
    _conCambiosEnVuelo(c);
    final i = chats.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      final antes = chats[i];
      chats[i] = c;
      if (antes.fijado != c.fijado) _colocar(c);
    } else {
      _alInicio(c);
    }
    return c;
  }

  Future<String> abrirDirecto(String memberId) async {
    // Si ya existe, se entra sin preguntarle al servidor.
    final ya = directoCon(memberId);
    if (ya != null) return ya;
    final sesion = _sesion;
    final r = await api.post<Map<String, dynamic>>('/m/chat/direct/$memberId');
    if (sesion != _sesion) return r['id'] as String;
    final c = _poner(_resumen(r));
    notifyListeners();
    _guardarChatsLuego();
    return c.id;
  }

  Future<String> crearGrupo(String titulo, List<String> ids, {bool canal = false}) async {
    final sesion = _sesion;
    final r = await api.post<Map<String, dynamic>>('/m/chat/groups', {
      'title': titulo,
      'memberIds': ids,
      'kind': canal ? 'CHANNEL' : 'GROUP',
    });
    if (sesion != _sesion) return r['id'] as String;
    final c = _poner(_resumen(r));
    notifyListeners();
    _guardarChatsLuego();
    return c.id;
  }

  static List<String> _omitidos(Object? r) =>
      r is Map ? ((r['skipped'] as List?) ?? const []).map((e) => '$e').toList() : const [];

  /// Crea un grupo o canal con un [id] hecho en el teléfono. Aparece en la
  /// lista en el acto (con "Creando…") y se puede entrar y escribir de una
  /// vez: los mensajes esperan a que el servidor lo cree. Si se repite con el
  /// mismo id, el servidor devuelve el que ya existe (no lo duplica).
  /// [alOmitir] recibe a quienes no quedaron por su privacidad.
  Future<bool> crearGrupoYa({
    required String id,
    required String titulo,
    required List<MiembroChat> miembros,
    bool canal = false,
    void Function(List<String> omitidos)? alOmitir,
    String? accion,
    VoidCallback? alAccion,
  }) {
    final yo = _yo;
    var sesion = _sesion;
    return optimista<Map<String, dynamic>>(
      aplicar: () {
        sesion = _sesion;
        final antes = _creaciones[id];
        if (antes == null || antes.isCompleted) {
          final espera = Completer<void>();
          // Si nadie alcanzó a escribir, que el fallo no quede suelto.
          espera.future.ignore();
          _creaciones[id] = espera;
        }
        if (chat(id) == null) {
          _alInicio(ChatResumen(
            id: id,
            kind: canal ? 'CHANNEL' : 'GROUP',
            title: titulo,
            miembros: [...miembros],
            noLeidos: 0,
            soyAdmin: true,
            actividad: DateTime.now(),
            creando: true,
          ));
        }
        notifyListeners();
      },
      // Un reintento que cae después de cerrar sesión ya no sale: lo crearía
      // con la cuenta que esté ahora.
      tarea: () => sesion != _sesion
          ? Future.value(const <String, dynamic>{})
          : api.post<Map<String, dynamic>>('/m/chat/groups', {
              'id': id,
              'title': titulo,
              'memberIds': miembros.where((m) => m.id != yo).map((m) => m.id).toList(),
              'kind': canal ? 'CHANNEL' : 'GROUP',
            }),
      confirmar: (r) {
        if (sesion != _sesion) return;
        _poner(_resumen(r));
        final espera = _creaciones.remove(id);
        if (espera != null && !espera.isCompleted) espera.complete();
        notifyListeners();
        _guardarChatsLuego();
        final omitidos = _omitidos(r);
        if (omitidos.isNotEmpty) alOmitir?.call(omitidos);
      },
      revertir: (_) {
        if (sesion != _sesion) return;
        chats.removeWhere((c) => c.id == id && c.creando);
        final espera = _creaciones.remove(id);
        if (espera != null && !espera.isCompleted) espera.completeError(StateError('El grupo no se creó.'));
        notifyListeners();
      },
      queFallo: canal ? 'No se pudo crear el canal' : 'No se pudo crear el grupo',
      accion: accion,
      alAccion: alAccion,
    );
  }

  Future<void> refrescarChat(String id) async {
    final sesion = _sesion;
    try {
      final r = await api.get<Map<String, dynamic>>('/m/chat/$id');
      if (sesion != _sesion || _ocultos.contains(id)) return;
      _poner(_resumen(r));
      notifyListeners();
      _guardarChatsLuego();
    } catch (_) {}
  }

  /* ───────────── Cambios inmediatos sobre un chat ───────────── */

  /// Un cambio que se ve en el acto: el servidor lo confirma por detrás y, si
  /// lo rechaza, vuelve a lo que tiene el servidor (con el aviso de
  /// [optimista]). Dos cambios seguidos sobre lo mismo (archivar y deshacer)
  /// salen en orden y manda el último: uno que ya fue reemplazado no se
  /// manda, ni siquiera en un reintento, para que el último llegue de último.
  ///
  /// [recordar] guarda lo de antes cada vez que se aplica (también al tocar
  /// "Reintentar"); [parche] se vuelve a aplicar sobre cada lista nueva que
  /// llegue mientras tanto, así que no debe recordar nada.
  Future<bool> _cambio({
    required String chatId,
    required String campo,
    void Function(ChatResumen c)? recordar,
    required void Function(ChatResumen c) parche,
    void Function(ChatResumen c)? mover,
    required void Function(ChatResumen c) deshacer,
    required Future<dynamic> Function() tarea,
    void Function(ChatResumen c, dynamic r)? confirmar,
    required String queFallo,
  }) {
    final clave = '$chatId|$campo';
    var mio = 0;
    var sesion = _sesion;
    return optimista<dynamic>(
      aplicar: () {
        mio = ++_turno;
        sesion = _sesion;
        final c = chat(chatId);
        if (c != null) {
          recordar?.call(c);
          parche(c);
          mover?.call(c);
        }
        _enVuelo[clave] = (mio, parche);
        (_sinAceptar[clave] ??= []).add((mio, deshacer));
        notifyListeners();
      },
      tarea: () {
        final antes = _filasDeCambios[clave] ?? Future<void>.value();
        // Se revisa justo antes de salir, también en cada reintento: si
        // entretanto se pidió otro cambio sobre lo mismo (o ya se resolvió
        // uno posterior, o se cerró la sesión), este ya no se manda. Si
        // saliera después, el servidor se quedaría con lo que la persona ya
        // deshizo.
        final esta = antes.then<dynamic>(
          (_) => _enVuelo[clave]?.$1 == mio ? tarea() : Future<dynamic>.value(_omitido),
        );
        _filasDeCambios[clave] = esta.then((_) {}, onError: (Object _) {});
        return esta;
      },
      confirmar: (r) {
        if (sesion != _sesion) return;
        // No salió: su deshacer queda guardado por si el último también falla.
        if (identical(r, _omitido)) return;
        // El servidor ya tiene este valor: lo anterior ya no hay que deshacerlo.
        _sinAceptar[clave]?.removeWhere((e) => e.$1 <= mio);
        final ultimo = _enVuelo[clave]?.$1 == mio;
        if (ultimo) {
          _enVuelo.remove(clave);
          _sinAceptar.remove(clave);
        }
        final c = chat(chatId);
        if (c != null && ultimo) confirmar?.call(c, r);
        notifyListeners();
        _guardarChatsLuego();
      },
      revertir: (_) {
        if (sesion != _sesion) return;
        // Si después se pidió otro cambio sobre lo mismo, manda ese (y el
        // deshacer de este queda guardado por si ese también falla).
        if (_enVuelo[clave]?.$1 != mio) return;
        _enVuelo.remove(clave);
        // Del último hacia atrás, todo lo que el servidor no aceptó: queda el
        // último valor que sí aceptó, o el de antes de empezar.
        final sinAceptar = _sinAceptar.remove(clave) ?? const [];
        final c = chat(chatId);
        if (c != null) {
          for (final e in sinAceptar.reversed) {
            e.$2(c);
          }
        }
        notifyListeners();
      },
      queFallo: queFallo,
    );
  }

  static MiembroChat? _miembro(ChatResumen c, String id) => c.miembros.where((m) => m.id == id).firstOrNull;

  /// Silencia el chat: '8h', '1w' o 'always'. El servidor deja de mandar
  /// avisos de él a este hermano.
  Future<bool> silenciar(String chatId, String duracion) {
    final ahora = DateTime.now();
    final hasta = switch (duracion) {
      '8h' => ahora.add(const Duration(hours: 8)),
      '1w' => ahora.add(const Duration(days: 7)),
      _ => null,
    };
    ({bool si, DateTime? hasta})? antes;
    return _cambio(
      chatId: chatId,
      campo: 'silencio',
      recordar: (c) => antes = (si: c.silenciado, hasta: c.silenciadoHasta),
      parche: (c) {
        c.silenciado = true;
        c.silenciadoHasta = hasta;
      },
      deshacer: (c) {
        c.silenciado = antes?.si ?? false;
        c.silenciadoHasta = antes?.hasta;
      },
      tarea: () => api.put<dynamic>('/m/chat/$chatId/mute', {'duration': duracion}),
      confirmar: (c, r) {
        if (r is Map && r['muted'] is bool) {
          c.silenciado = r['muted'] as bool;
          c.silenciadoHasta = DateTime.tryParse(r['mutedUntil'] as String? ?? '')?.toLocal();
        }
      },
      queFallo: 'No se pudo silenciar el chat',
    );
  }

  Future<bool> dejarDeSilenciar(String chatId) {
    ({bool si, DateTime? hasta})? antes;
    return _cambio(
      chatId: chatId,
      campo: 'silencio',
      recordar: (c) => antes = (si: c.silenciado, hasta: c.silenciadoHasta),
      parche: (c) {
        c.silenciado = false;
        c.silenciadoHasta = null;
      },
      deshacer: (c) {
        c.silenciado = antes?.si ?? true;
        c.silenciadoHasta = antes?.hasta;
      },
      tarea: () => api.delete<dynamic>('/m/chat/$chatId/mute'),
      queFallo: 'No se pudieron activar los avisos del chat',
    );
  }

  /// Fija o desfija. Al fijarlo sube de primero; si el servidor no lo acepta
  /// (por ejemplo, ya hay tres), vuelve al mismo lugar.
  Future<bool> fijar(String chatId, bool si) {
    var donde = -1;
    return _cambio(
      chatId: chatId,
      campo: 'fijado',
      parche: (c) => c.fijado = si,
      mover: (c) {
        // El lugar se mira antes de mover (aplicar ya cambió el dato, no la lista).
        donde = chats.indexOf(c);
        _colocar(c);
      },
      deshacer: (c) {
        c.fijado = !si;
        if (donde < 0) return;
        chats.remove(c);
        chats.insert(donde.clamp(0, chats.length), c);
      },
      tarea: () => si ? api.put<dynamic>('/m/chat/$chatId/pin') : api.delete<dynamic>('/m/chat/$chatId/pin'),
      confirmar: (c, r) {
        if (r is Map && r['pinned'] is bool && r['pinned'] != c.fijado) {
          c.fijado = r['pinned'] as bool;
          _colocar(c);
        }
      },
      queFallo: si ? 'No se pudo fijar el chat' : 'No se pudo desfijar el chat',
    );
  }

  /// Archiva o saca de Archivados. Un mensaje nuevo de otra persona lo saca
  /// solo (el servidor hace lo mismo).
  Future<bool> archivar(String chatId, bool si) => _cambio(
        chatId: chatId,
        campo: 'archivo',
        parche: (c) => c.archivado = si,
        deshacer: (c) => c.archivado = !si,
        tarea: () => si ? api.put<dynamic>('/m/chat/$chatId/archive') : api.delete<dynamic>('/m/chat/$chatId/archive'),
        confirmar: (c, r) {
          if (r is Map && r['archived'] is bool) c.archivado = r['archived'] as bool;
        },
        queFallo: si ? 'No se pudo archivar el chat' : 'No se pudo sacar el chat de Archivados',
      );

  /// Cambia el nombre de un grupo o canal (solo administradores).
  Future<bool> renombrar(String chatId, String titulo) {
    ({String? t})? antes;
    return _cambio(
      chatId: chatId,
      campo: 'titulo',
      recordar: (c) => antes = (t: c.title),
      parche: (c) => c.title = titulo,
      deshacer: (c) {
        final a = antes;
        if (a != null) c.title = a.t;
      },
      tarea: () => api.patch<dynamic>('/m/chat/$chatId', {'title': titulo}),
      confirmar: (c, r) {
        // El servidor devuelve el chat ya cambiado: no hace falta pedirlo otra vez.
        if (r is Map) _poner(_resumen(r.cast<String, dynamic>()));
      },
      queFallo: 'No se pudo cambiar el nombre',
    );
  }

  /// Agrega hermanos a un grupo: aparecen en el acto (atenuados) y se
  /// confirman con lo que devuelva el servidor. [alOmitir] recibe a quienes
  /// no se pudo agregar por su privacidad.
  Future<bool> agregarMiembros(
    String chatId,
    List<MiembroChat> nuevos, {
    void Function(List<String> omitidos)? alOmitir,
  }) {
    final ids = nuevos.map((m) => m.id).toList();
    return _cambio(
      chatId: chatId,
      campo: 'agregar:${ids.join(',')}',
      parche: (c) {
        for (final n in nuevos) {
          if (c.miembros.any((m) => m.id == n.id)) continue;
          c.miembros = [
            ...c.miembros,
            MiembroChat(id: n.id, displayName: n.displayName, photoUrl: n.photoUrl, admin: false)..agregando = true,
          ];
        }
      },
      deshacer: (c) {
        c.miembros = c.miembros.where((m) => !(m.agregando && ids.contains(m.id))).toList();
        // Un servidor anterior pudo agregar a unos sí y a otros no: se trae
        // cómo quedó de verdad.
        unawaited(refrescarChat(chatId));
      },
      tarea: () => api.post<dynamic>('/m/chat/$chatId/members', {'memberIds': ids}),
      confirmar: (c, r) {
        if (r is Map) {
          _poner(_resumen(r.cast<String, dynamic>()));
        } else {
          for (final m in c.miembros) {
            if (ids.contains(m.id)) m.agregando = false;
          }
          unawaited(refrescarChat(chatId));
        }
        final omitidos = _omitidos(r);
        if (omitidos.isNotEmpty) alOmitir?.call(omitidos);
      },
      queFallo: ids.length == 1 ? 'No se pudo agregar a esa persona' : 'No se pudo agregar a los hermanos',
    );
  }

  /// Saca a alguien del grupo: su fila se pliega en el acto y, si el servidor
  /// no lo acepta, vuelve a su lugar.
  Future<bool> sacarMiembro(String chatId, String memberId) {
    final c0 = chat(chatId);
    final nombre = c0 == null ? null : _miembro(c0, memberId)?.displayName;
    return _cambio(
      chatId: chatId,
      campo: 'sacar:$memberId',
      parche: (c) => _miembro(c, memberId)?.saliendo = true,
      deshacer: (c) => _miembro(c, memberId)?.saliendo = false,
      tarea: () => api.delete<dynamic>('/m/chat/$chatId/members/$memberId'),
      confirmar: (c, _) {
        c.miembros = c.miembros.where((m) => m.id != memberId).toList();
        // Si se fue el último administrador, el servidor nombra a otro.
        unawaited(refrescarChat(chatId));
      },
      queFallo: nombre == null ? 'No se pudo sacar a esa persona del grupo' : 'No se pudo sacar a $nombre del grupo',
    );
  }

  /// Nombra o quita de administrador.
  Future<bool> cambiarRol(String chatId, String memberId, bool admin) => _cambio(
        chatId: chatId,
        campo: 'rol:$memberId',
        parche: (c) {
          final m = _miembro(c, memberId);
          if (m == null) return;
          m.admin = admin;
          m.cambiandoRol = true;
        },
        deshacer: (c) {
          final m = _miembro(c, memberId);
          if (m == null) return;
          m.admin = !admin;
          m.cambiandoRol = false;
        },
        tarea: () => api.put<dynamic>('/m/chat/$chatId/members/$memberId/role', {'role': admin ? 'ADMIN' : 'MEMBER'}),
        confirmar: (c, _) => _miembro(c, memberId)?.cambiandoRol = false,
        queFallo: admin ? 'No se pudo nombrar administrador' : 'No se pudo quitar de administradores',
      );

  /// Salir de un grupo o canal: desaparece de la lista en el acto; si el
  /// servidor no lo acepta, vuelve a su mismo lugar.
  Future<bool> salir(String chatId) {
    ChatResumen? quitado;
    var donde = 0;
    final yo = _yo;
    var sesion = _sesion;
    return optimista<dynamic>(
      aplicar: () {
        sesion = _sesion;
        final c = chat(chatId);
        _ocultos.add(chatId);
        if (c == null) return;
        quitado = c;
        donde = chats.indexOf(c);
        chats.remove(c);
        notifyListeners();
      },
      // Un reintento que cae después de cerrar sesión ya no sale.
      tarea: () => sesion != _sesion ? Future<dynamic>.value() : api.delete<dynamic>('/m/chat/$chatId/members/$yo'),
      confirmar: (_) {
        if (sesion != _sesion) return;
        _ocultos.remove(chatId);
        chats.removeWhere((c) => c.id == chatId);
        notifyListeners();
        _guardarChatsLuego();
      },
      revertir: (_) {
        if (sesion != _sesion) return;
        _ocultos.remove(chatId);
        final c = quitado;
        if (c != null && chat(chatId) == null) chats.insert(donde.clamp(0, chats.length), c);
        notifyListeners();
      },
      queFallo: 'No se pudo salir del grupo',
    );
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

  /// Agrega un mensaje y avisa a la pantalla antes de guardarlo cifrado, para
  /// que la burbuja salga en el mismo instante. Devuelve false si ya estaba.
  Future<bool> _agregar(MensajeLocal m) async {
    final l = await mensajes(m.chatId);
    if (l.any((x) => x.id == m.id)) return false;
    l.add(m);
    l.sort((a, b) => a.creado.compareTo(b.creado));
    _ultimos[m.chatId] = l.last;
    final c = chat(m.chatId);
    if (c != null) {
      c.ultimo = l.last;
      if (!m.mio && chatAbierto != m.chatId) c.noLeidos++;
      // Un mensaje nuevo de otra persona saca el chat de Archivados (el
      // servidor hace lo mismo), salvo que se esté archivando justo ahora.
      if (!m.mio && m.tipo != 'sistema' && c.archivado && !enVuelo(c.id, 'archivo')) c.archivado = false;
      // Los fijados no se mueven entre sí; los demás suben.
      if (!c.fijado) _alInicio(c);
      _guardarChatsLuego();
    } else {
      unawaited(refrescarChat(m.chatId));
    }
    notifyListeners();
    await _guardarChat(m.chatId);
    await _guardarIndice();
    return true;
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
    // Vuelve a la fila: si tampoco hay señal ahora, sale solo al reconectar.
    _pendientes.add('${m.chatId}/${m.id}');
    notifyListeners();
    await _guardarIndice();
    await _despachar(m);
  }

  Future<void> _despachar(MensajeLocal m) async {
    // Si se cierra la sesión a mitad de camino, el mensaje no sale con la
    // cuenta que entre después ni se escribe en su almacén.
    final sesion = _sesion;
    try {
      // Archivo: se cifra y se sube primero (una sola vez).
      if (m.media != null && m.media!['url'] == null) {
        final ruta = m.media!['local'] as String?;
        if (ruta == null) throw StateError('Falta el archivo.');
        final c = await cifrarArchivo(await File(ruta).readAsBytes());
        if (sesion != _sesion) return;
        final form = FormData.fromMap({'file': MultipartFile.fromBytes(c.datos, filename: 'cifrado.bin')});
        final r = await api.upload<Map<String, dynamic>>('/m/chat/media', form);
        if (sesion != _sesion) return;
        m.media = {...m.media!, 'url': r['url'], 'clave': c.clave, 'nonce': c.nonce, 'sha': c.sha};
        await _guardarChat(m.chatId);
      }
      // Grupo recién creado en el teléfono: se espera a que el servidor lo cree.
      final creando = _creaciones[m.chatId];
      if (creando != null) await creando.future;
      final carga = utf8.encode(jsonEncode({
        'v': 1,
        't': m.tipo,
        if (m.texto != null) 'x': m.texto,
        if (m.media != null) 'm': Map.of(m.media!)..remove('local'),
      }));
      final r = await _enCola(() {
        if (sesion != _sesion) throw StateError('Se cerró la sesión.');
        return _enviarCifrado(m.chatId, m.id, carga);
      });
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
    if (sesion != _sesion) return;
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
    // Si se cierra la sesión mientras tanto, esta conexión no sigue ni se
    // reprograma: la cuenta que entre abre la suya.
    final sesion = _sesion;
    try {
      // Al abrir con llaves guardadas, el registro quedó para este momento.
      if (!_registrado) {
        await _registrarDispositivo();
        if (sesion != _sesion) return;
        _registrado = true;
      }
      await _sincronizar();
      if (sesion != _sesion) return;
      _corte = CancelToken();
      final r = await api.stream('/m/chat/stream', cancel: _corte);
      conectado = true;
      notifyListeners();
      // Volvió la señal: la lista se pone al día (y se quita el aviso).
      if (sinRed) unawaited(cargarChats());
      // Red de seguridad: si algún aviso en vivo se pierde, el mensaje igual
      // llega en la siguiente revisión de la bandeja.
      _revision?.cancel();
      _revision = Timer.periodic(const Duration(seconds: 20), (_) {
        if (_activo) unawaited(_sincronizar().catchError((_) {}));
      });
      unawaited(_reenviarPendientes());
      unawaited(_ponerseAlDia());
      unawaited(_repetirLecturas());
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
    if (sesion != _sesion) return;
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
          _guardarChatsLuego();
        } else {
          await refrescarChat(d['chatId'] as String);
          // Si cambiaron los miembros, la lista de teléfonos se vuelve a pedir al enviar.
        }
    }
  }

  /// Lo que llegó mientras no había conexión.
  Future<void> _sincronizar() async {
    final sesion = _sesion;
    final l = await api.get<List<dynamic>>('/m/chat/inbox');
    for (final e in l) {
      if (sesion != _sesion) return;
      await _recibir((e as Map).cast<String, dynamic>(), confirmar: false);
    }
    if (sesion != _sesion) return;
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
    // Llegó para la sesión de antes: no se descifra con las llaves de otra
    // cuenta ni se guarda en su almacén.
    final sesion = _sesion;
    MensajeLocal m;
    try {
      final carga = await _enCola(() {
        if (sesion != _sesion) throw StateError('Se cerró la sesión.');
        return _descifrar(autor, dev, Sobre.decodificar(texto));
      });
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
    if (sesion != _sesion) return;
    await _alLlegar(m, confirmar: confirmar);
  }

  /// Lo que pasa con un mensaje ya descifrado: se agrega, se confirma la
  /// entrega y, si su chat está abierto, queda leído.
  Future<void> _alLlegar(MensajeLocal m, {required bool confirmar}) async {
    final nuevo = await _agregar(m);
    if (nuevo && !m.mio && m.tipo != 'sistema') _llegadas.add(m);
    if (confirmar) {
      try {
        await api.post<void>('/m/chat/inbox/ack', {'messageIds': [m.id]});
      } catch (_) {}
    }
    if (chatAbierto == m.chatId) unawaited(marcarLeido(m.chatId));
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
    for (final c in chats.where((c) => c.miembros.any((m) => m.id == memberId)).toList()) {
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
    final contaba = c != null && c.noLeidos != 0;
    if (contaba) {
      c.noLeidos = 0;
      notifyListeners();
    }
    String? hasta;
    if (sinLeer.isNotEmpty) {
      for (final m in sinLeer) {
        m.leido = true;
      }
      await _guardarChat(chatId);
      hasta = sinLeer.last.id;
    } else if (contaba) {
      // El servidor aún cuenta como sin leer algo que aquí ya se vio (un aviso
      // anterior no llegó): se le repite hasta el último recibido.
      hasta = l.where((m) => !m.mio && m.tipo != 'sistema').lastOrNull?.id;
    }
    if (hasta != null) await _avisarLeido(chatId, hasta);
  }

  Future<void> _avisarLeido(String chatId, String hasta) async {
    try {
      await api.post<void>('/m/chat/$chatId/read', {'upTo': hasta});
      _lecturasPendientes.remove(chatId);
    } catch (_) {
      // Se repite al reconectar: si no, el contador volvería y quien escribió
      // no vería los chulitos azules.
      _lecturasPendientes[chatId] = hasta;
    }
  }

  Future<void> _repetirLecturas() async {
    for (final e in Map.of(_lecturasPendientes).entries) {
      await _avisarLeido(e.key, e.value);
    }
  }

  /* ───────────── Archivos ───────────── */

  /// ¿El adjunto ya está en el teléfono (propio o bajado antes)? Con el ahorro
  /// de datos, solo esos se abren solos.
  Future<bool> archivoEnTelefono(Map<String, dynamic> media, String mensajeId) async {
    final local = media['local'] as String?;
    if (local != null && await File(local).exists()) return true;
    final st = _st;
    if (st == null) return false;
    return st.cacheMedia(mensajeId).exists();
  }

  Future<Uint8List> archivo(Map<String, dynamic> media, String mensajeId) async {
    final local = media['local'] as String?;
    if (local != null && await File(local).exists()) return File(local).readAsBytes();
    final cache = _st?.cacheMedia(mensajeId);
    final Uint8List cifrado;
    if (cache != null && await cache.exists()) {
      cifrado = await cache.readAsBytes();
    } else {
      cifrado = Uint8List.fromList(await api.bytes(media['url'] as String));
      await cache?.writeAsBytes(cifrado, flush: true);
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
    for (final c in chats.where((c) => !c.creando).toList()) {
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

  /* ───────────── Pruebas ───────────── */

  /// Deja el motor listo sin disco ni llaves, con [chats] y [mensajes] dados.
  /// Sirve para probar las pantallas: un texto a un chat sin teléfonos
  /// registrados sale sin cifrar nada.
  @visibleForTesting
  void prepararParaPruebas(
    String yo, {
    List<ChatResumen> chats = const [],
    Map<String, List<MensajeLocal>> mensajes = const {},
  }) {
    detener();
    _st = null;
    // Como una sesión nueva: lo que quedó en camino de antes se descarta.
    _vaciar();
    _yo = yo;
    _registrado = true;
    listo = true;
    error = null;
    conectado = true;
    chatAbierto = null;
    chatsCargados = true;
    _cola = Future.value();
    _mensajes.addAll(mensajes.map((k, v) => MapEntry(k, [...v])));
    for (final e in _mensajes.entries) {
      if (e.value.isNotEmpty) _ultimos[e.key] = e.value.last;
    }
    this.chats = [...chats];
    for (final c in this.chats) {
      c.ultimo = _ultimos[c.id];
    }
    notifyListeners();
  }

  /// Para pruebas: un mensaje de otra persona que acaba de llegar (ya
  /// descifrado), por el mismo camino que uno real.
  @visibleForTesting
  Future<void> simularLlegada(MensajeLocal m) => _alLlegar(m, confirmar: false);

  @override
  void dispose() {
    detener();
    _guardarLista?.cancel();
    unawaited(_llegadas.close());
    super.dispose();
  }
}
