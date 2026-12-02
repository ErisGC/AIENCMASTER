import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/services/data_services.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import 'event_edit_screen.dart';
import 'evento_borrador.dart';
import 'preferencias_eventos.dart';

/// Cronograma: calendario del mes con puntos de color, agenda por día y la
/// bandeja de avisos con los eventos que hoy tienen cruces de horario.
///
/// Pensado para personas que no manejan sistemas: un mes a la vista, se toca
/// un día y abajo aparece lo que hay ese día; el botón grande crea uno nuevo.
///
/// Todo responde al instante: el mes sale de la memoria del teléfono mientras
/// llega lo nuevo, y lo que se crea, cambia o elimina se ve enseguida (tenue
/// mientras el servidor lo confirma, con el indicador de la esquina girando).
class EventsScreen extends StatefulWidget {
  /// Se llama con el número de eventos con cruce, para la insignia de la
  /// pestaña.
  final ValueChanged<int>? onAlertsCount;

  const EventsScreen({super.key, this.onAlertsCount});

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  late int _year;
  late int _month;
  DateTime? _selectedDay;
  EventScope? _alcance; // null = todos

  /// Eventos de la ventana [_ventanaDe] (el mes ± 7 días), tal como llegaron
  /// del servidor o de la memoria del teléfono. La lista puede ser de solo
  /// lectura: se reemplaza entera, nunca se modifica en su lugar.
  List<ChurchEvent> _events = const [];

  /// De qué mes son [_events] ("2026-12"); null mientras no hay nada.
  String? _ventanaDe;

  /// [_events] llegó del servidor en esta sesión (y no de la memoria del
  /// teléfono, que puede tener días). Editar parte de datos frescos: el
  /// formulario se llena con lo que se ve.
  bool _fresco = false;

  /// La carga del mes que todavía no termina, para esperarla en vez de
  /// pedir otra.
  Future<void>? _enCamino;

  /// Evento que espera la versión del servidor para abrir su formulario.
  String? _trayendo;

  EventAlerts? _alerts;
  int _alertasVigente = 0;
  List<Church> _churches = [];
  bool _alertasAbiertas = false;

  /// Solo cuando no hay nada que mostrar de este mes.
  String? _error;

  /// Lo que se ve viene de la memoria porque no hubo conexión.
  bool _sinConexion = false;
  int _cargaVigente = 0;

  // ── Lo que va camino al servidor ──

  /// Eventos nuevos que se ven mientras el servidor los confirma.
  final List<ChurchEvent> _creando = [];

  /// Versión provisional de los eventos que se están editando, por id.
  final Map<String, ChurchEvent> _editando = {};

  /// Eventos que se están eliminando: se ven plegados hasta confirmar.
  final Set<String> _borrando = {};

  // ── Lo confirmado en esta sesión ──
  // Sirve para que lo guardado en el teléfono antes del cambio no muestre
  // por un instante un evento ya eliminado ni esconda uno recién creado.

  final Set<String> _eliminados = {};
  final Set<String> _seriesEliminadas = {};
  final Map<String, ChurchEvent> _confirmados = {};

  int _secuencia = 0;

  @override
  void initState() {
    super.initState();
    final hoy = DateTime.now();
    _year = hoy.year;
    _month = hoy.month;
    PreferenciasEventos.I.addListener(_preferenciasCambiaron);
    PreferenciasEventos.I.cargar();
    _load();
    _loadAlerts();
    _loadChurches();
  }

  @override
  void dispose() {
    PreferenciasEventos.I.removeListener(_preferenciasCambiaron);
    super.dispose();
  }

  void _preferenciasCambiaron() {
    if (mounted) setState(() {});
  }

  // ── Datos ────────────────────────────────────────────────────────────────

  String get _ventana => '$_year-$_month';
  DateTime get _desde =>
      DateTime(_year, _month, 1).subtract(const Duration(days: 7));
  DateTime get _hasta =>
      DateTime(_year, _month + 1, 0).add(const Duration(days: 7));

  /// ¿Cae dentro de la ventana que se carga para el mes visible?
  bool _enVentana(ChurchEvent e) {
    final dia = DateTime(e.startsAt.year, e.startsAt.month, e.startsAt.day);
    return !dia.isBefore(_desde) && !dia.isAfter(_hasta);
  }

  /// Trae los eventos del mes visible. Primero lo guardado en el teléfono
  /// (si de este mes todavía no se ve nada) y luego lo del servidor, con el
  /// indicador de la esquina girando mientras tanto.
  ///
  /// Con [avisar] en falso (el refresco que sigue a un cambio ya confirmado)
  /// un fallo no molesta: lo que se ve ya está bien.
  Future<void> _load({bool avisar = true}) {
    final f = _cargar(avisar: avisar);
    _enCamino = f;
    f.whenComplete(() {
      if (identical(_enCamino, f)) _enCamino = null;
    }).ignore();
    return f;
  }

