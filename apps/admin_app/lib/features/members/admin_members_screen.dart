import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import '../security/servidor_admin.dart';

/// Gestión de hermanos desde el teléfono (modo administrador): solicitudes,
/// oración urgente, denuncias, el listado de hermanos, códigos y lo que se
/// comparte solo con los pastores. Es lo mismo que la página "Hermanos" del
/// panel web, para los pastores que solo usan el celular.
///
/// Las decisiones se ven enseguida (la fila sale de la cola) y el servidor las
/// confirma por detrás; si no las acepta, la fila vuelve a su lugar con un
/// aviso. Lo que trae un secreto (código nuevo, contraseña temporal) sí espera
/// al servidor, porque solo él lo genera y se muestra una sola vez. Lo que
/// corta un acceso (suspender a alguien, anular un código) también espera,
/// diciendo qué pasa: nunca se muestra hecho sin que el servidor lo confirme.
class AdminMembersScreen extends StatefulWidget {
  const AdminMembersScreen({super.key});

  @override
  State<AdminMembersScreen> createState() => _AdminMembersScreenState();
}

/// Nombres de los estados de un hermano, como en el panel web.
const _estados = {
  'PENDING': 'Pendiente',
  'ACTIVE': 'Activo',
  'SUSPENDED': 'Suspendido',
  'REJECTED': 'Rechazado',
};

String _fecha(Object? iso, [String formato = "d MMM yyyy"]) {
  final d = DateTime.tryParse(iso is String ? iso : '');
  return d == null ? '' : DateFormat(formato, 'es').format(d.toLocal());
}

List<Map<String, dynamic>> _mapas(List<dynamic> l) => [
  for (final e in l)
    if (e is Map) Map<String, dynamic>.from(e),
];

