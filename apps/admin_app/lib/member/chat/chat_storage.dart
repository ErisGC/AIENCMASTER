import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'almacen_seguro.dart';

/// Almacenamiento del chat en el teléfono: claves, sesiones y mensajes, todo
/// cifrado con AES-256-GCM. La clave maestra vive en el Keystore de Android
/// o el Keychain de iPhone (ver [AlmacenSeguro]). Si el sistema no deja
/// guardarla, la clave vale solo mientras la app esté abierta: nunca se
/// escribe en las preferencias de la app, y [claveVolatil] lo avisa para
/// que la pantalla le diga a la persona que el chat no quedará guardado.
class ChatStorage {
  ChatStorage._(this._dir, this._clave);

  final Directory _dir;
  final SecretKey _clave;
  static final _aes = AesGcm.with256bits();

  static const _kClave = 'aienc_chat_clave';

  /// Nombres de archivo permitidos: sin separadores ni puntos, así un id que
  /// venga del servidor no puede salirse de la carpeta.
  static final _nombreValido = RegExp(r'^[A-Za-z0-9_-]{1,160}$');

  /// Para pruebas: una carpeta y una clave dadas.
  static Future<ChatStorage> enCarpeta(Directory dir, List<int> clave) async {
    await dir.create(recursive: true);
    return ChatStorage._(dir, SecretKey(clave));
  }

  static Future<ChatStorage> abrir(String memberId) async {
    if (!_nombreValido.hasMatch(memberId)) throw ArgumentError('Cuenta no válida.');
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

  /* ───────────── Clave maestra ───────────── */

  /// Una sola lectura para toda la app: el chat y las dos memorias de listas
  /// la piden a la vez al arrancar, y cada una no debe crear su propia clave.
  static Future<List<int>>? _claveEnCurso;
  static bool _volatil = false;

  /// El almacén seguro del sistema no respondió: la clave maestra vive solo
  /// en la memoria y lo que se cifre con ella no se podrá leer al volver a
  /// abrir la app.
  static bool get claveVolatil => _volatil;

  static Future<List<int>> _claveMaestra() => _claveEnCurso ??= _leerClave();

  static Future<List<int>> _leerClave() async {
    final seguro = AlmacenSeguro.I;
    // Versiones anteriores pudieron dejarla en las preferencias.
    SharedPreferences? prefs;
    String? vieja;
    try {
      prefs = await SharedPreferences.getInstance();
      vieja = prefs.getString(_kClave);
    } catch (_) {}
    Object? ultimo;
    for (var intento = 0; intento < 2; intento++) {
      try {
        var guardada = await seguro.read(key: _kClave);
        if (guardada == null) {
          // Si quedó una en las preferencias, se pasa al almacén seguro para
          // no perder lo que ya estaba cifrado con ella.
          guardada = vieja ?? _nueva();
          await seguro.write(key: _kClave, value: guardada);
        }
        await _quitarDePreferencias(prefs, vieja);
        _volatil = false;
        return base64Decode(guardada);
      } catch (e) {
        ultimo = e;
        if (intento == 0) await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    // Sin almacén seguro: la clave queda solo en memoria. Nunca se escribe en
    // las preferencias, y la que hubiera allí se borra.
    await _quitarDePreferencias(prefs, vieja);
    _volatil = true;
    debugPrint('Chat: el almacén seguro del teléfono no respondió ($ultimo). '
        'Lo cifrado vale solo mientras la app esté abierta.');
    return base64Decode(vieja ?? _nueva());
  }

  static String _nueva() => base64Encode(List.generate(32, (_) => Random.secure().nextInt(256)));

  static Future<void> _quitarDePreferencias(SharedPreferences? prefs, String? vieja) async {
    if (prefs == null || vieja == null) return;
    try {
      await prefs.remove(_kClave);
    } catch (_) {}
  }

  /// Para pruebas: olvida la clave leída para volver a pedirla.
  @visibleForTesting
  static void reiniciarClave() {
    _claveEnCurso = null;
    _volatil = false;
  }

  /// Para pruebas: la clave maestra, como la pide el chat.
  @visibleForTesting
  static Future<List<int>> claveMaestraParaPruebas() => _claveMaestra();

  /* ───────────── Archivos ───────────── */

  File _archivo(String nombre) {
    if (!_nombreValido.hasMatch(nombre)) throw ArgumentError('Nombre de archivo no válido.');
    return File('${_dir.path}${Platform.pathSeparator}$nombre.bin');
  }

  Future<Map<String, dynamic>?> leer(String nombre) async {
    try {
      final f = _archivo(nombre);
      if (!await f.exists()) return null;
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
  ///
  /// Con [estricto], un fallo (disco lleno, por ejemplo) llega a quien
  /// escribe: el envío de un mensaje lo usa para no mandar nada con un
  /// estado del cifrado que no quedó guardado, porque al reiniciar se
  /// repetiría la misma clave. Sin él, el fallo se ignora. La fila sigue
  /// andando en los dos casos.
  Future<void> escribir(String nombre, Map<String, dynamic> datos, {bool estricto = false}) {
    final anterior = _filas[nombre] ?? Future<void>.value();
    final esta = anterior.then((_) => _escribir(nombre, datos));
    _filas[nombre] = esta.catchError((Object _) {});
    return estricto ? esta : esta.catchError((Object _) {});
  }

  Future<void> _escribir(String nombre, Map<String, dynamic> datos) async {
    final destino = _archivo(nombre);
    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(utf8.encode(jsonEncode(datos)), secretKey: _clave, nonce: nonce);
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
    final anterior = _filas[nombre] ?? Future<void>.value();
    final esta = anterior.then((_) async {
      final f = _archivo(nombre);
      if (await f.exists()) await f.delete();
    }).catchError((Object _) {});
    _filas[nombre] = esta;
    return esta;
  }

  /// Copia cifrada de un adjunto (foto, audio, documento), para no bajarlo
  /// dos veces. Guarda los bytes tal como están en la nube: ilegibles sin la
  /// clave que viaja dentro del mensaje.
  File cacheMedia(String id) {
    if (!_nombreValido.hasMatch(id)) throw ArgumentError('Id de archivo no válido.');
    return File('${_dir.path}${Platform.pathSeparator}media_$id');
  }

  Future<void> borrarTodo() async {
    if (await _dir.exists()) await _dir.delete(recursive: true);
  }
}
