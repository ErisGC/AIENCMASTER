import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';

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

  /* ───────────── Muro ───────────── */

  List<Publicacion> _posts(List<dynamic> l) =>
      l.map((e) => Publicacion.fromJson((e as Map).cast<String, dynamic>())).toList();

  Future<Pagina<Publicacion>> feed({String filter = 'all', DateTime? before}) async {
    final r = await api.get<Map<String, dynamic>>('/m/feed', query: {
      'filter': filter,
      if (before != null) 'before': before.toUtc().toIso8601String(),
    });
    return Pagina(_posts(r['items'] as List), r['hasMore'] as bool? ?? false);
  }

  Future<Pagina<Publicacion>> memberPosts(String id, {DateTime? before}) async {
    final r = await api.get<Map<String, dynamic>>('/m/members/$id/posts', query: {
      if (before != null) 'before': before.toUtc().toIso8601String(),
    });
    return Pagina(_posts(r['items'] as List), r['hasMore'] as bool? ?? false);
  }

  Future<List<Publicacion>> urgent() async =>
      _posts(await api.get<List<dynamic>>('/m/prayers/urgent'));

  Future<Publicacion> post(String id) async =>
      Publicacion.fromJson(await api.get<Map<String, dynamic>>('/m/posts/$id'));

  Future<Publicacion> create({
    required bool oracion,
    required String body,
    required Visibilidad visibilidad,
    bool pedirUrgente = false,
    List<XFile> fotos = const [],
    void Function(int, int)? onProgress,
  }) async {
    final form = FormData.fromMap({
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

  Future<Publicacion> addUpdate(String postId, String body) async => Publicacion.fromJson(
        await api.post<Map<String, dynamic>>('/m/posts/$postId/updates', {'body': body}),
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

  Future<Comentario> comment(String postId, String body) async => Comentario.fromJson(
        await api.post<Map<String, dynamic>>('/m/posts/$postId/comments', {'body': body}),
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

  Future<Pagina<Hermano>> directory({String? q, String? churchId, int offset = 0}) async {
    final r = await api.get<Map<String, dynamic>>('/m/directory', query: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'churchId': ?churchId,
      'offset': offset,
    });
    return Pagina(
      (r['items'] as List).map((e) => Hermano.fromJson((e as Map).cast<String, dynamic>())).toList(),
      r['hasMore'] as bool? ?? false,
    );
  }

  Future<List<Hermano>> birthdays({int days = 30}) async {
    final l = await api.get<List<dynamic>>('/m/birthdays', query: {'days': days});
    return l.map((e) => Hermano.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<Hermano> profile(String id) async =>
      Hermano.fromJson(await api.get<Map<String, dynamic>>('/m/members/$id'));

  Future<void> block(String id, bool on) =>
      on ? api.put<void>('/m/members/$id/block') : api.delete<void>('/m/members/$id/block');

  Future<List<Hermano>> blocked() async {
    final l = await api.get<List<dynamic>>('/m/blocks');
    return l.map((e) => Hermano.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  /* ───────────── Mi cuenta ───────────── */

  Future<void> updateProfile(Map<String, dynamic> cambios) => api.patch<void>('/m/me', cambios);

  Future<void> updateSettings({Privacidad? privacy, PreferenciasNotif? prefs}) =>
      api.put<void>('/m/me/settings', {
        if (privacy != null) 'privacy': privacy.toJson(),
        if (prefs != null) 'notificationPrefs': prefs.toJson(),
      });

  Future<void> uploadPhoto(XFile foto) async {
    final form = FormData.fromMap({
      'photo': await MultipartFile.fromFile(foto.path, filename: foto.name, contentType: _tipoImagen(foto.name)),
    });
    await api.upload<Map<String, dynamic>>('/m/me/photo', form);
  }

  Future<void> removePhoto() => api.delete<void>('/m/me/photo');

  Future<void> registerPushToken(String token, String platform) =>
      api.post<void>('/m/me/push-tokens', {'token': token, 'platform': platform});

  /* ───────────── Notificaciones ───────────── */

  Future<({List<Notificacion> items, int unread})> notifications({DateTime? before}) async {
    final r = await api.get<Map<String, dynamic>>('/m/me/notifications', query: {
      if (before != null) 'before': before.toUtc().toIso8601String(),
    });
    return (
      items: (r['items'] as List)
          .map((e) => Notificacion.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      unread: (r['unread'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> markRead({List<String>? ids}) =>
      api.post<void>('/m/me/notifications/read', ids == null ? {'all': true} : {'ids': ids});

  /* ───────────── Anuncios y eventos (públicos) ───────────── */

  Future<List<AnuncioBreve>> announcements(String churchId) async {
    final globales = await api.get<List<dynamic>>('/announcements/latest');
    List<dynamic> deIglesia = const [];
    try {
      deIglesia = await api.get<List<dynamic>>('/churches/$churchId/announcements');
    } catch (_) {
      // Si la iglesia no tiene anuncios o falla, se muestran los generales.
    }
    final todos = [
      ...globales.map((e) => AnuncioBreve.fromJson((e as Map).cast<String, dynamic>())),
      ...deIglesia.map((e) => AnuncioBreve.fromJson((e as Map).cast<String, dynamic>(), churchId: churchId)),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return todos;
  }

  Future<AnuncioBreve> announcement(String id, {String? churchId}) async {
    final ruta = churchId == null ? '/announcements/$id' : '/churches/$churchId/announcements/$id';
    return AnuncioBreve.fromJson(await api.get<Map<String, dynamic>>(ruta), churchId: churchId);
  }

  Future<List<EventoBreve>> events(String churchId) async {
    final globales = await api.get<List<dynamic>>('/events');
    List<dynamic> deIglesia = const [];
    try {
      deIglesia = await api.get<List<dynamic>>('/churches/$churchId/events');
    } catch (_) {}
    final vistos = <String>{};
    final ahora = DateTime.now();
    final todos = [...globales, ...deIglesia]
        .map((e) => EventoBreve.fromJson((e as Map).cast<String, dynamic>()))
        .where((e) => vistos.add(e.id) && e.endsAt.isAfter(ahora))
        .toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    return todos;
  }
}

DioMediaType _tipoImagen(String nombre) {
  final n = nombre.toLowerCase();
  if (n.endsWith('.png')) return DioMediaType('image', 'png');
  if (n.endsWith('.webp')) return DioMediaType('image', 'webp');
  return DioMediaType('image', 'jpeg');
}
