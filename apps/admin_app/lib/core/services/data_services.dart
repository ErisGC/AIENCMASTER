import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

import '../api/api_client.dart';
import '../models/domain.dart';

/// Iglesias
class ChurchService {
  ChurchService(this._api);
  final ApiClient _api;

  /// Con [enCache], primero lo último que se vio (ver [ApiClient.getList]).
  Future<List<Church>> list({void Function(List<Church>)? enCache}) async {
    return _api.getList('/admin/churches', Church.fromJson, enCache: enCache);
  }

  Future<Church> get(String id, {void Function(Church)? enCache}) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/churches/$id',
      enCache: enCache == null ? null : (g) => enCache(Church.fromJson(g)),
    );
    return Church.fromJson(data);
  }

  /// El endpoint PATCH de iglesias en el backend procesa `req.parts()` —
  /// debemos enviar multipart/form-data. Soporta:
  ///   - Campos de texto (name, city, address, avgAttendance)
  ///   - Estado activa (isActive)
  ///   - Ubicación (mapsLat, mapsLng, mapsUrl) — strings vacíos = quitar
  ///   - Imágenes (mainImage, coverImage) como MultipartFile
  Future<Church> update(
    String id, {
    String? name,
    String? city,
    String? address,
    int? avgAttendance,
    bool clearAvgAttendance = false,
    bool? isActive,
    double? mapsLat,
    double? mapsLng,
    String? mapsUrl,
    bool clearLocation = false,
    MultipartFile? mainImage,
    MultipartFile? coverImage,
  }) async {
    final fields = <String, dynamic>{};
    if (name != null) fields['name'] = name.trim();
    if (city != null) fields['city'] = city.trim();
    if (address != null) fields['address'] = address.trim();
    // Vacío = quitar la asistencia (el servidor lo guarda como sin dato).
    if (clearAvgAttendance) {
      fields['avgAttendance'] = '';
    } else if (avgAttendance != null) {
      fields['avgAttendance'] = avgAttendance.toString();
    }
    if (isActive != null) fields['isActive'] = isActive ? 'true' : 'false';

    if (clearLocation) {
      fields['mapsLat'] = '';
      fields['mapsLng'] = '';
      fields['mapsUrl'] = '';
    } else if (mapsLat != null && mapsLng != null) {
      fields['mapsLat'] = mapsLat.toString();
      fields['mapsLng'] = mapsLng.toString();
      fields['mapsUrl'] =
          mapsUrl ?? 'https://www.google.com/maps?q=$mapsLat,$mapsLng';
    }

    if (mainImage != null) fields['mainImage'] = mainImage;
    if (coverImage != null) fields['coverImage'] = coverImage;

    final form = FormData.fromMap(fields);
    final res = await _api.dio.patch(
      '/admin/churches/$id',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return Church.fromJson(res.data as Map<String, dynamic>);
  }

  Future<Church> toggleActive(String id) async {
    final res = await _api.dio.patch('/admin/churches/$id/toggle');
    _api.ensureOk(res);
    return Church.fromJson(res.data as Map<String, dynamic>);
  }
}

/// Anuncios — globales y por iglesia.
class AnnouncementService {
  AnnouncementService(this._api);
  final ApiClient _api;

  Future<List<Announcement>> listGlobal({
    void Function(List<Announcement>)? enCache,
  }) async {
    return _api.getList(
      '/admin/announcements',
      Announcement.fromJson,
      enCache: enCache,
    );
  }

  Future<List<Announcement>> listForChurch(
    String churchId, {
    void Function(List<Announcement>)? enCache,
  }) async {
    return _api.getList(
      '/admin/churches/$churchId/announcements',
      Announcement.fromJson,
      enCache: enCache,
    );
  }

