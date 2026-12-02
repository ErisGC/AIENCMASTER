/// Cifrado de punta a punta del chat de hermanos.
///
/// Sigue las especificaciones públicas de Signal:
/// - X3DH (https://signal.org/docs/specifications/x3dh/) para abrir la
///   conversación con cada dispositivo, aunque esté desconectado.
/// - Double Ratchet (https://signal.org/docs/specifications/doubleratchet/)
///   para cada mensaje: cada uno con su propia clave, que se descarta.
///
/// Primitivas del paquete `cryptography` (Apache 2.0): X25519, Ed25519,
/// HKDF-SHA256, HMAC-SHA256 y AES-256-GCM. Aquí no se inventa ninguna
/// primitiva; esta implementación del protocolo debe pasar por una revisión
/// externa antes del lanzamiento (fase 4).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

final _x25519 = X25519();
final _ed25519 = Ed25519();
final _aes = AesGcm.with256bits();
final _hmac = Hmac.sha256();
final _sha256 = Sha256();

const _infoX3dh = 'AIENC-X3DH-v1';
const _infoRatchet = 'AIENC-Ratchet-v1';
const _infoMensaje = 'AIENC-Message-v1';

/// Cuántas claves de mensajes saltados se guardan como máximo (mensajes que
/// llegaron en desorden). Evita que un atacante obligue a calcular sin fin.
const maxSkip = 1000;

/// Versión del protocolo del chat. La 2 ata cada mensaje a su chat, a su id,
/// a quien lo escribe y al teléfono desde el que salió (ver
/// [contextoDeMensaje]); un mensaje de la 1 ya no se abre.
const versionProtocolo = 2;

String b64(List<int> b) => base64Encode(b);
Uint8List unb64(String s) => base64Decode(s);

/// Datos asociados de un mensaje del chat: el chat, el id del mensaje, quien
/// lo escribe y su teléfono. Entran en la autenticación de AES-GCM junto con
/// el encabezado del ratchet, así que el servidor no puede mover un mensaje a
/// otro chat, cambiarle el id ni atribuírselo a otra persona: el descifrado
/// falla. Cada campo va con su largo delante para que no se puedan correr
/// caracteres de uno a otro.
List<int> contextoDeMensaje({
  required String chatId,
  required String mensajeId,
  required String autorId,
  required String dispositivoId,
}) {
  final out = <int>[...utf8.encode('AIENC-Chat-v$versionProtocolo')];
  for (final campo in [chatId, mensajeId, autorId, dispositivoId]) {
    final b = utf8.encode(campo);
    out
      ..add((b.length >> 8) & 0xff)
      ..add(b.length & 0xff)
      ..addAll(b);
  }
  return out;
}

Future<Uint8List> _hkdf(
  List<int> ikm, {
  required List<int> salt,
  required String info,
  required int length,
}) async {
  final k = await Hkdf(hmac: _hmac, outputLength: length).deriveKey(
    secretKey: SecretKey(ikm),
    nonce: salt,
    info: utf8.encode(info),
  );
  return Uint8List.fromList(await k.extractBytes());
}

Future<Uint8List> _hmacBytes(List<int> key, List<int> data) async {
  final mac = await _hmac.calculateMac(data, secretKey: SecretKey(key));
  return Uint8List.fromList(mac.bytes);
}

Future<Uint8List> _dh(SimpleKeyPair mia, List<int> publicaOtro) async {
  final s = await _x25519.sharedSecretKey(
    keyPair: mia,
    remotePublicKey: SimplePublicKey(publicaOtro, type: KeyPairType.x25519),
  );
  return Uint8List.fromList(await s.extractBytes());
}

/* ───────────────────────── Pares de claves serializables ───────────────────────── */

/// Par X25519 que se puede guardar (la privada nunca sale del teléfono).
class ParDh {
  ParDh(this.privada, this.publica);
  final Uint8List privada;
  final Uint8List publica;

  static Future<ParDh> nuevo() async {
    final kp = await _x25519.newKeyPair();
    return ParDh(
      Uint8List.fromList(await kp.extractPrivateKeyBytes()),
      Uint8List.fromList((await kp.extractPublicKey()).bytes),
    );
  }

