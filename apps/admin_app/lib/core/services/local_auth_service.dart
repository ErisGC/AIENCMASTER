import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../security/llave_dispositivo.dart';

/// Protección local de la app: huella (biometría del teléfono) y/o PIN.
///
/// El bloqueo local es OPCIONAL y la elección del usuario se recuerda: si
/// decide no proteger la app, entra directo y no se le vuelve a preguntar ni
/// se le cierra la sesión por inactividad. La trazabilidad de quién hace qué
/// la cubre la auditoría del servidor, no el bloqueo local.
///
/// Endurecimiento del PIN (formato actual, "v2"):
///   - El PIN pasa por Argon2id (19 MiB, 2 pasadas, los mismos parámetros
///     del respaldo del chat) y el resultado se mezcla con la llave de este
///     teléfono ([LlaveDispositivo], guardada en el Keystore / Keychain).
///     Con solo copiar los archivos de la app no se puede probar PIN por PIN
///     fuera del teléfono: falta esa llave.
///   - Throttling local: tras varios fallos se bloquea con espera escalada,
///     para frenar fuerza bruta sobre el dispositivo.
///   - El formato anterior (SHA-256 iterado 20 000 veces, sin llave del
///     teléfono) se sigue leyendo y se cambia solo al primer desbloqueo.
///
/// Cómo protege el usuario la app. Es la ÚNICA fuente de verdad: antes se
/// deducía de "¿hay PIN?" + "¿biometría activa?" por separado, y eso permitía
/// estados contradictorios (elegir huella pero seguir con PIN guardado, con lo
/// que el arranque exigía PIN).
enum LockMode {
  /// Sin bloqueo local: entra directo.
  none,

  /// PIN de 6 dígitos. Las cookies se cifran en reposo con su llave.
  pin,

  /// Huella/rostro del teléfono. Las cookies se cifran con la llave del
  /// teléfono y la huella controla el acceso a la app.
  bio,
}

/// Con qué están cifradas en disco las cookies de la sesión de administración.
enum FormatoCookies {
  /// En claro (versiones anteriores, o teléfono sin almacén seguro).
  plano,

  /// Con la llave del teléfono (modos huella y sin protección).
  dispositivo,

  /// Con la llave del PIN (la del formato que tenga el verificador).
  pin,
}

/// Convierte el PIN en 32 bytes de secreto. Lento a propósito.
typedef DerivarPin = Future<List<int>> Function(String pin, List<int> sal);

class LocalAuthService {
  LocalAuthService({DerivarPin? derivarPin, LlaveDispositivo? llave})
    : _derivarPin = derivarPin,
      _llave = llave;

  final DerivarPin? _derivarPin;
  final LlaveDispositivo? _llave;

  /// Parámetros de Argon2id para el PIN: memoria en KiB, pasadas y
  /// paralelismo. Son los mínimos que recomienda OWASP y los mismos que usa
  /// el respaldo del chat. En un teléfono tarda unas décimas de segundo.
  static const argon2Memoria = 19456;
  static const argon2Pasadas = 2;
  static const argon2Paralelismo = 1;

  /// Derivación del PIN que usa la app. Las pruebas pueden poner una rápida.
  static DerivarPin derivarPinPredeterminado = argon2id;

  static Future<List<int>> argon2id(String pin, List<int> sal) async {
    final llave = await Argon2id(
      memory: argon2Memoria,
      parallelism: argon2Paralelismo,
      iterations: argon2Pasadas,
      hashLength: 32,
    ).deriveKey(secretKey: SecretKey(utf8.encode(pin)), nonce: sal);
    return llave.extractBytes();
  }

  /// Prefijo del verificador del PIN en el formato actual.
  static const _prefijoV2 = 'v2:';
  static const _kFormatoCookies = 'cookie_jar_formato';