  /// Crear anuncio global (sólo ROOT con MANAGE_GLOBAL_ANNOUNCEMENTS).
  /// El backend acepta multipart/form-data con campo `attachments` repetido
  /// (uno por archivo). Si `attachments` viene vacío, se crea sin adjuntos.
  Future<Announcement> createGlobal({
    required String title,
    required String description,
    required String author,
    required String authorPosition,
    List<MultipartFile> attachments = const [],
  }) async {
    final form = FormData.fromMap({
      'title': title.trim(),
      'description': description.trim(),
      'author': author.trim(),
      'authorPosition': authorPosition.trim(),
      if (attachments.isNotEmpty)
        'attachments': attachments, // dio expande la lista a múltiples partes
    });
    final res = await _api.dio.post(
      '/admin/announcements',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return Announcement.fromJson(res.data as Map<String, dynamic>);
  }

  Future<Announcement> updateGlobal(
    String id, {
    required String title,
    required String description,
    required String author,
    required String authorPosition,
  }) async {
    final data = await _api.patchJson<Map<String, dynamic>>(
      '/admin/announcements/$id',
      body: {
        'title': title.trim(),
        'description': description.trim(),
        'author': author.trim(),
        'authorPosition': authorPosition.trim(),
      },
    );
    return Announcement.fromJson(data);
  }

  Future<void> deleteGlobal(String id) async {
    await _api.deleteVoid('/admin/announcements/$id');
  }

  Future<Announcement> createForChurch({
    required String churchId,
    required String title,
    required String description,
    required String author,
    List<MultipartFile> attachments = const [],
  }) async {
    final form = FormData.fromMap({
      'title': title.trim(),
      'description': description.trim(),
      'author': author.trim(),
      if (attachments.isNotEmpty) 'attachments': attachments,
    });
    final res = await _api.dio.post(
      '/admin/churches/$churchId/announcements',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return Announcement.fromJson(res.data as Map<String, dynamic>);
  }

  Future<Announcement> updateForChurch({
    required String churchId,
    required String id,
    required String title,
    required String description,
    required String author,
  }) async {
    final data = await _api.patchJson<Map<String, dynamic>>(
      '/admin/churches/$churchId/announcements/$id',
      body: {
        'title': title.trim(),
        'description': description.trim(),
        'author': author.trim(),
      },
    );
    return Announcement.fromJson(data);
  }

  Future<void> deleteFromChurch(String churchId, String id) async {
    await _api.deleteVoid('/admin/churches/$churchId/announcements/$id');
  }
}

/// Representantes / directores de una iglesia.
class DirectorService {
  DirectorService(this._api);
  final ApiClient _api;

  Future<List<ChurchDirector>> list(
    String churchId, {
    void Function(List<ChurchDirector>)? enCache,
  }) async {
    return _api.getList(
      '/admin/churches/$churchId/directors',
      ChurchDirector.fromJson,
      enCache: enCache,
    );
  }

  Future<ChurchDirector> create(
    String churchId, {
    required String displayName,
    String role = '',
    String phone = '',
    String email = '',
    MultipartFile? photo,
  }) async {
    final form = FormData.fromMap({
      'displayName': displayName.trim(),
      if (role.trim().isNotEmpty) 'role': role.trim(),
      if (phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (email.trim().isNotEmpty) 'email': email.trim(),
      if (photo != null) 'photo': photo,
    });
    final res = await _api.dio.post(
      '/admin/churches/$churchId/directors',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return ChurchDirector.fromJson(res.data as Map<String, dynamic>);
  }

  Future<ChurchDirector> update(
    String id, {
    required String displayName,
    String role = '',
    String phone = '',
    String email = '',
    MultipartFile? photo,
  }) async {
    final form = FormData.fromMap({
      'displayName': displayName.trim(),
      'role': role.trim(),
      // Se envían siempre (aunque vacíos) para permitir limpiar el campo.
      'phone': phone.trim(),
      'email': email.trim(),
      if (photo != null) 'photo': photo,
    });
    final res = await _api.dio.patch(
      '/admin/directors/$id',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return ChurchDirector.fromJson(res.data as Map<String, dynamic>);
  }

  Future<void> delete(String id) async {
    await _api.deleteVoid('/admin/directors/$id');
  }

  /// Directores tal como aparecen en la página pública de la iglesia (nombre
  /// y cargo). Sirve para elegir encargados de un evento de cualquier
  /// iglesia: el listado administrativo exige el permiso de gestionar
  /// directores de esa iglesia, que un encargado de eventos no siempre tiene.
  Future<List<EventDirectorRef>> listPublic(String churchId) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/churches/$churchId',
    );
    return ((data['directors'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((d) => EventDirectorRef.fromJson({...d, 'churchId': churchId}))
        .toList(growable: false);
  }
}

/// Estudios / mensajes en audio de una iglesia.
class StudyService {
  StudyService(this._api);
  final ApiClient _api;

  Future<List<ChurchStudy>> list(
    String churchId, {
    void Function(List<ChurchStudy>)? enCache,
  }) async {
    return _api.getList(
      '/admin/churches/$churchId/studies',
      ChurchStudy.fromJson,
      enCache: enCache,
    );
  }

  Future<ChurchStudy> create(
    String churchId, {
    required String teacherName,
    required String topic,
    String outline = '',
    required MultipartFile audio,
  }) async {
    final form = FormData.fromMap({
      'teacherName': teacherName.trim(),
      'topic': topic.trim(),
      if (outline.trim().isNotEmpty) 'outline': outline.trim(),
      'audio': audio,
    });
    final res = await _api.dio.post(
      '/admin/churches/$churchId/studies',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return ChurchStudy.fromJson(res.data as Map<String, dynamic>);
  }

  Future<void> delete(String churchId, String id) async {
    await _api.deleteVoid('/admin/churches/$churchId/studies/$id');
  }
}

/// Reportes
class ReportService {
  ReportService(this._api);
  final ApiClient _api;

  /// Sube cada vez que se crea, edita o elimina un informe desde la app. La
  /// lista de Informes y las Métricas lo escuchan para ponerse al día solas
  /// (antes seguían mostrando lo viejo hasta reiniciar la app).
  final ValueNotifier<int> cambios = ValueNotifier<int>(0);

  Future<ReportListResponse> list({
    String? churchId,
    ReportType? type,
    DateTime? fromDate,
    DateTime? toDate,
    bool withDocuments = false,
    int? limit,
    int? offset,
    void Function(ReportListResponse)? enCache,
  }) async {
    final query = <String, dynamic>{};
    if (churchId != null && churchId.isNotEmpty) query['churchId'] = churchId;
    if (type != null) query['reportType'] = type.name;
    if (withDocuments) query['withDocuments'] = 'true';
    if (limit != null) query['limit'] = limit;
    if (offset != null) query['offset'] = offset;
    if (fromDate != null) {
      query['fromDate'] = fromDate.toIso8601String().substring(0, 10);
    }
    if (toDate != null) {
      query['toDate'] = toDate.toIso8601String().substring(0, 10);
    }
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/reports',
      query: query,
      enCache: enCache == null
          ? null
          : (g) => enCache(ReportListResponse.fromJson(g)),
    );
    return ReportListResponse.fromJson(data);
  }

  Future<Report> create({
    required String churchId,
    required ReportType type,
    required String title,
    String? notes,
    required DateTime periodStart,
    required DateTime periodEnd,
    required Map<String, dynamic> data,
  }) async {
    final body = {
      'churchId': churchId,
      'reportType': type.name,
      'title': title,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
      'periodStart': periodStart.toIso8601String(),
      'periodEnd': periodEnd.toIso8601String(),
      'data': data,
    };
    final res = await _api.postJson<Map<String, dynamic>>(
      '/admin/reports',
      body: body,
    );
    return Report.fromJson(res);
  }

  Future<void> delete(String id) async {
    await _api.deleteVoid('/admin/reports/$id');
  }

  /// Sube documentos a un informe, de a cinco por envío. El tipo de cada
  /// archivo se deduce de su nombre; el servidor confirma su contenido.
  Future<List<ReportDocument>> uploadDocuments(
    String reportId,
    List<({String path, String name})> files,
  ) async {
    final subidos = <ReportDocument>[];
    for (var i = 0; i < files.length; i += 5) {
      final lote = files.skip(i).take(5);
      final form = FormData();
      for (final f in lote) {
        form.files.add(
          MapEntry(
            'files',
            await MultipartFile.fromFile(f.path, filename: f.name),
          ),
        );
      }
      final res = await _api.dio.post(
        '/admin/reports/$reportId/documents',
        data: form,
        options: Options(contentType: 'multipart/form-data'),
      );
      _api.ensureOk(res);
      subidos.addAll(
        ((res.data as List?) ?? const []).whereType<Map<String, dynamic>>().map(
          ReportDocument.fromJson,
        ),
      );
    }
    return subidos;
  }

  /// Enlace temporal (cinco minutos) para abrir un documento.
  Future<String> documentUrl(String reportId, String documentId) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/reports/$reportId/documents/$documentId/url',
    );
    return data['url'] as String;
  }

  Future<void> deleteDocument(String reportId, String documentId) async {
    await _api.deleteVoid('/admin/reports/$reportId/documents/$documentId');
  }

  Future<MetricsTimeline> metrics({
    String? churchId,
    DateTime? fromDate,
    DateTime? toDate,
    void Function(MetricsTimeline)? enCache,
  }) async {
    final q = <String, dynamic>{};
    if (churchId != null && churchId.isNotEmpty) q['churchId'] = churchId;
    if (fromDate != null) {
      q['fromDate'] = fromDate.toIso8601String().substring(0, 10);
    }
    if (toDate != null) {
      q['toDate'] = toDate.toIso8601String().substring(0, 10);
    }
    // Antes no se validaba el estado: un error se leía como métricas vacías.
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/reports/metrics/timeline',
      query: q,
      enCache: enCache == null
          ? null
          : (g) => enCache(MetricsTimeline.fromJson(g)),
    );
    return MetricsTimeline.fromJson(data);
  }
}

/// Catálogo de permisos / gestión de cuentas (solo ROOT)
class SecurityService {
  SecurityService(this._api);
  final ApiClient _api;

  Future<PermissionsCatalog> catalog({
    void Function(PermissionsCatalog)? enCache,
  }) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/security/permissions/catalog',
      enCache: enCache == null
          ? null
          : (g) => enCache(PermissionsCatalog.fromJson(g)),
    );
    return PermissionsCatalog.fromJson(data);
  }

  Future<List<AdminAccount>> listAccounts({
    void Function(List<AdminAccount>)? enCache,
  }) async {
    return _api.getList(
      '/admin/security/accounts',
      AdminAccount.fromJson,
      enCache: enCache,
    );
  }

  Future<AccountHistoryResponse> accountHistory(
    String id, {
    void Function(AccountHistoryResponse)? enCache,
  }) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/security/accounts/$id/history',
      enCache: enCache == null
          ? null
          : (g) => enCache(AccountHistoryResponse.fromJson(g)),
    );
    return AccountHistoryResponse.fromJson(data);
  }

  /// Registro de auditoría GLOBAL (todas las acciones del sistema).
  Future<List<AuditLogEntry>> auditLogs({
    void Function(List<AuditLogEntry>)? enCache,
  }) async {
    return _api.getList(
      '/admin/security/audit-logs',
      AuditLogEntry.fromJson,
      enCache: enCache,
    );
  }

  /// Actualiza los permisos globales de una cuenta no-ROOT.
  Future<void> updateGlobalPermissions(
    String accountId,
    List<GlobalPermission> permissions,
  ) async {
    await _api.patchJson<Map<String, dynamic>>(
      '/admin/security/accounts/$accountId/permissions',
      body: {'globalPermissions': permissions.map((e) => e.name).toList()},
    );
  }

  /// Asigna una iglesia con un set inicial de permisos.
  Future<void> assignChurch(
    String accountId, {
    required String churchId,
    required List<ChurchPermission> permissions,
  }) async {
    await _api.postJson<Map<String, dynamic>>(
      '/admin/security/accounts/$accountId/churches',
      body: {
        'churchId': churchId,
        'permissions': permissions.map((e) => e.name).toList(),
      },
    );
  }

  /// Cambia los permisos sobre una iglesia ya asignada.
  Future<void> updateChurchPermissions(
    String accountId, {
    required String churchId,
    required List<ChurchPermission> permissions,
  }) async {
    await _api.patchJson<Map<String, dynamic>>(
      '/admin/security/accounts/$accountId/churches/$churchId/permissions',
      body: {'permissions': permissions.map((e) => e.name).toList()},
    );
  }

  /// Quita la asignación de una iglesia.
  Future<void> removeChurchAssignment(
    String accountId, {
    required String churchId,
  }) async {
    await _api.postJson<Map<String, dynamic>>(
      '/admin/security/accounts/$accountId/churches/$churchId/remove',
    );
  }
}

