import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';

import '../core/sync/cache_local.dart';
import '../core/sync/sincronia.dart';
import 'member_api.dart';
import 'member_models.dart';

class Pagina<T> {
  Pagina(this.items, this.hasMore);
  final List<T> items;
  final bool hasMore;
}

/// Anuncio público (de la AIENC o de una iglesia), para la pestaña Iglesia.
class AnuncioBreve {
  AnuncioBreve({
    required this.id,
    required this.title,
    required this.description,
    required this.author,
    this.authorPosition,
    required this.createdAt,
    this.churchId,
    this.attachments = const [],
  });

  final String id;
  final String title;
  final String description;
  final String author;
  final String? authorPosition;
  final DateTime createdAt;

  /// Null = anuncio de la AIENC.
  final String? churchId;
  final List<({String name, String url})> attachments;

  String get firma =>
      authorPosition == null || authorPosition!.isEmpty ? author : '$author, $authorPosition';

  factory AnuncioBreve.fromJson(Map<String, dynamic> j, {String? churchId}) => AnuncioBreve(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        author: j['author'] as String? ?? '',
        authorPosition: j['authorPosition'] as String?,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '')?.toLocal() ?? DateTime.now(),
        churchId: churchId,
        attachments: ((j['attachments'] as List?) ?? const [])
            .map((a) => (
                  name: ((a as Map)['name'] as String?) ?? 'Archivo',
                  url: a['url'] as String? ?? '',
                ))
            .toList(),
      );
}

const _tiposEvento = {
  'CULTO': 'Culto',
  'CULTO_UNIDO': 'Culto unido',
  'CULTO_JOVENES': 'Culto de jóvenes',
  'CULTO_DAMAS': 'Culto de damas',
  'CULTO_CABALLEROS': 'Culto de caballeros',
  'REUNION': 'Reunión',
  'ASAMBLEA': 'Asamblea',
  'ESTUDIO': 'Estudio',
  'INTENSIVO': 'Intensivo',
  'OTRO': 'Actividad',
};

class EventoBreve {
  EventoBreve({
    required this.id,
    required this.title,
    this.description,
    required this.tipo,
    required this.global,
    this.churchName,
    required this.startsAt,
    required this.endsAt,
    this.location,
  });

  final String id;
  final String title;
  final String? description;
  final String tipo;
  final bool global;
  final String? churchName;
  final DateTime startsAt;
  final DateTime endsAt;
  final String? location;

  factory EventoBreve.fromJson(Map<String, dynamic> j) {
    final type = j['type'] as String? ?? 'OTRO';
    final propio = j['customTypeName'] as String?;
    return EventoBreve(
      id: j['id'] as String,
      title: j['title'] as String? ?? '',
      description: j['description'] as String?,
      tipo: type == 'OTRO' && propio != null && propio.isNotEmpty
          ? propio
          : (_tiposEvento[type] ?? 'Actividad'),
      global: j['scope'] == 'GLOBAL',
      churchName: j['churchName'] as String?,
      startsAt: DateTime.parse(j['startsAt'] as String).toLocal(),
      endsAt: DateTime.parse(j['endsAt'] as String).toLocal(),
      location: j['location'] as String?,
    );
  }
}

/// Todo lo que la app del hermano le pide al servidor.
///
/// Las lecturas aceptan `enCache`: primero entregan lo último que se vio
/// (guardado cifrado en el teléfono) y luego lo nuevo del servidor. Las
/// creaciones aceptan un `id` generado en el teléfono, para que un reintento
/// no duplique lo que ya se había guardado.
class MemberService {
  MemberService(this.api);
  final MemberApi api;

  /* ───────────── Entrada ───────────── */

