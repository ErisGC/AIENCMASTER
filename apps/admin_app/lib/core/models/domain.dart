// Modelos de dominio espejo del backend AIENC.
// Mantén sincronizado con apps/api/src/modules/* y apps/web/app/lib/*

// ── Permisos ──────────────────────────────────────────────────────────

enum GlobalPermission {
  MANAGE_GLOBAL_ANNOUNCEMENTS,
  MANAGE_CHURCHES,
  MANAGE_ADMINS,
  VIEW_ALL_REPORTS,
  MANAGE_GLOBAL_EVENTS,
  INVITE_MEMBERS,
}

enum ChurchPermission {
  MANAGE_CHURCH_ANNOUNCEMENTS,
  SUBMIT_REPORTS,
  EDIT_CHURCH_INFO,
  MANAGE_DIRECTORS,
  MANAGE_EVENTS,
  MANAGE_MEMBERS,
}

GlobalPermission? globalPermissionFromString(String value) {
  for (final p in GlobalPermission.values) {
    if (p.name == value) return p;
  }
  return null;
}

ChurchPermission? churchPermissionFromString(String value) {
  for (final p in ChurchPermission.values) {
    if (p.name == value) return p;
  }
  return null;
}

class PermissionDescriptor {
  final String key;
  final String label;
  final String description;
  final String group; // 'global' | 'church'

  PermissionDescriptor({
    required this.key,
    required this.label,
    required this.description,
    required this.group,
  });

  factory PermissionDescriptor.fromJson(Map<String, dynamic> j) =>
      PermissionDescriptor(
        key: j['key'] as String,
        label: j['label'] as String,
        description: j['description'] as String? ?? '',
        group: j['group'] as String? ?? 'church',
      );
}

class PermissionTemplate {
  final String key;
  final String name;
  final String description;
  final List<ChurchPermission> churchPermissions;
  final List<GlobalPermission> globalPermissions;

  PermissionTemplate({
    required this.key,
    required this.name,
    required this.description,
    required this.churchPermissions,
    required this.globalPermissions,
  });

  factory PermissionTemplate.fromJson(Map<String, dynamic> j) =>
      PermissionTemplate(
        key: j['key'] as String,
        name: j['name'] as String,
        description: j['description'] as String? ?? '',
        churchPermissions: ((j['churchPermissions'] as List?) ?? const [])
            .map((e) => churchPermissionFromString(e as String))
            .whereType<ChurchPermission>()
            .toList(),
        globalPermissions: ((j['globalPermissions'] as List?) ?? const [])
            .map((e) => globalPermissionFromString(e as String))
            .whereType<GlobalPermission>()
            .toList(),
      );
}

class PermissionsCatalog {
  final List<PermissionDescriptor> catalog;
  final List<PermissionTemplate> templates;

  PermissionsCatalog({required this.catalog, required this.templates});