/// Invitaciones (solo ROOT).
class InvitationService {
  InvitationService(this._api);
  final ApiClient _api;

  Future<List<AdminInvitation>> list({
    void Function(List<AdminInvitation>)? enCache,
  }) async {
    return _api.getList(
      '/admin/security/invitations',
      AdminInvitation.fromJson,
      enCache: enCache,
    );
  }

  /// Crea una invitación para una nueva cuenta administrativa.
  ///
  /// Para invitaciones ADMIN se requiere `assignedChurchId`. Para
  /// invitaciones ROOT (`targetRole = 'ROOT'`) la iglesia y los permisos
  /// se ignoran; el backend valida que el actor también sea ROOT.
  Future<CreatedInvitation> create({
    required String username,
    required String displayName,
    String? assignedChurchId,
    String targetRole = 'ADMIN',
    List<ChurchPermission> churchPermissions = const [],
    List<GlobalPermission> globalPermissions = const [],
  }) async {
    final body = <String, dynamic>{
      'username': username.trim(),
      'displayName': displayName.trim(),
      'targetRole': targetRole,
    };
    if (targetRole == 'ADMIN') {
      if (assignedChurchId == null) {
        throw ArgumentError(
          'assignedChurchId es obligatorio para invitaciones ADMIN',
        );
      }
      body['assignedChurchId'] = assignedChurchId;
      body['churchPermissions'] = churchPermissions.map((e) => e.name).toList();
      if (globalPermissions.isNotEmpty) {
        body['globalPermissions'] = globalPermissions
            .map((e) => e.name)
            .toList();
      }
    }
    final res = await _api.postJson<Map<String, dynamic>>(
      '/admin/security/invitations',
      body: body,
    );
    return CreatedInvitation.fromJson(res);
  }

