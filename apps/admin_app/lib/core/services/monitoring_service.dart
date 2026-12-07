import '../api/api_client.dart';

/*
 * Monitoreo de administradores para la cuenta principal (rutas
 * `admin/monitoring/...` de la API, contrato en
 * docs/PANEL_AMANECER_Y_MONITOREO.md).
 *
 * Todo se lee con cuidado: si a la respuesta le falta un campo o trae uno de
 * otro tipo, se usa un valor neutro en vez de romper la pantalla.
 */

int _n(Object? v) =>
    v is num ? v.toInt() : (v is String ? int.tryParse(v) ?? 0 : 0);

String _s(Object? v, [String porDefecto = '']) =>
    v is String ? v : (v == null ? porDefecto : v.toString());

String? _sn(Object? v) => v is String && v.isNotEmpty ? v : null;

bool _b(Object? v) => v == true || v == 1 || v == 'true';

DateTime? _fecha(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// "AAAA-MM-DD" como fecha local (sin hora).
DateTime? _dia(Object? v) {
  if (v is! String) return null;
  final p = v.split('-');
  if (p.length < 3) return null;
  final y = int.tryParse(p[0]);
  final m = int.tryParse(p[1]);
  final d = int.tryParse(p[2].substring(0, p[2].length.clamp(0, 2)));
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

Map<String, dynamic> _mapa(Object? v) =>
    v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : const {};

List<Map<String, dynamic>> _lista(Object? v) =>
    v is List ? v.whereType<Map>().map(_mapa).toList() : const [];

/// Mapa de calor de 7 filas (lunes primero) por 24 horas. Si llega incompleto
/// se rellena con ceros.
List<List<int>> _mapaCalor(Object? v) {
  final filas = v is List ? v : const [];
  return [
    for (var d = 0; d < 7; d++)
      [
        for (var h = 0; h < 24; h++)
          d < filas.length && filas[d] is List && h < (filas[d] as List).length
              ? _n((filas[d] as List)[h])
              : 0,
      ],
  ];
}

String _dosDigitos(int n) => n.toString().padLeft(2, '0');

String diaApi(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${_dosDigitos(d.month)}-${_dosDigitos(d.day)}';

enum EstadoAdmin {
  enLinea,
  reciente,
  inactivo,
  desactivado;

  static EstadoAdmin desde(Object? v) => switch (v) {
    'en_linea' => EstadoAdmin.enLinea,
    'reciente' => EstadoAdmin.reciente,
    'desactivado' => EstadoAdmin.desactivado,
    _ => EstadoAdmin.inactivo,
  };
}

enum NivelAlerta {
  alta,
  media,
  baja;

  static NivelAlerta desde(Object? v) => switch (v) {
    'alta' => NivelAlerta.alta,
    'media' => NivelAlerta.media,
    _ => NivelAlerta.baja,
  };
}

class MonCategoriaTotal {
  const MonCategoriaTotal({
    required this.clave,
    required this.etiqueta,
    required this.total,
  });
  final String clave;
  final String etiqueta;
  final int total;

  factory MonCategoriaTotal.fromJson(Map<String, dynamic> j) =>
      MonCategoriaTotal(
        clave: _s(j['clave'], 'otros'),
        etiqueta: _s(j['etiqueta'], _s(j['clave'], 'Otros')),
        total: _n(j['total']),
      );
}

class MonTotales {
  const MonTotales({
    this.acciones = 0,
    this.cambios = 0,
    this.ingresos = 0,
    this.fallidos = 0,
    this.adminsConActividad = 0,
    this.enLinea = 0,
    this.alertas = 0,
  });
  final int acciones;
  final int cambios;
  final int ingresos;
  final int fallidos;
  final int adminsConActividad;
  final int enLinea;
  final int alertas;

  factory MonTotales.fromJson(Map<String, dynamic> j) => MonTotales(
    acciones: _n(j['acciones']),
    cambios: _n(j['cambios']),
    ingresos: _n(j['ingresos']),
    fallidos: _n(j['fallidos']),
    adminsConActividad: _n(j['adminsConActividad']),
    enLinea: _n(j['enLinea']),
    alertas: _n(j['alertas']),
  );
}

/// Un día de la serie de actividad.
class MonDia {
  const MonDia({
    required this.dia,
    this.total = 0,
    this.cambios = 0,
    this.ingresos = 0,
    this.fallidos = 0,
  });
  final DateTime dia;
  final int total;
  final int cambios;
  final int ingresos;
  final int fallidos;

  int valor(String clave) => switch (clave) {
    'cambios' => cambios,
    'ingresos' => ingresos,
    'fallidos' => fallidos,
    _ => total,
  };

  static MonDia? fromJson(Map<String, dynamic> j) {
    final d = _dia(j['dia']);
    if (d == null) return null;
    return MonDia(
      dia: d,
      total: _n(j['total']),
      cambios: _n(j['cambios']),
      ingresos: _n(j['ingresos']),
      fallidos: _n(j['fallidos']),
    );
  }
}

class MonIglesia {
  const MonIglesia({required this.id, required this.name, this.total = 0});
  final String id;
  final String name;
  final int total;

  factory MonIglesia.fromJson(Map<String, dynamic> j) => MonIglesia(
    id: _s(j['id']),
    name: _s(j['name'], 'Iglesia'),
    total: _n(j['total']),
  );
}

class MonUltimaAccion {
  const MonUltimaAccion({
    required this.actionType,
    required this.etiqueta,
    required this.descripcion,
    required this.categoria,
    required this.createdAt,
  });
  final String actionType;
  final String etiqueta;
  final String descripcion;
  final String categoria;
  final DateTime? createdAt;

  static MonUltimaAccion? fromJson(Object? v) {
    if (v is! Map) return null;
    final j = _mapa(v);
    return MonUltimaAccion(
      actionType: _s(j['actionType']),
      etiqueta: _s(j['etiqueta'], _s(j['actionType'])),
      descripcion: _s(j['descripcion']),
      categoria: _s(j['categoria'], 'otros'),
      createdAt: _fecha(j['createdAt']),
    );
  }
}

class MonAdmin {
  const MonAdmin({
    required this.id,
    required this.username,
    required this.displayName,
    this.role = 'ADMIN',
    this.isActive = true,
    this.profilePhotoUrl,
    this.creado,
    this.ultimoIngreso,
    this.ultimaActividad,
    this.estado = EstadoAdmin.inactivo,
    this.iglesias = const [],
    this.permisosGlobales = const [],
    this.permisosPorIglesia = 0,
    this.dispositivosTotal = 0,
    this.dispositivosActivos = 0,
    this.dispositivosWeb = 0,
    this.dispositivosApp = 0,
    this.totales = const MonTotales(),
    this.porCategoria = const {},
    this.serie = const [],
    this.ultimaAccion,
    this.ips = 0,
  });

  final String id;
  final String username;
  final String displayName;
  final String role;
  final bool isActive;
  final String? profilePhotoUrl;
  final DateTime? creado;
  final DateTime? ultimoIngreso;
  final DateTime? ultimaActividad;
  final EstadoAdmin estado;
  final List<MonIglesia> iglesias;
  final List<String> permisosGlobales;
  final int permisosPorIglesia;
  final int dispositivosTotal;
  final int dispositivosActivos;
  final int dispositivosWeb;
  final int dispositivosApp;

  /// acciones, cambios, ingresos y fallidos (los demás quedan en cero).
  final MonTotales totales;
  final Map<String, int> porCategoria;

  /// Acciones por día, alineadas con los días del rango.
  final List<int> serie;
  final MonUltimaAccion? ultimaAccion;
  final int ips;

  bool get esPrincipal => role == 'ROOT';

  String get nombre => displayName.trim().isEmpty ? username : displayName;

  /// Iniciales para el avatar sin foto.
  String get iniciales {
    final partes = nombre
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (partes.isEmpty) return '?';
    String primera(String p) => String.fromCharCode(p.runes.first);
    final a = primera(partes.first);
    final b = partes.length > 1 ? primera(partes[1]) : '';
    return (a + b).toUpperCase();
  }

  factory MonAdmin.fromJson(Map<String, dynamic> j) {
    final permisos = _mapa(j['permisos']);
    final disp = _mapa(j['dispositivos']);
    final porCat = _mapa(j['porCategoria']);
    return MonAdmin(
      id: _s(j['id']),
      username: _s(j['username']),
      displayName: _s(j['displayName']),
      role: _s(j['role'], 'ADMIN'),
      isActive: j['isActive'] == null ? true : _b(j['isActive']),
      profilePhotoUrl: _sn(j['profilePhotoUrl']),
      creado: _fecha(j['creado']),
      ultimoIngreso: _fecha(j['ultimoIngreso']),
      ultimaActividad: _fecha(j['ultimaActividad']),
      estado: EstadoAdmin.desde(j['estado']),
      iglesias: _lista(j['iglesias']).map(MonIglesia.fromJson).toList(),
      permisosGlobales: (permisos['globales'] is List)
          ? (permisos['globales'] as List).whereType<String>().toList()
          : const [],
      permisosPorIglesia: _n(permisos['porIglesia']),
      dispositivosTotal: _n(disp['total']),
      dispositivosActivos: _n(disp['activos']),
      dispositivosWeb: _n(disp['web']),
      dispositivosApp: _n(disp['app']),
      totales: MonTotales.fromJson(_mapa(j['totales'])),
      porCategoria: {
        for (final e in porCat.entries)
          if (e.value is num) e.key: (e.value as num).toInt(),
      },
      serie: j['serie'] is List
          ? (j['serie'] as List).map(_n).toList()
          : const [],
      ultimaAccion: MonUltimaAccion.fromJson(j['ultimaAccion']),
      ips: _n(j['ips']),
    );
  }
}

class MonAlerta {
  const MonAlerta({
    required this.id,
    required this.nivel,
    required this.tipo,
    required this.titulo,
    this.detalle = '',
    this.adminId,
    this.adminNombre,
    this.createdAt,
  });
  final String id;
  final NivelAlerta nivel;
  final String tipo;
  final String titulo;
  final String detalle;
  final String? adminId;
  final String? adminNombre;
  final DateTime? createdAt;

  factory MonAlerta.fromJson(Map<String, dynamic> j) => MonAlerta(
    id: _s(j['id'], _s(j['tipo'])),
    nivel: NivelAlerta.desde(j['nivel']),
    tipo: _s(j['tipo']),
    titulo: _s(j['titulo'], 'Alerta'),
    detalle: _s(j['detalle']),
    adminId: _sn(j['adminId']),
    adminNombre: _sn(j['adminNombre']),
    createdAt: _fecha(j['createdAt']),
  );
}

class MonOverview {
  const MonOverview({
    this.desde,
    this.hasta,
    this.generado,
    this.dias = const [],
    this.categorias = const [],
    this.totales = const MonTotales(),
    this.serie = const [],
    required this.mapaCalor,
    this.admins = const [],
    this.alertas = const [],
  });

  final DateTime? desde;
  final DateTime? hasta;
  final DateTime? generado;
  final List<DateTime> dias;
  final List<MonCategoriaTotal> categorias;
  final MonTotales totales;
  final List<MonDia> serie;
  final List<List<int>> mapaCalor;
  final List<MonAdmin> admins;
  final List<MonAlerta> alertas;

  factory MonOverview.fromJson(Map<String, dynamic> j) => MonOverview(
    desde: _dia(j['desde']),
    hasta: _dia(j['hasta']),
    generado: _fecha(j['generado']),
    dias: j['dias'] is List
        ? (j['dias'] as List).map(_dia).whereType<DateTime>().toList()
        : const [],
    categorias: _lista(
      j['categorias'],
    ).map(MonCategoriaTotal.fromJson).toList(),
    totales: MonTotales.fromJson(_mapa(j['totales'])),
    serie: _lista(j['serie']).map(MonDia.fromJson).whereType<MonDia>().toList(),
    mapaCalor: _mapaCalor(j['mapaCalor']),
    admins: _lista(
      j['admins'],
    ).map(MonAdmin.fromJson).where((a) => a.id.isNotEmpty).toList(),
    alertas: _lista(j['alertas']).map(MonAlerta.fromJson).toList(),
  );
}

/// Un renglón del registro.
class MonEvento {
  const MonEvento({
    required this.id,
    required this.createdAt,
    required this.actionType,
    required this.etiqueta,
    required this.categoria,
    this.descripcion = '',
    this.targetType,
    this.targetId,
    this.iglesia,
    this.actorId,
    this.actorNombre,
    this.actorUsuario,
    this.actorRol,
    this.dispositivoNombre,
    this.dispositivoTipo,
    this.ip,
    this.navegador,
    this.alerta = false,
  });

  final String id;
  final DateTime? createdAt;
  final String actionType;
  final String etiqueta;
  final String categoria;
  final String descripcion;
  final String? targetType;
  final String? targetId;
  final MonIglesia? iglesia;
  final String? actorId;
  final String? actorNombre;
  final String? actorUsuario;
  final String? actorRol;
  final String? dispositivoNombre;

  /// WEB o APP.
  final String? dispositivoTipo;
  final String? ip;
  final String? navegador;
  final bool alerta;

  factory MonEvento.fromJson(Map<String, dynamic> j) {
    final actor = j['actor'] is Map ? _mapa(j['actor']) : null;
    final disp = j['dispositivo'] is Map ? _mapa(j['dispositivo']) : null;
    final igl = j['iglesia'] is Map
        ? MonIglesia.fromJson(_mapa(j['iglesia']))
        : null;
    return MonEvento(
      id: _s(j['id']),
      createdAt: _fecha(j['createdAt']),
      actionType: _s(j['actionType']),
      etiqueta: _s(j['etiqueta'], _s(j['actionType'], 'Acción')),
      categoria: _s(j['categoria'], 'otros'),
      descripcion: _s(j['descripcion']),
      targetType: _sn(j['targetType']),
      targetId: _sn(j['targetId']),
      iglesia: igl != null && igl.id.isNotEmpty ? igl : null,
      actorId: actor == null ? null : _sn(actor['id']),
      actorNombre: actor == null
          ? null
          : _sn(actor['displayName']) ?? _sn(actor['username']),
      actorUsuario: actor == null ? null : _sn(actor['username']),
      actorRol: actor == null ? null : _sn(actor['role']),
      dispositivoNombre: disp == null ? null : _sn(disp['nombre']),
      dispositivoTipo: disp == null ? null : _sn(disp['tipo']),
      ip: _sn(j['ip']),
      navegador: _sn(j['navegador']),
      alerta: _b(j['alerta']),
    );
  }
}

class MonTimeline {
  const MonTimeline({this.items = const [], this.siguiente});
  final List<MonEvento> items;

  /// `createdAt` ISO para pedir la página siguiente, o null si no hay más.
  final String? siguiente;

  factory MonTimeline.fromJson(Map<String, dynamic> j) => MonTimeline(
    items: _lista(j['items']).map(MonEvento.fromJson).toList(),
    siguiente: _sn(j['siguiente']),
  );
}

class MonDispositivo {
  const MonDispositivo({
    required this.id,
    required this.nombre,
    this.tipo = 'WEB',
    this.estado = '',
    this.navegador,
    this.ip,
    this.ultimaVez,
    this.creado,
    this.enLinea = false,
  });
  final String id;
  final String nombre;
  final String tipo;
  final String estado;
  final String? navegador;
  final String? ip;
  final DateTime? ultimaVez;
  final DateTime? creado;
  final bool enLinea;

  factory MonDispositivo.fromJson(Map<String, dynamic> j) => MonDispositivo(
    id: _s(j['id']),
    nombre: _s(j['nombre'], 'Dispositivo'),
    tipo: _s(j['tipo'], 'WEB'),
    estado: _s(j['estado']),
    navegador: _sn(j['navegador']),
    ip: _sn(j['ip']),
    ultimaVez: _fecha(j['ultimaVez']),
    creado: _fecha(j['creado']),
    enLinea: _b(j['enLinea']),
  );
}

class MonIp {
  const MonIp({required this.ip, this.veces = 0, this.ultimaVez});
  final String ip;
  final int veces;
  final DateTime? ultimaVez;

  factory MonIp.fromJson(Map<String, dynamic> j) => MonIp(
    ip: _s(j['ip'], '?'),
    veces: _n(j['veces']),
    ultimaVez: _fecha(j['ultimaVez']),
  );
}

class MonAccionTotal {
  const MonAccionTotal({
    required this.actionType,
    required this.etiqueta,
    required this.total,
  });
  final String actionType;
  final String etiqueta;
  final int total;

  factory MonAccionTotal.fromJson(Map<String, dynamic> j) => MonAccionTotal(
    actionType: _s(j['actionType']),
    etiqueta: _s(j['etiqueta'], _s(j['actionType'])),
    total: _n(j['total']),
  );
}

class MonHorario {
  const MonHorario({
    this.primeraHora,
    this.ultimaHora,
    this.horaPico,
    this.diasActivos = 0,
  });

  /// "07:12".
  final String? primeraHora;
  final String? ultimaHora;

  /// Hora del día (0 a 23) con más actividad.
  final int? horaPico;
  final int diasActivos;

  factory MonHorario.fromJson(Map<String, dynamic> j) => MonHorario(
    primeraHora: _sn(j['primeraHora']),
    ultimaHora: _sn(j['ultimaHora']),
    horaPico: j['horaPico'] is num ? (j['horaPico'] as num).toInt() : null,
    diasActivos: _n(j['diasActivos']),
  );
}

class MonAdminDetalle {
  const MonAdminDetalle({
    required this.admin,
    this.dias = const [],
    this.serie = const [],
    required this.mapaCalor,
    this.porCategoria = const [],
    this.acciones = const [],
    this.iglesias = const [],
    this.dispositivos = const [],
    this.ips = const [],
    this.horario = const MonHorario(),
    this.alertas = const [],
  });

  final MonAdmin admin;
  final List<DateTime> dias;
  final List<MonDia> serie;
  final List<List<int>> mapaCalor;
  final List<MonCategoriaTotal> porCategoria;
  final List<MonAccionTotal> acciones;
  final List<MonIglesia> iglesias;
  final List<MonDispositivo> dispositivos;
  final List<MonIp> ips;
  final MonHorario horario;
  final List<MonAlerta> alertas;

  factory MonAdminDetalle.fromJson(Map<String, dynamic> j) => MonAdminDetalle(
    admin: MonAdmin.fromJson(_mapa(j['admin'])),
    dias: j['dias'] is List
        ? (j['dias'] as List).map(_dia).whereType<DateTime>().toList()
        : const [],
    serie: _lista(j['serie']).map(MonDia.fromJson).whereType<MonDia>().toList(),
    mapaCalor: _mapaCalor(j['mapaCalor']),
    porCategoria: _lista(
      j['porCategoria'],
    ).map(MonCategoriaTotal.fromJson).toList(),
    acciones: _lista(j['acciones']).map(MonAccionTotal.fromJson).toList(),
    iglesias: _lista(j['iglesias']).map(MonIglesia.fromJson).toList(),
    dispositivos: _lista(
      j['dispositivos'],
    ).map(MonDispositivo.fromJson).toList(),
    ips: _lista(j['ips']).map(MonIp.fromJson).toList(),
    horario: MonHorario.fromJson(_mapa(j['horario'])),
    alertas: _lista(j['alertas']).map(MonAlerta.fromJson).toList(),
  );
}

/// Filtros del registro.
class MonFiltro {
  const MonFiltro({
    this.actor,
    this.categoria,
    this.q,
    this.soloAlertas = false,
  });
  final String? actor;
  final String? categoria;
  final String? q;
  final bool soloAlertas;

  MonFiltro copyWith({
    String? Function()? actor,
    String? Function()? categoria,
    String? Function()? q,
    bool? soloAlertas,
  }) => MonFiltro(
    actor: actor != null ? actor() : this.actor,
    categoria: categoria != null ? categoria() : this.categoria,
    q: q != null ? q() : this.q,
    soloAlertas: soloAlertas ?? this.soloAlertas,
  );
}

class MonitoringService {
  MonitoringService(this._api);

  /// Null solo en pruebas (servicios falsos que no tocan la red).
  final ApiClient? _api;

  ApiClient get _cliente {
    final api = _api;
    if (api == null) throw StateError('MonitoringService sin cliente');
    return api;
  }

  Future<MonOverview> overview({
    required DateTime from,
    required DateTime to,
  }) async {
    final data = await _cliente.getJson<Map<String, dynamic>>(
      '/admin/monitoring/overview',
      query: {'from': diaApi(from), 'to': diaApi(to)},
    );
    return MonOverview.fromJson(data);
  }

  Future<MonTimeline> timeline({
    required DateTime from,
    required DateTime to,
    MonFiltro filtro = const MonFiltro(),
    String? antes,
    int limite = 50,
  }) async {
    final data = await _cliente.getJson<Map<String, dynamic>>(
      '/admin/monitoring/timeline',
      query: {
        'from': diaApi(from),
        'to': diaApi(to),
        'limite': '$limite',
        if (filtro.actor != null) 'actor': filtro.actor,
        if (filtro.categoria != null) 'categoria': filtro.categoria,
        if (filtro.q != null && filtro.q!.trim().isNotEmpty)
          'q': filtro.q!.trim(),
        if (filtro.soloAlertas) 'soloAlertas': '1',
        'antes': ?antes,
      },
    );
    return MonTimeline.fromJson(data);
  }

  Future<MonAdminDetalle> admin(
    String id, {
    required DateTime from,
    required DateTime to,
  }) async {
    final data = await _cliente.getJson<Map<String, dynamic>>(
      '/admin/monitoring/accounts/${Uri.encodeComponent(id)}',
      query: {'from': diaApi(from), 'to': diaApi(to)},
    );
    return MonAdminDetalle.fromJson(data);
  }
}