  SimpleKeyPair get kp => SimpleKeyPairData(
        privada,
        publicKey: SimplePublicKey(publica, type: KeyPairType.x25519),
        type: KeyPairType.x25519,
      );

  Map<String, dynamic> toJson() => {'s': b64(privada), 'p': b64(publica)};
  factory ParDh.fromJson(Map<String, dynamic> j) => ParDh(unb64(j['s'] as String), unb64(j['p'] as String));
}

/// Identidad del dispositivo: una clave para acordar secretos (X25519) y otra
/// para firmar (Ed25519) la clave prefirmada.
class Identidad {
  Identidad(this.dh, this.firmaPrivada, this.firmaPublica);
  final ParDh dh;
  final Uint8List firmaPrivada;
  final Uint8List firmaPublica;

  static Future<Identidad> nueva() async {
    final f = await _ed25519.newKeyPair();
    return Identidad(
      await ParDh.nuevo(),
      Uint8List.fromList(await f.extractPrivateKeyBytes()),
      Uint8List.fromList((await f.extractPublicKey()).bytes),
    );
  }

  Future<Uint8List> firmar(List<int> datos) async {
    final kp = SimpleKeyPairData(
      firmaPrivada,
      publicKey: SimplePublicKey(firmaPublica, type: KeyPairType.ed25519),
      type: KeyPairType.ed25519,
    );
    final s = await _ed25519.sign(datos, keyPair: kp);
    return Uint8List.fromList(s.bytes);
  }

  Map<String, dynamic> toJson() => {
        'dh': dh.toJson(),
        'fs': b64(firmaPrivada),
        'fp': b64(firmaPublica),
      };

  factory Identidad.fromJson(Map<String, dynamic> j) => Identidad(
        ParDh.fromJson((j['dh'] as Map).cast<String, dynamic>()),
        unb64(j['fs'] as String),
        unb64(j['fp'] as String),
      );
}

Future<bool> verificarFirma(List<int> datos, List<int> firma, List<int> publicaEd25519) =>
    _ed25519.verify(
      datos,
      signature: Signature(firma, publicKey: SimplePublicKey(publicaEd25519, type: KeyPairType.ed25519)),
    );

/// Lo que el servidor entrega para abrir una conversación con un dispositivo.
class PaqueteDePreclaves {
  PaqueteDePreclaves({
    required this.deviceId,
    required this.identidadDh,
    required this.identidadFirma,
    required this.spkId,
    required this.spk,
    required this.spkFirma,
    this.opkId,
    this.opk,
  });

  final String deviceId;
  final Uint8List identidadDh;
  final Uint8List identidadFirma;
  final int spkId;
  final Uint8List spk;
  final Uint8List spkFirma;
  final int? opkId;
  final Uint8List? opk;

  factory PaqueteDePreclaves.fromJson(Map<String, dynamic> j) => PaqueteDePreclaves(
        deviceId: j['deviceId'] as String,
        identidadDh: unb64(j['identityKey'] as String),
        identidadFirma: unb64(j['signingKey'] as String),
        spkId: (j['signedPreKeyId'] as num).toInt(),
        spk: unb64(j['signedPreKey'] as String),
        spkFirma: unb64(j['signedPreKeySignature'] as String),
        opkId: (j['oneTimePreKeyId'] as num?)?.toInt(),
        opk: j['oneTimePreKey'] == null ? null : unb64(j['oneTimePreKey'] as String),
      );
}

/* ───────────────────────── Double Ratchet ───────────────────────── */

class Encabezado {
  Encabezado(this.dh, this.pn, this.n);
  final Uint8List dh;
  final int pn;
  final int n;

