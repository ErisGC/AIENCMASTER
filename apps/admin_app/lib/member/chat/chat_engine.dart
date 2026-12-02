import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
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
///
/// Los de tipo 'sistema' los crea solo este teléfono (un mensaje que llega
/// de otra persona nunca puede serlo, ver [ChatEngine]).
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
    this.aviso,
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

  /// En un aviso del sistema, de qué es: [avisoCodigo] cuando cambió el
  /// código de seguridad de [autorId] (al tocarlo se abre la verificación).
  final String? aviso;

  static const avisoCodigo = 'codigo';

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
        if (aviso != null) 'av': aviso,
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
        aviso: j['av'] as String?,
      );
}

/// La copia de seguridad es de una versión anterior de la app (con PIN de
/// números) y ya no se puede abrir.
class RespaldoAntiguo implements Exception {
  const RespaldoAntiguo();

  @override
  String toString() =>
      'Esta copia se hizo con una versión anterior de la app y ya no se puede abrir. Guarda una copia nueva.';
}

/// La clave de la copia no abre la copia guardada.
class ClaveDeRespaldoIncorrecta implements Exception {
  const ClaveDeRespaldoIncorrecta();

  @override
  String toString() => 'La clave de la copia no es correcta.';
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

  /// Cada cuánto se cambia la clave prefirmada, y cuánto tiempo sigue
  /// sirviendo la anterior para los primeros mensajes que ya venían en camino.
  static const rotarClavePrefirmada = Duration(days: 7);
  static const graciaClavePrefirmada = Duration(days: 30);

  /// Tope de efímeras recordadas por clave prefirmada (para rechazar un
  /// mensaje inicial repetido) y de teléfonos recordados por persona.
  static const _maxEfimeras = 5000;
  static const _maxConocidos = 50;

  /// Lo más que puede pesar un adjunto que se manda (el servidor acepta 25 MB
  /// ya cifrado).
  static const maxAdjunto = 24 * 1024 * 1024;

  /// Ids que vienen del servidor (chat, mensaje, persona, teléfono). Se usan
  /// para nombrar archivos en el teléfono: nada de barras ni puntos.
  static final _idValido = RegExp(r'^[A-Za-z0-9_-]{1,80}$');
  static final _uuidChat = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$');

  ChatStorage? _st;
  String? _yo;
  String? _miDispositivo;
  Identidad? _identidad;
  _ClavePrefirmada? _spk;

  /// Claves prefirmadas anteriores, que siguen sirviendo un tiempo.
  final List<_ClavePrefirmada> _spkAnteriores = [];
  final Map<int, ParDh> _opks = {};
  int _siguienteOpk = 1;

  /// Cuándo se registró este teléfono por primera vez (ms). Un teléfono de la
  /// propia cuenta creado después es uno nuevo.
  int? _registradoEn;

  /// Por id de clave prefirmada, las efímeras de los mensajes iniciales ya
  /// aceptados: un mensaje inicial repetido no rehace la sesión.
  final Map<int, LinkedHashSet<String>> _efimerasVistas = {};

  /// deviceId → estado de la sesión con ese teléfono.
  final Map<String, Map<String, dynamic>> _sesiones = {};

  /// memberId → sus teléfonos conocidos.
  final Map<String, List<String>> _dispositivos = {};

  /// memberId → deviceId → {'ik': identidad, 'c': creado} de cada teléfono que
  /// este teléfono ha visto de esa persona. Con esto se nota cuando aparece
  /// uno nuevo o cambia una identidad. Se guarda cifrado.
  final Map<String, Map<String, Map<String, dynamic>>> _conocidos = {};

