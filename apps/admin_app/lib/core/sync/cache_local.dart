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

  String? get cuenta => _cuenta;

  /// Fija la cuenta activa. Si cambia, se olvida lo de la anterior (también
  /// en el disco): en un teléfono solo queda la memoria de una cuenta por modo.
  Future<void> usarCuenta(String? id) {
    if (id == _cuenta) return _listo ? Future.value() : (_abriendo ?? Future.value());
    final abrir = _cambiar(id);
    _abriendo = abrir;
    return abrir;
  }

  Future<void> _cambiar(String? id) async {
    _memoria.clear();
    _almacen = null;
    _cuenta = id;
    _listo = false;
    if (id == null) {
      _listo = true;
      return;
    }
    final carpeta = _carpetaDe(id);
    try {
      await _borrarOtras(carpeta);
      final a = await (abrirAlmacen ?? ChatStorage.abrirCarpeta)(['memoria', modo, carpeta]);
      if (_cuenta == id) _almacen = a;
    } catch (_) {
      // Sin disco cifrado: la memoria vale mientras la app siga abierta.
    } finally {
      if (_cuenta == id) _listo = true;
    }
  }

  static String _carpetaDe(String id) =>
      sha256.convert(utf8.encode(id)).toString().substring(0, 24);

  Future<void> _borrarOtras(String propia) async {
    try {
      final raiz = await (carpetaRaiz ?? getApplicationSupportDirectory)();
      final dir = Directory([raiz.path, 'memoria', modo].join(Platform.pathSeparator));
      if (!await dir.exists()) return;
      await for (final e in dir.list()) {
        if (e is Directory && !e.path.endsWith(propia)) {
          await e.delete(recursive: true);
        }
      }
    } catch (_) {
      // Si no se pudo limpiar, se intenta en el próximo inicio de sesión.
    }
  }

  static String _nombre(String clave) =>
      sha256.convert(utf8.encode(clave)).toString().substring(0, 32);

  /// Lo último guardado con esa clave, o null.
  Future<Object?> leer(String clave) async {
    if (_cuenta == null) return null;
    if (_memoria.containsKey(clave)) return _memoria[clave];
    if (!_listo) await _abriendo;
    final a = _almacen;
    if (a == null) return null;
    final m = await a.leer(_nombre(clave));
    if (m == null || _cuenta == null) return null;
    final v = m['v'];
    _memoria[clave] = v;
    return v;
  }

  /// Lo que haya en memoria ahora mismo, sin tocar el disco (para pintar el
  /// primer cuadro sin parpadeo).
  Object? enMemoria(String clave) => _cuenta == null ? null : _memoria[clave];

  /// Guarda (en memoria enseguida y en el disco por detrás).
  void guardar(String clave, Object? json) {
    if (_cuenta == null) return;
    _memoria[clave] = json;
    _almacen?.escribir(_nombre(clave), {'v': json});
  }

  /// Quita una clave (o todas las que empiecen por [prefijo]) de la memoria
  /// rápida. Lo del disco se reemplaza en el siguiente refresco.
  void invalidar(String prefijo) {
    _memoria.removeWhere((k, _) => k.startsWith(prefijo));
  }

  /// Borra lo guardado (memoria y disco) sin cerrar la sesión: la próxima
  /// vez cada pantalla vuelve a traer todo del servidor.
  Future<void> vaciar() async {
    final id = _cuenta;
    final a = _almacen;
    _memoria.clear();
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

  /// Cierre de sesión: se borra todo lo de este modo.
  Future<void> olvidar() async {
    final a = _almacen;
    _memoria.clear();
    _almacen = null;
    _cuenta = null;
    _abriendo = null;
    _listo = false;
    try {
      await a?.borrarTodo();
    } catch (_) {
      // Se limpia en el próximo inicio de sesión (ver _borrarOtras).
    }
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