  static const _kPinHash = 'local_pin_hash';
  static const _kPinSalt = 'local_pin_salt';
  static const _kPinFails = 'local_pin_fails';
  static const _kPinLockUntil = 'local_pin_lock_until';
  static const _kLastUser = 'local_last_user';

  /// Nombre de pila para saludar en la pantalla de bloqueo ("Hola, Laura"),
  /// incluso en un arranque en frío con PIN, cuando la cuenta aún no se lee.
  static const _kLastName = 'local_last_name';
  static const _kBiometricEnabled = 'local_biometric_enabled';
  static const _kLockMode = 'local_lock_mode';
  static const _kLastPasswordAt = 'local_last_password_at';

  /// Cada cuánto se vuelve a pedir la CONTRASEÑA de la cuenta (además del
  /// PIN/huella), para que el admin no la olvide y como control periódico.
  /// Es el único número que hay que tocar para cambiar esa frecuencia.
  static const passwordMaxAge = Duration(days: 14);

  /// Marca que el usuario YA decidió cómo quiere proteger la app (con huella,
  /// con PIN, o sin nada). Mientras esté puesta no se le vuelve a preguntar:
  /// antes se le forzaba la pantalla de configuración en cada inicio de sesión.
  static const _kLockChoiceMade = 'local_lock_choice_made';

  final LocalAuthentication _bio = LocalAuthentication();

  /// Iteraciones del formato ANTERIOR del PIN (SHA-256 encadenado). Solo se
  /// usa para leer PIN guardados por versiones previas y para los teléfonos
  /// sin almacén seguro; no aguanta fuerza bruta fuera del teléfono.
  static const _iterations = 20000;

