/// Qué pide un enlace que abre la app desde fuera.
sealed class DestinoEnlace {
  const DestinoEnlace();
}

/// Abrir la app sin más (aiencadmin://open).
class AbrirApp extends DestinoEnlace {
  const AbrirApp();
}

/// Activar una invitación. El token viene de fuera: la pantalla de
/// invitación lo trata como no confiable (muestra quién invita y pide
/// confirmar antes de dejar crear la contraseña; nunca acepta sola).
class AbrirInvitacion extends DestinoEnlace {
  const AbrirInvitacion(this.token);
  final String token;
}

/// Forma de un token de invitación (base64url de 32 bytes en la API; se deja
/// margen por si cambia el largo). Cualquier otra cosa se descarta.
final _formaToken = RegExp(r'^[A-Za-z0-9_-]{16,256}$');

/// Interpreta un enlace entrante. Devuelve null si no es de AIENC.
///
/// Se aceptan:
///   - `https://<sitio>/admin/invite/<token>`: el enlace que se comparte. Con
///     los App Links verificados (assetlinks.json en el sitio) solo la app
///     oficial puede recibirlo.
///   - `aiencadmin://invite?token=<token>`: el botón "Ya tengo la app" de la
///     web. Cualquier app puede declarar ese esquema, por eso el token se
///     trata siempre como no confiable.
///   - `aiencadmin://open` (o cualquier otro `aiencadmin://`): solo abre.
DestinoEnlace? destinoDeEnlace(Uri uri, {required String sitioWeb}) {
  final esquema = uri.scheme.toLowerCase();
  if (esquema == 'aiencadmin') {
    if (uri.host.toLowerCase() == 'invite') {
      final token = (uri.queryParameters['token'] ?? '').trim();
      return _formaToken.hasMatch(token)
          ? AbrirInvitacion(token)
          : const AbrirApp();
    }
    return const AbrirApp();
  }
  if (esquema == 'https') {
    final sitio = Uri.tryParse(sitioWeb);
    if (sitio == null || sitio.host.isEmpty) return null;
    if (uri.host.toLowerCase() != sitio.host.toLowerCase()) return null;
    final partes = uri.pathSegments.where((p) => p.isNotEmpty).toList();
    if (partes.length == 3 && partes[0] == 'admin' && partes[1] == 'invite') {
      final token = partes[2].trim();
      if (_formaToken.hasMatch(token)) return AbrirInvitacion(token);
    }
    return null;
  }
  return null;
}