  Future<void> _cargar({required bool avisar}) async {
    final mia = ++_cargaVigente;
    final ventana = _ventana;
    if (_error != null && _ventanaDe != ventana) setState(() => _error = null);
    try {
      final lista = await Locator.events.list(
        from: _desde,
        to: _hasta,
        enCache: (guardada) {
          // Lo guardado no pisa lo que ya se ve de este mismo mes.
          if (!mounted || mia != _cargaVigente || _ventanaDe == ventana) {
            return;
          }
          setState(() {
            _events = _corregirMemoria(guardada);
            _ventanaDe = ventana;
            _fresco = false;
          });
        },
      );
      if (!mounted || mia != _cargaVigente) return;
      // Lo del servidor se muestra tal cual: lo que se sabe de esta sesión
      // solo corrige lo guardado en el teléfono, nunca esconde lo que el
      // servidor dice que existe.
      setState(() {
        _events = lista;
        _ventanaDe = ventana;
        _fresco = true;
        _sinConexion = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || mia != _cargaVigente) return;
      if (_ventanaDe == ventana) {
        // Hay algo a la vista: se queda, con un aviso discreto.
        if (Sincronia.esDeRed(e)) {
          setState(() => _sinConexion = true);
        } else if (avisar) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                'No se pudo actualizar el cronograma. ${Sincronia.motivoDe(e)}',
              ),
            ),
          );
        }
      } else {
        setState(() {
          _error = Sincronia.motivoDe(e);
          _sinConexion = Sincronia.esDeRed(e);
        });
      }
    }
  }

  /// Lo guardado en el teléfono puede ser de antes de un cambio confirmado
  /// en esta sesión: se le aplica lo que ya se sabe.
  List<ChurchEvent> _corregirMemoria(List<ChurchEvent> guardada) {
    final out = [
      for (final e in guardada)
        if (!_yaEliminado(e)) _confirmados[e.id] ?? e,
    ];
    for (final c in _confirmados.values) {
      if (_enVentana(c) && !out.any((e) => e.id == c.id)) out.add(c);
    }
    return out;
  }

  /// Se eliminó en esta sesión y el servidor lo confirmó.
  bool _yaEliminado(ChurchEvent e) =>
      _eliminados.contains(e.id) ||
      (e.seriesId != null && _seriesEliminadas.contains(e.seriesId));

  /// [a] sin los avisos de los eventos que cumplen [fuera].
  static EventAlerts _alertasSin(
    EventAlerts a,
    bool Function(ChurchEvent) fuera,
  ) {
    final items = [
      for (final it in a.items)
        if (!fuera(it.event)) it,
    ];
    if (items.length == a.items.length) return a;
    final quitados = a.items.length - items.length;
    return EventAlerts(
      count: a.count - quitados < 0 ? 0 : a.count - quitados,
      items: items,
    );
  }

  Future<void> _loadAlerts() async {
    // Solo vale la última: una respuesta vieja que llegue tarde no devuelve
    // el aviso de un evento que ya se eliminó.
    final mia = ++_alertasVigente;
    try {
      final a = await Locator.events.alerts(
        enCache: (guardada) {
          if (!mounted || mia != _alertasVigente || _alerts != null) return;
          setState(() => _alerts = _alertasSin(guardada, _yaEliminado));
          _avisarCuenta();
        },
      );
      if (!mounted || mia != _alertasVigente) return;
      setState(() => _alerts = a);
      _avisarCuenta();
    } catch (_) {
      // La bandeja es un extra: si falla, no estorba el cronograma.
    }
  }

  Future<void> _loadChurches() async {
    try {
      final lista = await Locator.churches.list(
        enCache: (guardada) {
          if (mounted && _churches.isEmpty) {
            setState(() => _churches = guardada);
          }
        },
      );
      if (mounted) setState(() => _churches = lista);
    } catch (_) {
      // Sin listado (o sin permiso) se trabaja con las iglesias asignadas.
    }
  }

  Future<void> _refresh() => Future.wait([_load(), _loadAlerts()]);

  /// Un cambio ya confirmado: la memoria del teléfono quedó vieja y los
  /// cruces los calcula el servidor. Se trae todo de nuevo sin tocar lo que
  /// se ve; el indicador sigue girando hasta que llega.
  void _refrescarTrasCambio() {
    if (!mounted) return;
    Sincronia.I
        .seguir(
          Future.wait([_load(avisar: false), _loadAlerts()]),
          silencioso: true,
        )
        .then((_) {}, onError: (Object _) {});
  }

  /// Número de eventos con cruce para la insignia de la pestaña, sin contar
  /// los que se están eliminando.
  void _avisarCuenta() {
    widget.onAlertsCount?.call(_alertasVisibles?.count ?? 0);
  }

  // ── Permisos ─────────────────────────────────────────────────────────────

  AdminAccount? get _account => Locator.authState.account;

  bool get _canGlobal =>
      _account?.hasGlobalPermission(GlobalPermission.MANAGE_GLOBAL_EVENTS) ??
      false;

  /// Iglesias donde este administrador puede programar eventos locales.
  List<IglesiaOpcion> get _gestionables {
    final a = _account;
    if (a == null) return const [];
    if (a.isRoot) {
      return [for (final c in _churches) (id: c.id, name: c.name)];
    }
    return [
      for (final asg in a.churchAssignments)
        if (asg.permissions.contains(ChurchPermission.MANAGE_EVENTS))
          (id: asg.churchId, name: asg.churchName ?? 'Iglesia'),
    ];
  }

  /// Todas las iglesias que conoce la app (organizadora de un global,
  /// encargados de otras iglesias).
  List<IglesiaOpcion> get _todas {
    if (_churches.isNotEmpty) {
      return [for (final c in _churches) (id: c.id, name: c.name)];
    }
    return _gestionables;
  }

  bool get _puedeCrear => _gestionables.isNotEmpty || _canGlobal;

  String? _nombreIglesia(String? id) {
    if (id == null) return null;
    for (final c in _todas) {
      if (c.id == id) return c.name;
    }
    return null;
  }

  // ── Acciones ─────────────────────────────────────────────────────────────

  Future<void> _openEditor({
    ChurchEvent? existing,
    EventoBorrador? borrador,
    List<ConflictsForDate>? cruces,
  }) async {
    // La hora habitual de los eventos nuevos sale de Ajustes.
    await PreferenciasEventos.I.cargar();
    if (!mounted) return;
    final gestionables = _gestionables;
    final activa = Locator.authState.activeChurchId;
    final porDefecto = gestionables.any((c) => c.id == activa)
        ? activa!
        : (gestionables.isNotEmpty ? gestionables.first.id : null);
    final guardado = await Navigator.of(context).push<EventoGuardado>(
      MaterialPageRoute(
        builder: (_) => EventEditScreen(
          existing: existing,
          churches: gestionables,
          allChurches: _todas,
          canGlobal: _canGlobal,
          defaultChurchId: porDefecto,
          defaultDay: _selectedDay,
          borrador: borrador,
          crucesIniciales: cruces,
        ),
      ),
    );
    if (guardado == null || !mounted) return;
    if (guardado.borrador.esNuevo) {
      _crear(guardado);
    } else {
      _editar(guardado);
    }
  }

  /// "Revisar" en el aviso de un guardado que falló: vuelve a abrir el
  /// formulario con lo escrito (y los cruces, si fue por eso).
  void _revisarBorrador(EventoBorrador b, List<ConflictsForDate>? cruces) {
    if (!mounted) return;
    _openEditor(existing: b.original, borrador: b, cruces: cruces);
  }

  /// Evento nuevo (o la primera fecha de una serie): se ve enseguida como
  /// pendiente y se reemplaza por lo que devuelva el servidor.
  void _crear(EventoGuardado g) {
    final b = g.borrador;
    final provisional = b.provisional(
      id: 'tmp-${++_secuencia}-${DateTime.now().microsecondsSinceEpoch}',
      churchName: _nombreIglesia(b.churchId),
    );
    List<ConflictsForDate>? cruces;
    optimista<CreatedEvents>(
      aplicar: () {
        cruces = null;
        if (!mounted) return;
        setState(() => _creando.add(provisional));
        _verEnCalendario(provisional);
      },
      tarea: () => b.crear(reconocer: g.reconocerCruces),
      confirmar: (out) {
        for (final e in out.events) {
          _confirmados[e.id] = e;
        }
        if (!mounted) return;
        setState(() {
          _creando.remove(provisional);
          if (_ventanaDe == _ventana) {
            _events = [
              ..._events,
              for (final e in out.events)
                if (_enVentana(e) && !_events.any((x) => x.id == e.id)) e,
            ];
          }
        });
        if (out.events.length > 1) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                'Se programaron ${out.events.length} fechas de "${b.title}".',
              ),
            ),
          );
        }
        _refrescarTrasCambio();
      },
      revertir: (e) {
        if (e is CruceAlGuardar) cruces = e.cruces;
        if (!mounted) return;
        setState(() => _creando.remove(provisional));
        // Crear no se repite solo (duplicaría). Si la respuesta se perdió en
        // el camino quizá sí quedó guardado: se mira la lista por si aparece.
        if (e is! CruceAlGuardar) _refrescarTrasCambio();
      },
      queFallo: 'No se pudo programar "${b.title}"',
      accion: 'Revisar',
      alAccion: () => _revisarBorrador(b, cruces),
    );
  }

  /// Cambios a un evento: se ven enseguida; si el servidor no los acepta,
  /// vuelve a verse como estaba.
  void _editar(EventoGuardado g) {
    final b = g.borrador;
    final original = b.original!;
    final provisional = b.provisional(
      id: original.id,
      churchName: _nombreIglesia(b.churchId),
    );
    List<ConflictsForDate>? cruces;
    optimista<ChurchEvent>(
      aplicar: () {
        cruces = null;
        if (!mounted) return;
        setState(() => _editando[original.id] = provisional);
        _verEnCalendario(provisional);
      },
      tarea: () => b.actualizar(reconocer: g.reconocerCruces),
      confirmar: (ev) {
        _confirmados[ev.id] = ev;
        if (!mounted) return;
        setState(() {
          _editando.remove(original.id);
          if (_events.any((x) => x.id == ev.id)) {
            _events = [for (final x in _events) x.id == ev.id ? ev : x];
          } else if (_ventanaDe == _ventana && _enVentana(ev)) {
            _events = [..._events, ev];
          }
        });
        _refrescarTrasCambio();
      },
      revertir: (e) {
        if (e is CruceAlGuardar) cruces = e.cruces;
        if (!mounted) return;
        setState(() => _editando.remove(original.id));
      },
      queFallo: 'No se pudieron guardar los cambios de "${b.title}"',
      accion: 'Revisar',
      alAccion: () => _revisarBorrador(b, cruces),
    );
  }

  Future<void> _delete(ChurchEvent e) async {
    final esSerie = e.seriesId != null;
    // null = cancelar, false = solo esta fecha, true = toda la serie.
    final todaLaSerie = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Eliminar "${e.title}"'),
        content: Text(
          esSerie
              ? '${_diaLargo(e.startsAt)} · ${_rango(e)}\n\n'
                    'Este evento hace parte de una serie que se repite '
                    '${e.seriesLabel ?? ''}. ¿Qué quieres eliminar?'
              : '${_diaLargo(e.startsAt)} · ${_rango(e)}\n\n'
                    'Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          if (esSerie) ...[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Solo esta fecha'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                'Toda la serie',
                style: TextStyle(color: GemPalette.danger),
              ),
            ),
          ] else
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'Eliminar',
                style: TextStyle(color: GemPalette.danger),
              ),
            ),
        ],
      ),
    );
    if (todaLaSerie == null || !mounted) return;
    // Mientras tanto pudo empezar otra acción sobre el mismo evento.
    if (_ocupado(e.id)) return;
    final serie = todaLaSerie ? e.seriesId : null;
    var marcados = <String>{};
    optimista<int>(
      aplicar: () {
        // Toda la serie: se pliegan todas las fechas que se ven.
        marcados = {
          e.id,
          if (serie != null)
            for (final x in _visibles)
              if (x.seriesId == serie) x.id,
        };
        if (!mounted) return;
        setState(() => _borrando.addAll(marcados));
        _avisarCuenta();
      },
      tarea: () async {
        if (serie == null) {
          try {
            return await Locator.events.delete(e.id);
          } on ApiException catch (err) {
            // Ya no estaba (404): es lo que se quería.
            if (err.statusCode == 404) return 0;
            rethrow;
          }
        }
        // El servidor encuentra la serie a partir de la fecha que se le
        // indica. Si esa fecha ya no existe (otro administrador la quitó, o
        // lo que se ve venía de la memoria del teléfono), el 404 no dice
        // nada del resto: se intenta desde las otras fechas que se ven.
        final fechas = [e.id, ...marcados.where((id) => id != e.id)];
        for (final id in fechas) {
          try {
            return await Locator.events.delete(id, wholeSeries: true);
          } on ApiException catch (err) {
            if (err.statusCode != 404) rethrow;
          }
        }
        // Ninguna de las fechas que se veían seguía en el servidor.
        return _ningunaFecha;
      },
      confirmar: (n) {
        // Todo lo marcado ya no existe: o lo acaba de eliminar el servidor
        // o respondió que no lo encontró. La serie solo se da por eliminada
        // si el servidor de verdad la eliminó; si no, sus otras fechas (de
        // otros meses, por ejemplo) se siguen mostrando.
        final serieEliminada = n == _ningunaFecha ? null : serie;
        _eliminados.addAll(marcados);
        if (serieEliminada != null) _seriesEliminadas.add(serieEliminada);
        for (final id in marcados) {
          _confirmados.remove(id);
        }
        bool quitado(ChurchEvent x) =>
            marcados.contains(x.id) ||
            (serieEliminada != null && x.seriesId == serieEliminada);
        if (!mounted) return;
        setState(() {
          _borrando.removeAll(marcados);
          _events = [
            for (final x in _events)
              if (!quitado(x)) x,
          ];
          final a = _alerts;
          if (a != null) _alerts = _alertasSin(a, quitado);
        });
        _avisarCuenta();
        if (n > 1) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('Se eliminaron $n fechas de "${e.title}".')),
          );
        } else if (n == _ningunaFecha) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text('Esas fechas de "${e.title}" ya se habían eliminado.'),
            ),
          );
        }
        _refrescarTrasCambio();
      },
      revertir: (_) {
        // Nunca salió de la lista: vuelve a desplegarse en su lugar.
        if (!mounted) return;
        setState(() => _borrando.removeAll(marcados));
        _avisarCuenta();
      },
      queFallo: todaLaSerie
          ? 'No se pudo eliminar la serie "${e.title}"'
          : 'No se pudo eliminar "${e.title}"',
    );
  }

  /// Resultado de eliminar toda una serie cuando ninguna de las fechas que
  /// se veían seguía en el servidor.
  static const _ningunaFecha = -1;

  /// ¿Hay algo en camino para este evento? Entonces no se puede editar ni
  /// eliminar todavía (se evitan dos pedidos encontrados).
  bool _ocupado(String id) =>
      _trayendo == id ||
      _editando.containsKey(id) ||
      _borrando.contains(id) ||
      _creando.any((p) => p.id == id);

  /// Editar un evento de la lista. Si lo que se ve salió de la memoria del
  /// teléfono y el servidor todavía no ha respondido, primero se espera la
  /// versión del servidor (con la tarjeta avisándolo): el formulario se
  /// llena con lo que se ve, y partir de un dato viejo podría deshacer lo
  /// que otro administrador cambió después.
  Future<void> _editarEvento(ChurchEvent e) async {
    if (_fresco) {
      await _openEditor(existing: e);
      return;
    }
    final ventana = _ventana;
    setState(() => _trayendo = e.id);
    try {
      await (_enCamino ?? _load(avisar: false));
      // Si mientras tanto empezó otra carga de este mes, la que vale es esa.
      while (mounted && !_fresco && _ventana == ventana) {
        final otra = _enCamino;
        if (otra == null) break;
        await otra;
      }
    } finally {
      if (mounted && _trayendo == e.id) setState(() => _trayendo = null);
    }
    // Si se fue a otro mes, ya no quiere editar esto.
    if (!mounted || _ventana != ventana) return;
    final avisos = ScaffoldMessenger.maybeOf(context);
    void avisar(String texto) =>
        avisos?.showSnackBar(SnackBar(content: Text(texto)));
    if (!_fresco) {
      avisar(
        'No se pudo traer la versión más reciente de "${e.title}". '
        'Revisa la conexión e intenta de nuevo.',
      );
      return;
    }
    ChurchEvent? actual;
    for (final x in _events) {
      if (x.id == e.id) actual = x;
    }
    if (actual == null) {
      avisar('"${e.title}" ya no está en este mes: alguien lo movió o lo eliminó.');
      return;
    }
    if (!actual.editable) {
      avisar('Ya no tienes permiso para editar "${actual.title}".');
      return;
    }
    // Mientras se esperaba pudo empezar otra acción sobre el mismo evento.
    if (_ocupado(actual.id)) return;
    await _openEditor(existing: actual);
  }

  void _irA(int delta) {
    final d = DateTime(_year, _month + delta, 1);
    setState(() {
      _year = d.year;
      _month = d.month;
      _selectedDay = null;
    });
    _load();
  }

  void _irAHoy() {
    final hoy = DateTime.now();
    final cambiaMes = hoy.year != _year || hoy.month != _month;
    setState(() {
      _year = hoy.year;
      _month = hoy.month;
      _selectedDay = DateTime(hoy.year, hoy.month, hoy.day);
    });
    if (cambiaMes) _load();
  }

  void _verEnCalendario(ChurchEvent e) {
    final cambiaMes = e.startsAt.year != _year || e.startsAt.month != _month;
    setState(() {
      _year = e.startsAt.year;
      _month = e.startsAt.month;
      _selectedDay = DateTime(
        e.startsAt.year,
        e.startsAt.month,
        e.startsAt.day,
      );
      _alertasAbiertas = false;
      // Que el filtro no esconda justo lo que se quiere ver.
      if (_alcance != null && _alcance != e.scope) _alcance = null;
    });
    if (cambiaMes) _load();
  }

  // ── Derivados ────────────────────────────────────────────────────────────

  /// Lo que se ve del mes: lo del servidor con lo que está en camino encima.
  /// Lo eliminado ya salió de [_events] al confirmarse (y de lo guardado en
  /// el teléfono, en [_corregirMemoria]); aquí no se filtra para que una
  /// lista nueva del servidor siempre se vea completa.
  List<ChurchEvent> get _visibles {
    final base = _ventanaDe == _ventana ? _events : const <ChurchEvent>[];
    final out = <ChurchEvent>[
      for (final e in base) _editando[e.id] ?? e,
    ];
    // Un evento editado que se movió a este mes, y los nuevos.
    for (final p in [..._editando.values, ..._creando]) {
      if (_enVentana(p) && !out.any((e) => e.id == p.id)) out.add(p);
    }
    return out;
  }

  /// Los avisos sin los de eventos que se están eliminando. Los ya
  /// eliminados salen de [_alerts] al confirmarse.
  EventAlerts? get _alertasVisibles {
    final a = _alerts;
    if (a == null || _borrando.isEmpty) return a;
    return _alertasSin(a, (e) => _borrando.contains(e.id));
  }

  Set<String> _conCruce(EventAlerts? alerts) => {
    for (final it in alerts?.items ?? const <EventAlertItem>[]) it.event.id,
  };

  List<ChurchEvent> _filtrados(List<ChurchEvent> visibles) => _alcance == null
      ? visibles
      : visibles.where((e) => e.scope == _alcance).toList();

  List<ChurchEvent> _agenda(List<ChurchEvent> filtrados) {
    final ordenados = [...filtrados]
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    final sel = _selectedDay;
    if (sel != null) {
      return ordenados.where((e) => _mismoDia(e.startsAt, sel)).toList();
    }
    final hoy = DateTime.now();
    final inicioHoy = DateTime(hoy.year, hoy.month, hoy.day);
    return ordenados
        .where((e) => !e.startsAt.isBefore(inicioHoy))
        .take(15)
        .toList();
  }

  static bool _mismoDia(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _capitalizar(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String _diaLargo(DateTime d) =>
      _capitalizar(DateFormat("EEEE d 'de' MMMM", 'es').format(d));

  static String _hora(DateTime d) => DateFormat.jm('es').format(d);

  static String _rango(ChurchEvent e) => _mismoDia(e.startsAt, e.endsAt)
      ? '${_hora(e.startsAt)} – ${_hora(e.endsAt)}'
      : '${_hora(e.startsAt)} – ${DateFormat("d MMM", 'es').format(e.endsAt)} ${_hora(e.endsAt)}';

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final visibles = _visibles;
    final filtrados = _filtrados(visibles);
    final agenda = _agenda(filtrados);
    final alerts = _alertasVisibles;
    final conCruce = _conCruce(alerts);
    final mesCargado = _ventanaDe == _ventana;

    return Stack(
      children: [
        Column(
          children: [
            const GemSectionHeader(
              eyebrow: 'Cronograma',
              title: 'Eventos',
              subtitle:
                  'Cultos, reuniones y actividades. La app avisa si dos se cruzan.',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    GemPill(
                      label: 'Todos',
                      selected: _alcance == null,
                      onTap: () => setState(() => _alcance = null),
                    ),
                    const SizedBox(width: 8),
                    GemPill(
                      label: 'Toda la Asociación',
                      selected: _alcance == EventScope.GLOBAL,
                      onTap: () => setState(() => _alcance = EventScope.GLOBAL),
                    ),
                    const SizedBox(width: 8),
                    GemPill(
                      label: 'Solo iglesias',
                      selected: _alcance == EventScope.LOCAL,
                      onTap: () => setState(() => _alcance = EventScope.LOCAL),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                  children: [
                    if (_sinConexion && mesCargado) ...[
                      const AvisoSinConexion(),
                      const SizedBox(height: 6),
                    ],
                    if (alerts != null && alerts.count > 0) ...[
                      _AlertsBanner(
                        alerts: alerts,
                        abierto: _alertasAbiertas,
                        onToggle: () => setState(
                          () => _alertasAbiertas = !_alertasAbiertas,
                        ),
                        onVer: _verEnCalendario,
                        diaLargo: _diaLargo,
                        rango: _rango,
                      ),
                      const SizedBox(height: 10),
                    ],
                    _MonthGrid(
                      year: _year,
                      month: _month,
                      events: [
                        for (final e in filtrados)
                          if (!_borrando.contains(e.id)) e,
                      ],
                      selectedDay: _selectedDay,
                      conflictIds: conCruce,
                      semanaEnLunes: PreferenciasEventos.I.semanaEnLunes,
                      onPrev: () => _irA(-1),
                      onNext: () => _irA(1),
                      onToday: _irAHoy,
                      onSelect: (d) => setState(
                        () => _selectedDay =
                            (_selectedDay != null &&
                                _mismoDia(_selectedDay!, d))
                            ? null
                            : d,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _selectedDay == null
                                ? 'Próximos eventos'
                                : _diaLargo(_selectedDay!),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (_selectedDay != null)
                          TextButton(
                            onPressed: () =>
                                setState(() => _selectedDay = null),
                            child: const Text('Ver próximos'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (agenda.isEmpty && !mesCargado && _error != null)
                      _ErrorDelMes(
                        mensaje: _error!,
                        sinConexion: _sinConexion,
                        onReintentar: _load,
                      )
                    else if (agenda.isEmpty && !mesCargado)
                      // La primera vez que se abre este mes: la silueta de
                      // la lista, no una rueda.
                      const SizedBox(
                        height: 3 * 72 + 24,
                        child: Esqueleto(filas: 3, conAvatar: false),
                      )
                    else if (agenda.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Text(
                          _selectedDay != null
                              ? 'No hay eventos ese día.'
                              : 'No hay eventos próximos.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            height: 1.5,
                          ),
                        ),
                      )
                    else
                      ..._agendaPorDia(agenda, conCruce),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_puedeCrear)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              heroTag: 'fab-eventos',
              backgroundColor: GemPalette.emerald,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Nuevo evento'),
              onPressed: () => _openEditor(),
            ),
          ),
      ],
    );
  }

  List<Widget> _agendaPorDia(List<ChurchEvent> agenda, Set<String> conCruce) {
    final out = <Widget>[];
    DateTime? dia;
    var hayTarjetas = false;
    for (final e in agenda) {
      final borrando = _borrando.contains(e.id);
      // Un día cuyo único evento se está eliminando pierde su título.
      if (_selectedDay == null &&
          !borrando &&
          (dia == null || !_mismoDia(dia, e.startsAt))) {
        dia = e.startsAt;
        out.add(
          Padding(
            key: ValueKey('dia-${e.startsAt.year}-${e.startsAt.month}-${e.startsAt.day}'),
            padding: EdgeInsets.only(top: hayTarjetas ? 12 : 0, bottom: 6),
            child: Text(
              _diaLargo(dia).toUpperCase(),
              style: TextStyle(
                color: GemPalette.textMuted,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ),
        );
      }
      final creando = _creando.contains(e);
      final pendiente = creando || _editando.containsKey(e.id);
      final libre = e.editable && !_ocupado(e.id);
      Widget tarjeta = MarcaPendiente(
        pendiente: pendiente,
        borrando: borrando,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _EventCard(
            item: e,
            conCruce: conCruce.contains(e.id),
            rango: _rango(e),
            pendiente: pendiente,
            trayendo: _trayendo == e.id,
            onEdit: libre ? () => _editarEvento(e) : null,
            onDelete: libre ? () => _delete(e) : null,
          ),
        ),
      );
      if (creando) tarjeta = AparecerSuave(child: tarjeta);
      out.add(KeyedSubtree(key: ValueKey('evento-${e.id}'), child: tarjeta));
      if (!borrando) hayTarjetas = true;
    }
    return out;
  }
}

/// El mes no se pudo cargar y no hay nada guardado que mostrar.
class _ErrorDelMes extends StatelessWidget {
  const _ErrorDelMes({
    required this.mensaje,
    required this.sinConexion,
    required this.onReintentar,
  });

  final String mensaje;
  final bool sinConexion;
  final VoidCallback onReintentar;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          Icon(
            sinConexion ? Icons.cloud_off_rounded : Icons.error_outline,
            size: 36,
            color: GemPalette.textMuted,
          ),
          const SizedBox(height: 8),
          Text(
            'No se pudieron cargar los eventos de este mes. $mensaje',
            textAlign: TextAlign.center,
            style: TextStyle(color: GemPalette.textMuted, height: 1.5),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onReintentar,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }
}

// ── Bandeja de avisos ───────────────────────────────────────────────────────

class _AlertsBanner extends StatelessWidget {
  final EventAlerts alerts;
  final bool abierto;
  final VoidCallback onToggle;
  final ValueChanged<ChurchEvent> onVer;
  final String Function(DateTime) diaLargo;
  final String Function(ChurchEvent) rango;

  const _AlertsBanner({
    required this.alerts,
    required this.abierto,
    required this.onToggle,
    required this.onVer,
    required this.diaLargo,
    required this.rango,
  });

  @override
  Widget build(BuildContext context) {
    final n = alerts.count;
    return Container(
      decoration: BoxDecoration(
        color: GemPalette.ruby.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: GemPalette.ruby.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: GemPalette.ruby),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      n == 1
                          ? 'Hay 1 evento con cruce de horario'
                          : 'Hay $n eventos con cruce de horario',
                      style: TextStyle(
                        color: GemPalette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    abierto ? Icons.expand_less : Icons.expand_more,
                    color: GemPalette.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (abierto)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final it in alerts.items) ...[
                    Divider(height: 14, color: GemPalette.borderSoft),
                    Text(
                      it.event.title,
                      style: TextStyle(
                        color: GemPalette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${diaLargo(it.event.startsAt)} · ${rango(it.event)}'
                      '${it.event.churchName != null ? ' · ${it.event.churchName}' : ' · Toda la Asociación'}',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        fontSize: 12.5,
                      ),
                    ),
                    for (final c in it.conflicts)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          '•  ${c.describir()}',
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => onVer(it.event),
                        child: const Text('Ver en el calendario'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── Cuadrícula del mes ─────────────────────────────────────────────────────

class _MonthGrid extends StatelessWidget {
  final int year;
  final int month;
  final List<ChurchEvent> events;
  final DateTime? selectedDay;
  final Set<String> conflictIds;
  final bool semanaEnLunes;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;
  final ValueChanged<DateTime> onSelect;

  const _MonthGrid({
    required this.year,
    required this.month,
    required this.events,
    required this.selectedDay,
    required this.conflictIds,
    required this.semanaEnLunes,
    required this.onPrev,
    required this.onNext,
    required this.onToday,
    required this.onSelect,
  });

  static const _inicialesDomingo = ['D', 'L', 'M', 'M', 'J', 'V', 'S'];
  static const _inicialesLunes = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

  @override
  Widget build(BuildContext context) {
    final hoy = DateTime.now();
    final primero = DateTime(year, month, 1);
    final diasDelMes = DateTime(year, month + 1, 0).day;
    // DateTime.weekday: lunes=1 … domingo=7. La semana empieza en domingo
    // o en lunes, según Ajustes.
    final huecos = semanaEnLunes ? primero.weekday - 1 : primero.weekday % 7;
    final iniciales = semanaEnLunes ? _inicialesLunes : _inicialesDomingo;

    final porDia = <int, List<ChurchEvent>>{};
    for (final e in events) {
      if (e.startsAt.year == year && e.startsAt.month == month) {
        porDia.putIfAbsent(e.startsAt.day, () => []).add(e);
      }
    }

    final titulo = DateFormat('MMMM yyyy', 'es').format(primero);

    return GemCard(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: onPrev,
                icon: const Icon(Icons.chevron_left),
                tooltip: 'Mes anterior',
              ),
              Expanded(
                child: Text(
                  titulo[0].toUpperCase() + titulo.substring(1),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: GemPalette.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right),
                tooltip: 'Mes siguiente',
              ),
              TextButton(onPressed: onToday, child: const Text('Hoy')),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (final i in iniciales)
                Expanded(
                  child: Text(
                    i,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: GemPalette.textMuted,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 2,
            crossAxisSpacing: 2,
            childAspectRatio: 0.95,
            children: [
              for (var i = 0; i < huecos; i++) const SizedBox.shrink(),
              for (var d = 1; d <= diasDelMes; d++)
                _DayCell(
                  day: d,
                  events: porDia[d] ?? const [],
                  esHoy: hoy.year == year && hoy.month == month && hoy.day == d,
                  seleccionado:
                      selectedDay != null &&
                      selectedDay!.year == year &&
                      selectedDay!.month == month &&
                      selectedDay!.day == d,
                  conflictIds: conflictIds,
                  onTap: () => onSelect(DateTime(year, month, d)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            alignment: WrapAlignment.center,
            children: [
              _Leyenda(color: GemPalette.emerald, label: 'Toda la Asociación'),
              _Leyenda(color: GemPalette.sapphire, label: 'De una iglesia'),
              _Leyenda(color: GemPalette.ruby, label: 'Con cruce'),
            ],
          ),
        ],
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  final int day;
  final List<ChurchEvent> events;
  final bool esHoy;
  final bool seleccionado;
  final Set<String> conflictIds;
  final VoidCallback onTap;

  const _DayCell({
    required this.day,
    required this.events,
    required this.esHoy,
    required this.seleccionado,
    required this.conflictIds,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final puntos = <Color>[];
    for (final e in events.take(3)) {
      puntos.add(
        conflictIds.contains(e.id)
            ? GemPalette.ruby
            : e.isGlobal
            ? GemPalette.emerald
            : GemPalette.sapphire,
      );
    }
    final n = events.length;
    return Semantics(
      button: true,
      label: '$day: $n ${n == 1 ? 'evento' : 'eventos'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: seleccionado
                ? GemPalette.sapphire.withValues(alpha: 0.35)
                : n > 0
                ? GemPalette.chip
                : null,
            border: esHoy
                ? Border.all(color: GemPalette.emerald, width: 1.5)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$day',
                style: TextStyle(
                  color: GemPalette.textPrimary,
                  fontSize: 13.5,
                  fontWeight: esHoy || seleccionado
                      ? FontWeight.w800
                      : FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final c in puntos)
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Leyenda extends StatelessWidget {
  final Color color;
  final String label;
  const _Leyenda({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(color: GemPalette.textMuted, fontSize: 11),
        ),
      ],
    );
  }
}

// ── Tarjeta de evento ──────────────────────────────────────────────────────

class _EventCard extends StatelessWidget {
  final ChurchEvent item;
  final bool conCruce;
  final String rango;

  /// Todavía no lo confirma el servidor.
  final bool pendiente;

  /// Se espera la versión del servidor para abrir el formulario.
  final bool trayendo;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _EventCard({
    required this.item,
    required this.conCruce,
    required this.rango,
    required this.pendiente,
    required this.trayendo,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final color = item.isGlobal ? GemPalette.emerald : GemPalette.sapphire;
    final quien = item.isGlobal
        ? 'Toda la Asociación${item.churchName != null ? ' · organiza ${item.churchName}' : ''}'
        : (item.churchName ?? 'Iglesia');
    return GemCard(
      padding: EdgeInsets.zero,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    rango,
                    style: TextStyle(
                      color: GemPalette.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                GemBadge(label: item.typeLabel, color: color),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              item.title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              quien,
              style: TextStyle(
                color: GemPalette.textMuted,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
            if (item.seriesLabel != null)
              Text(
                'Se repite ${item.seriesLabel}',
                style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
              ),
            if (item.location != null && item.location!.isNotEmpty)
              Text(
                'Lugar: ${item.location}',
                style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
              ),
            if (item.directors.isNotEmpty)
              Text(
                '${item.directors.length == 1 ? 'Encargado' : 'Encargados'}: '
                '${item.directors.map((d) => d.displayName).join(', ')}',
                style: TextStyle(
                  color: GemPalette.textMuted,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            if (conCruce)
              Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Este evento se cruza con otro. Revisa los avisos.',
                  style: TextStyle(
                    color: GemPalette.ruby,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
              ),
            if (pendiente)
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: GemPalette.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Guardando…',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              )
            else if (onEdit != null || onDelete != null || trayendo)
              // Wrap y no Row: con la letra grande (Ajustes) en un teléfono
              // angosto los dos botones no caben en una línea.
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  TextButton.icon(
                    // Mientras llega la versión del servidor, el botón lo
                    // dice en su lugar (sin abrir un formulario viejo).
                    icon: trayendo
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.edit_outlined, size: 16),
                    label: Text(trayendo ? 'Abriendo…' : 'Editar'),
                    onPressed: onEdit,
                  ),
                  TextButton.icon(
                    icon: Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: GemPalette.danger,
                    ),
                    label: Text(
                      'Eliminar',
                      style: TextStyle(color: GemPalette.danger),
                    ),
                    onPressed: onDelete,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