  /// A partir de este número de fallos consecutivos empieza el bloqueo.
  static const _failThreshold = 5;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// ¿El teléfono tiene huella/rostro configurado y utilizable?
  Future<bool> biometricsAvailable() async {
    try {
      if (!await _bio.isDeviceSupported()) return false;
      return await _bio.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  /// ¿El usuario activó el desbloqueo por huella para esta app?
  Future<bool> isBiometricEnabled() async {
    final p = await _prefs;
    if (!(p.getBool(_kBiometricEnabled) ?? false)) return false;
    // Si el usuario quitó la huella del teléfono, dejamos de exigirla para no
    // dejarlo encerrado fuera de la app.
    return biometricsAvailable();
  }

  Future<void> setBiometricEnabled(bool value) async {
    final p = await _prefs;
    await p.setBool(_kBiometricEnabled, value);
  }

  /// Lanza el diálogo biométrico del sistema. Devuelve true si autenticó.
  Future<bool> authenticate({String? reason}) async {
    try {
      return await _bio.authenticate(
        localizedReason: reason ?? 'Confirma tu identidad para entrar a AIENC',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }

  /// ¿Ya eligió el usuario cómo proteger la app? (para no volver a preguntar)
  Future<bool> lockChoiceMade() async {
    final p = await _prefs;
    return p.getBool(_kLockChoiceMade) ?? false;
  }

  Future<void> markLockChoiceMade() async {
    final p = await _prefs;
    await p.setBool(_kLockChoiceMade, true);
  }

  /// Modo de bloqueo vigente. Si aún no está escrito (instalaciones previas a
  /// esta versión) se deduce del estado antiguo, dando prioridad al PIN porque
  /// es lo que determina si las cookies están cifradas.
  Future<LockMode> lockMode() async {
    final p = await _prefs;
    switch (p.getString(_kLockMode)) {
      case 'pin':
        return LockMode.pin;
      case 'bio':
        return LockMode.bio;
      case 'none':
        return LockMode.none;
    }
    if (p.getString(_kPinHash) != null) return LockMode.pin;
    if (p.getBool(_kBiometricEnabled) ?? false) return LockMode.bio;
    return LockMode.none;
  }

  Future<void> setLockMode(LockMode mode) async {
    final p = await _prefs;
    await p.setString(_kLockMode, mode.name);
    await p.setBool(_kBiometricEnabled, mode == LockMode.bio);
    await p.setBool(_kLockChoiceMade, true);
  }

  /// Estado heredado incoherente: en versiones previas se podía elegir huella
  /// mientras el PIN seguía guardado, y como las cookies estaban cifradas con
  /// la llave del PIN, el arranque acababa exigiendo PIN igualmente. En cuanto
  /// tengamos esa llave (justo tras desbloquear) se puede migrar a huella y
  /// respetar lo que el usuario eligió.
  Future<bool> pendingBioMigration() async {
    final p = await _prefs;
    if (p.getString(_kLockMode) != null) return false;
    return p.getString(_kPinHash) != null &&
        (p.getBool(_kBiometricEnabled) ?? false);
  }

  /// Borra el PIN (al cambiar a huella o a sin protección). No toca la sesión.
  Future<void> clearPin() async {
    final p = await _prefs;
    await p.remove(_kPinHash);
    await p.remove(_kPinSalt);
    await p.remove(_kPinFails);
    await p.remove(_kPinLockUntil);
    _memo = null;
  }

  /* ── Llave del teléfono y formato de las cookies ── */

  /// La llave de este teléfono (Keystore / Keychain), o null si el almacén
  /// seguro no responde.
  Future<List<int>?> llaveDispositivo() =>
      (_llave ?? LlaveDispositivo.I).obtener();

  /// Con qué están cifradas hoy las cookies en disco. Si nunca se anotó
  /// (versiones anteriores) se deduce del estado viejo y se anota de una vez,
  /// antes de que algo lo cambie: con PIN y sal, cifradas con la llave del
  /// PIN; con el PIN más antiguo (sin sal) o sin PIN, en claro.
  Future<FormatoCookies> formatoCookies() async {
    final p = await _prefs;
    switch (p.getString(_kFormatoCookies)) {
      case 'plano':
        return FormatoCookies.plano;
      case 'dispositivo':
        return FormatoCookies.dispositivo;
      case 'pin':
        return FormatoCookies.pin;
    }
    final conPin = await lockMode() == LockMode.pin;
    final deducido = conPin && p.getString(_kPinSalt) != null
        ? FormatoCookies.pin
        : FormatoCookies.plano;
    await p.setString(_kFormatoCookies, deducido.name);
    return deducido;
  }

  Future<void> fijarFormatoCookies(FormatoCookies formato) async {
    final p = await _prefs;
    await p.setString(_kFormatoCookies, formato.name);
  }

  /// ¿El PIN guardado ya está en el formato actual (Argon2id + llave del
  /// teléfono)?
  Future<bool> pinActualizado() async {
    final p = await _prefs;
    return p.getString(_kPinHash)?.startsWith(_prefijoV2) ?? false;
  }

  /// Marca que el usuario acaba de escribir su contraseña (login o re-confirmación).
  Future<void> markPasswordVerified() async {
    final p = await _prefs;
    await p.setInt(_kLastPasswordAt, DateTime.now().millisecondsSinceEpoch);
  }

  /// ¿Toca volver a pedir la contraseña de la cuenta? Es un control periódico:
  /// el PIN/huella sirven para el día a día, pero cada [passwordMaxAge] se pide
  /// la contraseña real (evita olvidarla y re-valida al titular).
  Future<bool> passwordDue() async {
    final p = await _prefs;
    final last = p.getInt(_kLastPasswordAt);
    if (last == null) return false; // nunca registrado: no molestar de golpe
    final elapsed = DateTime.now().millisecondsSinceEpoch - last;
    return elapsed > passwordMaxAge.inMilliseconds;
  }

  /// Guarda un PIN nuevo (con sal nueva). Con la llave del teléfono queda en
  /// el formato actual; si el almacén seguro no responde, en el anterior,
  /// para no dejar a nadie sin poder entrar.
  Future<void> setPin(String pin) async {
    final p = await _prefs;
    final salt = _generateSalt();
    final kd = await llaveDispositivo();
    final String verificador;
    if (kd != null) {
      final secreto = await _secretoPin(pin, salt);
      verificador = _prefijoV2 + base64Url.encode(_mezclar(kd, 'verificador', secreto));
    } else {
      verificador = _kdf(pin, salt);
    }
    await p.setString(_kPinSalt, salt);
    await p.setString(_kPinHash, verificador);
    await p.remove(_kPinFails);
    await p.remove(_kPinLockUntil);
  }

  /// Verifica el PIN aplicando throttling. Devuelve false si el PIN es
  /// incorrecto O si el dispositivo está temporalmente bloqueado por
  /// demasiados intentos.
  Future<bool> verifyPin(String pin) async {
    final p = await _prefs;
    if (await _isLocked(p)) return false;

    final stored = p.getString(_kPinHash);
    if (stored == null) return false;

    final salt = p.getString(_kPinSalt);
    final bool matches;
    if (salt == null) {
      // Migración: PIN antiguo guardado con FNV-1a sin sal.
      matches = stored == _legacyHash(pin);
    } else if (stored.startsWith(_prefijoV2)) {
      final kd = await llaveDispositivo();
      // Sin la llave del teléfono no hay forma de comprobarlo. No cuenta
      // como intento fallido: no es culpa de quien escribe.
      if (kd == null) return false;
      final secreto = await _secretoPin(pin, salt);
      final esperado = _prefijoV2 + base64Url.encode(_mezclar(kd, 'verificador', secreto));
      matches = _constantTimeEquals(stored, esperado);
    } else {
      matches = _constantTimeEquals(stored, _kdf(pin, salt));
    }

    if (matches) {
      // Éxito: si venía del formato más viejo (sin sal), se vuelve a guardar.
      // El paso del formato con sal al actual lo hace AuthState al
      // desbloquear, porque también tiene que cambiar la llave de las cookies.
      if (salt == null) await setPin(pin);
      await p.remove(_kPinFails);
      await p.remove(_kPinLockUntil);
      return true;
    }

    await _registerFailure(p);
    return false;
  }

  Future<bool> hasPin() async {
    final p = await _prefs;
    return p.getString(_kPinHash) != null;
  }

  /// Deriva una llave AES-256 (32 bytes) a partir del PIN para cifrar el
  /// cookie jar en reposo, en el formato del PIN guardado:
  ///   - Actual: HMAC con la llave del teléfono sobre Argon2id(PIN). Usa una
  ///     etiqueta distinta a la del verificador, así que la llave de cifrado
  ///     y el verificador nunca coinciden.
  ///   - Anterior: SHA-256 iterado con prefijo propio (se sigue leyendo para
  ///     poder pasar las cookies al formato actual sin cerrar la sesión).
  ///
  /// Devuelve `null` si no hay sal guardada (PIN heredado sin sal) o si el PIN
  /// está en el formato actual y la llave del teléfono no responde.
  Future<List<int>?> deriveCookieKey(String pin) async {
    final p = await _prefs;
    final salt = p.getString(_kPinSalt);
    if (salt == null) return null;
    if (p.getString(_kPinHash)?.startsWith(_prefijoV2) ?? false) {
      final kd = await llaveDispositivo();
      if (kd == null) return null;
      return _mezclar(kd, 'cookies', await _secretoPin(pin, salt));
    }
    List<int> data = utf8.encode('aienc-cookie-key:$salt:$pin');
    for (var i = 0; i < _iterations; i++) {
      data = sha256.convert(data).bytes;
    }
    return data; // 32 bytes (SHA-256)
  }

  /// True si el desbloqueo está bloqueado temporalmente por intentos fallidos.
  Future<bool> isLocked() async => _isLocked(await _prefs);

  /// Segundos restantes de bloqueo (0 si no está bloqueado).
  Future<int> secondsUntilUnlock() async {
    final p = await _prefs;
    final until = p.getInt(_kPinLockUntil) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (until <= now) return 0;
    return ((until - now) / 1000).ceil();
  }

  Future<void> setLastUser(String username) async {
    final p = await _prefs;
    await p.setString(_kLastUser, username);
  }

  Future<String?> lastUser() async {
    final p = await _prefs;
    return p.getString(_kLastUser);
  }

  Future<void> setLastName(String nombre) async {
    final p = await _prefs;
    await p.setString(_kLastName, nombre);
  }

  Future<String?> lastName() async {
    final p = await _prefs;
    return p.getString(_kLastName);
  }

  /// Borra la protección local. Se usa al CERRAR SESIÓN explícitamente: en ese
  /// dispositivo puede entrar otro admin, así que su protección debe ser suya
  /// (y por eso también se olvida la elección previa).
  Future<void> clearAll() async {
    final p = await _prefs;
    await p.remove(_kPinHash);
    await p.remove(_kPinSalt);
    await p.remove(_kPinFails);
    await p.remove(_kPinLockUntil);
    await p.remove(_kLastUser);
    await p.remove(_kLastName);
    await p.remove(_kBiometricEnabled);
    await p.remove(_kLockChoiceMade);
    await p.remove(_kLockMode);
    await p.remove(_kLastPasswordAt);
    await p.remove(_kFormatoCookies);
    _memo = null;
  }

  /* ── internos ── */

  /// Último Argon2id calculado (sal + huella del PIN → secreto). Desbloquear
  /// verifica el PIN y luego deriva la llave de las cookies con el mismo PIN:
  /// sin esto se pagaría dos veces el cálculo lento.
  ({String clave, List<int> secreto})? _memo;

  Future<List<int>> _secretoPin(String pin, String salt) async {
    final clave = base64Url.encode(sha256.convert(utf8.encode('$salt:$pin')).bytes);
    final memo = _memo;
    if (memo != null && memo.clave == clave) return memo.secreto;
    final derivar = _derivarPin ?? derivarPinPredeterminado;
    final secreto = await derivar(pin, base64Url.decode(salt));
    _memo = (clave: clave, secreto: secreto);
    return secreto;
  }

  /// HMAC-SHA256 con la llave del teléfono, separado por [etiqueta] para que
  /// el verificador y la llave de las cookies nunca coincidan.
  List<int> _mezclar(List<int> llaveTelefono, String etiqueta, List<int> secreto) =>
      Hmac(sha256, llaveTelefono)
          .convert([...utf8.encode('aienc-pin-$etiqueta:'), ...secreto])
          .bytes;

  Future<bool> _isLocked(SharedPreferences p) async {
    final until = p.getInt(_kPinLockUntil) ?? 0;
    return DateTime.now().millisecondsSinceEpoch < until;
  }

  Future<void> _registerFailure(SharedPreferences p) async {
    final fails = (p.getInt(_kPinFails) ?? 0) + 1;
    await p.setInt(_kPinFails, fails);

    if (fails >= _failThreshold) {
      // Espera escalada: 30s, 60s, 120s... con tope de 5 minutos.
      final over = fails - _failThreshold;
      final seconds = (30 * (1 << over)).clamp(30, 300);
      final until =
          DateTime.now().millisecondsSinceEpoch + seconds * 1000;
      await p.setInt(_kPinLockUntil, until);
    }
  }

  String _generateSalt() {
    final r = Random.secure();
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    return base64Url.encode(bytes);
  }

  /// SHA-256 salado e iterado. Encadena hashes (sal + pin) _iterations veces.
  String _kdf(String pin, String salt) {
    List<int> data = utf8.encode('$salt:$pin');
    for (var i = 0; i < _iterations; i++) {
      data = sha256.convert(data).bytes;
    }
    return base64Url.encode(data);
  }

  /// Hash legacy (FNV-1a) sólo para migrar PINs guardados con el formato viejo.
  String _legacyHash(String pin) {
    var h = 0x811c9dc5;
    for (final c in pin.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