  Future<void> revoke(String id) async {
    await _api.deleteVoid('/admin/security/invitations/$id');
  }
}

/// Canal de soporte con el administrador principal.
class SupportService {
  SupportService(this._api);
  final ApiClient _api;

  /// Hilos propios del administrador autenticado.
  Future<List<SupportConversation>> mine({
    void Function(List<SupportConversation>)? enCache,
  }) async {
    return _api.getList(
      '/admin/support/conversations',
      SupportConversation.fromJson,
      enCache: enCache,
    );
  }

  /// Bandeja completa (sólo administrador principal).
  Future<List<SupportConversation>> inbox({
    void Function(List<SupportConversation>)? enCache,
  }) async {
    return _api.getList(
      '/admin/support/inbox',
      SupportConversation.fromJson,
      enCache: enCache,
    );
  }

  /// Número de hilos con mensajes sin leer (para el aviso).
  Future<int> unread() async {
    final res = await _api.dio.get('/admin/support/inbox/unread');
    _api.ensureOk(res);
    final data = res.data;
    if (data is Map && data['unread'] is num) {
      return (data['unread'] as num).toInt();
    }
    return 0;
  }

  Future<SupportThread> thread(
    String id, {
    required bool asRoot,
    void Function(SupportThread)? enCache,
  }) async {
    final path = asRoot
        ? '/admin/support/inbox/$id'
        : '/admin/support/conversations/$id';
    final data = await _api.getJson<Map<String, dynamic>>(
      path,
      enCache: enCache == null
          ? null
          : (g) => enCache(SupportThread.fromJson(g)),
    );
    return SupportThread.fromJson(data);
  }