  Future<List<IglesiaBreve>> churches() async {
    final l = await api.get<List<dynamic>>('/m/auth/churches');
    return l.map((e) => IglesiaBreve.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<({String churchId, String churchName})> checkCode(String code) async {
    final r = await api.post<Map<String, dynamic>>('/m/auth/check-code', {'code': code});
    return (churchId: r['churchId'] as String, churchName: r['churchName'] as String? ?? '');
  }

  /* ───────────── Memoria local (lecturas compuestas) ───────────── */

  Future<Object?> _guardado(String path, [Map<String, dynamic>? query]) =>
      CacheLocal.hermano.leer(CacheLocal.claveDe(path, query));

  /// Trae una lectura y la deja guardada para la próxima vez (solo si la
  /// sesión sigue siendo la misma que la pidió). Si el servidor dice que ya
  /// no existe o ya no se puede ver, lo guardado se borra.
  Future<T> _traer<T>(String path, [Map<String, dynamic>? query]) async {
    final cache = CacheLocal.hermano;
    final clave = CacheLocal.claveDe(path, query);
    final turno = cache.turno;
    try {
      final r = await api.get<T>(path, query: query);
      cache.guardar(clave, r, turno: turno);
      return r;
    } on MemberApiException catch (e) {
      if (CacheLocal.yaNoSeMuestra(e.status)) cache.borrar(clave, turno: turno);
      rethrow;
    }
  }

  /* ───────────── Muro ───────────── */

  List<Publicacion> _posts(List<dynamic> l) =>
      l.map((e) => Publicacion.fromJson((e as Map).cast<String, dynamic>())).toList();

  Pagina<Publicacion> _pagina(Map<String, dynamic> r) =>
      Pagina(_posts(r['items'] as List), r['hasMore'] as bool? ?? false);

  /// Muro. Solo la primera página (sin [before]) usa la memoria local.
  Future<Pagina<Publicacion>> feed({
    String filter = 'all',
    DateTime? before,
    void Function(Pagina<Publicacion>)? enCache,
  }) async {
    final r = await api.get<Map<String, dynamic>>(
      '/m/feed',
      query: {
        'filter': filter,
        if (before != null) 'before': before.toUtc().toIso8601String(),
      },
      enCache: before == null && enCache != null ? (g) => enCache(_pagina(g)) : null,
    );
    return _pagina(r);
  }

  Future<Pagina<Publicacion>> memberPosts(
    String id, {
    DateTime? before,
    void Function(Pagina<Publicacion>)? enCache,
  }) async {
    final r = await api.get<Map<String, dynamic>>(
      '/m/members/$id/posts',
      query: {if (before != null) 'before': before.toUtc().toIso8601String()},
      enCache: before == null && enCache != null ? (g) => enCache(_pagina(g)) : null,
    );
    return _pagina(r);
  }

  Future<List<Publicacion>> urgent({void Function(List<Publicacion>)? enCache}) async => _posts(
        await api.get<List<dynamic>>(
          '/m/prayers/urgent',
          enCache: enCache == null ? null : (g) => enCache(_posts(g)),
        ),
      );

  Future<Publicacion> post(String id, {void Function(Publicacion)? enCache}) async => Publicacion.fromJson(
        await api.get<Map<String, dynamic>>(
          '/m/posts/$id',
          enCache: enCache == null ? null : (g) => enCache(Publicacion.fromJson(g)),
        ),
      );

  /// [id]: generado en el teléfono (uuid v4). Si el envío se repite, el
  /// servidor devuelve la misma publicación en vez de crear otra.
  Future<Publicacion> create({
    required bool oracion,
    required String body,
    required Visibilidad visibilidad,
    bool pedirUrgente = false,
    List<XFile> fotos = const [],
    String? id,
    void Function(int, int)? onProgress,
  }) async {
    final form = FormData.fromMap({
      'id': ?id,
      'kind': oracion ? 'PRAYER' : 'POST',
      'body': body,
      'visibility': visibilidadApi(visibilidad),
      'requestUrgent': pedirUrgente ? 'true' : 'false',
    });
    for (final f in fotos) {
      form.files.add(MapEntry(
        'images',
        await MultipartFile.fromFile(f.path, filename: f.name, contentType: _tipoImagen(f.name)),
      ));
    }
    return Publicacion.fromJson(
      await api.upload<Map<String, dynamic>>('/m/posts', form, onProgress: onProgress),
    );
  }

  Future<Publicacion> addUpdate(String postId, String body, {String? id}) async => Publicacion.fromJson(
        await api.post<Map<String, dynamic>>('/m/posts/$postId/updates', {'id': ?id, 'body': body}),
      );

  Future<Publicacion> edit(String postId, String body) async =>
      Publicacion.fromJson(await api.patch<Map<String, dynamic>>('/m/posts/$postId', {'body': body}));

  Future<void> remove(String postId) => api.delete<void>('/m/posts/$postId');

  Future<({int prayerCount, int amenCount, bool iPrayed, bool iAmen})> pray(String id, bool on) async =>
      _conteos(on
          ? await api.put<Map<String, dynamic>>('/m/posts/$id/pray')
          : await api.delete<Map<String, dynamic>>('/m/posts/$id/pray'));

  Future<({int prayerCount, int amenCount, bool iPrayed, bool iAmen})> amen(String id, bool on) async =>
      _conteos(on
          ? await api.put<Map<String, dynamic>>('/m/posts/$id/amen')
          : await api.delete<Map<String, dynamic>>('/m/posts/$id/amen'));

  ({int prayerCount, int amenCount, bool iPrayed, bool iAmen}) _conteos(Map<String, dynamic> r) => (
        prayerCount: (r['prayerCount'] as num?)?.toInt() ?? 0,
        amenCount: (r['amenCount'] as num?)?.toInt() ?? 0,
        iPrayed: r['iPrayed'] as bool? ?? false,
        iAmen: r['iAmen'] as bool? ?? false,
      );

  /// [id]: generado en el teléfono, como en [create].
  Future<Comentario> comment(String postId, String body, {String? id}) async => Comentario.fromJson(
        await api.post<Map<String, dynamic>>('/m/posts/$postId/comments', {'id': ?id, 'body': body}),
      );

  Future<void> removeComment(String id) => api.delete<void>('/m/comments/$id');

  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
  }) =>
      api.post<void>('/m/reports', {
        'targetType': targetType,
        'targetId': targetId,
        'reason': reason,
        if (details != null && details.trim().isNotEmpty) 'details': details.trim(),
      });

