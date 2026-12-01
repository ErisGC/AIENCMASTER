import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../member/chat/chat_storage.dart';

/// Memoria local de lo último que se vio de cada lista, para mostrarlo al
/// instante al abrir una pantalla mientras llega lo nuevo del servidor.
///
/// Va cifrada en el teléfono (AES-256-GCM, con la clave maestra del Keystore
/// de Android o el Keychain de iPhone) y separada por cuenta: cada modo
/// (administración y hermano) tiene la suya, y al cerrar sesión se borra.
/// Mientras no haya una cuenta activa no guarda ni devuelve nada.
///
/// Una lectura del servidor puede tardar más que un cambio de cuenta (alguien
/// sale y otra persona entra en el mismo teléfono). Por eso quien guarda la
/// respuesta de una petición anota el [turno] ANTES de pedir y lo pasa a
/// [guardar]: si la cuenta cambió entretanto, lo que llegó era de la anterior
/// y no se guarda.
class CacheLocal {
  CacheLocal(this.modo);

  /// "admin" o "hermano": nombre de la carpeta de cada modo.
  final String modo;

  static final CacheLocal admin = CacheLocal('admin');
  static final CacheLocal hermano = CacheLocal('hermano');

  /// Para pruebas: cómo se abre la carpeta cifrada de una cuenta.
  Future<ChatStorage> Function(List<String> partes)? abrirAlmacen;

  /// Para pruebas: la carpeta raíz de la memoria (para borrar las de otras
  /// cuentas). En la app es la carpeta de soporte.
  Future<Directory> Function()? carpetaRaiz;

  String? _cuenta;
  ChatStorage? _almacen;
  Future<void>? _abriendo;

  /// La apertura de la cuenta actual ya terminó. Evita esperar de nuevo un
  /// futuro viejo (en las pruebas pertenece a otro reloj falso y nunca
  /// avanzaría).
  bool _listo = false;
  final Map<String, Object?> _memoria = {};

  /// Sube cada vez que cambia la cuenta, se cierra la sesión o se vacía la
  /// memoria. Ver [turno].
  int _turno = 0;

  /// Claves que el servidor dijo que ya no existen o ya no se pueden ver: no
  /// se vuelven a sacar del disco hasta que se guarde algo nuevo con ellas.
  final Set<String> _borradas = {};

  /// Prefijos invalidados en esta sesión (ver [invalidar]).
  final Set<String> _prefijosInvalidos = {};

  String? get cuenta => _cuenta;

  /// Marca de la cuenta activa en este momento. Se anota antes de pedir algo
  /// al servidor y se pasa a [guardar] o [borrar] al recibir la respuesta: si
  /// entretanto cambió, esa respuesta ya no le corresponde a nadie aquí.
  int get turno => _turno;

  /// Fija la cuenta activa. Si cambia, se olvida lo de la anterior (también
  /// en el disco): en un teléfono solo queda la memoria de una cuenta por modo.
  Future<void> usarCuenta(String? id) {
    if (id == _cuenta) return _listo ? Future.value() : (_abriendo ?? Future.value());
    final abrir = _cambiar(id);
    _abriendo = abrir;
    return abrir;
  }

  /// Deja la memoria rápida en blanco y empieza un turno nuevo.
  void _nuevoTurno() {
    _turno++;
    _memoria.clear();
    _borradas.clear();
    _prefijosInvalidos.clear();
  }

  Future<void> _cambiar(String? id) async {
    _nuevoTurno();
    final t = _turno;
    _almacen = null;
    _cuenta = id;
    _listo = false;
    if (id == null) {
      _listo = true;
      return;
    }
    final carpeta = _carpetaDe(id);
    try {
      await _borrarCarpetas();
      final a = await (abrirAlmacen ?? ChatStorage.abrirCarpeta)(['memoria', modo, carpeta]);
      if (_turno == t) _almacen = a;
    } catch (_) {
      // Sin disco cifrado: la memoria vale mientras la app siga abierta.
    } finally {
      if (_turno == t) _listo = true;
    }
  }

  static String _carpetaDe(String id) =>
      sha256.convert(utf8.encode(id)).toString().substring(0, 24);

  /// Borra del disco la memoria de este modo, salvo la carpeta de la cuenta
  /// activa, si hay una.
  Future<void> _borrarCarpetas() async {
    try {
      final raiz = await (carpetaRaiz ?? getApplicationSupportDirectory)();
      final dir = Directory([raiz.path, 'memoria', modo].join(Platform.pathSeparator));
      if (!await dir.exists()) return;
      await for (final e in dir.list()) {
        if (e is! Directory) continue;
        // Se mira en cada paso: si alguien entró mientras se borraba, su
        // carpeta se respeta.
        final activa = _cuenta;
        if (activa != null && e.path.endsWith(_carpetaDe(activa))) continue;
        await e.delete(recursive: true);
      }
    } catch (_) {
      // Si no se pudo limpiar, se intenta en el próximo inicio o cierre de
      // sesión.
    }
  }

  static String _nombre(String clave) =>
      sha256.convert(utf8.encode(clave)).toString().substring(0, 32);

  /// ¿La respuesta del servidor dice que lo guardado con esa clave ya no se
  /// debe mostrar? 403: ya no se tiene permiso; 404 y 410: ya no existe.
  static bool yaNoSeMuestra(int status) =>
      status == 403 || status == 404 || status == 410;