  List<int> get bytes => [
        ...dh,
        ...[(pn >> 24) & 0xff, (pn >> 16) & 0xff, (pn >> 8) & 0xff, pn & 0xff],
        ...[(n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff],
      ];

  Map<String, dynamic> toJson() => {'dh': b64(dh), 'pn': pn, 'n': n};
  factory Encabezado.fromJson(Map<String, dynamic> j) =>
      Encabezado(unb64(j['dh'] as String), (j['pn'] as num).toInt(), (j['n'] as num).toInt());
}

/// Estado de la conversación con un dispositivo. Se guarda cifrado en el
/// teléfono después de cada mensaje.
class SesionRatchet {
  SesionRatchet({
    required this.dhs,
    required this.dhr,
    required this.rk,
    required this.cks,
    required this.ckr,
    required this.ns,
    required this.nr,
    required this.pn,
    required this.ad,
    Map<String, Uint8List>? saltadas,
  }) : saltadas = saltadas ?? {};

  ParDh dhs;
  Uint8List? dhr;
  Uint8List rk;
  Uint8List? cks;
  Uint8List? ckr;
  int ns;
  int nr;
  int pn;

  /// Datos asociados: identidades de los dos (X3DH, sección 3.3).
  final Uint8List ad;

  /// Claves de mensajes saltados: "dh(b64):n" → clave.
  final Map<String, Uint8List> saltadas;

  Map<String, dynamic> toJson() => {
        'dhs': dhs.toJson(),
        'dhr': dhr == null ? null : b64(dhr!),
        'rk': b64(rk),
        'cks': cks == null ? null : b64(cks!),
        'ckr': ckr == null ? null : b64(ckr!),
        'ns': ns,
        'nr': nr,
        'pn': pn,
        'ad': b64(ad),
        'sk': saltadas.map((k, v) => MapEntry(k, b64(v))),
      };