  /* ───────────── Hermanos ───────────── */

  Pagina<Hermano> _hermanos(Map<String, dynamic> r) => Pagina(
        (r['items'] as List).map((e) => Hermano.fromJson((e as Map).cast<String, dynamic>())).toList(),
        r['hasMore'] as bool? ?? false,
      );

  List<Hermano> _lista(List<dynamic> l) =>
      l.map((e) => Hermano.fromJson((e as Map).cast<String, dynamic>())).toList();

  /// Directorio. La memoria local solo se usa para la primera página sin
  /// búsqueda.
  Future<Pagina<Hermano>> directory({
    String? q,
    String? churchId,
    int offset = 0,
    void Function(Pagina<Hermano>)? enCache,
  }) async {
    final buscar = q != null && q.trim().isNotEmpty;
    final r = await api.get<Map<String, dynamic>>(
      '/m/directory',
      query: {
        if (buscar) 'q': q.trim(),
        'churchId': ?churchId,
        'offset': offset,
      },
      enCache: !buscar && offset == 0 && enCache != null ? (g) => enCache(_hermanos(g)) : null,
    );
    return _hermanos(r);
  }

  Future<List<Hermano>> birthdays({int days = 30, void Function(List<Hermano>)? enCache}) async => _lista(
        await api.get<List<dynamic>>(
          '/m/birthdays',
          query: {'days': days},
          enCache: enCache == null ? null : (g) => enCache(_lista(g)),
        ),
      );

  Future<Hermano> profile(String id, {void Function(Hermano)? enCache}) async => Hermano.fromJson(
        await api.get<Map<String, dynamic>>(
          '/m/members/$id',
          enCache: enCache == null ? null : (g) => enCache(Hermano.fromJson(g)),
        ),
      );

