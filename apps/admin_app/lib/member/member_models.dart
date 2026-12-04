/// Modelos del modo feligrés (lo que devuelve /m/...).
library;

DateTime _fecha(Object? v) =>
    DateTime.tryParse(v as String? ?? '')?.toLocal() ?? DateTime.now();

String? _texto(Object? v) {
  final s = v as String?;
  return (s == null || s.trim().isEmpty) ? null : s;
}

enum Audiencia { nobody, church, everyone }

Audiencia audienciaDe(Object? v) => switch (v) {
      'EVERYONE' => Audiencia.everyone,
      'CHURCH' => Audiencia.church,
      _ => Audiencia.nobody,
    };

String audienciaApi(Audiencia a) => switch (a) {
      Audiencia.everyone => 'EVERYONE',
      Audiencia.church => 'CHURCH',
      Audiencia.nobody => 'NOBODY',
    };

class Privacidad {
  Privacidad({
    required this.phone,
    required this.email,
    required this.readReceipts,
    this.messages = Audiencia.everyone,
    this.groupAdd = Audiencia.everyone,
    this.directory = false,
  });

  Audiencia phone;
  Audiencia email;
  bool readReceipts;

  /// Quién puede escribirme por primera vez (las conversaciones que ya
  /// existen siguen igual).
  Audiencia messages;

  /// Quién puede añadirme a un grupo.
  Audiencia groupAdd;

  /// Aparecer en el directorio con foto y presentación. Es voluntario: por
  /// defecto no se muestra nada (propuesta del área de miembros).
  bool directory;

  factory Privacidad.fromJson(Map<String, dynamic> j) => Privacidad(
        phone: audienciaDe(j['phone']),
        email: audienciaDe(j['email']),
        readReceipts: j['readReceipts'] as bool? ?? true,
        messages: j['messages'] == null ? Audiencia.everyone : audienciaDe(j['messages']),
        groupAdd: j['groupAdd'] == null ? Audiencia.everyone : audienciaDe(j['groupAdd']),
        directory: j['directory'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'phone': audienciaApi(phone),
        'email': audienciaApi(email),
        'readReceipts': readReceipts,
        'messages': audienciaApi(messages),
        'groupAdd': audienciaApi(groupAdd),
        'directory': directory,
      };

  Privacidad copia() => Privacidad.fromJson(toJson());
}

/// Una sesión abierta de la cuenta (un teléfono donde se entró).
class SesionAbierta {
  SesionAbierta({
    required this.id,
    required this.deviceName,
    this.platform,
    required this.createdAt,
    this.lastUsedAt,
    required this.current,
  });

  final String id;
  final String deviceName;
  final String? platform;
  final DateTime createdAt;
  final DateTime? lastUsedAt;

  /// Es este teléfono.
  final bool current;

  factory SesionAbierta.fromJson(Map<String, dynamic> j) => SesionAbierta(
        id: j['id'] as String,
        deviceName: (j['deviceName'] as String?)?.trim().isNotEmpty == true
            ? (j['deviceName'] as String).trim()
            : 'Teléfono',
        platform: j['platform'] as String?,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '')?.toLocal() ?? DateTime.now(),
        lastUsedAt: DateTime.tryParse(j['lastUsedAt'] as String? ?? '')?.toLocal(),
        current: j['current'] as bool? ?? false,
      );
}

const categoriasNotificacion = <String, String>{
  'ANNOUNCEMENTS_GLOBAL': 'Anuncios de la AIENC',
  'ANNOUNCEMENTS_CHURCH': 'Anuncios de mi iglesia',
  'EVENTS': 'Eventos nuevos',
  'PRAYER_URGENT': 'Oración urgente',
  'PRAYER': 'Oración (quién ora por mí, actualizaciones)',
  'COMMENTS': 'Comentarios en mis publicaciones',
  'REACTIONS': '"Amén" a mis publicaciones',
  'MESSAGES': 'Mensajes',
  'GROUPS': 'Grupos',
};

class PreferenciasNotif {
  PreferenciasNotif({
    required this.categories,
    required this.quietEnabled,
    required this.quietStart,
    required this.quietEnd,
    required this.quietDays,
    required this.urgentBypassesQuiet,
    required this.showPreview,
  });