  factory PermissionsCatalog.fromJson(Map<String, dynamic> j) =>
      PermissionsCatalog(
        catalog: ((j['catalog'] as List?) ?? const [])
            .map(
              (e) => PermissionDescriptor.fromJson(e as Map<String, dynamic>),
            )
            .toList(),
        templates: ((j['templates'] as List?) ?? const [])
            .map((e) => PermissionTemplate.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

// ── Etiquetas legibles (español) ───────────────────────────────────────

/// Traduce el rol del backend ('ROOT' | 'ADMIN') a algo legible para el
/// usuario final, que no necesariamente sabe inglés.
String roleLabel(String role) {
  switch (role) {
    case 'ROOT':
      return 'Administrador principal';
    case 'ADMIN':
      return 'Administrador';
    default:
      return role;
  }
}

/// Versión corta del rol, pensada para badges/chips donde no cabe el texto
/// largo. "Principal" para ROOT, "Admin" para ADMIN.
String roleShortLabel(String role) {
  switch (role) {
    case 'ROOT':
      return 'Principal';
    case 'ADMIN':
      return 'Admin';
    default:
      return role;
  }
}

/// Traduce los códigos del log de auditoría a una descripción legible.
/// Los códigos vienen del backend (admin-audit.service.ts) y combinan
/// objeto + verbo en MAYÚSCULAS_CON_GUIONES. Mantén sincronizada con
/// `apps/web/app/lib/i18n.ts`.
String actionTypeLabel(String code) {
  switch (code) {
    // ── Sesión ──
    case 'LOGIN_SUCCEEDED':
    case 'ADMIN_LOGIN_SUCCESS':
      return 'Inicio de sesión';
    case 'LOGIN_SUCCEEDED_DEVICE_VERIFICATION_DISABLED':
      return 'Inicio de sesión (verificación de dispositivo desactivada)';
    case 'LOGIN_FAILED':
    case 'ADMIN_LOGIN_FAILED':
      return 'Intento de inicio de sesión fallido';
    case 'LOGIN_BLOCKED_DEVICE_CONFLICT':
      return 'Inicio de sesión bloqueado (conflicto de dispositivo)';
    case 'LOGIN_BLOCKED_INACTIVE_ACCOUNT':
      return 'Inicio de sesión bloqueado (cuenta inactiva)';
    case 'LOGOUT':
    case 'ADMIN_LOGOUT':
      return 'Cierre de sesión';

    // ── Bootstrap / recuperación ROOT ──
    case 'ROOT_BOOTSTRAPPED':
      return 'Cuenta principal inicial creada';
    case 'ROOT_BOOTSTRAP_FAILED':
      return 'Intento fallido de bootstrap';
    case 'ROOT_DEVICE_RECOVERED':
      return 'Dispositivo principal recuperado';
    case 'ROOT_RECOVERY_FAILED':
      return 'Intento fallido de recuperación';
    case 'ROOT_ACCESS_DENIED_ROLE':
      return 'Acceso ROOT denegado (rol)';
    case 'ROOT_ACCESS_DENIED_DEVICE':
      return 'Acceso ROOT denegado (dispositivo)';

    // ── Invitaciones / cuentas ──
    case 'ADMIN_INVITATION_CREATED':
      return 'Invitación creada';
    case 'ROOT_INVITATION_CREATED':
      return 'Invitación ROOT creada';
    case 'ADMIN_INVITATION_REVOKED':
      return 'Invitación revocada';
    case 'ADMIN_INVITATION_ACCEPTED':
      return 'Invitación aceptada';
    case 'ADMIN_ACCOUNT_CREATED':
      return 'Cuenta creada';
    case 'ROOT_ACCOUNT_CREATED':
      return 'Cuenta ROOT creada';
    case 'ADMIN_ACCOUNT_DEACTIVATED':
      return 'Cuenta desactivada';
    case 'ADMIN_ACCOUNT_REACTIVATED':
      return 'Cuenta reactivada';
    case 'ADMIN_PASSWORD_RESET':
      return 'Contraseña reseteada';
    case 'ADMIN_PROFILE_PHOTO_UPDATED':
      return 'Foto de perfil actualizada';
    case 'ADMIN_PROFILE_PHOTO_REMOVED':
      return 'Foto de perfil eliminada';
    case 'ROLE_PROMOTED_TO_ROOT':
      return 'Cuenta promovida a administrador principal';
    case 'ROLE_DEMOTED_TO_ADMIN':
      return 'Cuenta degradada a administrador';

    // ── Permisos ──
    case 'ADMIN_PERMISSIONS_UPDATED':
    case 'ADMIN_GLOBAL_PERMISSIONS_UPDATED':
      return 'Permisos globales actualizados';
    case 'ADMIN_CHURCH_PERMISSIONS_UPDATED':
      return 'Permisos de iglesia actualizados';
    case 'ADMIN_CHURCH_ASSIGNED':
      return 'Iglesia asignada';
    case 'ADMIN_CHURCH_UNASSIGNED':
      return 'Iglesia removida';

    // ── Solicitudes de acceso ──
    case 'ACCESS_REQUEST_CREATED':
      return 'Solicitud de acceso creada';
    case 'ACCESS_REQUEST_APPROVED':
      return 'Solicitud de acceso aprobada';
    case 'ACCESS_REQUEST_REJECTED':
      return 'Solicitud de acceso rechazada';

    // ── Dispositivos ──
    case 'DEVICE_REVOKED':
      return 'Dispositivo revocado';

    // ── Informes ──
    case 'REPORT_CREATED':
      return 'Informe creado';
    case 'REPORT_UPDATED':
      return 'Informe editado';
    case 'REPORT_DELETED':
      return 'Informe eliminado';
    case 'REPORT_DOCUMENT_ADDED':
      return 'Documento adjunto a un informe';
    case 'REPORT_DOCUMENT_VIEWED':
      return 'Documento de informe consultado';
    case 'REPORT_DOCUMENT_DELETED':
      return 'Documento de informe eliminado';

    // ── Cronograma ──
    case 'EVENT_CREATED':
      return 'Evento creado';
    case 'EVENT_SERIES_CREATED':
      return 'Serie de eventos creada';
    case 'EVENT_UPDATED':
      return 'Evento editado';
    case 'EVENT_DELETED':
      return 'Evento eliminado';
    case 'EVENT_SERIES_DELETED':
      return 'Serie de eventos eliminada';

    // ── Anuncios ──
    case 'ANNOUNCEMENT_CREATED':
      return 'Anuncio creado';
    case 'ANNOUNCEMENT_UPDATED':
      return 'Anuncio editado';
    case 'ANNOUNCEMENT_DELETED':
      return 'Anuncio eliminado';
    case 'CHURCH_ANNOUNCEMENT_CREATED':
      return 'Anuncio de iglesia creado';
    case 'CHURCH_ANNOUNCEMENT_UPDATED':
      return 'Anuncio de iglesia editado';
    case 'CHURCH_ANNOUNCEMENT_DELETED':
      return 'Anuncio de iglesia eliminado';

    // ── Iglesias ──
    case 'CHURCH_CREATED':
      return 'Iglesia creada';
    case 'CHURCH_UPDATED':
      return 'Iglesia editada';
    case 'CHURCH_DELETED':
      return 'Iglesia eliminada';
    case 'CHURCH_TOGGLED':
      return 'Iglesia activada/desactivada';
    case 'CHURCH_DEACTIVATED':
      return 'Iglesia desactivada';
    case 'CHURCH_REACTIVATED':
      return 'Iglesia reactivada';

    // ── Directores ──
    case 'CHURCH_DIRECTOR_CREATED':
    case 'DIRECTOR_CREATED':
      return 'Director añadido';
    case 'CHURCH_DIRECTOR_UPDATED':
    case 'DIRECTOR_UPDATED':
      return 'Director editado';
    case 'CHURCH_DIRECTOR_DELETED':
    case 'DIRECTOR_DELETED':
      return 'Director eliminado';

    // ── Sitio / configuración pública ──
    case 'SITE_SETTINGS_UPDATED':
      return 'Configuración del sitio actualizada';
    case 'SITE_BACKGROUND_CREATED':
      return 'Imagen de fondo añadida';
    case 'SITE_BACKGROUND_UPDATED':
      return 'Imagen de fondo editada';
    case 'SITE_BACKGROUND_DELETED':
      return 'Imagen de fondo eliminada';
    case 'SITE_BACKGROUND_REORDERED':
      return 'Fondos reordenados';

    // ── Seguridad ──
    case 'ADMIN_ORIGIN_REJECTED':
      return 'Petición bloqueada (origen inválido)';

    default:
      // Fallback amable: transforma SNAKE_CASE → "Snake case"
      final cleaned = code.replaceAll('_', ' ').toLowerCase();
      if (cleaned.isEmpty) return code;
      return cleaned[0].toUpperCase() + cleaned.substring(1);
  }
}

/// Etiqueta legible para el `targetType` que muestra el historial.
String targetTypeLabel(String? targetType) {
  switch (targetType) {
    case 'REPORT':
      return 'Informe';
    case 'ANNOUNCEMENT':
      return 'Anuncio global';
    case 'CHURCH_ANNOUNCEMENT':
      return 'Anuncio de iglesia';
    case 'CHURCH':
      return 'Iglesia';
    case 'ADMIN_INVITATION':
      return 'Invitación';
    case 'ADMIN_ACCOUNT':
      return 'Cuenta de administrador';
    case 'DIRECTOR':
      return 'Director';
    case 'ADMIN_HTTP_REQUEST':
      return 'Petición HTTP';
    case null:
    case '':
      return '—';
    default:
      return targetType;
  }
}

/// Estado de invitación a etiqueta en español.
String invitationStatusLabel(String status) {
  switch (status) {
    case 'PENDING':
      return 'Pendiente';
    case 'ACCEPTED':
      return 'Aceptada';
    case 'REVOKED':
      return 'Revocada';
    case 'EXPIRED':
      return 'Expirada';
    default:
      return status;
  }
}

// ── Sesión / cuenta ────────────────────────────────────────────────────

class ChurchAssignment {
  final String id;
  final String churchId;
  final String? churchName;
  final List<ChurchPermission> permissions;

  ChurchAssignment({
    required this.id,
    required this.churchId,
    required this.churchName,
    required this.permissions,
  });

  factory ChurchAssignment.fromJson(Map<String, dynamic> j) => ChurchAssignment(
    id: j['id'] as String,
    churchId: j['churchId'] as String,
    churchName: j['churchName'] as String?,
    permissions: ((j['permissions'] as List?) ?? const [])
        .map((e) => churchPermissionFromString(e as String))
        .whereType<ChurchPermission>()
        .toList(),
  );
}

class AdminAccount {
  final String id;
  final String username;
  final String displayName;
  final String role; // 'ROOT' | 'ADMIN'
  final bool isActive;
  final List<GlobalPermission> globalPermissions;
  final List<ChurchAssignment> churchAssignments;

  AdminAccount({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    required this.isActive,
    required this.globalPermissions,
    required this.churchAssignments,
  });

  factory AdminAccount.fromJson(Map<String, dynamic> j) => AdminAccount(
    id: j['id'] as String,
    username: j['username'] as String,
    displayName: j['displayName'] as String? ?? j['username'] as String,
    role: j['role'] as String? ?? 'ADMIN',
    isActive: j['isActive'] as bool? ?? true,
    globalPermissions: ((j['globalPermissions'] as List?) ?? const [])
        .map((e) => globalPermissionFromString(e as String))
        .whereType<GlobalPermission>()
        .toList(),
    churchAssignments: ((j['churchAssignments'] as List?) ?? const [])
        .map((e) => ChurchAssignment.fromJson(e as Map<String, dynamic>))
        .toList(),
  );

  bool get isRoot => role == 'ROOT';

  bool hasGlobalPermission(GlobalPermission p) =>
      isRoot || globalPermissions.contains(p);

  /// La principal y quien tiene el permiso general de iglesias pueden con
  /// todas las iglesias, estén o no asignadas.
  bool get gestionaTodasLasIglesias =>
      isRoot || globalPermissions.contains(GlobalPermission.MANAGE_CHURCHES);

  bool hasChurchPermission(String churchId, ChurchPermission p) {
    if (gestionaTodasLasIglesias) return true;
    for (final a in churchAssignments) {
      if (a.churchId == churchId && a.permissions.contains(p)) return true;
    }
    return false;
  }

  /// Si tiene al menos un permiso en esa iglesia (para poder abrirla).
  bool hasAnyChurchPermission(String churchId) {
    if (gestionaTodasLasIglesias) return true;
    return churchAssignments.any(
      (a) => a.churchId == churchId && a.permissions.isNotEmpty,
    );
  }
}

class SessionResponse {
  final String
  status; // 'ACTIVE' | 'BOOTSTRAP_REQUIRED' | 'UNAUTHENTICATED' | 'PENDING'
  final AdminAccount? account;

  /// Alcance del dispositivo desde el que se abrió la sesión: 'ROOT_DEVICE'
  /// (el dispositivo principal, único) o 'APPROVED_DEVICE'.
  final String? deviceRoleScope;

  /// La API dice si este dispositivo tiene los poderes del administrador
  /// principal: el dispositivo principal clásico, la app de la cuenta
  /// principal o un navegador aprobado con ella.
  final bool? devicePrincipal;

  SessionResponse({
    required this.status,
    required this.account,
    this.deviceRoleScope,
    this.devicePrincipal,
  });

  /// El módulo de seguridad de la API (cuentas, permisos, dispositivos y
  /// auditoría) solo atiende a un dispositivo con poderes de principal. Si la
  /// API es anterior y no lo dice, se mira el dispositivo principal clásico.
  bool get isRootDevice => devicePrincipal ?? deviceRoleScope == 'ROOT_DEVICE';

  factory SessionResponse.fromJson(Map<String, dynamic> j) => SessionResponse(
    status: j['status'] as String? ?? 'UNAUTHENTICATED',
    account: j['account'] == null
        ? null
        : AdminAccount.fromJson(j['account'] as Map<String, dynamic>),
    deviceRoleScope:
        (j['device'] as Map<String, dynamic>?)?['roleScope'] as String?,
    devicePrincipal:
        (j['device'] as Map<String, dynamic>?)?['principal'] as bool?,
  );
}

// ── Sesiones y dispositivos vinculados ─────────────────────────────────

DateTime? _fechaOpt(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// Una sesión de la cuenta: la app de un teléfono o un navegador.
class LinkedDevice {
  LinkedDevice({
    required this.id,
    required this.name,
    required this.deviceName,
    required this.customName,
    required this.clientKind,
    required this.platform,
    required this.browser,
    required this.ip,
    required this.state,
    required this.current,
    required this.principal,
    required this.ephemeral,
    required this.lastSeenAt,
    required this.approvedAt,
    required this.signedOutAt,
  });

  final String id;
  final String name;
  final String deviceName;
  final String? customName;

  /// 'APP' o 'WEB'.
  final String clientKind;
  final String platform;
  final String browser;
  final String? ip;

  /// 'IN_USE' | 'OPEN' | 'WINDOW_CLOSED' | 'PAUSED' | 'SIGNED_OUT' |
  /// 'REJECTED' | 'REVOKED' | 'PENDING'
  final String state;

  /// Es el teléfono que se está usando.
  final bool current;
  final bool principal;
  final bool ephemeral;
  final DateTime? lastSeenAt;
  final DateTime? approvedAt;
  final DateTime? signedOutAt;

  bool get isApp => clientKind == 'APP';
  bool get isOpen =>
      state == 'IN_USE' || state == 'OPEN' || state == 'WINDOW_CLOSED';
  bool get isPaused => state == 'PAUSED';

  factory LinkedDevice.fromJson(Map<String, dynamic> j) => LinkedDevice(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? (j['deviceName'] as String? ?? ''),
    deviceName: j['deviceName'] as String? ?? '',
    customName: j['customName'] as String?,
    clientKind: j['clientKind'] as String? ?? 'WEB',
    platform: j['platform'] as String? ?? '',
    browser: j['browser'] as String? ?? '',
    ip: j['ip'] as String?,
    state: j['state'] as String? ?? 'OPEN',
    current: j['current'] as bool? ?? false,
    principal: j['principal'] as bool? ?? false,
    ephemeral: j['ephemeral'] as bool? ?? false,
    lastSeenAt: _fechaOpt(j['lastSeenAt']),
    approvedAt: _fechaOpt(j['approvedAt']),
    signedOutAt: _fechaOpt(j['signedOutAt']),
  );
}

/// Ingreso web de la propia cuenta que espera aprobación desde la app.
class LinkedRequest {
  LinkedRequest({
    required this.id,
    required this.deviceName,
    required this.platform,
    required this.browser,
    required this.ip,
    required this.requestedAt,
    required this.codeOptions,
  });

  final String id;
  final String deviceName;
  final String platform;
  final String browser;
  final String? ip;
  final DateTime? requestedAt;

  /// Tres números: uno es el que muestra la web.
  final List<String> codeOptions;

  factory LinkedRequest.fromJson(Map<String, dynamic> j) => LinkedRequest(
    id: j['id'] as String,
    deviceName: j['deviceName'] as String? ?? '',
    platform: j['platform'] as String? ?? '',
    browser: j['browser'] as String? ?? '',
    ip: j['ip'] as String?,
    requestedAt: _fechaOpt(j['requestedAt']),
    codeOptions: ((j['codeOptions'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList(),
  );
}

class LinkedOverview {
  LinkedOverview({required this.devices, required this.pending});
  final List<LinkedDevice> devices;
  final List<LinkedRequest> pending;

  factory LinkedOverview.fromJson(Map<String, dynamic> j) => LinkedOverview(
    devices: ((j['devices'] as List?) ?? const [])
        .map((e) => LinkedDevice.fromJson(e as Map<String, dynamic>))
        .toList(),
    pending: ((j['pending'] as List?) ?? const [])
        .map((e) => LinkedRequest.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

/// Solicitud de acceso de cualquier cuenta: la ve la cuenta principal para
/// aprobar como respaldo a quien no tiene la app.
class PanelAccessRequest {
  PanelAccessRequest({
    required this.id,
    required this.deviceName,
    required this.platform,
    required this.browser,
    required this.ip,
    required this.requestedAt,
    required this.accountId,
    required this.accountName,
    required this.username,
    this.approvalChannel = 'PANEL',
  });

  final String id;
  final String deviceName;
  final String platform;
  final String browser;
  final String? ip;
  final DateTime? requestedAt;
  final String? accountId;
  final String accountName;
  final String username;

  /// 'APP' cuando ese ingreso lo aprueba la app de la propia cuenta; 'PANEL'
  /// cuando le toca a la administración principal.
  final String approvalChannel;

  factory PanelAccessRequest.fromJson(Map<String, dynamic> j) {
    final cuenta = j['adminAccount'] as Map<String, dynamic>?;
    return PanelAccessRequest(
      id: j['id'] as String,
      deviceName: j['deviceName'] as String? ?? '',
      platform: j['platform'] as String? ?? '',
      browser: j['browser'] as String? ?? '',
      ip: j['ip'] as String?,
      requestedAt: _fechaOpt(j['requestedAt']),
      accountId: cuenta?['id'] as String?,
      accountName:
          (cuenta?['displayName'] as String?) ??
          (j['requestedUsername'] as String? ?? ''),
      username:
          (cuenta?['username'] as String?) ??
          (j['requestedUsername'] as String? ?? ''),
      approvalChannel: j['approvalChannel'] as String? ?? 'PANEL',
    );
  }
}

// ── Invitación ─────────────────────────────────────────────────────────

class InvitationPreview {
  final bool valid;
  final String status; // 'PENDING' | 'ACCEPTED' | 'REVOKED' | 'EXPIRED'
  final String? username;
  final String? displayName;
  final String?
  targetRole; // 'ROOT' | 'ADMIN' | null si la invitación no es válida
  final String? churchName;
  final DateTime? expiresAt;

  InvitationPreview({
    required this.valid,
    required this.status,
    this.username,
    this.displayName,
    this.targetRole,
    this.churchName,
    this.expiresAt,
  });

  factory InvitationPreview.fromJson(Map<String, dynamic> j) =>
      InvitationPreview(
        valid: j['valid'] as bool? ?? false,
        status: j['status'] as String? ?? 'UNKNOWN',
        username: j['username'] as String?,
        displayName: j['displayName'] as String?,
        targetRole: j['targetRole'] as String?,
        churchName: j['churchName'] as String?,
        expiresAt: j['expiresAt'] != null
            ? DateTime.tryParse(j['expiresAt'] as String)
            : null,
      );
}

// ── Invitaciones administrativas ───────────────────────────────────────

class AdminInvitation {
  final String id;
  final String username;
  final String displayName;
  final String targetRole; // 'ROOT' | 'ADMIN'
  final String? assignedChurchId; // null para invitaciones ROOT
  final String? assignedChurchName;
  final String status; // PENDING | ACCEPTED | REVOKED | EXPIRED
  final DateTime expiresAt;
  final DateTime? acceptedAt;
  final DateTime createdAt;

  AdminInvitation({
    required this.id,
    required this.username,
    required this.displayName,
    required this.targetRole,
    required this.assignedChurchId,
    required this.assignedChurchName,
    required this.status,
    required this.expiresAt,
    required this.acceptedAt,
    required this.createdAt,
  });

  factory AdminInvitation.fromJson(Map<String, dynamic> j) => AdminInvitation(
    id: j['id'] as String,
    username: j['username'] as String? ?? '',
    displayName: j['displayName'] as String? ?? '',
    targetRole: j['targetRole'] as String? ?? 'ADMIN',
    assignedChurchId: j['assignedChurchId'] as String?,
    assignedChurchName: j['assignedChurchName'] as String?,
    status: j['status'] as String? ?? 'UNKNOWN',
    expiresAt:
        DateTime.tryParse(j['expiresAt'] as String? ?? '') ?? DateTime.now(),
    acceptedAt: j['acceptedAt'] != null
        ? DateTime.tryParse(j['acceptedAt'] as String)
        : null,
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}

class CreatedInvitation {
  final String id;
  final String token; // sólo se devuelve UNA vez, al crear
  final String username;
  final String displayName;
  final String targetRole;
  final String? assignedChurchId;
  final DateTime expiresAt;

  CreatedInvitation({
    required this.id,
    required this.token,
    required this.username,
    required this.displayName,
    required this.targetRole,
    required this.assignedChurchId,
    required this.expiresAt,
  });

  factory CreatedInvitation.fromJson(Map<String, dynamic> j) =>
      CreatedInvitation(
        id: j['id'] as String,
        token: j['token'] as String? ?? '',
        username: j['username'] as String? ?? '',
        displayName: j['displayName'] as String? ?? '',
        targetRole: j['targetRole'] as String? ?? 'ADMIN',
        assignedChurchId: j['assignedChurchId'] as String?,
        expiresAt:
            DateTime.tryParse(j['expiresAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

// ── Iglesias ───────────────────────────────────────────────────────────

class Church {
  final String id;
  final String name;
  final String city;
  final String? address;
  final int? avgAttendance;
  final bool isActive;
  final String? mainImageUrl;
  final String? coverImageUrl;
  final double? mapsLat;
  final double? mapsLng;
  final String? mapsUrl;

  Church({
    required this.id,
    required this.name,
    required this.city,
    this.address,
    this.avgAttendance,
    this.isActive = true,
    this.mainImageUrl,
    this.coverImageUrl,
    this.mapsLat,
    this.mapsLng,
    this.mapsUrl,
  });

  factory Church.fromJson(Map<String, dynamic> j) => Church(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    city: j['city'] as String? ?? '',
    address: j['address'] as String?,
    avgAttendance: (j['avgAttendance'] as num?)?.toInt(),
    isActive: j['isActive'] as bool? ?? true,
    mainImageUrl: j['mainImageUrl'] as String?,
    coverImageUrl: j['coverImageUrl'] as String?,
    mapsLat: (j['mapsLat'] as num?)?.toDouble(),
    mapsLng: (j['mapsLng'] as num?)?.toDouble(),
    mapsUrl: j['mapsUrl'] as String?,
  );
}

// ── Representantes / directores ─────────────────────────────────────────

class ChurchDirector {
  final String id;
  final String churchId;
  final String displayName;
  final String role;
  final String? phone;
  final String? email;
  final String? photoUrl;
  final String? linkedAdminUsername;

  ChurchDirector({
    required this.id,
    required this.churchId,
    required this.displayName,
    required this.role,
    this.phone,
    this.email,
    this.photoUrl,
    this.linkedAdminUsername,
  });

  factory ChurchDirector.fromJson(Map<String, dynamic> j) => ChurchDirector(
    id: j['id'] as String,
    churchId: j['churchId'] as String? ?? '',
    displayName: j['displayName'] as String? ?? '',
    role: j['role'] as String? ?? '',
    phone: j['phone'] as String?,
    email: j['email'] as String?,
    photoUrl:
        (j['linkedAdminPhotoUrl'] as String?) ?? (j['photoUrl'] as String?),
    linkedAdminUsername: j['linkedAdminUsername'] as String?,
  );
}

// ── Estudios / mensajes en audio ────────────────────────────────────────

class ChurchStudy {
  final String id;
  final String churchId;
  final String teacherName;
  final String topic;
  final String? outline;
  final String audioUrl;
  final String? audioFormat;
  final DateTime? createdAt;

  ChurchStudy({
    required this.id,
    required this.churchId,
    required this.teacherName,
    required this.topic,
    this.outline,
    required this.audioUrl,
    this.audioFormat,
    this.createdAt,
  });

  factory ChurchStudy.fromJson(Map<String, dynamic> j) => ChurchStudy(
    id: j['id'] as String,
    churchId: j['churchId'] as String? ?? '',
    teacherName: j['teacherName'] as String? ?? '',
    topic: j['topic'] as String? ?? '',
    outline: j['outline'] as String?,
    audioUrl: j['audioUrl'] as String? ?? '',
    audioFormat: j['audioFormat'] as String?,
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
  );
}

// ── Anuncios ───────────────────────────────────────────────────────────

class AnnouncementAttachment {
  final String id;
  final String url;
  final String name;
  final String format;

  AnnouncementAttachment({
    required this.id,
    required this.url,
    required this.name,
    required this.format,
  });

  factory AnnouncementAttachment.fromJson(Map<String, dynamic> j) =>
      AnnouncementAttachment(
        id: j['id'] as String? ?? '',
        url: j['url'] as String? ?? '',
        name: j['name'] as String? ?? '',
        format: j['format'] as String? ?? '',
      );
}

class Announcement {
  final String id;
  final String title;
  final String description;
  final String author;
  /// Cargo de quien firma (solo anuncios globales; los viejos no lo tienen).
  final String? authorPosition;
  final DateTime createdAt;
  final List<AnnouncementAttachment> attachments;
  final String? churchId; // null para global

  Announcement({
    required this.id,
    required this.title,
    required this.description,
    required this.author,
    this.authorPosition,
    required this.createdAt,
    this.attachments = const [],
    this.churchId,
  });

  factory Announcement.fromJson(Map<String, dynamic> j) => Announcement(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    description: j['description'] as String? ?? '',
    author: j['author'] as String? ?? '',
    authorPosition: (j['authorPosition'] as String?)?.trim().isEmpty ?? true
        ? null
        : (j['authorPosition'] as String).trim(),
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
    attachments: ((j['attachments'] as List?) ?? const [])
        .map((e) => AnnouncementAttachment.fromJson(e as Map<String, dynamic>))
        .toList(),
    churchId: j['churchId'] as String?,
  );
}

// ── Reportes ───────────────────────────────────────────────────────────

enum ReportType { OFFERINGS, ATTENDANCE, EXPENSES, EVENT, REQUEST, OTHER }

enum ExpenseCategory { PURCHASE, REPAIR, DAMAGE, THEFT, UTILITIES, OTHER }

enum RequestStatus { PENDING, APPROVED, REJECTED, RESOLVED }

enum AttendanceScope { session, month }

ReportType reportTypeFromString(String v) => ReportType.values.firstWhere(
  (e) => e.name == v,
  orElse: () => ReportType.OTHER,
);

const Map<ReportType, String> reportTypeLabels = {
  ReportType.OFFERINGS: 'Ofrendas',
  ReportType.ATTENDANCE: 'Asistencia',
  ReportType.EXPENSES: 'Gasto / egreso',
  ReportType.EVENT: 'Evento especial',
  ReportType.REQUEST: 'Solicitud',
  ReportType.OTHER: 'Otro',
};

const Map<ExpenseCategory, String> expenseCategoryLabels = {
  ExpenseCategory.PURCHASE: 'Compra',
  ExpenseCategory.REPAIR: 'Reparación / pintura',
  ExpenseCategory.DAMAGE: 'Daños',
  ExpenseCategory.THEFT: 'Robo / pérdida',
  ExpenseCategory.UTILITIES: 'Servicios públicos',
  ExpenseCategory.OTHER: 'Otro',
};

const Map<RequestStatus, String> requestStatusLabels = {
  RequestStatus.PENDING: 'Pendiente',
  RequestStatus.APPROVED: 'Aprobada',
  RequestStatus.REJECTED: 'Rechazada',
  RequestStatus.RESOLVED: 'Resuelta',
};

class Report {
  final String id;
  final String churchId;
  final ReportType reportType;
  final String title;
  final String notes;
  final DateTime periodStart;
  final DateTime periodEnd;
  final Map<String, dynamic> data;
  final String createdByDisplayName;
  final DateTime createdAt;
  final String? churchName;

  /// Documentos que puede ver quien consulta. Son privados: el principal los
  /// ve todos; un administrador, solo los que él subió.
  final List<ReportDocument> documents;

  /// Informe entregado solo como documento, sin los datos del formulario.
  bool get documentOnly => data['documentOnly'] == true;

  Report({
    required this.id,
    required this.churchId,
    required this.reportType,
    required this.title,
    required this.notes,
    required this.periodStart,
    required this.periodEnd,
    required this.data,
    required this.createdByDisplayName,
    required this.createdAt,
    this.churchName,
    this.documents = const [],
  });

  factory Report.fromJson(Map<String, dynamic> j) => Report(
    id: j['id'] as String,
    churchId: j['churchId'] as String? ?? '',
    reportType: reportTypeFromString(j['reportType'] as String? ?? 'OTHER'),
    title: j['title'] as String? ?? '',
    notes: j['notes'] as String? ?? '',
    periodStart:
        DateTime.tryParse(j['periodStart'] as String? ?? '') ?? DateTime.now(),
    periodEnd:
        DateTime.tryParse(j['periodEnd'] as String? ?? '') ?? DateTime.now(),
    data: (j['data'] as Map?)?.cast<String, dynamic>() ?? const {},
    createdByDisplayName: j['createdByDisplayName'] as String? ?? '',
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
    churchName: (j['church'] as Map?)?['name'] as String?,
    documents: ((j['documents'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ReportDocument.fromJson)
        .toList(),
  );
}

/// Extensiones que acepta el servidor para los documentos de informes.
const reportDocumentExtensions = [
  'pdf',
  'jpg',
  'jpeg',
  'png',
  'webp',
  'doc',
  'docx',
  'xls',
  'xlsx',
];

/// Tope por documento (el del plan de almacenamiento).
const maxReportDocumentBytes = 10 * 1024 * 1024;

/// Documento adjunto a un informe. Nunca trae el archivo ni su ubicación:
/// para abrirlo se pide un enlace que vence en minutos.
class ReportDocument {
  final String id;
  final String fileName;
  final String mimeType;
  final String kind; // pdf | image | word | excel
  final int sizeBytes;
  final String uploadedByAdminAccountId;
  final String uploadedByDisplayName;
  final DateTime createdAt;

  ReportDocument({
    required this.id,
    required this.fileName,
    required this.mimeType,
    required this.kind,
    required this.sizeBytes,
    required this.uploadedByAdminAccountId,
    required this.uploadedByDisplayName,
    required this.createdAt,
  });

  factory ReportDocument.fromJson(Map<String, dynamic> j) => ReportDocument(
    id: j['id'] as String,
    fileName: j['fileName'] as String? ?? 'documento',
    mimeType: j['mimeType'] as String? ?? '',
    kind: j['kind'] as String? ?? '',
    sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
    uploadedByAdminAccountId: j['uploadedByAdminAccountId'] as String? ?? '',
    uploadedByDisplayName: j['uploadedByDisplayName'] as String? ?? '',
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
  );

  String get kindLabel => switch (kind) {
    'pdf' => 'PDF',
    'image' => 'Imagen',
    'word' => 'Word',
    'excel' => 'Excel',
    _ => kind.toUpperCase(),
  };
}

/// Tamaño legible: «820 KB», «6.0 MB».
String formatBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

const _mesesInforme = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Período en palabras, leído en UTC (los períodos se guardan como la
/// medianoche UTC del día elegido): «septiembre de 2026», «14 de septiembre
/// de 2026» o «1 de septiembre al 15 de octubre de 2026».
String formatPeriodoInforme(DateTime inicio, DateTime fin) {
  final a = inicio.toUtc();
  final b = fin.toUtc();
  final ultimo = DateTime.utc(b.year, b.month + 1, 0).day;
  if (a.year == b.year && a.month == b.month && a.day == 1 && b.day == ultimo) {
    return '${_mesesInforme[a.month - 1]} de ${a.year}';
  }
  if (a.year == b.year && a.month == b.month && a.day == b.day) {
    return '${a.day} de ${_mesesInforme[a.month - 1]} de ${a.year}';
  }
  final desde = a.year == b.year
      ? '${a.day} de ${_mesesInforme[a.month - 1]}'
      : '${a.day} de ${_mesesInforme[a.month - 1]} de ${a.year}';
  return '$desde al ${b.day} de ${_mesesInforme[b.month - 1]} de ${b.year}';
}

/// Encabezado del grupo por mes del período: «Septiembre de 2026».
String mesDelPeriodoInforme(DateTime inicio) {
  final a = inicio.toUtc();
  final texto = '${_mesesInforme[a.month - 1]} de ${a.year}';
  return texto[0].toUpperCase() + texto.substring(1);
}

class ReportListResponse {
  final List<Report> items;
  final int total;
  ReportListResponse({required this.items, required this.total});

  factory ReportListResponse.fromJson(Map<String, dynamic> j) =>
      ReportListResponse(
        items: ((j['items'] as List?) ?? const [])
            .map((e) => Report.fromJson(e as Map<String, dynamic>))
            .toList(),
        total: (j['total'] as num?)?.toInt() ?? 0,
      );
}

// ── Métricas ───────────────────────────────────────────────────────────

class TimelinePoint {
  final String month; // 'YYYY-MM'
  final double total;
  TimelinePoint({required this.month, required this.total});

  factory TimelinePoint.fromJson(Map<String, dynamic> j) => TimelinePoint(
    month: j['month'] as String,
    total: (j['total'] as num?)?.toDouble() ?? 0,
  );
}

class MetricsByChurch {
  final String churchId;
  final double offerings;
  final double expenses;
  final int attendance;
  MetricsByChurch({
    required this.churchId,
    required this.offerings,
    required this.expenses,
    required this.attendance,
  });

  factory MetricsByChurch.fromJson(Map<String, dynamic> j) => MetricsByChurch(
    churchId: j['churchId'] as String,
    offerings: (j['offerings'] as num?)?.toDouble() ?? 0,
    expenses: (j['expenses'] as num?)?.toDouble() ?? 0,
    attendance: (j['attendance'] as num?)?.toInt() ?? 0,
  );
}

class MetricsTimeline {
  final List<TimelinePoint> offerings;
  final List<TimelinePoint> expenses;
  final List<TimelinePoint> attendance;
  final List<MetricsByChurch> byChurch;

  MetricsTimeline({
    required this.offerings,
    required this.expenses,
    required this.attendance,
    required this.byChurch,
  });

  factory MetricsTimeline.fromJson(Map<String, dynamic> j) => MetricsTimeline(
    offerings: ((j['offerings'] as List?) ?? const [])
        .map((e) => TimelinePoint.fromJson(e as Map<String, dynamic>))
        .toList(),
    expenses: ((j['expenses'] as List?) ?? const [])
        .map((e) => TimelinePoint.fromJson(e as Map<String, dynamic>))
        .toList(),
    attendance: ((j['attendance'] as List?) ?? const [])
        .map((e) => TimelinePoint.fromJson(e as Map<String, dynamic>))
        .toList(),
    byChurch: ((j['byChurch'] as List?) ?? const [])
        .map((e) => MetricsByChurch.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

// ── Historial ──────────────────────────────────────────────────────────

class HistoryAction {
  final String id;
  final String actionType;
  final String description;
  final String? targetType;
  final String? targetId;
  final String? ip;
  final DateTime createdAt;
  final Map<String, dynamic>? metadata;

  HistoryAction({
    required this.id,
    required this.actionType,
    required this.description,
    required this.createdAt,
    this.targetType,
    this.targetId,
    this.ip,
    this.metadata,
  });

  factory HistoryAction.fromJson(Map<String, dynamic> j) => HistoryAction(
    id: j['id'] as String,
    actionType: j['actionType'] as String? ?? '',
    description: j['description'] as String? ?? '',
    targetType: j['targetType'] as String?,
    targetId: j['targetId'] as String?,
    ip: j['ip'] as String?,
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
    metadata: (j['metadata'] as Map?)?.cast<String, dynamic>(),
  );
}

class AccountHistoryResponse {
  final AdminAccount account;
  final List<HistoryAction> actions;
  AccountHistoryResponse({required this.account, required this.actions});

  factory AccountHistoryResponse.fromJson(Map<String, dynamic> j) =>
      AccountHistoryResponse(
        account: AdminAccount.fromJson(j['account'] as Map<String, dynamic>),
        actions: ((j['actions'] as List?) ?? const [])
            .map((e) => HistoryAction.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Entrada del registro de auditoría GLOBAL (todas las acciones del sistema,
/// con el actor que las realizó). Para el historial general de la app.
class AuditLogEntry {
  final String id;
  final String actionType;
  final String description;
  final DateTime createdAt;
  final String? actorName;
  final String? actorUsername;
  final String? actorRole;

  AuditLogEntry({
    required this.id,
    required this.actionType,
    required this.description,
    required this.createdAt,
    this.actorName,
    this.actorUsername,
    this.actorRole,
  });

  factory AuditLogEntry.fromJson(Map<String, dynamic> j) {
    final actor = (j['actorAdminAccount'] as Map?)?.cast<String, dynamic>();
    return AuditLogEntry(
      id: j['id'] as String? ?? '',
      actionType: j['actionType'] as String? ?? '',
      description: j['description'] as String? ?? '',
      createdAt:
          DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
      actorName: actor?['displayName'] as String?,
      actorUsername: actor?['username'] as String?,
      actorRole: actor?['role'] as String?,
    );
  }
}

// ── Soporte ────────────────────────────────────────────────────────────

class SupportAttachment {
  final String url;
  final String kind; // 'image' | 'audio'
  final String name;

  SupportAttachment({
    required this.url,
    required this.kind,
    required this.name,
  });

  factory SupportAttachment.fromJson(Map<String, dynamic> j) =>
      SupportAttachment(
        url: j['url'] as String? ?? '',
        kind: j['kind'] as String? ?? 'image',
        name: j['name'] as String? ?? '',
      );
}

class SupportMessage {
  final String id;
  final String senderKind; // 'AUTHOR' | 'ROOT'
  final String body;
  final List<SupportAttachment> attachments;
  final DateTime? createdAt;

  SupportMessage({
    required this.id,
    required this.senderKind,
    required this.body,
    required this.attachments,
    this.createdAt,
  });

  factory SupportMessage.fromJson(Map<String, dynamic> j) => SupportMessage(
    id: j['id'] as String,
    senderKind: j['senderKind'] as String? ?? 'AUTHOR',
    body: j['body'] as String? ?? '',
    attachments: ((j['attachments'] as List?) ?? const [])
        .map((e) => SupportAttachment.fromJson(e as Map<String, dynamic>))
        .toList(),
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
  );
}

class SupportConversation {
  final String id;
  final String subject;
  final String authorKind; // 'GUEST' | 'ADMIN'
  final String authorName;
  final String status; // 'OPEN' | 'CLOSED' | 'BLOCKED'
  final DateTime? lastMessageAt;
  final int unread;

  /// Lo último que se dijo ("Foto", "Nota de voz" o el texto), para la lista.
  final String? preview;

  /// Si ese último mensaje lo escribió quien mira la lista.
  final bool previewMine;

  SupportConversation({
    required this.id,
    required this.subject,
    required this.authorKind,
    required this.authorName,
    required this.status,
    this.lastMessageAt,
    this.unread = 0,
    this.preview,
    this.previewMine = false,
  });

  factory SupportConversation.fromJson(Map<String, dynamic> j) =>
      SupportConversation(
        id: j['id'] as String,
        subject: j['subject'] as String? ?? '',
        authorKind: j['authorKind'] as String? ?? 'ADMIN',
        authorName: j['authorName'] as String? ?? '',
        status: j['status'] as String? ?? 'OPEN',
        lastMessageAt: DateTime.tryParse(j['lastMessageAt'] as String? ?? ''),
        unread: (j['unread'] as num?)?.toInt() ?? 0,
        preview: j['preview'] as String?,
        previewMine: j['previewMine'] as bool? ?? false,
      );
}

class SupportThread {
  final SupportConversation conversation;
  final List<SupportMessage> messages;

  SupportThread({required this.conversation, required this.messages});

  factory SupportThread.fromJson(Map<String, dynamic> j) => SupportThread(
    conversation: SupportConversation.fromJson(
      j['conversation'] as Map<String, dynamic>,
    ),
    messages: ((j['messages'] as List?) ?? const [])
        .map((e) => SupportMessage.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

// ── Eventos / cronograma ────────────────────────────────────────────────
// Espejo de apps/api/src/modules/events y apps/web/app/lib/events.ts.

enum EventType {
  CULTO,
  CULTO_UNIDO,
  CULTO_JOVENES,
  CULTO_DAMAS,
  CULTO_CABALLEROS,
  REUNION,
  ASAMBLEA,
  ESTUDIO,
  INTENSIVO,
  OTRO,
}

enum EventScope { LOCAL, GLOBAL }

String eventTypeLabel(EventType t) => switch (t) {
  EventType.CULTO => 'Culto',
  EventType.CULTO_UNIDO => 'Culto unido',
  EventType.CULTO_JOVENES => 'Culto de jóvenes',
  EventType.CULTO_DAMAS => 'Culto de damas',
  EventType.CULTO_CABALLEROS => 'Culto de caballeros',
  EventType.REUNION => 'Reunión',
  EventType.ASAMBLEA => 'Asamblea',
  EventType.ESTUDIO => 'Reunión de estudio',
  EventType.INTENSIVO => 'Intensivo',
  EventType.OTRO => 'Otro',
};

/// Tipos que, por su naturaleza, suelen ser de toda la Asociación.
const Set<EventType> tiposNormalmenteGlobales = {
  EventType.CULTO_UNIDO,
  EventType.ASAMBLEA,
  EventType.ESTUDIO,
  EventType.INTENSIVO,
};

String eventScopeLabel(EventScope s) => switch (s) {
  EventScope.LOCAL => 'De la iglesia',
  EventScope.GLOBAL => 'De toda la Asociación',
};

EventType eventTypeFromString(String? v) {
  for (final t in EventType.values) {
    if (t.name == v) return t;
  }
  return EventType.OTRO;
}

EventScope eventScopeFromString(String? v) =>
    v == 'GLOBAL' ? EventScope.GLOBAL : EventScope.LOCAL;

DateTime _fechaLocal(dynamic v) =>
    DateTime.tryParse(v as String? ?? '')?.toLocal() ?? DateTime.now();

/// Encargado de un evento (referencia corta a un director de iglesia).
class EventDirectorRef {
  final String id;
  final String churchId;
  final String displayName;
  final String role;

  EventDirectorRef({
    required this.id,
    required this.churchId,
    required this.displayName,
    required this.role,
  });

  factory EventDirectorRef.fromJson(Map<String, dynamic> j) => EventDirectorRef(
    id: j['id'] as String,
    churchId: j['churchId'] as String? ?? '',
    displayName: j['displayName'] as String? ?? '',
    role: j['role'] as String? ?? '',
  );
}

class ChurchEvent {
  final String id;
  final String title;
  final String? description;
  final EventType type;

  /// Tipo propio ("Vigilia", "Campamento"…) cuando [type] es OTRO.
  final String? customTypeName;
  final EventScope scope;
  final String? churchId;
  final String? churchName;

  /// Siempre en hora local del dispositivo.
  final DateTime startsAt;
  final DateTime endsAt;
  final String? location;
  final List<EventDirectorRef> directors;

  final String? seriesId;
  final String? seriesRule; // 'WEEKLY' | 'MONTHLY_BY_WEEKDAY'
  final String?
  seriesLabel; // "todos los jueves", "el primer sábado de cada mes"
  final String createdByDisplayName;

  /// Si quien consulta puede editarlo o eliminarlo (lo decide el servidor).
  final bool editable;

  ChurchEvent({
    required this.id,
    required this.title,
    required this.description,
    required this.type,
    required this.scope,
    required this.churchId,
    required this.churchName,
    required this.startsAt,
    required this.endsAt,
    required this.location,
    required this.directors,
    required this.seriesId,
    required this.seriesRule,
    required this.seriesLabel,
    required this.createdByDisplayName,
    required this.editable,
    this.customTypeName,
  });

  bool get isGlobal => scope == EventScope.GLOBAL;

  /// Etiqueta del tipo: el nombre propio si lo tiene.
  String get typeLabel =>
      type == EventType.OTRO && (customTypeName?.isNotEmpty ?? false)
      ? customTypeName!
      : eventTypeLabel(type);

  factory ChurchEvent.fromJson(Map<String, dynamic> j) => ChurchEvent(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    description: j['description'] as String?,
    type: eventTypeFromString(j['type'] as String?),
    customTypeName: j['customTypeName'] as String?,
    scope: eventScopeFromString(j['scope'] as String?),
    churchId: j['churchId'] as String?,
    churchName: j['churchName'] as String?,
    startsAt: _fechaLocal(j['startsAt']),
    endsAt: _fechaLocal(j['endsAt']),
    location: j['location'] as String?,
    directors: ((j['directors'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(EventDirectorRef.fromJson)
        .toList(),
    seriesId: j['seriesId'] as String?,
    seriesRule: j['seriesRule'] as String?,
    seriesLabel: j['seriesLabel'] as String?,
    createdByDisplayName: j['createdByDisplayName'] as String? ?? '',
    editable: j['editable'] as bool? ?? false,
  );
}

/// Tipo de evento creado por la propia gente al guardar un evento.
class EventCustomType {
  EventCustomType({
    required this.id,
    required this.name,
    required this.churchId,
    required this.removable,
  });

  final String id;
  final String name;
  final String? churchId;

  /// Si quien consulta lo puede quitar de la lista.
  final bool removable;

  factory EventCustomType.fromJson(Map<String, dynamic> j) => EventCustomType(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    churchId: j['churchId'] as String?,
    removable: j['removable'] as bool? ?? false,
  );
}

/// Otro evento con el que se cruza (o queda muy cerca) el que se revisa.
class EventConflict {
  final String eventId;
  final String title;
  final EventScope scope;
  final String? churchName;
  final DateTime startsAt;
  final DateTime endsAt;
  final String kind; // 'SE_CRUZA' | 'MUY_CERCA'

  EventConflict({
    required this.eventId,
    required this.title,
    required this.scope,
    required this.churchName,
    required this.startsAt,
    required this.endsAt,
    required this.kind,
  });

  factory EventConflict.fromJson(Map<String, dynamic> j) => EventConflict(
    eventId: j['eventId'] as String? ?? '',
    title: j['title'] as String? ?? '',
    scope: eventScopeFromString(j['scope'] as String?),
    churchName: j['churchName'] as String?,
    startsAt: _fechaLocal(j['startsAt']),
    endsAt: _fechaLocal(j['endsAt']),
    kind: j['kind'] as String? ?? 'SE_CRUZA',
  );

  /// Frase en lenguaje llano, igual que en la web.
  String describir() {
    final nombre = churchName;
    final quien = scope == EventScope.GLOBAL
        ? 'de toda la Asociación'
        : (nombre == null || nombre.isEmpty)
        ? 'de una iglesia'
        : 'de $nombre';
    return kind == 'MUY_CERCA'
        ? 'Queda a menos de dos horas de "$title" ($quien).'
        : 'Queda encima de "$title" ($quien).';
  }
}

/// Cruces de una fecha concreta (en una repetición, cada fecha por su cuenta).
class ConflictsForDate {
  final DateTime startsAt;
  final DateTime endsAt;
  final List<EventConflict> conflicts;

  ConflictsForDate({
    required this.startsAt,
    required this.endsAt,
    required this.conflicts,
  });

  factory ConflictsForDate.fromJson(Map<String, dynamic> j) => ConflictsForDate(
    startsAt: _fechaLocal(j['startsAt']),
    endsAt: _fechaLocal(j['endsAt']),
    conflicts: ((j['conflicts'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(EventConflict.fromJson)
        .toList(),
  );

  static List<ConflictsForDate> listFrom(dynamic v) {
    if (v is! List) return const [];
    return v
        .whereType<Map<String, dynamic>>()
        .map(ConflictsForDate.fromJson)
        .toList();
  }
}

class EventAlertItem {
  final ChurchEvent event;
  final List<EventConflict> conflicts;
  EventAlertItem({required this.event, required this.conflicts});

  factory EventAlertItem.fromJson(Map<String, dynamic> j) => EventAlertItem(
    event: ChurchEvent.fromJson(j['event'] as Map<String, dynamic>),
    conflicts: ((j['conflicts'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(EventConflict.fromJson)
        .toList(),
  );
}

/// Eventos próximos que hoy tienen cruces: el recordatorio para los encargados.
class EventAlerts {
  final int count;
  final List<EventAlertItem> items;
  EventAlerts({required this.count, required this.items});

  factory EventAlerts.fromJson(Map<String, dynamic> j) => EventAlerts(
    count: (j['count'] as num?)?.toInt() ?? 0,
    items: ((j['items'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(EventAlertItem.fromJson)
        .toList(),
  );
}