  Future<void> block(String id, bool on) =>
      on ? api.put<void>('/m/members/$id/block') : api.delete<void>('/m/members/$id/block');

  Future<List<Hermano>> blocked({void Function(List<Hermano>)? enCache}) async => _lista(
        await api.get<List<dynamic>>(
          '/m/blocks',
          enCache: enCache == null ? null : (g) => enCache(_lista(g)),
        ),
      );

  /// Silenciar a alguien en el muro: sus publicaciones dejan de salir, sin
  /// bloquearlo (puede seguir escribiendo y su perfil se sigue viendo).
  Future<void> mute(String id, bool on) =>
      on ? api.put<void>('/m/members/$id/mute') : api.delete<void>('/m/members/$id/mute');

  Future<List<Hermano>> muted({void Function(List<Hermano>)? enCache}) async => _lista(
        await api.get<List<dynamic>>(
          '/m/mutes',
          enCache: enCache == null ? null : (g) => enCache(_lista(g)),
        ),
      );

  /* ───────────── Mi cuenta ───────────── */

  Future<void> updateProfile(Map<String, dynamic> cambios) => api.patch<void>('/m/me', cambios);

  /// Los ajustes se envían en fila: si se tocan dos interruptores seguidos,
  /// el segundo envío sale cuando termina el primero y gana el último, en el
  /// orden en que se tocaron.
  Future<void> _filaAjustes = Future<void>.value();

  Future<void> updateSettings({Privacidad? privacy, PreferenciasNotif? prefs}) {
    final cuerpo = {
      if (privacy != null) 'privacy': privacy.toJson(),
      if (prefs != null) 'notificationPrefs': prefs.toJson(),
    };
    final esta = _filaAjustes
        .catchError((Object _) {})
        .then((_) => api.put<void>('/m/me/settings', cuerpo));
    _filaAjustes = esta;
    return esta;
  }

  Future<void> uploadPhoto(XFile foto) async {
    final form = FormData.fromMap({
      'photo': await MultipartFile.fromFile(foto.path, filename: foto.name, contentType: _tipoImagen(foto.name)),
    });
    await api.upload<Map<String, dynamic>>('/m/me/photo', form);
  }

  Future<void> removePhoto() => api.delete<void>('/m/me/photo');

  Future<void> registerPushToken(String token, String platform) =>
      api.post<void>('/m/me/push-tokens', {'token': token, 'platform': platform});

  /// Teléfonos donde la cuenta tiene la sesión abierta.
  Future<List<SesionAbierta>> sessions({void Function(List<SesionAbierta>)? enCache}) async {
    List<SesionAbierta> lista(List<dynamic> l) =>
        l.map((e) => SesionAbierta.fromJson((e as Map).cast<String, dynamic>())).toList();
    return lista(await api.get<List<dynamic>>(
      '/m/me/sessions',
      enCache: enCache == null ? null : (g) => enCache(lista(g)),
    ));
  }

  /// Cierra la sesión de otro teléfono.
  Future<void> closeSession(String id) => api.delete<void>('/m/me/sessions/$id');

  /// Cierra todas las sesiones menos la de este teléfono. Devuelve cuántas.
  Future<int> closeOtherSessions() async {
    final r = await api.post<Map<String, dynamic>>('/m/me/sessions/revoke-others');
    return (r['revoked'] as num?)?.toInt() ?? 0;
  }

  /* ───────────── Notificaciones ───────────── */