  Map<String, bool> categories;
  bool quietEnabled;
  String quietStart;
  String quietEnd;
  Set<int> quietDays;
  bool urgentBypassesQuiet;
  bool showPreview;

  factory PreferenciasNotif.fromJson(Map<String, dynamic> j) {
    final q = (j['quietHours'] as Map?)?.cast<String, dynamic>() ?? {};
    return PreferenciasNotif(
      categories: ((j['categories'] as Map?) ?? {}).map(
        (k, v) => MapEntry(k as String, v as bool? ?? true),
      ),
      quietEnabled: q['enabled'] as bool? ?? false,
      quietStart: q['start'] as String? ?? '22:00',
      quietEnd: q['end'] as String? ?? '06:00',
      quietDays: ((q['days'] as List?) ?? const [1, 2, 3, 4, 5, 6, 7])
          .map((e) => (e as num).toInt())
          .toSet(),
      urgentBypassesQuiet: j['urgentBypassesQuiet'] as bool? ?? true,
      showPreview: j['showPreview'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'categories': categories,
        'quietHours': {
          'enabled': quietEnabled,
          'start': quietStart,
          'end': quietEnd,
          'days': (quietDays.toList()..sort()),
        },
        'urgentBypassesQuiet': urgentBypassesQuiet,
        'showPreview': showPreview,
      };
}

/// La etapa vigente del área de miembros y lo que habilita. Cada etapa la
/// abre la Junta; lo que todavía no se abrió no se muestra en la app (y el
/// servidor no lo deja usar).
class AreaMiembros {
  const AreaMiembros({required this.etapa, required this.funciones});

  /// Sin dato del servidor: lo más cerrado (etapa 1).
  const AreaMiembros.cerrada()
      : etapa = 1,
        funciones = const {'directorio': true};

  final int etapa;
  final Map<String, bool> funciones;

  bool _f(String k) => funciones[k] ?? false;
  bool get directorio => _f('directorio');
  bool get denunciasYBloqueos => _f('denunciasYBloqueos');
  bool get muroYOracion => _f('muroYOracion');
  bool get gruposDelChat => _f('gruposDelChat');
  bool get mensajesPrivados => _f('mensajesPrivados');

  /// El chat existe desde los grupos (etapa 3); lo privado, desde la 4.
  bool get chat => gruposDelChat || mensajesPrivados;

  factory AreaMiembros.fromJson(Object? v) {
    if (v is! Map) return const AreaMiembros.cerrada();
    final j = v.cast<String, dynamic>();
    final f = (j['funciones'] as Map?)?.cast<String, dynamic>() ?? const {};
    return AreaMiembros(
      etapa: (j['etapa'] as num?)?.toInt() ?? 1,
      funciones: {for (final e in f.entries) e.key: e.value == true},
    );
  }

  Map<String, dynamic> toJson() => {'etapa': etapa, 'funciones': funciones};
}

class Yo {
  Yo({
    required this.id,
    required this.displayName,
    required this.email,
    required this.phone,
    required this.bio,
    required this.photoUrl,
    required this.churchId,
    required this.churchName,
    required this.status,
    required this.mustChangePassword,
    required this.privacy,
    required this.prefs,
    this.area = const AreaMiembros.cerrada(),
  });

  final String id;
  final String displayName;
  final String email;
  final String? phone;
  final String? bio;
  final String? photoUrl;
  final String churchId;
  final String churchName;
  final String status;
  final bool mustChangePassword;
  final Privacidad privacy;
  final PreferenciasNotif prefs;

  /// Etapa vigente del área de miembros.
  final AreaMiembros area;

  bool get activo => status == 'ACTIVE';

  factory Yo.fromJson(Map<String, dynamic> j) => Yo(
        id: j['id'] as String,
        displayName: j['displayName'] as String? ?? '',
        email: j['email'] as String? ?? '',
        phone: _texto(j['phone']),
        bio: _texto(j['bio']),
        photoUrl: _texto(j['photoUrl']),
        churchId: j['churchId'] as String? ?? '',
        churchName: j['churchName'] as String? ?? '',
        status: j['status'] as String? ?? 'PENDING',
        mustChangePassword: j['mustChangePassword'] as bool? ?? false,
        privacy: Privacidad.fromJson(
          (j['privacy'] as Map?)?.cast<String, dynamic>() ?? {},
        ),
        prefs: PreferenciasNotif.fromJson(
          (j['notificationPrefs'] as Map?)?.cast<String, dynamic>() ?? {},
        ),
        area: AreaMiembros.fromJson(j['area']),
      );
}

/// Lo que se ve de otro hermano.
class Hermano {
  Hermano({
    required this.id,
    required this.displayName,
    this.photoUrl,
    this.bio,
    required this.churchId,
    this.churchName,
    this.phone,
    this.email,
    this.blockedByMe = false,
    this.mutedByMe = false,
    this.canMessage = true,
    this.canAddToGroup = true,
  });

  final String id;
  final String displayName;
  final String? photoUrl;
  final String? bio;
  final String churchId;
  final String? churchName;
  final String? phone;
  final String? email;
  final bool blockedByMe;

  /// Lo silencié en el muro (sigo pudiendo ver su perfil y escribirle).
  final bool mutedByMe;

  /// Su privacidad me deja escribirle por primera vez.
  final bool canMessage;

  /// Su privacidad me deja añadirlo a un grupo.
  final bool canAddToGroup;

  factory Hermano.fromJson(Map<String, dynamic> j) => Hermano(
        id: j['id'] as String,
        displayName: j['displayName'] as String? ?? '',
        photoUrl: _texto(j['photoUrl']),
        bio: _texto(j['bio']),
        churchId: j['churchId'] as String? ?? '',
        churchName: _texto(j['churchName']),
        phone: _texto(j['phone']),
        email: _texto(j['email']),
        blockedByMe: j['blockedByMe'] as bool? ?? false,
        mutedByMe: j['mutedByMe'] as bool? ?? false,
        canMessage: j['canMessage'] as bool? ?? true,
        canAddToGroup: j['canAddToGroup'] as bool? ?? true,
      );
}

class Autor {
  Autor({
    required this.id,
    required this.displayName,
    this.photoUrl,
    this.churchName,
  });

  final String id;
  final String displayName;
  final String? photoUrl;
  final String? churchName;

  factory Autor.fromJson(Map<String, dynamic> j) => Autor(
        id: j['id'] as String,
        displayName: j['displayName'] as String? ?? '',
        photoUrl: _texto(j['photoUrl']),
        churchName: _texto(j['churchName']),
      );
}

enum TipoPublicacion { post, prayer, update }

enum Visibilidad { church, association, pastors }

Visibilidad visibilidadDe(Object? v) => switch (v) {
      'ASSOCIATION' => Visibilidad.association,
      'PASTORS' => Visibilidad.pastors,
      _ => Visibilidad.church,
    };

String visibilidadApi(Visibilidad v) => switch (v) {
      Visibilidad.association => 'ASSOCIATION',
      Visibilidad.pastors => 'PASTORS',
      Visibilidad.church => 'CHURCH',
    };

String visibilidadTexto(Visibilidad v) => switch (v) {
      Visibilidad.association => 'Toda la asociación',
      Visibilidad.pastors => 'Solo los pastores',
      Visibilidad.church => 'Mi iglesia',
    };

class Comentario {
  Comentario({
    required this.id,
    required this.body,
    required this.createdAt,
    required this.mine,
    required this.author,
  });

  final String id;
  final String body;
  final DateTime createdAt;
  final bool mine;
  final Autor author;

  factory Comentario.fromJson(Map<String, dynamic> j) => Comentario(
        id: j['id'] as String,
        body: j['body'] as String? ?? '',
        createdAt: _fecha(j['createdAt']),
        mine: j['mine'] as bool? ?? false,
        author: Autor.fromJson((j['author'] as Map).cast<String, dynamic>()),
      );
}

class Publicacion {
  Publicacion({
    required this.id,
    required this.kind,
    this.parentId,
    this.parentSummary,
    required this.body,
    required this.visibility,
    required this.media,
    required this.urgent,
    this.urgentStatus,
    required this.prayerCount,
    required this.amenCount,
    required this.commentCount,
    required this.updateCount,
    required this.iPrayed,
    required this.iAmen,
    required this.mine,
    required this.hidden,
    this.hiddenReason,
    required this.edited,
    required this.createdAt,
    required this.author,
    this.updates = const [],
    this.comments = const [],
    this.praying = const [],
  });

  final String id;
  final TipoPublicacion kind;
  final String? parentId;

  /// "Actualización de: (motivo)".
  final String? parentSummary;
  final String body;
  final Visibilidad visibility;
  final List<String> media;
  final bool urgent;

  /// Solo en lo mío: NONE, REQUESTED, APPROVED, REJECTED.
  final String? urgentStatus;
  int prayerCount;
  int amenCount;
  int commentCount;
  final int updateCount;
  bool iPrayed;
  bool iAmen;
  final bool mine;
  final bool hidden;
  final String? hiddenReason;
  final bool edited;
  final DateTime createdAt;
  final Autor author;
  final List<Publicacion> updates;
  final List<Comentario> comments;
  final List<Autor> praying;

  bool get esOracion => kind != TipoPublicacion.post;

  factory Publicacion.fromJson(Map<String, dynamic> j) => Publicacion(
        id: j['id'] as String,
        kind: switch (j['kind']) {
          'PRAYER' => TipoPublicacion.prayer,
          'UPDATE' => TipoPublicacion.update,
          _ => TipoPublicacion.post,
        },
        parentId: j['parentId'] as String?,
        parentSummary: _texto(j['parentSummary']),
        body: j['body'] as String? ?? '',
        visibility: visibilidadDe(j['visibility']),
        media: ((j['media'] as List?) ?? const [])
            .map((m) => (m as Map)['url'] as String)
            .toList(),
        urgent: j['urgent'] as bool? ?? false,
        urgentStatus: j['urgentStatus'] as String?,
        prayerCount: (j['prayerCount'] as num?)?.toInt() ?? 0,
        amenCount: (j['amenCount'] as num?)?.toInt() ?? 0,
        commentCount: (j['commentCount'] as num?)?.toInt() ?? 0,
        updateCount: (j['updateCount'] as num?)?.toInt() ?? 0,
        iPrayed: j['iPrayed'] as bool? ?? false,
        iAmen: j['iAmen'] as bool? ?? false,
        mine: j['mine'] as bool? ?? false,
        hidden: j['hidden'] as bool? ?? false,
        hiddenReason: _texto(j['hiddenReason']),
        edited: j['edited'] as bool? ?? false,
        createdAt: _fecha(j['createdAt']),
        author: Autor.fromJson((j['author'] as Map).cast<String, dynamic>()),
        updates: ((j['updates'] as List?) ?? const [])
            .map((u) => Publicacion.fromJson((u as Map).cast<String, dynamic>()))
            .toList(),
        comments: ((j['comments'] as List?) ?? const [])
            .map((c) => Comentario.fromJson((c as Map).cast<String, dynamic>()))
            .toList(),
        praying: ((j['praying'] as List?) ?? const [])
            .map((a) => Autor.fromJson((a as Map).cast<String, dynamic>()))
            .toList(),
      );
}

class Notificacion {
  Notificacion({
    required this.id,
    required this.category,
    required this.title,
    required this.body,
    required this.data,
    required this.read,
    required this.createdAt,
  });

  final String id;
  final String category;
  final String title;
  final String body;
  final Map<String, String> data;
  bool read;
  final DateTime createdAt;

  factory Notificacion.fromJson(Map<String, dynamic> j) => Notificacion(
        id: j['id'] as String,
        category: j['category'] as String? ?? '',
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        data: ((j['data'] as Map?) ?? {})
            .map((k, v) => MapEntry(k as String, '$v')),
        read: j['read'] as bool? ?? false,
        createdAt: _fecha(j['createdAt']),
      );
}

/// Lo que dice el servidor de una invitación antes de llenar el registro.
class Invitacion {
  const Invitacion({
    required this.churchId,
    required this.churchName,
    required this.displayName,
    this.emailHint,
  });

  final String churchId;
  final String churchName;

  /// El nombre con que la iglesia envió a la persona.
  final String displayName;

  /// Pista del correo al que llegó ("ju•••@gmail.com").
  final String? emailHint;

  factory Invitacion.fromJson(Map<String, dynamic> j) => Invitacion(
        churchId: j['churchId'] as String,
        churchName: j['churchName'] as String? ?? '',
        displayName: j['displayName'] as String? ?? '',
        emailHint: _texto(j['emailHint']),
      );
}