  factory SesionRatchet.fromJson(Map<String, dynamic> j) => SesionRatchet(
        dhs: ParDh.fromJson((j['dhs'] as Map).cast<String, dynamic>()),
        dhr: j['dhr'] == null ? null : unb64(j['dhr'] as String),
        rk: unb64(j['rk'] as String),
        cks: j['cks'] == null ? null : unb64(j['cks'] as String),
        ckr: j['ckr'] == null ? null : unb64(j['ckr'] as String),
        ns: (j['ns'] as num).toInt(),
        nr: (j['nr'] as num).toInt(),
        pn: (j['pn'] as num).toInt(),
        ad: unb64(j['ad'] as String),
        saltadas: ((j['sk'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, unb64(v as String))),
      );

  /* KDF_RK y KDF_CK (sección 5.2 de la especificación) */

  static Future<(Uint8List, Uint8List)> _kdfRk(Uint8List rk, Uint8List dhOut) async {
    final o = await _hkdf(dhOut, salt: rk, info: _infoRatchet, length: 64);
    return (Uint8List.sublistView(o, 0, 32), Uint8List.sublistView(o, 32, 64));
  }

  static Future<(Uint8List, Uint8List)> _kdfCk(Uint8List ck) async {
    final mk = await _hmacBytes(ck, const [0x01]);
    final siguiente = await _hmacBytes(ck, const [0x02]);
    return (siguiente, mk);
  }

  /// Cifrado con la clave del mensaje: AES-256-GCM con clave y nonce
  /// derivados de ella (cada clave se usa una sola vez).
  static Future<(SecretKey, List<int>)> _claveYNonce(Uint8List mk) async {
    final o = await _hkdf(mk, salt: Uint8List(32), info: _infoMensaje, length: 44);
    return (SecretKey(Uint8List.sublistView(o, 0, 32)), Uint8List.sublistView(o, 32, 44));
  }

  static Future<Uint8List> _cifrar(Uint8List mk, List<int> texto, List<int> ad) async {
    final (clave, nonce) = await _claveYNonce(mk);
    final box = await _aes.encrypt(texto, secretKey: clave, nonce: nonce, aad: ad);
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }

  static Future<List<int>> _descifrar(Uint8List mk, Uint8List datos, List<int> ad) async {
    if (datos.length < 16) throw const FormatException('Mensaje dañado.');
    final (clave, nonce) = await _claveYNonce(mk);
    return _aes.decrypt(
      SecretBox(
        Uint8List.sublistView(datos, 0, datos.length - 16),
        nonce: nonce,
        mac: Mac(Uint8List.sublistView(datos, datos.length - 16)),
      ),
      secretKey: clave,
      aad: ad,
    );
  }

  /// RatchetInitAlice.
  static Future<SesionRatchet> comoIniciador(Uint8List sk, Uint8List spkRemota, Uint8List ad) async {
    final dhs = await ParDh.nuevo();
    final (rk, cks) = await _kdfRk(sk, await _dh(dhs.kp, spkRemota));
    return SesionRatchet(dhs: dhs, dhr: spkRemota, rk: rk, cks: cks, ckr: null, ns: 0, nr: 0, pn: 0, ad: ad);
  }

  /// RatchetInitBob.
  static SesionRatchet comoReceptor(Uint8List sk, ParDh spk, Uint8List ad) =>
      SesionRatchet(dhs: spk, dhr: null, rk: sk, cks: null, ckr: null, ns: 0, nr: 0, pn: 0, ad: ad);

  /// Cifra [texto] con la siguiente clave de envío. [contexto] (ver
  /// [contextoDeMensaje]) queda autenticado: quien descifre debe dar el mismo.
  Future<(Encabezado, Uint8List)> cifrar(List<int> texto, {List<int> contexto = const []}) async {
    final ck = cks;
    if (ck == null) throw StateError('La sesión todavía no puede enviar.');
    final (siguiente, mk) = await _kdfCk(ck);
    cks = siguiente;
    final h = Encabezado(dhs.publica, pn, ns);
    ns++;
    return (h, await _cifrar(mk, texto, [...ad, ...h.bytes, ...contexto]));
  }

  /// Descifra un mensaje. Si es falso o el [contexto] no coincide con el del
  /// que lo cifró, lanza un error y la sesión queda exactamente como estaba:
  /// tampoco se gasta la clave guardada de un mensaje que llegó en desorden,
  /// que sigue sirviendo para el verdadero.
  Future<List<int>> descifrar(Encabezado h, Uint8List datos, {List<int> contexto = const []}) async {
    final asociados = [...ad, ...h.bytes, ...contexto];
    final clave = '${b64(h.dh)}:${h.n}';
    final guardada = saltadas[clave];
    if (guardada != null) {
      final texto = await _descifrar(guardada, datos, asociados);
      // Solo después de autenticarlo se descarta la clave.
      saltadas.remove(clave);
      return texto;
    }

    // Se trabaja sobre una copia: si el mensaje es falso, el estado no cambia.
    final copia = SesionRatchet.fromJson(toJson());
    final nuevoDh = copia.dhr == null || !_iguales(h.dh, copia.dhr!);
    if (nuevoDh) {
      await copia._saltar(h.pn);
      await copia._pasoDh(h);
    }
    await copia._saltar(h.n);
    final (siguiente, mk) = await _kdfCk(copia.ckr!);
    copia.ckr = siguiente;
    copia.nr++;
    final texto = await _descifrar(mk, datos, asociados);
    _copiarDe(copia);
    return texto;
  }

  Future<void> _saltar(int hasta) async {
    if (ckr == null) return;
    if (nr + maxSkip < hasta) throw StateError('Demasiados mensajes saltados.');
    while (nr < hasta) {
      final (siguiente, mk) = await _kdfCk(ckr!);
      ckr = siguiente;
      saltadas['${b64(dhr!)}:$nr'] = mk;
      nr++;
    }
    // Tope de claves guardadas: se descartan las más viejas.
    while (saltadas.length > maxSkip) {
      saltadas.remove(saltadas.keys.first);
    }
  }

  Future<void> _pasoDh(Encabezado h) async {
    pn = ns;
    ns = 0;
    nr = 0;
    dhr = h.dh;
    final (rk1, ckr1) = await _kdfRk(rk, await _dh(dhs.kp, dhr!));
    rk = rk1;
    ckr = ckr1;
    dhs = await ParDh.nuevo();
    final (rk2, cks2) = await _kdfRk(rk, await _dh(dhs.kp, dhr!));
    rk = rk2;
    cks = cks2;
  }

  void _copiarDe(SesionRatchet o) {
    dhs = o.dhs;
    dhr = o.dhr;
    rk = o.rk;
    cks = o.cks;
    ckr = o.ckr;
    ns = o.ns;
    nr = o.nr;
    pn = o.pn;
    saltadas
      ..clear()
      ..addAll(o.saltadas);
  }
}

bool _iguales(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

/* ───────────────────────── X3DH ───────────────────────── */

/// Lo que viaja en el primer mensaje para que el otro arme la sesión.
class EncabezadoX3dh {
  EncabezadoX3dh({
    required this.identidadDh,
    required this.identidadFirma,
    required this.efimera,
    required this.spkId,
    this.opkId,
  });

  final Uint8List identidadDh;
  final Uint8List identidadFirma;
  final Uint8List efimera;
  final int spkId;
  final int? opkId;

  Map<String, dynamic> toJson() => {
        'ik': b64(identidadDh),
        'is': b64(identidadFirma),
        'ek': b64(efimera),
        'spk': spkId,
        if (opkId != null) 'opk': opkId,
      };

  factory EncabezadoX3dh.fromJson(Map<String, dynamic> j) => EncabezadoX3dh(
        identidadDh: unb64(j['ik'] as String),
        identidadFirma: unb64(j['is'] as String),
        efimera: unb64(j['ek'] as String),
        spkId: (j['spk'] as num).toInt(),
        opkId: (j['opk'] as num?)?.toInt(),
      );
}

class X3dh {
  static final _f = Uint8List.fromList(List.filled(32, 0xff));

  static Future<Uint8List> _sk(List<Uint8List> dhs) =>
      _hkdf([..._f, for (final d in dhs) ...d], salt: Uint8List(32), info: _infoX3dh, length: 32);

  /// Quien escribe primero. Verifica la firma de la clave prefirmada.
  static Future<(SesionRatchet, EncabezadoX3dh)> iniciar(Identidad yo, PaqueteDePreclaves p) async {
    if (!await verificarFirma(p.spk, p.spkFirma, p.identidadFirma)) {
      throw StateError('La clave prefirmada del otro dispositivo no es válida.');
    }
    final ek = await ParDh.nuevo();
    final dhs = [
      await _dh(yo.dh.kp, p.spk),
      await _dh(ek.kp, p.identidadDh),
      await _dh(ek.kp, p.spk),
      if (p.opk != null) await _dh(ek.kp, p.opk!),
    ];
    final sk = await _sk(dhs);
    final ad = Uint8List.fromList([...yo.dh.publica, ...p.identidadDh]);
    final sesion = await SesionRatchet.comoIniciador(sk, p.spk, ad);
    return (
      sesion,
      EncabezadoX3dh(
        identidadDh: yo.dh.publica,
        identidadFirma: yo.firmaPublica,
        efimera: ek.publica,
        spkId: p.spkId,
        opkId: p.opkId,
      ),
    );
  }

  /// Quien recibe el primer mensaje.
  static Future<SesionRatchet> responder(
    Identidad yo,
    ParDh spk,
    ParDh? opk,
    EncabezadoX3dh h,
  ) async {
    final dhs = [
      await _dh(spk.kp, h.identidadDh),
      await _dh(yo.dh.kp, h.efimera),
      await _dh(spk.kp, h.efimera),
      if (opk != null) await _dh(opk.kp, h.efimera),
    ];
    final sk = await _sk(dhs);
    final ad = Uint8List.fromList([...h.identidadDh, ...yo.dh.publica]);
    return SesionRatchet.comoReceptor(sk, spk, ad);
  }
}

/* ───────────────────────── Sobres ───────────────────────── */

/// Lo que viaja al servidor para un dispositivo: el encabezado del ratchet,
/// el de X3DH si es el primero, y el texto cifrado.
class Sobre {
  Sobre({this.x3dh, required this.h, required this.c});
  final EncabezadoX3dh? x3dh;
  final Encabezado h;
  final Uint8List c;

  bool get esInicial => x3dh != null;

  String codificar() => jsonEncode({
        if (x3dh != null) 'x': x3dh!.toJson(),
        'h': h.toJson(),
        'c': b64(c),
      });

  factory Sobre.decodificar(String s) {
    final j = jsonDecode(s) as Map<String, dynamic>;
    return Sobre(
      x3dh: j['x'] == null ? null : EncabezadoX3dh.fromJson((j['x'] as Map).cast<String, dynamic>()),
      h: Encabezado.fromJson((j['h'] as Map).cast<String, dynamic>()),
      c: unb64(j['c'] as String),
    );
  }
}

/* ───────────────────────── Archivos (fotos, audios, documentos) ───────────────────────── */

/// Un archivo se cifra una sola vez con una clave al azar; la clave viaja
/// dentro del mensaje cifrado y el servidor solo guarda bytes ilegibles.
Future<({Uint8List datos, String clave, String nonce, String sha})> cifrarArchivo(List<int> bytes) async {
  final clave = await _aes.newSecretKey();
  final nonce = _aes.newNonce();
  final box = await _aes.encrypt(bytes, secretKey: clave, nonce: nonce);
  final datos = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  final sha = await _sha256.hash(datos);
  return (
    datos: datos,
    clave: b64(await clave.extractBytes()),
    nonce: b64(nonce),
    sha: b64(sha.bytes),
  );
}

Future<Uint8List> descifrarArchivo(Uint8List datos, {required String clave, required String nonce, String? sha}) async {
  if (datos.length < 16) throw StateError('El archivo está dañado.');
  if (sha != null) {
    final h = await _sha256.hash(datos);
    if (!_iguales(h.bytes, unb64(sha))) throw StateError('El archivo no coincide: puede estar alterado.');
  }
  final plano = await _aes.decrypt(
    SecretBox(
      Uint8List.sublistView(datos, 0, datos.length - 16),
      nonce: unb64(nonce),
      mac: Mac(Uint8List.sublistView(datos, datos.length - 16)),
    ),
    secretKey: SecretKey(unb64(clave)),
  );
  return Uint8List.fromList(plano);
}

/* ───────────────────────── Número de seguridad ───────────────────────── */

/// 60 cifras en 12 grupos de 5, iguales en los dos teléfonos, para comprobar
/// en persona que nadie se metió en medio. Cambian si cambia la identidad.
Future<String> numeroDeSeguridad({
  required String miId,
  required List<int> miIdentidad,
  required String suId,
  required List<int> suIdentidad,
}) =>
    numeroDeSeguridadDeTodos(
      miId: miId,
      misIdentidades: [miIdentidad],
      suId: suId,
      susIdentidades: [suIdentidad],
    );

/// Igual que [numeroDeSeguridad], pero con TODOS los teléfonos de cada uno:
/// las identidades de cada lado se ordenan y se juntan, así que un teléfono
/// de más (o uno que cambió) en cualquiera de las dos cuentas cambia el
/// número. Con un solo teléfono por lado da lo mismo que [numeroDeSeguridad].
Future<String> numeroDeSeguridadDeTodos({
  required String miId,
  required List<List<int>> misIdentidades,
  required String suId,
  required List<List<int>> susIdentidades,
}) async {
  List<int> juntas(List<List<int>> claves) {
    final orden = [...claves]..sort((a, b) => _comparar(a, b));
    return [for (final c in orden) ...c];
  }

  Future<String> mitad(String id, List<int> clave) async {
    var h = [...utf8.encode(id), ...clave];
    for (var i = 0; i < 5200; i++) {
      h = (await _sha256.hash([...h, ...clave])).bytes;
    }
    final grupos = <String>[];
    for (var i = 0; i < 30; i += 5) {
      final n = ((h[i] << 32) | (h[i + 1] << 24) | (h[i + 2] << 16) | (h[i + 3] << 8) | h[i + 4]) % 100000;
      grupos.add(n.toString().padLeft(5, '0'));
    }
    return grupos.join(' ');
  }

  final a = await mitad(miId, juntas(misIdentidades));
  final b = await mitad(suId, juntas(susIdentidades));
  return miId.compareTo(suId) < 0 ? '$a $b' : '$b $a';
}

int _comparar(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

/// Bytes al azar seguros (para ids de preclaves, por ejemplo).
int idAlAzar() => Random.secure().nextInt(0x7fffffff);