  ({List<Notificacion> items, int unread}) _notifs(Map<String, dynamic> r) => (
        items: (r['items'] as List)
            .map((e) => Notificacion.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        unread: (r['unread'] as num?)?.toInt() ?? 0,
      );

  Future<({List<Notificacion> items, int unread})> notifications({
    DateTime? before,
    void Function(({List<Notificacion> items, int unread}))? enCache,
  }) async {
    final r = await api.get<Map<String, dynamic>>(
      '/m/me/notifications',
      query: {if (before != null) 'before': before.toUtc().toIso8601String()},
      enCache: before == null && enCache != null ? (g) => enCache(_notifs(g)) : null,
    );
    return _notifs(r);
  }

  Future<void> markRead({List<String>? ids}) =>
      api.post<void>('/m/me/notifications/read', ids == null ? {'all': true} : {'ids': ids});

  /* ───────────── Anuncios y eventos (públicos) ───────────── */

  List<AnuncioBreve> _anuncios(String churchId, List<dynamic> globales, List<dynamic> deIglesia) => [
        ...globales.map((e) => AnuncioBreve.fromJson((e as Map).cast<String, dynamic>())),
        ...deIglesia.map((e) => AnuncioBreve.fromJson((e as Map).cast<String, dynamic>(), churchId: churchId)),
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  Future<List<AnuncioBreve>> announcements(
    String churchId, {
    void Function(List<AnuncioBreve>)? enCache,
  }) async {
    final rutaG = '/announcements/latest';
    final rutaI = '/churches/$churchId/announcements';
    var mostrado = false;
    if (enCache != null) {
      try {
        final g = await _guardado(rutaG);
        final i = await _guardado(rutaI);
        if (g is List) {
          enCache(_anuncios(churchId, g, i is List ? i : const []));
          mostrado = true;
        }
      } catch (_) {
        // Lo guardado no sirvió: se espera lo del servidor.
      }
    }
    Future<List<List<dynamic>>> traer() => Future.wait([
          _traer<List<dynamic>>(rutaG),
          // Si la iglesia no tiene anuncios o falla, se muestran los generales.
          _traer<List<dynamic>>(rutaI).catchError((Object _) => const <dynamic>[]),
        ]);
    final r = mostrado ? await Sincronia.I.seguir(traer(), silencioso: true) : await traer();
    return _anuncios(churchId, r[0], r[1]);
  }

  Future<AnuncioBreve> announcement(String id, {String? churchId, void Function(AnuncioBreve)? enCache}) async {
    final ruta = churchId == null ? '/announcements/$id' : '/churches/$churchId/announcements/$id';
    return AnuncioBreve.fromJson(
      await api.get<Map<String, dynamic>>(
        ruta,
        enCache: enCache == null ? null : (g) => enCache(AnuncioBreve.fromJson(g, churchId: churchId)),
      ),
      churchId: churchId,
    );
  }

  List<EventoBreve> _eventos(List<dynamic> globales, List<dynamic> deIglesia) {
    final vistos = <String>{};
    final ahora = DateTime.now();
    return [...globales, ...deIglesia]
        .map((e) => EventoBreve.fromJson((e as Map).cast<String, dynamic>()))
        .where((e) => vistos.add(e.id) && e.endsAt.isAfter(ahora))
        .toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }

  Future<List<EventoBreve>> events(String churchId, {void Function(List<EventoBreve>)? enCache}) async {
    const rutaG = '/events';
    final rutaI = '/churches/$churchId/events';
    var mostrado = false;
    if (enCache != null) {
      try {
        final g = await _guardado(rutaG);
        final i = await _guardado(rutaI);
        if (g is List) {
          enCache(_eventos(g, i is List ? i : const []));
          mostrado = true;
        }
      } catch (_) {
        // Lo guardado no sirvió: se espera lo del servidor.
      }
    }
    Future<List<List<dynamic>>> traer() => Future.wait([
          _traer<List<dynamic>>(rutaG),
          _traer<List<dynamic>>(rutaI).catchError((Object _) => const <dynamic>[]),
        ]);
    final r = mostrado ? await Sincronia.I.seguir(traer(), silencioso: true) : await traer();
    return _eventos(r[0], r[1]);
  }
}

DioMediaType _tipoImagen(String nombre) {
  final n = nombre.toLowerCase();
  if (n.endsWith('.png')) return DioMediaType('image', 'png');
  if (n.endsWith('.webp')) return DioMediaType('image', 'webp');
  return DioMediaType('image', 'jpeg');
}