  /// Aviso pendiente de un teléfono nuevo en la propia cuenta.
  String? avisoCuenta;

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
    // Adjuntos propios que no alcanzaron a subirse: su copia sin cifrar
    // (en la carpeta temporal) también se borra.
    final locales = [
      for (final l in _mensajes.values)
        for (final m in l)
          if (m.media?['local'] is String) m.media!['local'] as String,
    ];
    _st = null;
    _vaciar();
    _yo = null;
    await st?.borrarTodo();
    // Por detrás: cerrar sesión no espera a que se limpie la carpeta temporal.
    unawaited(_borrarCopiasEnClaro(locales));
  }

  /* ───────────── Archivos sin cifrar en la carpeta temporal ───────────── */

  List<String>? _temporales;

  /// Carpetas donde la cámara, la galería, el selector de documentos y la
  /// grabadora dejan sus copias. Solo ahí se leen o se borran archivos
  /// "locales": nunca en otra parte del teléfono.
  Future<List<String>> _carpetasTemporales() async {
    final ya = _temporales;
    if (ya != null) return ya;
    final l = <String>[];
    try {
      l.add((await getTemporaryDirectory()).absolute.path);
    } catch (_) {}
    try {
      l.add(Directory.systemTemp.absolute.path);
    } catch (_) {}
    return _temporales = l;
  }

  /// ¿[ruta] está dentro de una carpeta temporal de la app (sin `..`)?
  Future<bool> _enCarpetaTemporal(String ruta) async {
    final f = File(ruta);
    if (!f.isAbsolute) return false;
    final partes = ruta.split(RegExp(r'[/\\]'));
    if (partes.any((p) => p == '..' || p == '.')) return false;
    final r = f.absolute.path;
    for (final c in await _carpetasTemporales()) {
      if (c.isEmpty) continue;
      final base = c.endsWith(Platform.pathSeparator) ? c : '$c${Platform.pathSeparator}';
      if (r.startsWith(base)) return true;
    }
    return false;
  }

  /// Borra la copia sin cifrar de un adjunto propio, solo si está en la
  /// carpeta temporal (en una computadora, el selector de archivos da la ruta
  /// del original, que no se toca).
  Future<void> _borrarCopiaEnClaro(String ruta) async {
    try {
      if (await _enCarpetaTemporal(ruta)) await File(ruta).delete();
    } catch (_) {}
  }

  /// Al cerrar sesión: las copias sin cifrar de adjuntos propios y las notas
  /// de voz que hayan quedado en la carpeta temporal.
  Future<void> _borrarCopiasEnClaro(List<String> rutas) async {
    for (final r in rutas) {
      await _borrarCopiaEnClaro(r);
    }
    try {
      final dir = await getTemporaryDirectory();
      await for (final e in dir.list()) {
        final nombre = e.uri.pathSegments.isEmpty ? '' : e.uri.pathSegments.last;
        if (e is File && nombre.startsWith('nota_') && nombre.endsWith('.m4a')) {
          await e.delete();
        }
      }
    } catch (_) {}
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
    _spkAnteriores.clear();
    _opks.clear();
    _siguienteOpk = 1;
    _registradoEn = null;
    _efimerasVistas.clear();
    _conocidos.clear();
    avisoCuenta = null;
    _miDispositivo = null;
  }

  /// El teléfono no dejó guardar la clave del chat en su almacén seguro: lo
  /// de esta sesión no quedará guardado al cerrar la app.
  bool get almacenVolatil => ChatStorage.claveVolatil;

  Future<void> _cargarLocal() async {
    final st = _st!;
    final k = await st.leer('llaves');
    if (k != null) {
      _identidad = Identidad.fromJson((k['identidad'] as Map).cast<String, dynamic>());
      _spk = _ClavePrefirmada.fromJson((k['spk'] as Map).cast<String, dynamic>());
      _spkAnteriores
        ..clear()
        ..addAll(((k['spkAnt'] as List?) ?? const [])
            .map((e) => _ClavePrefirmada.fromJson((e as Map).cast<String, dynamic>())));
      _opks
        ..clear()
        ..addAll(((k['opks'] as Map?) ?? {}).map(
          (id, v) => MapEntry(int.parse(id as String), ParDh.fromJson((v as Map).cast<String, dynamic>())),
        ));
      _siguienteOpk = (k['sig'] as num?)?.toInt() ?? 1;
      _miDispositivo = k['dev'] as String?;
      _registradoEn = (k['reg'] as num?)?.toInt();
      _efimerasVistas
        ..clear()
        ..addAll(((k['eks'] as Map?) ?? {}).map(
          (id, v) => MapEntry(int.parse(id as String), LinkedHashSet<String>.of((v as List).cast<String>())),
        ));
    }
    final s = await st.leer('sesiones');
    _sesiones
      ..clear()
      ..addAll(((s?['s'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, (v as Map).cast<String, dynamic>())));
    final d = await st.leer('dispositivos');
    _dispositivos
      ..clear()
      ..addAll(((d?['d'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, (v as List).cast<String>())));
    _conocidos
      ..clear()
      ..addAll(((d?['k'] as Map?) ?? {}).map((m, v) => MapEntry(
            m as String,
            (v as Map).map((dev, x) => MapEntry(dev as String, (x as Map).cast<String, dynamic>())),
          )));
    avisoCuenta = d?['aviso'] as String?;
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

  Future<void> _guardarLlaves({bool estricto = false}) => _st?.escribir(
        'llaves',
        {
          'identidad': _identidad!.toJson(),
          'spk': _spk!.toJson(),
          if (_spkAnteriores.isNotEmpty) 'spkAnt': _spkAnteriores.map((k) => k.toJson()).toList(),
          'opks': _opks.map((k, v) => MapEntry('$k', v.toJson())),
          'sig': _siguienteOpk,
          'dev': _miDispositivo,
          if (_registradoEn != null) 'reg': _registradoEn,
          'eks': _efimerasVistas.map((k, v) => MapEntry('$k', v.toList())),
        },
        estricto: estricto,
      ) ??
      Future.value();

  Future<void> _guardarSesiones({bool estricto = false}) =>
      _st?.escribir('sesiones', {'s': _sesiones}, estricto: estricto) ?? Future.value();
  Future<void> _guardarDispositivos() => _st?.escribir('dispositivos', {
        'd': _dispositivos,
        'k': _conocidos,
        if (avisoCuenta != null) 'aviso': avisoCuenta,
      }) ??
      Future.value();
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

  Future<_ClavePrefirmada> _nuevaClavePrefirmada(int id) async {
    final par = await ParDh.nuevo();
    return _ClavePrefirmada(
      id: id,
      par: par,
      firma: await _identidad!.firmar(par.publica),
      creado: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Cambia la clave prefirmada cada [rotarClavePrefirmada]. Las anteriores
  /// sirven todavía [graciaClavePrefirmada] desde que se retiraron, para los
  /// primeros mensajes que ya venían en camino; después se olvidan, y con
  /// ellas sus efímeras vistas (un mensaje inicial con una clave olvidada ya
  /// no se abre, así que no hace falta recordarlas).
  @visibleForTesting
  Future<bool> rotarSiToca({DateTime? ahora}) async {
    final spk = _spk;
    if (spk == null || _identidad == null) return false;
    final t = (ahora ?? DateTime.now()).millisecondsSinceEpoch;
    var cambio = false;
    if (t - spk.creado > rotarClavePrefirmada.inMilliseconds) {
      _spkAnteriores.add(spk.retiradaEn(t));
      _spk = await _nuevaClavePrefirmada(spk.id + 1);
      cambio = true;
    }
    final vencidas = _spkAnteriores
        .where((k) => t - (k.retirada ?? 0) > graciaClavePrefirmada.inMilliseconds)
        .toList();
    for (final k in vencidas) {
      _spkAnteriores.remove(k);
      _efimerasVistas.remove(k.id);
      cambio = true;
    }
    return cambio;
  }

  bool get _tocaRotar {
    final spk = _spk;
    return spk != null && DateTime.now().millisecondsSinceEpoch - spk.creado > rotarClavePrefirmada.inMilliseconds;
  }

  /// La clave prefirmada con ese id, si todavía sirve.
  _ClavePrefirmada? _clavePrefirmada(int id) {
    if (_spk?.id == id) return _spk;
    return _spkAnteriores.where((k) => k.id == id).firstOrNull;
  }

  /// Para pruebas: ids de las claves prefirmadas que todavía sirven (la
  /// actual primero).
  @visibleForTesting
  List<int> get clavesPrefirmadasVigentes => [if (_spk != null) _spk!.id, ..._spkAnteriores.map((k) => k.id)];

  Future<void> _registrarDispositivo() => _enCola(() async {
        final nuevo = _identidad == null;
        if (nuevo) {
          _identidad = await Identidad.nueva();
          _spk = await _nuevaClavePrefirmada(1);
          _registradoEn = DateTime.now().millisecondsSinceEpoch;
        } else {
          await rotarSiToca();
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
    final i = l.indexWhere((x) => x.id == m.id);
    if (i >= 0) {
      // Un sobre falso con el mismo id dejó el aviso de error: el verdadero
      // (que sí se pudo autenticar) lo reemplaza.
      if (l[i].tipo != 'error' || m.tipo == 'error' || l[i].mio || m.mio) return false;
      l.removeAt(i);
    }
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
        final f = File(ruta);
        if (await f.length() > maxAdjunto) throw StateError('El archivo es demasiado grande.');
        final c = await cifrarArchivo(await f.readAsBytes());
        if (sesion != _sesion) return;
        final form = FormData.fromMap({
          // Con el chat, el servidor revisa que la persona esté en él (no se
          // manda si el grupo todavía se está creando).
          if (_uuidChat.hasMatch(m.chatId) && !_creaciones.containsKey(m.chatId)) 'chatId': m.chatId,
          'file': MultipartFile.fromBytes(c.datos, filename: 'cifrado.bin'),
        });
        final r = await api.upload<Map<String, dynamic>>('/m/chat/media', form);
        if (sesion != _sesion) return;
        // Para verlo u oírlo después queda la copia cifrada (la misma que
        // está en la nube), y la copia sin cifrar de la carpeta temporal se
        // borra: una nota de voz enviada no se queda legible en el disco.
        try {
          await _st?.cacheMedia(m.id).writeAsBytes(c.datos, flush: true);
        } catch (_) {}
        m.media = {...m.media!, 'url': r['url'], 'clave': c.clave, 'nonce': c.nonce, 'sha': c.sha}..remove('local');
        await _guardarChat(m.chatId);
        await _borrarCopiaEnClaro(ruta);
      }
      // Grupo recién creado en el teléfono: se espera a que el servidor lo cree.
      final creando = _creaciones[m.chatId];
      if (creando != null) await creando.future;
      final carga = utf8.encode(jsonEncode({
        'v': versionProtocolo,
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
    // El mensaje queda atado a este chat, a su id, a mí y a este teléfono.
    final contexto = contextoDeMensaje(
      chatId: chatId,
      mensajeId: id,
      autorId: _yo!,
      dispositivoId: _miDispositivo ?? '',
    );
    for (var intento = 0; intento < 3; intento++) {
      final sobres = <Map<String, dynamic>>[];
      for (final mid in miembros) {
        for (final dev in _dispositivos[mid] ?? const <String>[]) {
          if (dev == _miDispositivo) continue;
          final s = await _cifrarPara(dev, carga, contexto);
          if (s != null) sobres.add({'deviceId': dev, 'ciphertext': s});
        }
      }
      // Si el estado del cifrado no quedó guardado, no se manda: al reiniciar
      // se volvería a usar la misma clave con otro texto.
      await _guardarSesiones(estricto: true);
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
    // Si ya se conocía algún teléfono de esta persona, uno nuevo (o una
    // identidad distinta) se avisa. La primera vez se confía en lo que hay.
    final antes = _conocidos[memberId]?.isNotEmpty ?? false;
    var cambio = false;
    for (final e in l) {
      final j = (e as Map).cast<String, dynamic>();
      final p = PaqueteDePreclaves.fromJson(j);
      if (!_idValido.hasMatch(p.deviceId) || p.deviceId == _miDispositivo) continue;
      ids.add(p.deviceId);
      final ik = b64(p.identidadDh);
      final actual = _sesiones[p.deviceId];
      // Sesión nueva solo si no hay una, si cambió la identidad de ese
      // teléfono o si antes figuraba como de otra persona.
      if (actual == null || actual['ik'] != ik || actual['m'] != memberId) {
        final (sesion, x) = await X3dh.iniciar(_identidad!, p);
        _sesiones[p.deviceId] = {
          's': sesion.toJson(),
          'm': memberId,
          'ik': ik,
          'is': b64(p.identidadFirma),
          'x': x.toJson(),
        };
      }
      final creado = DateTime.tryParse(j['createdAt'] as String? ?? '');
      if (_anotarLlave(memberId, p.deviceId, ik, creado: creado, habiaAntes: antes)) cambio = true;
    }
    _dispositivos[memberId] = ids;
    await _guardarSesiones();
    await _guardarDispositivos();
    if (cambio) unawaited(_avisarCambioDeCodigo(memberId));
  }

  /// Anota la identidad [ik] del teléfono [dev] de [memberId]. Devuelve true
  /// si hay que avisar: el teléfono es nuevo o cambió su identidad, y de esa
  /// persona ya se conocía otro teléfono ([habiaAntes]). En la propia cuenta
  /// también se avisa la primera vez si el teléfono se creó después de este.
  bool _anotarLlave(String memberId, String dev, String ik, {DateTime? creado, required bool habiaAntes}) {
    final mapa = _conocidos[memberId] ??= {};
    final ya = mapa[dev];
    if (ya != null && ya['ik'] == ik) return false;
    mapa[dev] = {'ik': ik, if (creado != null) 'c': creado.toUtc().toIso8601String()};
    while (mapa.length > _maxConocidos) {
      mapa.remove(mapa.keys.first);
    }
    if (habiaAntes || ya != null) return true;
    final reg = _registradoEn;
    return memberId == _yo &&
        creado != null &&
        reg != null &&
        creado.isAfter(DateTime.fromMillisecondsSinceEpoch(reg).add(const Duration(minutes: 1)));
  }

  /// Avisa que cambió el código de seguridad de [memberId]: una línea en cada
  /// chat que tenga con esa persona, que al tocarla abre la verificación. Si
  /// es la propia cuenta, un solo aviso en la lista de chats.
  Future<void> _avisarCambioDeCodigo(String memberId) async {
    if (memberId == _yo) {
      avisoCuenta = 'Se agregó un teléfono nuevo a tu cuenta. Si no fuiste tú, ciérralo en '
          'Seguridad > Sesiones abiertas y cambia tu contraseña.';
      notifyListeners();
      await _guardarDispositivos();
      return;
    }
    final nombre = chats
            .expand((c) => c.miembros)
            .where((m) => m.id == memberId && m.displayName.trim().isNotEmpty)
            .firstOrNull
            ?.displayName ??
        'este hermano';
    await _avisoSistema(
      memberId,
      'Cambió el código de seguridad de $nombre. Toca para verificar.',
      aviso: MensajeLocal.avisoCodigo,
    );
  }

  /// La persona ya vio el aviso de un teléfono nuevo en su cuenta.
  Future<void> descartarAvisoCuenta() async {
    if (avisoCuenta == null) return;
    avisoCuenta = null;
    notifyListeners();
    await _guardarDispositivos();
  }

  Future<String?> _cifrarPara(String deviceId, List<int> carga, List<int> contexto) async {
    final e = _sesiones[deviceId];
    if (e == null) return null;
    final s = SesionRatchet.fromJson((e['s'] as Map).cast<String, dynamic>());
    final (h, c) = await s.cifrar(carga, contexto: contexto);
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
      // También se repite si ya toca cambiar la clave prefirmada (una app que
      // pasa semanas abierta).
      if (!_registrado || _tocaRotar) {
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
    final id = d['messageId'];
    final chatId = d['chatId'];
    final autor = d['senderId'];
    final dev = d['senderDeviceId'];
    // Los ids nombran archivos en el teléfono: uno raro (con barras o
    // puntos) no se guarda.
    if (id is! String || chatId is! String || autor is! String || dev is! String) return;
    if (![id, chatId, autor, dev].every(_idValido.hasMatch)) return;
    final creado = DateTime.tryParse(d['createdAt'] as String? ?? '')?.toLocal() ?? DateTime.now();
    final texto = d['ciphertext'] as String?;
    if (texto == null) return;
    // Llegó para la sesión de antes: no se descifra con las llaves de otra
    // cuenta ni se guarda en su almacén.
    final sesion = _sesion;
    MensajeLocal m;
    try {
      // Lo que dice el servidor (chat, id, autor, teléfono) tiene que ser lo
      // mismo que el que escribió ató al mensaje; si no, no se abre.
      final contexto = contextoDeMensaje(chatId: chatId, mensajeId: id, autorId: autor, dispositivoId: dev);
      final carga = await _enCola(() {
        if (sesion != _sesion) throw StateError('Se cerró la sesión.');
        return _descifrar(autor, dev, Sobre.decodificar(texto), contexto);
      });
      m = mensajeRecibido(
        id: id,
        chatId: chatId,
        autorId: autor,
        mio: autor == _yo,
        creado: creado,
        carga: jsonDecode(utf8.decode(carga)),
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

  Future<List<int>> _descifrar(String autor, String dev, Sobre sobre, List<int> contexto) async {
    final e = _sesiones[dev];
    // Un teléfono es de una sola persona: si el servidor dice que este
    // mensaje es de otra, no se abre con esa sesión.
    if (e != null && e['m'] != autor) throw StateError('Ese teléfono es de otra persona.');
    final x = sobre.x3dh;
    if (x != null) {
      final ek = b64(x.efimera);
      if (e != null && e['ek'] == ek) return _abrirYGuardar(e, sobre, contexto);
      final alt = (e?['alt'] as Map?)?.cast<String, dynamic>();
      if (alt != null && alt['ek'] == ek) {
        final plano = await _abrir(alt, sobre, contexto);
        e!['alt'] = alt;
        await _guardarSesiones();
        return plano;
      }
      // Primer mensaje de ese teléfono (o reinició la conversación).
      final spk = _clavePrefirmada(x.spkId);
      if (spk == null) throw StateError('Clave prefirmada desconocida.');
      // Un mensaje inicial que ya se aceptó no rehace la sesión (lo podría
      // repetir el servidor para romper la conversación).
      if (_efimerasVistas[x.spkId]?.contains(ek) ?? false) throw StateError('Mensaje inicial repetido.');
      final opk = x.opkId == null ? null : _opks[x.opkId];
      if (x.opkId != null && opk == null) throw StateError('Preclave ya usada.');
      final sesion = await X3dh.responder(_identidad!, spk.par, opk, x);
      final nueva = <String, dynamic>{
        's': sesion.toJson(),
        'm': autor,
        'ik': b64(x.identidadDh),
        'is': b64(x.identidadFirma),
        'ek': ek,
      };
      // Primero se autentica; solo entonces cambia algo.
      final plano = await _abrir(nueva, sobre, contexto);
      // Los dos escribieron por primera vez a la vez: el teléfono con el id
      // menor conserva la sesión que abrió y guarda esta aparte solo para
      // descifrar; el otro adopta esta. Así terminan en la misma sesión.
      final yoGano = e != null && e['x'] != null && (_miDispositivo ?? '').compareTo(dev) < 0;
      if (yoGano) {
        e['alt'] = {'s': nueva['s'], 'ek': ek};
      } else {
        _sesiones[dev] = nueva;
      }
      if (x.opkId != null) _opks.remove(x.opkId);
      final vistas = _efimerasVistas[x.spkId] ??= LinkedHashSet<String>();
      vistas.add(ek);
      while (vistas.length > _maxEfimeras) {
        vistas.remove(vistas.first);
      }
      await _guardarLlaves();
      final lista = _dispositivos[autor] ??= [];
      if (!lista.contains(dev)) lista.add(dev);
      final habiaAntes = _conocidos[autor]?.isNotEmpty ?? false;
      final avisar = _anotarLlave(autor, dev, b64(x.identidadDh), habiaAntes: habiaAntes);
      await _guardarDispositivos();
      await _guardarSesiones();
      if (avisar) unawaited(_avisarCambioDeCodigo(autor));
      return plano;
    }
    if (e == null) throw StateError('Sin sesión con ese teléfono.');
    try {
      final plano = await _abrirYGuardar(e, sobre, contexto);
      // Ya respondió: los siguientes mensajes no necesitan el encabezado inicial.
      if (e.remove('x') != null) await _guardarSesiones();
      return plano;
    } catch (_) {
      final alt = (e['alt'] as Map?)?.cast<String, dynamic>();
      if (alt == null) rethrow;
      final plano = await _abrir(alt, sobre, contexto);
      e['alt'] = alt;
      await _guardarSesiones();
      return plano;
    }
  }

  Future<List<int>> _abrirYGuardar(Map<String, dynamic> e, Sobre sobre, List<int> contexto) async {
    final plano = await _abrir(e, sobre, contexto);
    await _guardarSesiones();
    return plano;
  }

  Future<List<int>> _abrir(Map<String, dynamic> e, Sobre sobre, List<int> contexto) async {
    final s = SesionRatchet.fromJson((e['s'] as Map).cast<String, dynamic>());
    final plano = await s.descifrar(sobre.h, sobre.c, contexto: contexto);
    e['s'] = s.toJson();
    return plano;
  }

  Future<void> _avisoSistema(String memberId, String texto, {String? aviso}) async {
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
        aviso: aviso,
      ));
    }
  }

  /* ───────────── Lo que llega de otra persona no se cree ───────────── */

  /// Tipos que puede mandar otra persona. 'sistema' no: esos avisos los
  /// escribe solo este teléfono.
  static const _tiposRemotos = {'texto', 'foto', 'audio', 'archivo'};

  /// Tope de un texto recibido (en caracteres).
  static const _maxTexto = 20000;

  /// Arma el mensaje con lo que trae el contenido descifrado de otra
  /// persona, sin confiar en nada: solo los tipos conocidos, solo los campos
  /// esperados de un adjunto y nunca una ruta del teléfono ('local'). Lo que
  /// no cuadra se guarda como un aviso de error, no como el mensaje.
  @visibleForTesting
  static MensajeLocal mensajeRecibido({
    required String id,
    required String chatId,
    required String autorId,
    required bool mio,
    required DateTime creado,
    required Object? carga,
  }) {
    MensajeLocal error(String texto) => MensajeLocal(
          id: id,
          chatId: chatId,
          autorId: autorId,
          mio: mio,
          tipo: 'error',
          texto: texto,
          creado: creado,
          leido: mio,
        );
    if (carga is! Map || carga['v'] != versionProtocolo) return error('Mensaje no compatible.');
    final tipo = carga['t'];
    if (tipo is! String || !_tiposRemotos.contains(tipo)) return error('Mensaje no compatible.');
    var texto = carga['x'] is String ? carga['x'] as String : null;
    if (texto != null && texto.length > _maxTexto) texto = texto.substring(0, _maxTexto);
    Map<String, dynamic>? media;
    if (tipo != 'texto') {
      media = mediaRecibida(carga['m'], tipo: tipo);
      if (media == null) return error('Este adjunto no se puede abrir.');
    } else if (texto == null) {
      return error('Mensaje no compatible.');
    }
    return MensajeLocal(
      id: id,
      chatId: chatId,
      autorId: autorId,
      mio: mio,
      tipo: tipo,
      texto: texto,
      media: media,
      creado: creado,
      estado: EstadoMensaje.enviado,
      leido: mio,
    );
  }

  static final _base64 = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

  static bool _b64DeLargo(Object? v, int bytes) {
    if (v is! String || v.length > 64 || !_base64.hasMatch(v)) return false;
    try {
      return base64Decode(v).length == bytes;
    } catch (_) {
      return false;
    }
  }

  /// Solo los campos de un adjunto que de verdad se usan, revisados: la
  /// dirección en la nube de la AIENC, la clave (32 bytes), el nonce (12) y
  /// la huella SHA-256 (32), que son obligatorios; y el nombre, el tamaño y
  /// la duración, limpiados. Null si algo no cuadra.
  @visibleForTesting
  static Map<String, dynamic>? mediaRecibida(Object? raw, {required String tipo}) {
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String || !MemberApi.urlDeArchivoPermitida(url)) return null;
    if (!_b64DeLargo(raw['clave'], 32) || !_b64DeLargo(raw['nonce'], 12) || !_b64DeLargo(raw['sha'], 32)) {
      return null;
    }
    int? entero(Object? v, int max) {
      if (v is! num) return null;
      final n = v.toInt();
      return n < 0 || n > max ? null : n;
    }

    final size = entero(raw['size'], MemberApi.maxArchivo);
    final duracion = entero(raw['duracion'], 6 * 60 * 60 * 1000);
    return {
      'url': url,
      'clave': raw['clave'],
      'nonce': raw['nonce'],
      'sha': raw['sha'],
      if (raw['name'] is String) 'name': nombreSeguro(raw['name'] as String, porDefecto: _nombrePorTipo(tipo)),
      'size': ?size,
      'duracion': ?duracion,
    };
  }

  static String _nombrePorTipo(String tipo) => switch (tipo) {
        'foto' => 'foto.jpg',
        'audio' => 'nota.m4a',
        _ => 'Documento',
      };

  /// Un nombre de archivo que se puede ofrecer al guardar: sin carpetas
  /// (nada antes de la última barra), sin caracteres de control ni
  /// reservados, sin puntos al inicio y de 120 caracteres como mucho.
  static String nombreSeguro(String? nombre, {String porDefecto = 'Documento'}) {
    var n = (nombre ?? '').split(RegExp(r'[/\\]')).last;
    n = n.replaceAll(RegExp(r'[\x00-\x1f\x7f<>:"|?*]'), '').trim();
    n = n.replaceFirst(RegExp(r'^\.+'), '').trim();
    if (n.length > 120) {
      final punto = n.lastIndexOf('.');
      final ext = punto > 0 && n.length - punto <= 10 ? n.substring(punto) : '';
      n = '${n.substring(0, 120 - ext.length)}$ext';
    }
    return n.isEmpty ? porDefecto : n;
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

  /// La copia sin cifrar de un adjunto propio que todavía no se sube. Solo
  /// cuenta si el mensaje es de este teléfono ([MensajeLocal.mio]) y el
  /// archivo está en la carpeta temporal: una ruta nunca se toma de un
  /// mensaje de otra persona.
  Future<String?> _localPropio(MensajeLocal m) async {
    final local = m.media?['local'];
    if (!m.mio || local is! String) return null;
    if (!await _enCarpetaTemporal(local)) return null;
    return await File(local).exists() ? local : null;
  }

  /// ¿El adjunto ya está en el teléfono (propio o bajado antes)? Con el ahorro
  /// de datos, solo esos se abren solos.
  Future<bool> archivoEnTelefono(MensajeLocal m) async {
    if (m.media == null) return false;
    if (await _localPropio(m) != null) return true;
    final st = _st;
    if (st == null || !_idValido.hasMatch(m.id)) return false;
    return st.cacheMedia(m.id).exists();
  }

  /// Los bytes de un adjunto, descifrados en memoria. Si no está en el
  /// teléfono se baja de la nube (solo de la de la AIENC, ver
  /// [MemberApi.urlDeArchivoPermitida]) y se comprueba su huella antes de
  /// descifrarlo.
  Future<Uint8List> archivo(MensajeLocal m) async {
    final media = m.media;
    if (media == null) throw StateError('Sin archivo.');
    final local = await _localPropio(m);
    if (local != null) return File(local).readAsBytes();
    final clave = media['clave'];
    final nonce = media['nonce'];
    final sha = media['sha'];
    if (clave is! String || nonce is! String || sha is! String) throw StateError('Archivo no disponible.');
    final cache = _idValido.hasMatch(m.id) ? _st?.cacheMedia(m.id) : null;
    final Uint8List cifrado;
    if (cache != null && await cache.exists()) {
      cifrado = await cache.readAsBytes();
    } else {
      final url = media['url'];
      if (url is! String || !MemberApi.urlDeArchivoPermitida(url)) throw StateError('Archivo no disponible.');
      cifrado = await api.bytes(url);
      // Se comprueba antes de guardarlo: lo que no coincide no queda en el teléfono.
      final plano = await descifrarArchivo(cifrado, clave: clave, nonce: nonce, sha: sha);
      try {
        await cache?.writeAsBytes(cifrado, flush: true);
      } catch (_) {}
      return plano;
    }
    return descifrarArchivo(cifrado, clave: clave, nonce: nonce, sha: sha);
  }

  /* ───────────── Número de seguridad ───────────── */

  /// El número de seguridad con [memberId], sobre todos los teléfonos de los
  /// dos (los suyos y los míos). Antes de calcularlo se actualiza la lista de
  /// teléfonos de ambos; sin señal se usa la última conocida.
  Future<String?> numeroDeSeguridadCon(String memberId) async {
    final yo = _yo;
    final identidad = _identidad;
    if (yo == null || identidad == null) return null;
    try {
      await _enCola(() async {
        await _traerDispositivos(memberId);
        if (memberId != yo) await _traerDispositivos(yo);
      });
    } catch (_) {}
    List<List<int>> identidades(String quien) => [
          for (final d in _dispositivos[quien] ?? const <String>[])
            if (d != _miDispositivo && _sesiones[d]?['m'] == quien && _sesiones[d]?['ik'] is String)
              unb64(_sesiones[d]!['ik'] as String),
        ];
    final suyas = identidades(memberId);
    if (suyas.isEmpty) return null;
    return numeroDeSeguridadDeTodos(
      miId: yo,
      misIdentidades: [identidad.dh.publica, if (memberId != yo) ...identidades(yo)],
      suId: memberId,
      susIdentidades: suyas,
    );
  }

  /* ───────────── Copia de seguridad ───────────── */

  // Formato de la copia (versión 2):
  //   'AIENC' | 0x02 | memoria KiB (u32) | iteraciones (u8) | paralelismo (u8)
  //   | sal (16) | nonce (12) | texto cifrado | etiqueta GCM (16)
  // Clave: Argon2id de la clave de la copia que elige la persona (8
  // caracteres o más). Todo lo anterior al texto cifrado va como datos
  // asociados, así que no se puede cambiar sin que falle. Las copias de la
  // versión 1 (PIN de números, sin encabezado) ya no se abren.

  static const _magia = [0x41, 0x49, 0x45, 0x4e, 0x43]; // 'AIENC'
  static const _versionRespaldo = 2;
  static const _largoEncabezado = 5 + 1 + 4 + 1 + 1 + 16 + 12;

  /// Lo mínimo que debe tener la clave de la copia.
  static const minClaveRespaldo = 8;

  /// Costo de Argon2id: 64 MiB, 3 pasadas, 4 carriles. En un teléfono tarda
  /// unos segundos; para quien intente adivinar la clave, cada intento cuesta
  /// lo mismo. Las pruebas lo bajan.
  @visibleForTesting
  static ({int memoria, int iteraciones, int paralelismo}) parametrosRespaldo =
      (memoria: 65536, iteraciones: 3, paralelismo: 4);

  /// Se calcula en otro hilo para que la pantalla no se congele mientras tanto.
  static Future<SecretKey> _claveDeRespaldo(
    String clave,
    List<int> sal,
    int memoria,
    int iteraciones,
    int paralelismo,
  ) async =>
      SecretKey(await compute(_derivarClaveDeRespaldo, (
        clave: clave,
        sal: sal,
        memoria: memoria,
        iteraciones: iteraciones,
        paralelismo: paralelismo,
      )));

  static Future<List<int>> _derivarClaveDeRespaldo(
    ({String clave, List<int> sal, int memoria, int iteraciones, int paralelismo}) p,
  ) async {
    final k = await Argon2id(memory: p.memoria, parallelism: p.paralelismo, iterations: p.iteraciones, hashLength: 32)
        .deriveKey(secretKey: SecretKey(utf8.encode(p.clave)), nonce: p.sal);
    return k.extractBytes();
  }

  /// Por qué [clave] no sirve como clave de la copia, o null si sirve.
  static String? problemaDeClaveRespaldo(String clave) {
    final c = clave.trim();
    if (c.length < minClaveRespaldo) return 'La clave de la copia debe tener al menos $minClaveRespaldo caracteres.';
    if (c.split('').toSet().length == 1) return 'Usa una clave menos obvia: no repitas un solo carácter.';
    const series = ['0123456789', '9876543210', 'abcdefghijklmnopqrstuvwxyz', 'qwertyuiop', 'asdfghjkl'];
    final baja = c.toLowerCase();
    if (series.any((s) => s.contains(baja))) return 'Usa una clave menos obvia: no sigas una serie.';
    const comunes = {'password', 'contraseña', 'contrasena', '12345678', '123456789', 'iloveyou', 'aienc123', 'jesucristo', 'jesus123'};
    if (comunes.contains(baja)) return 'Esa clave es muy común. Elige otra.';
    return null;
  }

  /// Sube una copia cifrada de los mensajes (no de las claves: un teléfono
  /// nuevo tiene claves nuevas). Pide la contraseña de la cuenta (el
  /// servidor la comprueba antes de guardar) y la clave de la copia, que no
  /// sale del teléfono: sin ella nadie la puede abrir, ni la AIENC.
  Future<void> respaldar({required String contrasena, required String clave}) async {
    final problema = problemaDeClaveRespaldo(clave);
    if (problema != null) throw ArgumentError(problema);
    final todo = <String, dynamic>{};
    for (final c in chats.where((c) => !c.creando).toList()) {
      todo[c.id] = (await mensajes(c.id)).where((m) => m.tipo != 'error').map((m) {
        final j = m.toJson();
        final media = j['m'];
        if (media is Map) j['m'] = Map.of(media)..remove('local');
        return j;
      }).toList();
    }
    final blob = await cifrarRespaldo({'v': _versionRespaldo, 'yo': _yo, 'chats': todo}, clave.trim());
    await api.put<void>('/m/chat/backup', {'blob': blob, 'password': contrasena});
  }

  /// Cifra [datos] con la clave de la copia (formato versión 2).
  @visibleForTesting
  static Future<String> cifrarRespaldo(Map<String, dynamic> datos, String clave) async {
    final p = parametrosRespaldo;
    final sal = List.generate(16, (_) => Random.secure().nextInt(256));
    final aes = AesGcm.with256bits();
    final nonce = aes.newNonce();
    final encabezado = [
      ..._magia,
      _versionRespaldo,
      (p.memoria >> 24) & 0xff,
      (p.memoria >> 16) & 0xff,
      (p.memoria >> 8) & 0xff,
      p.memoria & 0xff,
      p.iteraciones,
      p.paralelismo,
      ...sal,
      ...nonce,
    ];
    final box = await aes.encrypt(
      utf8.encode(jsonEncode(datos)),
      secretKey: await _claveDeRespaldo(clave, sal, p.memoria, p.iteraciones, p.paralelismo),
      nonce: nonce,
      aad: encabezado,
    );
    return base64Encode([...encabezado, ...box.cipherText, ...box.mac.bytes]);
  }

  /// Abre una copia. Lanza [RespaldoAntiguo] si es de la versión anterior y
  /// [ClaveDeRespaldoIncorrecta] si la clave no la abre.
  @visibleForTesting
  static Future<Map<String, dynamic>> descifrarRespaldo(String blob, String clave) async {
    final Uint8List b;
    try {
      b = base64Decode(blob);
    } catch (_) {
      throw const ClaveDeRespaldoIncorrecta();
    }
    final conMagia = b.length > _largoEncabezado + 16 &&
        List.generate(_magia.length, (i) => b[i] == _magia[i]).every((x) => x);
    if (!conMagia) throw const RespaldoAntiguo();
    if (b[5] != _versionRespaldo) throw const RespaldoAntiguo();
    final memoria = (b[6] << 24) | (b[7] << 16) | (b[8] << 8) | b[9];
    final iteraciones = b[10];
    final paralelismo = b[11];
    // Límites para que una copia alterada no ponga a trabajar al teléfono sin fin.
    if (paralelismo < 1 || paralelismo > 8 || iteraciones < 1 || iteraciones > 10) {
      throw const ClaveDeRespaldoIncorrecta();
    }
    if (memoria < 8 * paralelismo || memoria > 256 * 1024) throw const ClaveDeRespaldoIncorrecta();
    final encabezado = Uint8List.sublistView(b, 0, _largoEncabezado);
    final sal = Uint8List.sublistView(b, 12, 28);
    final nonce = Uint8List.sublistView(b, 28, 40);
    try {
      final plano = await AesGcm.with256bits().decrypt(
        SecretBox(
          Uint8List.sublistView(b, _largoEncabezado, b.length - 16),
          nonce: nonce,
          mac: Mac(Uint8List.sublistView(b, b.length - 16)),
        ),
        secretKey: await _claveDeRespaldo(clave.trim(), sal, memoria, iteraciones, paralelismo),
        aad: encabezado,
      );
      return (jsonDecode(utf8.decode(plano)) as Map).cast<String, dynamic>();
    } on SecretBoxAuthenticationError {
      throw const ClaveDeRespaldoIncorrecta();
    }
  }

  /// Trae la copia y la mezcla con lo que haya. Pide la contraseña de la
  /// cuenta (el servidor la comprueba y limita los intentos) y la clave de
  /// la copia. Devuelve cuántos mensajes se recuperaron.
  Future<int> restaurar({required String contrasena, required String clave}) async {
    final r = await api.post<Map<String, dynamic>>('/m/chat/backup/descargar', {'password': contrasena});
    final todo = await descifrarRespaldo(r['blob'] as String, clave);
    if (todo['v'] != _versionRespaldo || todo['chats'] is! Map) throw const RespaldoAntiguo();
    final duenio = todo['yo'];
    if (duenio is String && _yo != null && duenio != _yo) {
      throw StateError('Esta copia es de otra cuenta.');
    }
    var n = 0;
    for (final e in (todo['chats'] as Map).entries) {
      final chatId = e.key;
      if (chatId is! String || !_idValido.hasMatch(chatId) || e.value is! List) continue;
      final l = await mensajes(chatId);
      for (final j in e.value as List) {
        final m = _mensajeDeRespaldo(j, chatId);
        if (m == null || l.any((x) => x.id == m.id)) continue;
        l.add(m);
        n++;
      }
      l.sort((a, b) => a.creado.compareTo(b.creado));
      if (l.isNotEmpty) _ultimos[chatId] = l.last;
      await _guardarChat(chatId);
    }
    await _guardarIndice();
    await cargarChats();
    return n;
  }

  /// Un mensaje de la copia, revisado como uno recibido: ids válidos, del
  /// chat en que viene, adjuntos solo de la nube de la AIENC y sin rutas del
  /// teléfono.
  MensajeLocal? _mensajeDeRespaldo(Object? j, String chatId) {
    if (j is! Map) return null;
    try {
      final m = MensajeLocal.fromJson(j.cast<String, dynamic>());
      if (m.chatId != chatId || !_idValido.hasMatch(m.id) || !_idValido.hasMatch(m.autorId)) return null;
      final mio = m.autorId == _yo;
      if (m.tipo == 'sistema') {
        return MensajeLocal(
          id: m.id,
          chatId: chatId,
          autorId: m.autorId,
          mio: false,
          tipo: 'sistema',
          texto: m.texto,
          creado: m.creado,
          leido: true,
          aviso: m.aviso == MensajeLocal.avisoCodigo ? m.aviso : null,
        );
      }
      if (!_tiposRemotos.contains(m.tipo)) return null;
      final media = m.tipo == 'texto' ? null : mediaRecibida(m.media, tipo: m.tipo);
      if (m.tipo != 'texto' && media == null) return null;
      return MensajeLocal(
        id: m.id,
        chatId: chatId,
        autorId: m.autorId,
        mio: mio,
        tipo: m.tipo,
        texto: m.texto,
        media: media,
        creado: m.creado,
        // Lo que no alcanzó a salir en el otro teléfono queda para reintentar.
        estado: m.estado == EstadoMensaje.enviando ? EstadoMensaje.fallido : m.estado,
        leido: true,
        leidoPor: m.leidoPor,
      );
    } catch (_) {
      return null;
    }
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

  /// Para pruebas: un sobre tal como lo entrega el servidor (cifrado), por el
  /// mismo camino que uno real.
  @visibleForTesting
  Future<void> recibirParaPruebas(Map<String, dynamic> sobre) => _recibir(sobre, confirmar: false);

  /// Para pruebas: copia del estado de la sesión con un teléfono.
  @visibleForTesting
  Map<String, dynamic>? sesionParaPruebas(String deviceId) {
    final e = _sesiones[deviceId];
    return e == null ? null : (jsonDecode(jsonEncode(e)) as Map).cast<String, dynamic>();
  }

  /// Para pruebas: olvida la sesión con un teléfono (como si se hubiera
  /// perdido) para que el siguiente envío abra una nueva.
  @visibleForTesting
  void olvidarSesionParaPruebas(String deviceId) {
    _sesiones.remove(deviceId);
    for (final l in _dispositivos.values) {
      l.remove(deviceId);
    }
    _dispositivos.removeWhere((_, l) => l.isEmpty);
  }

  /// Para pruebas: este teléfono en el servidor.
  @visibleForTesting
  String? get miDispositivo => _miDispositivo;

  /// Para pruebas: hace como si la clave prefirmada actual se hubiera creado
  /// en [cuando].
  @visibleForTesting
  void fecharClavePrefirmada(DateTime cuando) {
    final s = _spk;
    if (s == null) return;
    _spk = _ClavePrefirmada(id: s.id, par: s.par, firma: s.firma, creado: cuando.millisecondsSinceEpoch);
  }

  @override
  void dispose() {
    detener();
    _guardarLista?.cancel();
    unawaited(_llegadas.close());
    super.dispose();
  }
}

/// La clave prefirmada de este teléfono (X3DH): su par, la firma con la
/// identidad y cuándo se creó. [retirada] es cuándo dejó de ser la actual.
class _ClavePrefirmada {
  _ClavePrefirmada({required this.id, required this.par, required this.firma, required this.creado, this.retirada});

  final int id;
  final ParDh par;
  final Uint8List firma;
  final int creado;
  final int? retirada;

  _ClavePrefirmada retiradaEn(int ms) =>
      _ClavePrefirmada(id: id, par: par, firma: firma, creado: creado, retirada: ms);

  Map<String, dynamic> toJson() => {
        'id': id,
        'par': par.toJson(),
        'firma': b64(firma),
        'c': creado,
        if (retirada != null) 'r': retirada,
      };

  // Una clave guardada por una versión anterior no tiene fecha: cuenta como
  // vieja y se cambia en el siguiente arranque.
  factory _ClavePrefirmada.fromJson(Map<String, dynamic> j) => _ClavePrefirmada(
        id: (j['id'] as num).toInt(),
        par: ParDh.fromJson((j['par'] as Map).cast<String, dynamic>()),
        firma: unb64(j['firma'] as String),
        creado: (j['c'] as num?)?.toInt() ?? 0,
        retirada: (j['r'] as num?)?.toInt(),
      );
}