class _AdminMembersScreenState extends State<AdminMembersScreen>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 6, vsync: this);
  Map<String, dynamic>? _resumen;

  @override
  void initState() {
    super.initState();
    _cargarResumen();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _cargarResumen() async {
    try {
      final r = await ApiClient.I.getJson<Map<String, dynamic>>(
        '/admin/members/summary',
        enCache: (g) {
          if (mounted && _resumen == null) setState(() => _resumen = Map.of(g));
        },
      );
      if (mounted) setState(() => _resumen = Map.of(r));
    } catch (_) {
      // Los contadores son un extra: si fallan, las pestañas siguen.
    }
  }

  /// Ajusta un contador enseguida (algo salió o volvió a la cola).
  void _contar(String clave, int cambio) {
    final r = _resumen;
    if (r == null || !mounted) return;
    final n = ((r[clave] as num?)?.toInt() ?? 0) + cambio;
    setState(() => _resumen = {...r, clave: n < 0 ? 0 : n});
  }

  Tab _tab(String t, String clave) {
    final n = (_resumen?[clave] as num?)?.toInt() ?? 0;
    return Tab(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(t),
          if (n > 0) ...[const SizedBox(width: 6), Badge(label: Text('$n'))],
        ],
      ),
    );
  }

  /// Decisión sobre una solicitud, una urgencia o una denuncia: la tarjeta
  /// sale de su lista enseguida y el contador de la pestaña baja.
  Future<void> _decidir(
    _ListaJsonState lista,
    Map<String, dynamic> x, {
    required String ruta,
    required Map<String, dynamic> cuerpo,
    required String queFallo,
    required String contador,
  }) {
    return lista.quitar(
      x,
      tarea: () => ApiClient.I.postJson<dynamic>(ruta, body: cuerpo),
      queFallo: queFallo,
      alSalir: () => _contar(contador, -1),
      alVolver: () => _contar(contador, 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GemAppBar(
        title: const Text('Hermanos'),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            _tab('Solicitudes', 'pending'),
            _tab('Oración urgente', 'urgent'),
            _tab('Denuncias', 'reports'),
            const Tab(text: 'Hermanos'),
            const Tab(text: 'Códigos'),
            const Tab(text: 'Confidenciales'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _ListaJson(
            ruta: '/admin/members',
            query: const {'status': 'PENDING'},
            vacio: 'No hay solicitudes pendientes.',
            alCambiar: _cargarResumen,
            item: (context, m, lista) => ListTile(
              title: Text(m['displayName'] as String? ?? ''),
              subtitle: Text(
                '${m['email']} · ${m['churchName']}${m['phone'] != null ? ' · ${m['phone']}' : ''}',
              ),
              trailing: Wrap(
                spacing: 4,
                children: [
                  IconButton(
                    tooltip: 'Rechazar',
                    icon: Icon(Icons.close_rounded, color: GemPalette.danger),
                    onPressed: () => _decidir(
                      lista,
                      m,
                      ruta: '/admin/members/${m['id']}/decision',
                      cuerpo: const {'action': 'reject'},
                      queFallo: 'No se pudo rechazar la solicitud de ${m['displayName']}',
                      contador: 'pending',
                    ),
                  ),
                  IconButton.filled(
                    tooltip: 'Aprobar',
                    icon: const Icon(Icons.check_rounded),
                    onPressed: () => _decidir(
                      lista,
                      m,
                      ruta: '/admin/members/${m['id']}/decision',
                      cuerpo: const {'action': 'approve'},
                      queFallo: 'No se pudo aprobar a ${m['displayName']}',
                      contador: 'pending',
                    ),
                  ),
                ],
              ),
            ),
          ),
          _ListaJson(
            ruta: '/admin/members/urgent',
            vacio: 'Nadie está pidiendo urgencia ahora.',
            alCambiar: _cargarResumen,
            item: (context, p, lista) => Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${p['authorName']} · ${p['churchName']}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(p['body'] as String? ?? ''),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: GemPalette.ruby,
                          ),
                          onPressed: () => _decidir(
                            lista,
                            p,
                            ruta: '/admin/members/posts/${p['id']}/urgent',
                            cuerpo: const {'approve': true},
                            queFallo: 'No se pudo marcar como urgente',
                            contador: 'urgent',
                          ),
                          child: const Text('Marcar urgente'),
                        ),
                        OutlinedButton(
                          onPressed: () => _decidir(
                            lista,
                            p,
                            ruta: '/admin/members/posts/${p['id']}/urgent',
                            cuerpo: const {'approve': false},
                            queFallo: 'No se pudo dejar como motivo',
                            contador: 'urgent',
                          ),
                          child: const Text('Dejar como motivo'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          _ListaJson(
            ruta: '/admin/members/reports',
            vacio: 'No hay denuncias abiertas.',
            alCambiar: _cargarResumen,
            item: (context, r, lista) {
              final t = (r['target'] as Map?)?.cast<String, dynamic>();
              final ocultable =
                  r['targetType'] == 'POST' || r['targetType'] == 'COMMENT';
              final espera = lista.enEspera(r['id']);
              Future<void> resolver(String accion, String queFallo) =>
                  _decidir(
                    lista,
                    r,
                    ruta: '/admin/members/reports/${r['id']}/resolve',
                    cuerpo: {'action': accion},
                    queFallo: queFallo,
                    contador: 'reports',
                  );
              // Suspender corta el acceso de alguien: la denuncia se queda,
              // diciendo "Suspendiendo…", hasta que el servidor lo confirma.
              Future<void> suspender() async {
                final id = r['id'] as String?;
                if (id == null) return;
                await lista.esperar(
                  id,
                  'Suspendiendo…',
                  tarea: () => ApiClient.I.postJson<dynamic>(
                    '/admin/members/reports/$id/resolve',
                    body: const {'action': 'SUSPEND'},
                  ),
                  queFallo: 'No se pudo suspender a la persona',
                  sale: true,
                  alSalir: () => _contar('reports', -1),
                  listo: 'Se suspendió a la persona denunciada.',
                  reintentable: true,
                );
              }
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${r['reporterName']} denunció · ${r['reason']} · ${r['churchName']}',
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontSize: 13,
                        ),
                      ),
                      if (t?['authorName'] != null) ...[
                        const SizedBox(height: 6),
                        Text('${t!['authorName']}: ${t['body'] ?? ''}'),
                      ],
                      if (r['evidence'] != null) ...[
                        const SizedBox(height: 6),
                        Text('Lo que mostró quien denunció: ${r['evidence']}'),
                      ],
                      const SizedBox(height: 10),
                      if (espera != null)
                        SizedBox(
                          height: 40,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: EtiquetaEnCurso(espera),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (ocultable)
                              FilledButton(
                                onPressed: () => resolver(
                                  'HIDE',
                                  'No se pudo ocultar el contenido',
                                ),
                                child: const Text('Ocultar'),
                              ),
                            OutlinedButton(
                              onPressed: () async {
                                // Castiga y no se deshace desde la app: se
                                // pregunta antes, como en el panel web.
                                if (!await confirmarAccion(
                                  context,
                                  titulo: '¿Suspender a la persona denunciada?',
                                  texto: 'No podrá entrar a la app hasta que la reactives.',
                                  boton: 'Suspender',
                                )) {
                                  return;
                                }
                                await suspender();
                              },
                              child: Text(
                                'Suspender',
                                style: TextStyle(color: GemPalette.danger),
                              ),
                            ),
                            TextButton(
                              onPressed: () => resolver(
                                'DISMISS',
                                'No se pudo descartar la denuncia',
                              ),
                              child: const Text('Descartar'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          _Directorio(alCambiar: _cargarResumen),
          const _Codigos(),
          _ListaJson(
            ruta: '/admin/members/confidential',
            vacio: 'Nadie ha compartido motivos solo para los pastores.',
            item: _confidencial,
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Lista con memoria ───────────────────────── */

typedef _Item =
    Widget Function(
      BuildContext context,
      Map<String, dynamic> x,
      _ListaJsonState lista,
    );

/// Lista de una pestaña: lo último que se vio aparece al instante (memoria
/// cifrada del teléfono) y lo nuevo llega por detrás. Sabe sacar un elemento
/// enseguida, cambiarle algo mientras el servidor confirma y marcar el que
/// espera una respuesta.
class _ListaJson extends StatefulWidget {
  const _ListaJson({
    super.key,
    required this.ruta,
    this.query,
    required this.vacio,
    required this.item,
    this.alCambiar,
    this.guardar = true,
  });

  final String ruta;
  final Map<String, dynamic>? query;
  final String vacio;
  final _Item item;

  /// Algo cambió en el servidor (para refrescar los contadores).
  final Future<void> Function()? alCambiar;

  /// Si lo traído queda en la memoria del teléfono (no para cada búsqueda).
  final bool guardar;

  @override
  State<_ListaJson> createState() => _ListaJsonState();
}

class _ListaJsonState extends State<_ListaJson>
    with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>>? _l;
  String? _error;
  bool _sinRed = false;

  /// Saliendo de la lista mientras el servidor confirma.
  final Set<String> _saliendo = {};

  /// Cambios que ya se ven mientras el servidor los guarda.
  final Map<String, Map<String, dynamic>> _cambios = {};

  /// Lo que espera al servidor, con lo que dice ("Generando contraseña…").
  final Map<String, String> _esperando = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    cargar();
  }

  String get _clave => CacheLocal.claveDe(widget.ruta, widget.query);

  Future<void> cargar() async {
    try {
      final l = await ApiClient.I.getJson<List<dynamic>>(
        widget.ruta,
        query: widget.query,
        enCache: widget.guardar
            ? (g) {
                if (mounted && _l == null) setState(() => _l = _mapas(g));
              }
            : null,
      );
      if (!mounted) return;
      setState(() {
        _l = _mapas(l);
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_l == null) {
        setState(() => _error = userMessageFor(e));
      } else {
        final red = refrescoFallido(e);
        setState(() => _sinRed = red);
      }
    }
  }

  /// Deja la memoria del teléfono igual a lo que se ve, para que al volver no
  /// reaparezca lo que ya se decidió.
  void _guardarMemoria() {
    final l = _l;
    if (widget.guardar && l != null) CacheLocal.admin.guardar(_clave, l);
  }

  bool ocupado(Object? id) =>
      _saliendo.contains(id) ||
      _cambios.containsKey(id) ||
      _esperando.containsKey(id);

  String? enEspera(Object? id) => _esperando[id];

  /// Saca [x] de la lista enseguida; si el servidor no lo acepta, vuelve a su
  /// mismo lugar y se avisa con Reintentar. Un segundo toque mientras tanto
  /// no hace nada (antes mandaba la misma decisión dos veces).
  Future<void> quitar(
    Map<String, dynamic> x, {
    required Future<void> Function() tarea,
    required String queFallo,
    VoidCallback? alSalir,
    VoidCallback? alVolver,
  }) async {
    final id = x['id'] as String?;
    if (id == null || ocupado(id)) return;
    await optimista<void>(
      aplicar: () {
        _saliendo.add(id);
        alSalir?.call();
        if (mounted) setState(() {});
      },
      tarea: () => conMotivo(tarea),
      confirmar: (_) {
        _saliendo.remove(id);
        _l = _l?.where((e) => e['id'] != id).toList();
        _guardarMemoria();
        if (mounted) setState(() {});
        widget.alCambiar?.call();
      },
      revertir: (_) {
        _saliendo.remove(id);
        alVolver?.call();
        if (mounted) setState(() {});
      },
      queFallo: queFallo,
    );
  }

  /// Cambia campos de [x] enseguida (estado, oculto…). Si el servidor no lo
  /// acepta, vuelve a como estaba.
  Future<void> cambiar(
    Map<String, dynamic> x,
    Map<String, dynamic> nuevos, {
    required Future<void> Function() tarea,
    required String queFallo,
  }) async {
    final id = x['id'] as String?;
    if (id == null || ocupado(id)) return;
    await optimista<void>(
      aplicar: () {
        _cambios[id] = nuevos;
        if (mounted) setState(() {});
      },
      tarea: () => conMotivo(tarea),
      confirmar: (_) {
        _cambios.remove(id);
        _l = [
          for (final e in _l ?? const <Map<String, dynamic>>[])
            e['id'] == id ? {...e, ...nuevos} : e,
        ];
        _guardarMemoria();
        if (mounted) setState(() {});
        widget.alCambiar?.call();
      },
      revertir: (_) {
        _cambios.remove(id);
        if (mounted) setState(() {});
      },
      queFallo: queFallo,
    );
  }

  /// Cambia el estado aunque la lista ya no esté a la vista (otra búsqueda,
  /// pantalla cerrada) y solo repinta si se ve.
  void _repintar(VoidCallback f) {
    if (mounted) {
      setState(f);
    } else {
      f();
    }
  }

  /// Acción que debe esperar al servidor: la fila dice qué pasa y no acepta
  /// otro toque. Lo que corta un acceso (suspender) va por aquí y no se
  /// muestra hecho hasta que el servidor lo confirma: con [alConfirmar] la
  /// fila cambia esos campos y con [sale] deja la lista, en ese momento.
  ///
  /// Sigue aunque la lista ya no se vea, así lo que se confirmó se hace y el
  /// "Reintentar" del aviso ([reintentable]; nunca se repite sola) sirve
  /// también después de salir. Devuelve true si el servidor la aceptó.
  Future<bool> esperar(
    String id,
    String etiqueta, {
    required Future<void> Function() tarea,
    required String queFallo,
    Map<String, dynamic>? alConfirmar,
    bool sale = false,
    VoidCallback? alSalir,
    String? listo,
    bool reintentable = false,
  }) async {
    if (ocupado(id)) return false;
    _repintar(() => _esperando[id] = etiqueta);
    final ok = await esperarServidor(
      tarea: tarea,
      queFallo: queFallo,
      reintentar: reintentable
          ? () => esperar(
              id,
              etiqueta,
              tarea: tarea,
              queFallo: queFallo,
              alConfirmar: alConfirmar,
              sale: sale,
              alSalir: alSalir,
              listo: listo,
              reintentable: true,
            )
          : null,
    );
    if (!ok) {
      _repintar(() => _esperando.remove(id));
      return false;
    }
    if (sale) {
      alSalir?.call();
      // Se pliega con calma si se ve; si no, sale sin más.
      if (mounted) {
        setState(() {
          _esperando.remove(id);
          _saliendo.add(id);
        });
        await Future<void>.delayed(duracionSuave(context));
      }
    }
    _repintar(() {
      _esperando.remove(id);
      _saliendo.remove(id);
      final l = _l;
      if (l == null) return;
      if (sale) {
        _l = l.where((e) => e['id'] != id).toList();
      } else if (alConfirmar != null) {
        _l = [for (final e in l) e['id'] == id ? {...e, ...alConfirmar} : e];
      }
    });
    if (sale || alConfirmar != null) {
      _guardarMemoria();
      widget.alCambiar?.call();
    }
    if (listo != null) avisarListo(listo);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = _l;
    if (l == null) {
      return _error != null
          ? GemListMessage(message: _error!, isError: true, onRetry: cargar)
          : const Esqueleto();
    }
    final quedan = l.where((x) => !_saliendo.contains(x['id'])).length;
    return RefreshIndicator(
      onRefresh: () async {
        await cargar();
        await widget.alCambiar?.call();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (_sinRed) const AvisoSinConexion(),
          if (quedan == 0)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Text(
                widget.vacio,
                textAlign: TextAlign.center,
                style: TextStyle(color: GemPalette.textMuted),
              ),
            ),
          for (final x in l)
            MarcaPendiente(
              key: ValueKey('fila-${x['id']}'),
              borrando: _saliendo.contains(x['id']),
              pendiente:
                  _cambios.containsKey(x['id']) ||
                  _esperando.containsKey(x['id']),
              child: widget.item(context, {...x, ...?_cambios[x['id']]}, this),
            ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Listado de hermanos ───────────────────────── */

class _Directorio extends StatefulWidget {
  const _Directorio({required this.alCambiar});
  final Future<void> Function() alCambiar;

  @override
  State<_Directorio> createState() => _DirectorioState();
}

class _DirectorioState extends State<_Directorio>
    with AutomaticKeepAliveClientMixin {
  final _buscar = TextEditingController();
  Timer? _espera;
  String _q = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _espera?.cancel();
    _buscar.dispose();
    super.dispose();
  }

  /// Busca cuando se deja de escribir, no con cada letra.
  void _alEscribir(String v) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 350), () {
      final q = v.trim();
      if (mounted && q != _q) setState(() => _q = q);
    });
  }

  Future<void> _suspender(_ListaJsonState lista, Map<String, dynamic> m) async {
    final nombre = m['displayName'] as String? ?? '';
    if (!await confirmarAccion(
      context,
      titulo: '¿Suspender a $nombre?',
      texto: 'Se cierran sus sesiones y no podrá entrar a la app hasta que la reactives.',
      boton: 'Suspender',
    )) {
      return;
    }
    final id = m['id'] as String?;
    if (id == null) return;
    // Suspender corta su acceso: la fila dice "Suspendiendo…" y sigue
    // activa hasta que el servidor lo confirma (mostrarla suspendida antes
    // hacía creer que ya no podía entrar aunque el servidor fallara).
    await lista.esperar(
      id,
      'Suspendiendo…',
      tarea: () => ApiClient.I.postJson<dynamic>(
        '/admin/members/$id/decision',
        body: const {'action': 'suspend'},
      ),
      queFallo: 'No se pudo suspender a $nombre',
      alConfirmar: const {'status': 'SUSPENDED'},
      listo: 'Se suspendió a $nombre.',
      reintentable: true,
    );
  }

  Future<void> _reactivar(_ListaJsonState lista, Map<String, dynamic> m) {
    final nombre = m['displayName'] as String? ?? '';
    return lista.cambiar(
      m,
      const {'status': 'ACTIVE'},
      tarea: () => ApiClient.I.postJson<dynamic>(
        '/admin/members/${m['id']}/decision',
        body: const {'action': 'reactivate'},
      ),
      queFallo: 'No se pudo reactivar a $nombre',
    );
  }

  /// La contraseña temporal la genera el servidor y se ve una sola vez: se
  /// espera su respuesta (la fila dice "Generando contraseña…") y nunca se
  /// repite sola.
  Future<void> _temporal(_ListaJsonState lista, Map<String, dynamic> m) async {
    final nombre = m['displayName'] as String? ?? '';
    if (!await confirmarAccion(
      context,
      titulo: '¿Contraseña temporal para $nombre?',
      texto: 'Se cerrarán sus sesiones. Al entrar con ella, la app le pedirá crear una nueva.',
      boton: 'Generar',
      peligro: false,
    )) {
      return;
    }
    String? clave;
    final ok = await lista.esperar(
      m['id'] as String,
      'Generando contraseña…',
      tarea: () async {
        final r = await ApiClient.I.postJson<Map<String, dynamic>>(
          '/admin/members/${m['id']}/reset-password',
        );
        clave = r['temporaryPassword'] as String?;
      },
      queFallo: 'No se pudo generar la contraseña temporal',
    );
    final c = clave;
    if (!ok || c == null) return;
    final ctx = mounted ? context : contextoRaiz();
    if (ctx == null || !ctx.mounted) return;
    await showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (d) => _DialogoSecreto(
        titulo: 'Contraseña temporal para $nombre',
        secreto: c,
        nota: 'Entrégasela en persona. Al entrar, la app le pedirá crear una nueva. No se vuelve a mostrar.',
      ),
    );
  }

  Widget _hermano(
    BuildContext context,
    Map<String, dynamic> m,
    _ListaJsonState lista,
  ) {
    final nombre = m['displayName'] as String? ?? '';
    final estado = m['status'] as String? ?? '';
    final visto = _fecha(m['lastSeenAt']);
    final espera = lista.enEspera(m['id']);
    final ocupado = lista.ocupado(m['id']);
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: GemPalette.sapphireWeak,
        child: Text(
          nombre.isEmpty ? '?' : nombre.substring(0, 1).toUpperCase(),
          style: TextStyle(
            color: GemPalette.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      title: Text(nombre),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${m['email']} · ${m['churchName']} · ${_estados[estado] ?? estado}'
            '${visto.isEmpty ? '' : ' · visto el $visto'}',
          ),
          if (espera != null) ...[
            const SizedBox(height: 4),
            EtiquetaEnCurso(espera),
          ],
        ],
      ),
      trailing: estado == 'PENDING'
          ? null
          : PopupMenuButton<String>(
              tooltip: 'Opciones',
              enabled: !ocupado,
              onSelected: (op) {
                switch (op) {
                  case 'temporal':
                    _temporal(lista, m);
                  case 'suspender':
                    _suspender(lista, m);
                  case 'reactivar':
                    _reactivar(lista, m);
                }
              },
              itemBuilder: (_) => [
                if (estado == 'ACTIVE') ...[
                  const PopupMenuItem(
                    value: 'temporal',
                    child: Text('Contraseña temporal'),
                  ),
                  const PopupMenuItem(
                    value: 'suspender',
                    child: Text('Suspender'),
                  ),
                ],
                if (estado == 'SUSPENDED' || estado == 'REJECTED')
                  const PopupMenuItem(
                    value: 'reactivar',
                    child: Text('Reactivar'),
                  ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _buscar,
            onChanged: _alEscribir,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Buscar por nombre o correo',
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: _ListaJson(
            key: ValueKey('hermanos:$_q'),
            ruta: '/admin/members',
            query: _q.isEmpty ? null : {'q': _q},
            // Solo el listado completo queda en la memoria del teléfono.
            guardar: _q.isEmpty,
            vacio: _q.isEmpty
                ? 'Todavía no hay hermanos registrados.'
                : 'No hay hermanos con ese nombre.',
            alCambiar: widget.alCambiar,
            item: _hermano,
          ),
        ),
      ],
    );
  }
}

/// Un secreto que se muestra una sola vez (código o contraseña temporal), con
/// el botón para copiarlo.
class _DialogoSecreto extends StatefulWidget {
  const _DialogoSecreto({
    required this.titulo,
    required this.secreto,
    required this.nota,
  });
  final String titulo;
  final String secreto;
  final String nota;

  @override
  State<_DialogoSecreto> createState() => _DialogoSecretoState();
}

class _DialogoSecretoState extends State<_DialogoSecreto> {
  bool _copiado = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            widget.secreto,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 10),
          Text(widget.nota, style: TextStyle(color: GemPalette.textMuted)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: widget.secreto));
            if (mounted) setState(() => _copiado = true);
          },
          child: Text(_copiado ? 'Copiada' : 'Copiar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Listo'),
        ),
      ],
    );
  }
}