  /// Primer mensaje. Cada cuenta tiene una sola conversación: si ya existe,
  /// el servidor suma el mensaje a esa.
  Future<SupportConversation> start({
    String subject = '',
    required String body,
    List<MultipartFile> files = const [],
  }) async {
    final form = FormData.fromMap({
      'subject': subject.trim(),
      'body': body.trim(),
      if (files.isNotEmpty) 'files': files,
    });
    final res = await _api.dio.post(
      '/admin/support/conversations',
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return SupportConversation.fromJson(res.data as Map<String, dynamic>);
  }

  /// Cambia el estado de una conversación (solo el principal): bloquear.
  Future<void> setStatus(String id, String status) async {
    await _api.patchJson<Map<String, dynamic>>(
      '/admin/support/inbox/$id/status',
      body: {'status': status},
    );
  }

  Future<SupportMessage> reply(
    String id, {
    required String body,
    required bool asRoot,
    List<MultipartFile> files = const [],
  }) async {
    final form = FormData.fromMap({
      'body': body.trim(),
      if (files.isNotEmpty) 'files': files,
    });
    final path = asRoot
        ? '/admin/support/inbox/$id/messages'
        : '/admin/support/conversations/$id/messages';
    final res = await _api.dio.post(
      path,
      data: form,
      options: Options(contentType: 'multipart/form-data'),
    );
    _api.ensureOk(res);
    return SupportMessage.fromJson(res.data as Map<String, dynamic>);
  }
}

// ── Eventos / cronograma ────────────────────────────────────────────────

/// El servidor rechazó el evento (409) porque se cruza con otros y no se
/// reconoció el cruce. Trae la lista para mostrarla y ofrecer
/// "guardar de todos modos".
class EventConflictException implements Exception {
  final List<ConflictsForDate> conflicts;
  EventConflictException(this.conflicts);