  /// Lo último guardado con esa clave, o null.
  Future<Object?> leer(String clave) async {
    if (_cuenta == null) return null;
    if (_memoria.containsKey(clave)) return _memoria[clave];
    if (_borradas.contains(clave)) return null;
    final t = _turno;
    if (!_listo) await _abriendo;
    final a = _almacen;
    if (a == null || t != _turno) return null;
    final nombre = _nombre(clave);
    if (_prefijosInvalidos.any(clave.startsWith)) {
      // Invalidada y sin nada nuevo guardado: se borra del disco ahora que se
      // sabe su nombre.
      _borradas.add(clave);
      unawaited(a.borrar(nombre));
      return null;
    }
    final m = await a.leer(nombre);
    // Si la cuenta cambió (o se cerró la sesión) mientras se leía el disco,
    // lo leído era de la anterior: ni se entrega ni se recuerda.
    if (m == null || t != _turno) return null;
    // Mientras se leía pudo llegar algo más nuevo, o el aviso de que ya no
    // existe: gana eso, no lo viejo del disco.
    if (_memoria.containsKey(clave)) return _memoria[clave];
    if (_borradas.contains(clave)) return null;
    final v = m['v'];
    _memoria[clave] = v;
    return v;
  }

  /// Lo que haya en memoria ahora mismo, sin tocar el disco (para pintar el
  /// primer cuadro sin parpadeo).
  Object? enMemoria(String clave) => _cuenta == null ? null : _memoria[clave];

  /// Guarda (en memoria enseguida y en el disco por detrás).
  ///
  /// Con [turno] (el que se anotó antes de pedir), no guarda nada si desde
  /// entonces cambió la cuenta, se cerró la sesión o se vació la memoria.
  void guardar(String clave, Object? json, {int? turno}) {
    if (_cuenta == null) return;
    if (turno != null && turno != _turno) return;
    _borradas.remove(clave);
    _memoria[clave] = json;
    _almacen?.escribir(_nombre(clave), {'v': json});
  }

  /// Quita una clave de la memoria y del disco. Es para cuando el servidor
  /// dice que eso ya no existe o ya no se puede ver ([yaNoSeMuestra]): no
  /// debe volver a aparecer al abrir la pantalla. [turno], como en [guardar].
  void borrar(String clave, {int? turno}) {
    if (_cuenta == null) return;
    if (turno != null && turno != _turno) return;
    _memoria.remove(clave);
    _borradas.add(clave);
    final nombre = _nombre(clave);
    final a = _almacen;
    if (a != null) {
      unawaited(a.borrar(nombre));
    } else if (!_listo) {
      // La carpeta aún se está abriendo: se borra apenas abra, salvo que ya
      // se haya guardado algo nuevo con esa clave.
      final t = _turno;
      final abriendo = _abriendo;
      if (abriendo != null) {
        unawaited(abriendo.then((_) {
          if (t == _turno && _borradas.contains(clave)) _almacen?.borrar(nombre);
        }));
      }
    }
  }

  /// Quita una clave (o todas las que empiecen por [prefijo]) de la memoria
  /// y del disco: hasta que se guarde algo nuevo con ellas, [leer] no las
  /// devuelve. Como en el disco los nombres van cifrados, las que no estaban
  /// en memoria se borran del disco cuando alguien intenta leerlas en esta
  /// sesión; si nadie las lee, el siguiente refresco las reemplaza.
  void invalidar(String prefijo) {
    if (_cuenta == null) return;
    for (final k in _memoria.keys.where((k) => k.startsWith(prefijo)).toList()) {
      borrar(k);
    }
    _prefijosInvalidos.add(prefijo);
  }

  /// Borra lo guardado (memoria y disco) sin cerrar la sesión: la próxima
  /// vez cada pantalla vuelve a traer todo del servidor.
  Future<void> vaciar() async {
    final id = _cuenta;
    final a = _almacen;
    // Lo que llegue de peticiones anteriores ya no se guarda.
    _nuevoTurno();
    try {
      await a?.borrarTodo();
    } catch (_) {
      // Lo que no se pudo borrar se reemplaza en el siguiente refresco.
    }
    if (id != null && _cuenta == id) {
      // La carpeta se borró: se vuelve a abrir vacía para seguir guardando.
      _cuenta = null;
      await usarCuenta(id);
    }
  }

  /// Cierre de sesión: se borra todo lo de este modo, también lo de una
  /// cuenta que no se llegó a abrir en esta ejecución de la app (por ejemplo,
  /// si la sesión ya había vencido al arrancar).
  Future<void> olvidar() async {
    final a = _almacen;
    _nuevoTurno();
    _almacen = null;
    _cuenta = null;
    _abriendo = null;
    _listo = false;
    try {
      await a?.borrarTodo();
    } catch (_) {
      // Lo intenta de nuevo _borrarCarpetas, y si no, el próximo inicio de
      // sesión.
    }
    await _borrarCarpetas();
  }

  /// Bytes que ocupa en el disco.
  Future<int> tamano() async {
    final a = _almacen;
    if (a == null) return 0;
    return tamanoDe(a.carpeta);
  }

  static Future<int> tamanoDe(Directory dir) async {
    var total = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final e in dir.list(recursive: true)) {
        if (e is File) total += await e.length();
      }
    } catch (_) {
      // Lo que no se pudo medir no suma.
    }
    return total;
  }

  /// Clave estable para una lectura: ruta y parámetros ordenados.
  static String claveDe(String path, [Map<String, dynamic>? query]) {
    if (query == null || query.isEmpty) return 'GET $path';
    final orden = query.keys.where((k) => query[k] != null).toList()..sort();
    return 'GET $path?${orden.map((k) => '$k=${query[k]}').join('&')}';
  }
}
