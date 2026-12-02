import '../api/api_client.dart';
import '../models/domain.dart';
import 'device_identity_service.dart';

/// Endpoints de autenticación que la app necesita.
/// Espejo de apps/web/app/lib/admin-auth.ts y admin-invitations.ts.
class AuthService {
  AuthService(this._api, this._device);
  final ApiClient _api;
  final DeviceIdentityService _device;

  Future<SessionResponse> getSession() async {
    final res = await _api.dio.get('/admin/auth/session');
    final code = res.statusCode ?? 0;
    if (code == 200) {
      return SessionResponse.fromJson(res.data as Map<String, dynamic>);
    }
    // 401/403 → definitivamente sin sesión válida.
    if (code == 401 || code == 403) {
      return SessionResponse(status: 'UNAUTHENTICATED', account: null);
    }
    // 5xx u otros: el servidor responde pero con problemas. Lo tratamos como
    // error transitorio (lanza) en vez de "sin sesión", para no cerrar la
    // sesión del usuario por un blip del backend. El llamador (bootstrap /
    // unlock) decide: bootstrap cae a signedOut; unlock se mantiene bloqueado.
    throw ApiException(code, 'Servicio no disponible temporalmente.');
  }

  /// Login con todos los campos que el backend requiere.
  ///
  /// El backend usa `deviceId` como identidad estable del dispositivo. La
  /// primera vez que un admin se loguea desde un teléfono nuevo, este
  /// método dispara la creación de una solicitud de acceso PENDING que el
  /// ROOT debe aprobar desde su panel. Logins subsecuentes desde el mismo
  /// teléfono (mismo `deviceId`) entran como ACTIVE sin más fricción.
  Future<SessionResponse> login({
    required String username,
    required String password,
  }) async {
    try {
      return await _login(
        username,
        password,
        await _device.getDeviceIdFor(username),
      );
    } on ApiException catch (e) {
      // El teléfono es de otra cuenta (por ejemplo, alguien probó una
      // invitación en él y luego entra la suya), o su identidad guardada ya
      // no tiene la llave que la API le dio a este dispositivo. Esta cuenta
      // recibe una identidad propia y se intenta una vez más: no hereda
      // ninguna confianza, así que ese ingreso igual tiene que aprobarse.
      if (!pideIdentidadNueva(e)) rethrow;
      return _login(username, password, await _device.newDeviceIdFor(username));
    }
  }

  /// La API rechazó la identidad de este dispositivo y hay que presentarse
  /// con una nueva (que pasa por la aprobación normal): un 409 con el código
  /// `DEVICE_KEY_REQUIRED` o con el texto "otra cuenta" de versiones previas.
  static bool pideIdentidadNueva(ApiException e) {
    if (e.statusCode != 409) return false;
    final raw = e.raw;
    if (raw is! Map) return false;
    if (raw['code'] == 'DEVICE_KEY_REQUIRED') return true;
    return '${raw['message']}'.contains('otra cuenta');
  }

  Future<SessionResponse> _login(
    String username,
    String password,
    String deviceId,
  ) async {
    final deviceName = await _device.getDeviceName();
    final platform = _device.getPlatform();
    final browser = _device.getBrowserOrApp();

    final data = await _api.postJson<Map<String, dynamic>>(
      '/admin/auth/login',
      body: {
        'username': username,
        'password': password,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'browser': browser,
      },
    );
    return SessionResponse.fromJson(data);
  }

  Future<void> logout() async {
    try {
      // Cinco segundos como máximo: salir no puede quedarse esperando al
      // servidor (antes podía tardar hasta 42 s sin red).
      await _api
          .postJson<dynamic>('/admin/auth/logout')
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Cerrar sesión en el dispositivo no puede depender de que el servidor
      // responda: si falla, igual limpiamos las cookies locales.
    } finally {
      await _api.clearCookies();
    }
  }

  /// Consulta los datos de una invitación antes de aceptarla.
  ///
  /// Usa `getJson`, que LANZA si la respuesta no es 2xx. Antes se leía
  /// `res.data` directamente y, como el cliente no falla ante un 4xx, el
  /// cuerpo del error ("Invitación inválida", 404) se interpretaba como una
  /// invitación sin campo `status` — y el modelo asumía EXPIRED. Resultado:
  /// a un token incorrecto o incompleto se le respondía "esta invitación
  /// expiró", que es falso y desorienta.
  Future<InvitationPreview> previewInvitation(String token) async {
    return (await revisarInvitacion(token)).vista;
  }

  /// Igual que [previewInvitation], y además quién creó la invitación si el
  /// servidor lo informa (`invitedByName`). La pantalla lo muestra para que
  /// el invitado confirme que la invitación es la que esperaba, sobre todo
  /// cuando llegó por un enlace (que otra app pudo haber abierto).
  Future<({InvitationPreview vista, String? invitadoPor})> revisarInvitacion(
    String token,
  ) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/auth/invitations/preview',
      query: {'token': token.trim()},
    );
    final quien = data['invitedByName'];
    return (
      vista: InvitationPreview.fromJson(data),
      invitadoPor: quien is String && quien.trim().isNotEmpty
          ? quien.trim()
          : null,
    );
  }

  Future<Map<String, dynamic>> acceptInvitation(
    String token,
    String password,
  ) async {
    return _api.postJson<Map<String, dynamic>>(
      '/admin/auth/invitations/accept',
      body: {'token': token, 'password': password},
    );
  }
}
