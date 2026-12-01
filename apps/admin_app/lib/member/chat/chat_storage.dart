import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Almacenamiento del chat en el teléfono: claves, sesiones y mensajes, todo
/// cifrado con AES-256-GCM. La clave maestra vive en el Keystore de Android
/// o el Keychain de iPhone (flutter_secure_storage); si el sistema no lo
/// permite, se guarda en las preferencias de la app como último recurso.
class ChatStorage {
  ChatStorage._(this._dir, this._clave);

  final Directory _dir;
  final SecretKey _clave;
  static final _aes = AesGcm.with256bits();

  static const _kClave = 'aienc_chat_clave';

  /// Para pruebas: una carpeta y una clave dadas.
  static Future<ChatStorage> enCarpeta(Directory dir, List<int> clave) async {
    await dir.create(recursive: true);
    return ChatStorage._(dir, SecretKey(clave));
  }

  static Future<ChatStorage> abrir(String memberId) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}chat${Platform.pathSeparator}$memberId');
    await dir.create(recursive: true);
    return ChatStorage._(dir, SecretKey(await _claveMaestra()));
  }

  /// Otra carpeta cifrada con la misma clave maestra (la memoria local de las
  /// listas, por ejemplo). [partes] son subcarpetas dentro de la de la app.
  static Future<ChatStorage> abrirCarpeta(List<String> partes) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory([base.path, ...partes].join(Platform.pathSeparator));
    await dir.create(recursive: true);
    return ChatStorage._(dir, SecretKey(await _claveMaestra()));
  }

  /// Carpeta donde vive este almacenamiento (para medir lo que ocupa).
  Directory get carpeta => _dir;

  static Future<List<int>> _claveMaestra() async {
    String? guardada;
    const seguro = FlutterSecureStorage();
    try {
      guardada = await seguro.read(key: _kClave);
      if (guardada == null) {
        guardada = base64Encode(List.generate(32, (_) => Random.secure().nextInt(256)));
        await seguro.write(key: _kClave, value: guardada);
      }
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      guardada = prefs.getString(_kClave);
      if (guardada == null) {
        guardada = base64Encode(List.generate(32, (_) => Random.secure().nextInt(256)));
        await prefs.setString(_kClave, guardada);
      }
    }
    return base64Decode(guardada);
  }

  File _archivo(String nombre) => File('${_dir.path}${Platform.pathSeparator}$nombre.bin');

  Future<Map<String, dynamic>?> leer(String nombre) async {
    final f = _archivo(nombre);
    if (!await f.exists()) return null;
    try {
      final b = await f.readAsBytes();
      final plano = await _aes.decrypt(
        SecretBox(
          Uint8List.sublistView(b, 12, b.length - 16),
          nonce: Uint8List.sublistView(b, 0, 12),
          mac: Mac(Uint8List.sublistView(b, b.length - 16)),
        ),
        secretKey: _clave,
      );
      return jsonDecode(utf8.decode(plano)) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Escrituras en fila por archivo: dos guardados seguidos del mismo chat
  /// no se pisan.
  final Map<String, Future<void>> _filas = {};
  int _n = 0;

  /// Escritura atómica: primero un temporal propio, luego se reemplaza.
  Future<void> escribir(String nombre, Map<String, dynamic> datos) {
    final anterior = _filas[nombre] ?? Future.value();
    final esta = anterior.then((_) => _escribir(nombre, datos)).catchError((_) {});
    _filas[nombre] = esta;
    return esta;
  }

  Future<void> _escribir(String nombre, Map<String, dynamic> datos) async {
    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(utf8.encode(jsonEncode(datos)), secretKey: _clave, nonce: nonce);
    final destino = _archivo(nombre);
    final tmp = File('${destino.path}.${_n++}.tmp');
    await tmp.writeAsBytes([...nonce, ...box.cipherText, ...box.mac.bytes], flush: true);
    try {
      await tmp.rename(destino.path);
    } on FileSystemException {
      // En Windows (pruebas) no se puede renombrar encima: se borra antes.
      if (await destino.exists()) await destino.delete();
      await tmp.rename(destino.path);
    }
  }

  /// Borra un archivo. Va en la misma fila que las escrituras de ese nombre:
  /// una escritura que todavía no terminaba no lo vuelve a crear después.
  Future<void> borrar(String nombre) {
    final anterior = _filas[nombre] ?? Future.value();
    final esta = anterior.then((_) async {
      final f = _archivo(nombre);
      if (await f.exists()) await f.delete();
    }).catchError((_) {});
    _filas[nombre] = esta;
    return esta;
  }

  /// Copia cifrada de un archivo recibido (foto, audio), para no bajarlo dos veces.
  File cacheMedia(String id) => File('${_dir.path}${Platform.pathSeparator}media_$id');

  Future<void> borrarTodo() async {
    if (await _dir.exists()) await _dir.delete(recursive: true);
  }
}