  @override
  String toString() => 'El evento se cruza con otros ya programados.';
}

/// Resultado de crear: una fecha o toda una serie.
class CreatedEvents {
  final List<ChurchEvent> events;
  final String? seriesId;
  CreatedEvents({required this.events, required this.seriesId});
}

class EventService {
  EventService(this._api);
  final ApiClient _api;

  static String _dia(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Eventos visibles para quien consulta, en la ventana [from, to] (días).
  Future<List<ChurchEvent>> list({
    DateTime? from,
    DateTime? to,
    String? churchId,
    EventScope? scope,
    void Function(List<ChurchEvent>)? enCache,
  }) async {
    final desde = from == null ? null : _dia(from);
    final hasta = to == null ? null : _dia(to);
    return _api.getList(
      '/admin/events',
      ChurchEvent.fromJson,
      query: {
        'from': ?desde,
        'to': ?hasta,
        'churchId': ?churchId,
        'scope': ?scope?.name,
      },
      enCache: enCache,
    );
  }

  Future<EventAlerts> alerts({void Function(EventAlerts)? enCache}) async {
    final data = await _api.getJson<Map<String, dynamic>>(
      '/admin/events/alerts',
      enCache: enCache == null ? null : (g) => enCache(EventAlerts.fromJson(g)),
    );
    return EventAlerts.fromJson(data);
  }

  Map<String, dynamic> _cuerpo({
    required EventScope scope,
    required String? churchId,
    required DateTime startsAt,
    required DateTime endsAt,
    Map<String, dynamic>? repeat,
  }) => {
    'scope': scope.name,
    'churchId': churchId,
    'startsAt': startsAt.toUtc().toIso8601String(),
    'endsAt': endsAt.toUtc().toIso8601String(),
    'repeat': ?repeat,
  };

  /// Regla de repetición para enviar al servidor, o null si no se repite.
  static Map<String, dynamic>? repeatRule(String? frequency, DateTime? until) {
    if (frequency == null || until == null) return null;
    // Mediodía local del último día: el servidor lo lleva al final de ese
    // día en Colombia, así que la fecha "hasta" queda incluida.
    final u = DateTime(until.year, until.month, until.day, 12);
    return {'frequency': frequency, 'until': u.toUtc().toIso8601String()};
  }

  /// Revisa cruces sin guardar nada. Lista vacía = sin cruces.
  Future<List<ConflictsForDate>> check({
    required EventScope scope,
    required String? churchId,
    required DateTime startsAt,
    required DateTime endsAt,
    String? excludeId,
    Map<String, dynamic>? repeat,
  }) async {
    final data = await _api.postJson<dynamic>(
      '/admin/events/check',
      body: {
        ..._cuerpo(
          scope: scope,
          churchId: churchId,
          startsAt: startsAt,
          endsAt: endsAt,
          repeat: repeat,
        ),
        'excludeId': ?excludeId,
      },
    );
    return ConflictsForDate.listFrom(data);
  }

  Future<CreatedEvents> create({
    required String title,
    String? description,
    required EventType type,
    String? customTypeName,
    required EventScope scope,
    required String? churchId,
    required DateTime startsAt,
    required DateTime endsAt,
    String? location,
    required List<String> directorIds,
    Map<String, dynamic>? repeat,
    required bool acknowledgeConflicts,
  }) async {
    try {
      final data = await _api.postJson<Map<String, dynamic>>(
        '/admin/events',
        body: {
          'title': title,
          'description': description,
          'type': type.name,
          'customTypeName': type == EventType.OTRO ? customTypeName : null,
          ..._cuerpo(
            scope: scope,
            churchId: churchId,
            startsAt: startsAt,
            endsAt: endsAt,
            repeat: repeat,
          ),
          'location': location,
          'directorIds': directorIds,
          'acknowledgeConflicts': acknowledgeConflicts,
        },
      );
      return CreatedEvents(
        events: ((data['events'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ChurchEvent.fromJson)
            .toList(),
        seriesId: data['seriesId'] as String?,
      );
    } on ApiException catch (e) {
      throw _conCruces(e);
    }
  }

  Future<ChurchEvent> update(
    String id, {
    required String title,
    String? description,
    required EventType type,
    String? customTypeName,
    required EventScope scope,
    required String? churchId,
    required DateTime startsAt,
    required DateTime endsAt,
    String? location,
    required List<String> directorIds,
    required bool acknowledgeConflicts,
  }) async {
    try {
      final data = await _api.patchJson<Map<String, dynamic>>(
        '/admin/events/$id',
        body: {
          'title': title,
          'description': description,
          'type': type.name,
          'customTypeName': type == EventType.OTRO ? customTypeName : null,
          ..._cuerpo(
            scope: scope,
            churchId: churchId,
            startsAt: startsAt,
            endsAt: endsAt,
          ),
          'location': location,
          'directorIds': directorIds,
          'acknowledgeConflicts': acknowledgeConflicts,
        },
      );
      return ChurchEvent.fromJson(data['event'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      throw _conCruces(e);
    }
  }

  /// Tipos propios: los de toda la Asociación y, si se indica, los de esa
  /// iglesia.
  Future<List<EventCustomType>> types({
    String? churchId,
    void Function(List<EventCustomType>)? enCache,
  }) {
    return _api.getList(
      '/admin/events/types',
      EventCustomType.fromJson,
      query: {'churchId': ?churchId},
      enCache: enCache,
    );
  }

  /// Quita un tipo de la lista. Los eventos que ya lo usan no cambian.
  Future<void> deleteType(String id) async {
    await _api.deleteJson<dynamic>('/admin/events/types/$id');
  }

  /// Elimina una fecha o, con [wholeSeries], toda la serie. Devuelve cuántas.
  Future<int> delete(String id, {bool wholeSeries = false}) async {
    final path = wholeSeries
        ? '/admin/events/$id?series=true'
        : '/admin/events/$id';
    final data = await _api.deleteJson<dynamic>(path);
    if (data is Map && data['count'] is num) {
      return (data['count'] as num).toInt();
    }
    return 1;
  }

  /// Un 409 con `conflicts` es un cruce reconocible; cualquier otro error
  /// sigue su camino tal cual.
  static Object _conCruces(ApiException e) {
    final raw = e.raw;
    if (e.statusCode == 409 && raw is Map && raw['conflicts'] is List) {
      return EventConflictException(
        ConflictsForDate.listFrom(raw['conflicts']),
      );
    }
    return e;
  }
}