/* ───────────────────────── Confidenciales ───────────────────────── */

Widget _confidencial(
  BuildContext context,
  Map<String, dynamic> p,
  _ListaJsonState lista,
) {
  final oculta = p['hiddenAt'] != null;
  final tipo = switch (p['kind']) {
    'UPDATE' => 'actualización',
    'PRAYER' => 'petición de oración',
    _ => 'publicación',
  };
  return Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${p['authorName']} · ${p['churchName']}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (oculta) GemBadge(label: 'Oculta', color: GemPalette.danger),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            [_fecha(p['createdAt']), tipo].where((s) => s.isNotEmpty).join(' · '),
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          Text(p['body'] as String? ?? ''),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: Icon(
                oculta ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                size: 18,
              ),
              label: Text(oculta ? 'Volver a mostrar' : 'Ocultar'),
              onPressed: lista.ocupado(p['id'])
                  ? null
                  : () => lista.cambiar(
                      p,
                      {
                        'hiddenAt': oculta
                            ? null
                            : DateTime.now().toUtc().toIso8601String(),
                      },
                      tarea: () => ApiClient.I.postJson<dynamic>(
                        '/admin/members/posts/${p['id']}/hidden',
                        body: {'hidden': !oculta},
                      ),
                      queFallo: oculta
                          ? 'No se pudo volver a mostrar'
                          : 'No se pudo ocultar',
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}

/* ───────────────────────── Códigos ───────────────────────── */

class _Codigos extends StatefulWidget {
  const _Codigos();

  @override
  State<_Codigos> createState() => _CodigosState();
}

class _CodigosState extends State<_Codigos> with AutomaticKeepAliveClientMixin {
  /// Lo último elegido para el próximo código (no es nada sensible).
  static const _prefUsos = 'aienc_hermanos_codigo_usos';
  static const _prefDias = 'aienc_hermanos_codigo_dias';
  static final _claveCodigos = CacheLocal.claveDe('/admin/members/codes');

  List<Church>? _iglesias;
  String? _iglesia;
  int _usos = 30;
  int _dias = 14;
  final _etiqueta = TextEditingController();

  /// El código que se acaba de crear: se ve completo una sola vez.
  Map<String, dynamic>? _nuevo;
  bool _creando = false;
  List<Map<String, dynamic>>? _codigos;
  final Set<String> _anulando = {};
  String? _error;
  bool _sinRed = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _leerPreferencias();
    _cargar();
  }

  @override
  void dispose() {
    _etiqueta.dispose();
    super.dispose();
  }

  Future<void> _leerPreferencias() async {
    try {
      final p = await SharedPreferences.getInstance();
      final u = p.getInt(_prefUsos);
      final d = p.getInt(_prefDias);
      if (!mounted) return;
      setState(() {
        if (u != null && u >= 1 && u <= 200) _usos = u;
        if (d != null && d >= 1 && d <= 90) _dias = d;
      });
    } catch (_) {
      // Sin almacenamiento: valen los de siempre.
    }
  }

  Future<void> _guardarPreferencias() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_prefUsos, _usos);
      await p.setInt(_prefDias, _dias);
    } catch (_) {
      // Sin almacenamiento: se recuerda mientras la pantalla siga abierta.
    }
  }

  void _ponerIglesias(List<Church> l) {
    final activas = l.where((c) => c.isActive).toList();
    _iglesias = activas;
    if (_iglesia != null && !activas.any((c) => c.id == _iglesia)) {
      _iglesia = null;
    }
    _iglesia ??= activas.isEmpty ? null : activas.first.id;
  }

  /// Códigos e iglesias a la vez (antes, uno detrás del otro y sin ningún
  /// aviso si fallaban).
  Future<void> _cargar() async {
    try {
      final r = await Future.wait<Object>([
        ApiClient.I.getJson<List<dynamic>>(
          '/admin/members/codes',
          enCache: (g) {
            if (mounted && _codigos == null) setState(() => _codigos = _mapas(g));
          },
        ),
        Locator.churches.list(
          enCache: (g) {
            if (mounted && _iglesias == null) setState(() => _ponerIglesias(g));
          },
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _codigos = _mapas(r[0] as List<dynamic>);
        _ponerIglesias(r[1] as List<Church>);
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_codigos == null || _iglesias == null) {
        setState(() => _error = userMessageFor(e));
      } else {
        final red = refrescoFallido(e);
        setState(() => _sinRed = red);
      }
    }
  }

  /// Cambia el estado aunque la pestaña ya no exista (se cerró la pantalla) y
  /// solo repinta si se ve, para que el "Reintentar" del aviso sirva también
  /// después de salir.
  void _cambiar(VoidCallback f) {
    if (mounted) {
      setState(f);
    } else {
      f();
    }
  }

  /// Toma lo elegido en el formulario y pide el código.
  Future<void> _crear() async {
    final iglesia = _iglesia;
    if (iglesia == null || _creando) return;
    _guardarPreferencias();
    await _generar(
      iglesia: iglesia,
      nombre: _iglesias
          ?.where((c) => c.id == iglesia)
          .map((c) => c.name)
          .firstOrNull,
      etiqueta: _etiqueta.text.trim(),
      usos: _usos,
      dias: _dias,
    );
  }

  /// El código lo genera el servidor y se muestra completo una sola vez: se
  /// espera su respuesta con una tarjeta "Generando código…" en su lugar.
  /// Nunca se repite solo (podría crear dos). El "Reintentar" del aviso pide
  /// exactamente lo mismo y sirve aunque ya se haya salido de la pantalla: en
  /// ese caso el código se muestra en un diálogo para que no se pierda.
  Future<void> _generar({
    required String iglesia,
    required String? nombre,
    required String etiqueta,
    required int usos,
    required int dias,
  }) async {
    if (_creando) return;
    _cambiar(() {
      _creando = true;
      _nuevo = null;
    });
    Map<String, dynamic>? r;
    final ok = await esperarServidor(
      tarea: () async {
        r = await ApiClient.I.postJson<Map<String, dynamic>>(
          '/admin/members/codes',
          body: {
            'churchId': iglesia,
            if (etiqueta.isNotEmpty) 'label': etiqueta,
            'maxUses': usos,
            'expiresInDays': dias,
          },
        );
      },
      queFallo: 'No se pudo crear el código',
      reintentar: () => _generar(
        iglesia: iglesia,
        nombre: nombre,
        etiqueta: etiqueta,
        usos: usos,
        dias: dias,
      ),
    );
    final nuevo = r;
    final valor = nuevo?['code'];
    final String? codigo = ok && valor is String ? valor : null;
    _cambiar(() {
      _creando = false;
      if (nuevo != null && codigo != null) {
        _nuevo = nuevo;
        _codigos = [
          {
            'id': nuevo['id'],
            'churchId': iglesia,
            'churchName': nombre,
            'hint': codigo.length > 4
                ? codigo.substring(codigo.length - 4)
                : codigo,
            'label': etiqueta,
            'maxUses': nuevo['maxUses'] ?? usos,
            'uses': 0,
            'expiresAt': nuevo['expiresAt'],
            'revokedAt': null,
            'active': true,
          },
          ...?_codigos?.where((k) => k['id'] != nuevo['id']),
        ];
      }
    });
    // Solo se borra lo escrito si sigue siendo lo que se pidió.
    if (codigo != null && mounted && _etiqueta.text.trim() == etiqueta) {
      _etiqueta.clear();
    }
    // Queda en la memoria del teléfono y, si la respuesta se perdió pero sí
    // se creó, aparece en la lista en vez de perderse.
    _cargar();
    if (codigo != null && !mounted) {
      final ctx = contextoRaiz();
      if (ctx == null || !ctx.mounted) return;
      await showDialog<void>(
        context: ctx,
        barrierDismissible: false,
        builder: (_) => _DialogoSecreto(
          titulo: nombre == null ? 'Código nuevo' : 'Código para $nombre',
          secreto: codigo,
          nota: 'Cópialo ahora: después solo se verán sus últimos caracteres.',
        ),
      );
    }
  }

  Future<void> _anular(Map<String, dynamic> k) async {
    final id = k['id'] as String?;
    if (id == null || _anulando.contains(id)) return;
    if (!await confirmarAccion(
      context,
      titulo: '¿Anular este código?',
      texto: 'Quien lo tenga ya no podrá usarlo para registrarse.',
      boton: 'Anular',
    )) {
      return;
    }
    await _anularYa(id);
  }

  /// Anular corta un acceso: la fila dice "Anulando…" y el código cuenta
  /// como vigente hasta que el servidor lo confirma. Antes se veía "ya no
  /// sirve" de una vez y, si el servidor fallaba con la persona ya en otra
  /// pantalla, el código seguía sirviendo sin que lo supiera. Nunca se
  /// repite solo; el "Reintentar" del aviso no vuelve a preguntar.
  Future<void> _anularYa(String id) async {
    if (_anulando.contains(id)) return;
    _cambiar(() => _anulando.add(id));
    final ok = await esperarServidor(
      tarea: () => ApiClient.I.deleteVoid('/admin/members/codes/$id'),
      queFallo: 'No se pudo anular el código',
      reintentar: () => _anularYa(id),
    );
    _cambiar(() {
      _anulando.remove(id);
      if (ok) {
        _codigos = [
          for (final x in _codigos ?? const <Map<String, dynamic>>[])
            x['id'] == id
                ? {
                    ...x,
                    'active': false,
                    'revokedAt': DateTime.now().toUtc().toIso8601String(),
                  }
                : x,
        ];
      }
    });
    if (!ok) return;
    final l = _codigos;
    if (l != null) CacheLocal.admin.guardar(_claveCodigos, l);
    avisarListo('Código anulado. Ya no sirve para registrarse.');
  }

  String _pista(Map<String, dynamic> k) {
    final h = k['hint'] as String? ?? '';
    return '····-····-·${h.length > 1 ? h.substring(1) : h}';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final iglesias = _iglesias;
    final codigos = _codigos;
    if (iglesias == null && codigos == null && _error != null) {
      return GemListMessage(message: _error!, isError: true, onRetry: _cargar);
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_sinRed) const AvisoSinConexion(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GemErrorBanner(message: _error!),
            ),
          Text(
            'Quien se registra con el código entra de una vez a la iglesia. Entrégalo en persona y no lo publiques.',
            style: TextStyle(color: GemPalette.textMuted),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey('iglesias-${iglesias?.length}'),
            initialValue: _iglesia,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Iglesia'),
            items: [
              for (final i in iglesias ?? const <Church>[])
                DropdownMenuItem(value: i.id, child: Text(i.name)),
            ],
            onChanged: _creando ? null : (v) => setState(() => _iglesia = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _etiqueta,
            maxLength: 60,
            enabled: !_creando,
            decoration: const InputDecoration(
              labelText: 'Para qué es (opcional)',
              hintText: 'Ej. Culto del domingo',
            ),
          ),
          Text('Personas: $_usos'),
          Slider(
            value: _usos.toDouble(),
            min: 1,
            max: 200,
            divisions: 199,
            label: '$_usos',
            onChanged: _creando ? null : (v) => setState(() => _usos = v.round()),
          ),
          Text('Vence en $_dias días'),
          Slider(
            value: _dias.toDouble(),
            min: 1,
            max: 90,
            divisions: 89,
            label: '$_dias',
            onChanged: _creando ? null : (v) => setState(() => _dias = v.round()),
          ),
          FilledButton.icon(
            onPressed: _creando || _iglesia == null ? null : _crear,
            icon: _creando
                ? const RuedaBoton(color: Colors.white)
                : const Icon(Icons.key_rounded),
            label: Text(_creando ? 'Generando…' : 'Crear código'),
          ),
          if (_creando)
            const AparecerSuave(
              child: Card(
                margin: EdgeInsets.only(top: 14),
                child: ListTile(
                  title: EtiquetaEnCurso('Generando código…'),
                  subtitle: Text('Se mostrará completo una sola vez.'),
                ),
              ),
            )
          else if (_nuevo != null)
            AparecerSuave(
              child: Card(
                margin: const EdgeInsets.only(top: 14),
                child: ListTile(
                  title: SelectableText(
                    _nuevo!['code'] as String,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                    ),
                  ),
                  subtitle: const Text(
                    'Cópialo ahora: después solo se verán sus últimos caracteres.',
                  ),
                  trailing: IconButton(
                    tooltip: 'Copiar',
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: _nuevo!['code'] as String),
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 18),
          if (codigos == null)
            const SizedBox(
              height: 3 * 64 + 24,
              child: Esqueleto(filas: 3, alto: 64, conAvatar: false),
            )
          else if (codigos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Todavía no se han creado códigos.',
                textAlign: TextAlign.center,
                style: TextStyle(color: GemPalette.textMuted),
              ),
            )
          else
            for (final k in codigos)
              MarcaPendiente(
                key: ValueKey('codigo-${k['id']}'),
                pendiente: _anulando.contains(k['id']),
                child: Builder(
                  builder: (context) {
                    // Mientras se anula sigue contando como vigente: solo
                    // el servidor dice cuándo deja de servir.
                    final activo = k['active'] == true;
                    final anulando = _anulando.contains(k['id']);
                    final etiqueta = k['label'] as String? ?? '';
                    final detalle = Text(
                      '${k['churchName'] ?? ''} · ${k['uses']} de ${k['maxUses']} · vence ${_fecha(k['expiresAt'], "d MMM")}'
                      '${activo ? '' : ' · ya no sirve'}',
                    );
                    return ListTile(
                      title: Text(
                        etiqueta.isEmpty ? _pista(k) : '${_pista(k)} · $etiqueta',
                      ),
                      subtitle: anulando
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                detalle,
                                const SizedBox(height: 4),
                                const EtiquetaEnCurso('Anulando…'),
                              ],
                            )
                          : detalle,
                      trailing: activo && !anulando
                          ? IconButton(
                              tooltip: 'Anular',
                              icon: Icon(
                                Icons.block_rounded,
                                color: GemPalette.danger,
                              ),
                              onPressed: () => _anular(k),
                            )
                          : null,
                    );
                  },
                ),
              ),
        ],
      ),
    );
  }
}
