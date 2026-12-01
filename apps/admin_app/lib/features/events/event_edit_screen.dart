import 'dart:async';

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
import '../../core/widgets/theme_toggle.dart';
import 'evento_borrador.dart';
import 'preferencias_eventos.dart';

/// Iglesia sobre la que se puede programar (id y nombre).
typedef IglesiaOpcion = ({String id, String name});

/// Formulario de evento. Crea (si `existing` es null) o edita.
///
/// Las fechas y horas se eligen con los selectores del sistema; la
/// repetición se explica con la frase resultante ("todos los jueves",
/// "el primer sábado de cada mes"); y mientras se llena, la app revisa por
/// detrás si se cruza con otros eventos y lo dice en lenguaje llano.
///
/// Al guardar no espera al servidor: se cierra con un [EventoGuardado] y el
/// cronograma muestra el evento como pendiente mientras se confirma. Lo único
/// que sí se espera es la revisión de cruces, porque la persona tiene que
/// verlos antes de decidir.
class EventEditScreen extends StatefulWidget {
  final ChurchEvent? existing;

  /// Iglesias donde quien edita puede programar eventos locales.
  final List<IglesiaOpcion> churches;

  /// Todas las iglesias (organizadora de un global y encargados).
  final List<IglesiaOpcion> allChurches;
  final bool canGlobal;
  final String? defaultChurchId;
  final DateTime? defaultDay;

  /// Lo que se había escrito, cuando el servidor rechazó un guardado y la
  /// persona tocó "Revisar". Tiene prioridad sobre [existing].
  final EventoBorrador? borrador;

  /// Cruces que encontró el servidor al guardar: se muestran al abrir.
  final List<ConflictsForDate>? crucesIniciales;

  const EventEditScreen({
    super.key,
    required this.existing,
    required this.churches,
    required this.allChurches,
    required this.canGlobal,
    required this.defaultChurchId,
    required this.defaultDay,
    this.borrador,
    this.crucesIniciales,
  });

  @override
  State<EventEditScreen> createState() => _EventEditScreenState();
}

class _EventEditScreenState extends State<EventEditScreen> {
  /// Ya se escribió algo: "atrás" pregunta antes de descartar.
  bool _tocado = false;

  void _vigilarCambios() {
    for (final c in [_title, _location, _description]) {
      c.addListener(() {
        if (!_tocado && mounted) setState(() => _tocado = true);
      });
    }
  }

  late final TextEditingController _title;
  late final TextEditingController _location;
  late final TextEditingController _description;

  late EventType _type;

  /// Nombre del tipo propio cuando [_type] es OTRO ("Vigilia"…), o null.
  String? _customType;

  /// Tipos creados por ustedes para el alcance actual. Se cargan al abrir el
  /// formulario (primero lo guardado en el teléfono) para que la hoja de
  /// tipos abra al instante.
  final ValueNotifier<List<EventCustomType>> _tipos = ValueNotifier(const []);
  String? _tiposDe;
  int _tiposPedido = 0;
  late EventScope _scope;
  String? _churchId;

  late DateTime _fecha; // solo día
  late TimeOfDay _inicio;
  late TimeOfDay _fin;
  bool _otroDia = false;
  DateTime? _fechaFin;

  String? _repeat; // null | 'WEEKLY' | 'MONTHLY_BY_WEEKDAY'
  DateTime? _until;

  /// Encargados elegidos, por id.
  final Map<String, EventDirectorRef> _encargados = {};

  /// Esperando la revisión de cruces al tocar Guardar.
  bool _guardando = false;
  bool _revisando = false;
  String? _error;

  /// Última revisión de cruces (automática o pedida) y el reloj que la
  /// lanza un momento después de cada cambio de fecha, hora o iglesia.
  _Revision? _revision;
  Timer? _relojRevision;

  /// Una revisión sin cruces sirve para guardar sin volver a preguntar
  /// durante este rato; el servidor igual vuelve a mirar al guardar.
  static const _vigencia = Duration(minutes: 2);

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    final b = widget.borrador;
    _title = TextEditingController(text: b?.title ?? ex?.title ?? '');
    _location = TextEditingController(text: b != null ? (b.location ?? '') : (ex?.location ?? ''));
    _description = TextEditingController(text: b != null ? (b.description ?? '') : (ex?.description ?? ''));
    _vigilarCambios();

    if (b != null) {
      // Vuelve lo que se había escrito, tal cual.
      _tocado = true;
      _type = b.type;
      _customType = b.type == EventType.OTRO ? b.customTypeName : null;
      _scope = b.scope;
      _churchId = b.churchId;
      _ponerFechas(b.startsAt, b.endsAt);
      _repeat = b.repeat;
      _until = b.until;
      for (final d in b.directors) {
        _encargados[d.id] = d;
      }
    } else {
      _type = ex?.type ?? EventType.CULTO;
      _customType = ex?.type == EventType.OTRO ? ex?.customTypeName : null;
      _scope =
          ex?.scope ??
          (widget.churches.isEmpty && widget.canGlobal
              ? EventScope.GLOBAL
              : EventScope.LOCAL);
      _churchId = ex != null ? ex.churchId : widget.defaultChurchId;

      if (ex != null) {
        _ponerFechas(ex.startsAt, ex.endsAt);
        for (final d in ex.directors) {
          _encargados[d.id] = d;
        }
      } else {
        // La hora y la duración habituales se eligen en Ajustes.
        final pref = PreferenciasEventos.I;
        final base = widget.defaultDay ?? DateTime.now();
        _fecha = DateTime(base.year, base.month, base.day);
        _inicio = pref.horaInicio;
        final fin = pref.finPara(_inicio);
        _fin = fin.fin;
        if (fin.otroDia) {
          _otroDia = true;
          _fechaFin = _fecha.add(const Duration(days: 1));
        }
      }
    }

    _cargarTipos();
    final cruces = widget.crucesIniciales;
    if (cruces != null && cruces.isNotEmpty) {
      // El servidor ya dijo con qué se cruza: se muestra al abrir.
      _revision = _Revision(_claveRevision, cruces: cruces);
      WidgetsBinding.instance.addPostFrameCallback((_) => _avisarCrucesIniciales(cruces));
    } else {
      _programarRevision();
    }
  }

  void _ponerFechas(DateTime inicio, DateTime fin) {
    _fecha = DateTime(inicio.year, inicio.month, inicio.day);
    _inicio = TimeOfDay.fromDateTime(inicio);
    _fin = TimeOfDay.fromDateTime(fin);
    final finDia = DateTime(fin.year, fin.month, fin.day);
    _otroDia = finDia != _fecha;
    _fechaFin = _otroDia ? finDia : null;
  }

  @override
  void dispose() {
    _relojRevision?.cancel();
    _title.dispose();
    _location.dispose();
    _description.dispose();
    _tipos.dispose();
    super.dispose();
  }

  /// Un cambio en el formulario: lo marca como tocado (para preguntar antes
  /// de descartar) y, si cambió el cuándo o el dónde, vuelve a revisar los
  /// cruces por detrás.
  void _cambio(VoidCallback f) {
    setState(() {
      f();
      _tocado = true;
    });
    _cargarTipos();
    _programarRevision();
  }

  // ── Tipo ─────────────────────────────────────────────────────────────────

  /// Tipos propios del alcance actual: primero los guardados en el teléfono
  /// y luego los del servidor. Solo vuelve a pedirlos si cambió la iglesia o
  /// el alcance, o si la última vez el servidor no respondió.
  void _cargarTipos() {
    final churchId = _scope == EventScope.LOCAL ? _churchId : null;
    final clave = churchId ?? '';
    if (_tiposDe == clave) return;
    _tiposDe = clave;
    final mio = ++_tiposPedido;
    void poner(List<EventCustomType> lista) {
      if (!mounted || _tiposDe != clave) return;
      _tipos.value = [
        for (final t in lista)
          if (!MemoriaEventos.tiposQuitados.contains(t.id)) t,
      ];
    }

    Locator.events
        .types(churchId: churchId, enCache: poner)
        .then(
          poner,
          onError: (Object _) {
            // Sin respuesta quedan los de siempre y lo que ya se conocía. Se
            // olvida la clave para que abrir la hoja (o el siguiente cambio)
            // vuelva a preguntar: un fallo pasajero no deja la lista sin los
            // tipos propios el resto del rato.
            if (mio == _tiposPedido && _tiposDe == clave) _tiposDe = null;
          },
        );
  }

  /// Quita un tipo de la lista al instante. Si el servidor no lo acepta,
  /// vuelve a su lugar.
  void _quitarTipo(EventCustomType c) {
    var indice = -1;
    optimista<void>(
      aplicar: () {
        MemoriaEventos.tiposQuitados.add(c.id);
        if (!mounted) return;
        final l = [..._tipos.value];
        indice = l.indexWhere((t) => t.id == c.id);
        if (indice >= 0) l.removeAt(indice);
        _tipos.value = l;
      },
      tarea: () async {
        try {
          await Locator.events.deleteType(c.id);
        } on ApiException catch (e) {
          // Ya no estaba (404): es lo que se quería.
          if (e.statusCode != 404) rethrow;
        }
      },
      revertir: (_) {
        MemoriaEventos.tiposQuitados.remove(c.id);
        if (!mounted) return;
        final l = [..._tipos.value];
        if (!l.any((t) => t.id == c.id)) {
          l.insert(indice < 0 ? l.length : indice.clamp(0, l.length), c);
        }
        _tipos.value = l;
      },
      queFallo: 'No se pudo quitar "${c.name}"',
    );
  }

  /// Hoja para elegir el tipo: los de siempre, los que han creado (de toda la
  /// Asociación y de la iglesia del evento) y la opción de crear uno nuevo,
  /// que queda en la lista para los próximos eventos.
  Future<void> _elegirTipo() async {
    _cargarTipos();
    final elegido = await showModalBottomSheet<(EventType, String?)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => ValueListenableBuilder<List<EventCustomType>>(
        valueListenable: _tipos,
        builder: (ctx, tiposPropios, _) {
          Widget opcion(String label, (EventType, String?) valor) {
            final marcado = valor.$1 == _type && valor.$2 == _customType;
            return ListTile(
              title: Text(label),
              trailing: marcado
                  ? Icon(Icons.check, color: GemPalette.emerald)
                  : null,
              onTap: () => Navigator.pop(ctx, valor),
            );
          }

          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.8,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Tipo de evento',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                ),
                for (final t in EventType.values.where(
                  (t) => t != EventType.OTRO,
                ))
                  opcion(eventTypeLabel(t), (t, null)),
                if (tiposPropios.isNotEmpty) ...[
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                    child: Text(
                      'Creados por ustedes',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final c in tiposPropios)
                    ListTile(
                      key: ValueKey('tipo-${c.id}'),
                      title: Text(c.name),
                      onTap: () => Navigator.pop(ctx, (EventType.OTRO, c.name)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_type == EventType.OTRO && _customType == c.name)
                            Icon(Icons.check, color: GemPalette.emerald),
                          if (c.removable)
                            IconButton(
                              tooltip: 'Quitar "${c.name}" de la lista',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                final ok = await _confirmarQuitarTipo(ctx, c);
                                if (ok) _quitarTipo(c);
                              },
                            ),
                        ],
                      ),
                    ),
                ],
                const Divider(),
                opcion(eventTypeLabel(EventType.OTRO), (EventType.OTRO, null)),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Crear un tipo nuevo…'),
                  subtitle: Text(
                    _scope == EventScope.LOCAL
                        ? 'Queda en la lista de esta iglesia'
                        : 'Queda en la lista de toda la Asociación',
                  ),
                  onTap: () async {
                    final nombre = await _pedirNombreTipo(ctx);
                    if (nombre != null && ctx.mounted) {
                      Navigator.pop(ctx, (EventType.OTRO, nombre));
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
    if (elegido == null || !mounted) return;
    _cambio(() {
      _type = elegido.$1;
      _customType = elegido.$2;
      // Sugerencia, no imposición: un culto unido o una asamblea suelen ser
      // de toda la Asociación.
      if (!_isEditing &&
          widget.canGlobal &&
          tiposNormalmenteGlobales.contains(_type)) {
        _scope = EventScope.GLOBAL;
      }
    });
  }

  Future<bool> _confirmarQuitarTipo(BuildContext ctx, EventCustomType c) async {
    final r = await showDialog<bool>(
      context: ctx,
      builder: (d) => AlertDialog(
        title: Text('¿Quitar "${c.name}"?'),
        content: const Text(
          'Deja de aparecer en la lista. Los eventos que ya lo usan no cambian.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<String?> _pedirNombreTipo(BuildContext ctx) async {
    final ctrl = TextEditingController();
    String? error;
    final r = await showDialog<String>(
      context: ctx,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) {
          void aceptar() {
            final nombre = ctrl.text.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (nombre.length < 2) {
              setLocal(() => error = 'Escribe al menos dos letras.');
              return;
            }
            // Como lo guarda el servidor: con mayúscula inicial.
            Navigator.pop(d, nombre[0].toUpperCase() + nombre.substring(1));
          }

          return AlertDialog(
            title: const Text('Tipo nuevo'),
            content: TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 40,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'Ej. Vigilia, Campamento',
                errorText: error,
              ),
              onSubmitted: (_) => aceptar(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d),
                child: const Text('Cancelar'),
              ),
              TextButton(
                onPressed: aceptar,
                child: const Text('Usar este tipo'),
              ),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    return r;
  }

  // ── Fechas ───────────────────────────────────────────────────────────────

  DateTime get _startsAt => DateTime(
    _fecha.year,
    _fecha.month,
    _fecha.day,
    _inicio.hour,
    _inicio.minute,
  );

  DateTime get _endsAt {
    final d = (_otroDia && _fechaFin != null) ? _fechaFin! : _fecha;
    return DateTime(d.year, d.month, d.day, _fin.hour, _fin.minute);
  }

  String get _fraseSemanal => fraseSemanal(_fecha);

  /// "el primer jueves de cada mes", a partir de la fecha elegida.
  String get _fraseMensual => fraseMensual(_fecha);

  static String _diaCorto(DateTime d) =>
      DateFormat("EEE d 'de' MMM yyyy", 'es').format(d);

  static String _diaLargo(DateTime d) {
    final s = DateFormat("EEEE d 'de' MMMM", 'es').format(d);
    return s[0].toUpperCase() + s.substring(1);
  }

  static String _hora(DateTime d) => DateFormat.jm('es').format(d);

  ThemeData _temaSelector(BuildContext c) => Theme.of(c).copyWith(
    colorScheme: Theme.of(c).colorScheme.copyWith(
      primary: GemPalette.sapphire,
      onPrimary: Colors.white,
    ),
  );

  Future<DateTime?> _pickDate(DateTime inicial, {DateTime? minimo}) {
    final hoy = DateTime.now();
    final primero = minimo ?? DateTime(hoy.year - 1, 1, 1);
    return showDatePicker(
      context: context,
      initialDate: inicial.isBefore(primero) ? primero : inicial,
      firstDate: primero,
      lastDate: DateTime(hoy.year + 3, 12, 31),
      locale: const Locale('es'),
      builder: (c, child) => Theme(data: _temaSelector(c), child: child!),
    );
  }

  Future<TimeOfDay?> _pickTime(TimeOfDay inicial) => showTimePicker(
    context: context,
    initialTime: inicial,
    builder: (c, child) => Theme(data: _temaSelector(c), child: child!),
  );

  // ── Encargados ───────────────────────────────────────────────────────────

  Future<void> _elegirEncargados() async {
    final iglesias = _scope == EventScope.GLOBAL
        ? widget.allChurches
        : widget.churches;
    var iglesiaId =
        _churchId ?? (iglesias.isNotEmpty ? iglesias.first.id : null);
    if (iglesiaId == null) {
      setState(() => _error = 'Primero elige la iglesia.');
      return;
    }

    // La hoja abre ya con lo que se recuerde de esa iglesia y se pone al día
    // por detrás; solo la primera vez se ve la silueta de la lista.
    var hojaAbierta = true;
    StateSetter? refrescarHoja;
    final errores = <String, String>{};
    void traer(String id) {
      errores.remove(id);
      Locator.directors
          .listPublic(id)
          .then(
            (l) => MemoriaEventos.encargados[id] = l,
            onError: (Object e) {
              if (!MemoriaEventos.encargados.containsKey(id)) {
                errores[id] = Sincronia.motivoDe(e);
              }
            },
          )
          .whenComplete(() {
            if (hojaAbierta) refrescarHoja?.call(() {});
          });
    }

    traer(iglesiaId);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: GemPalette.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          refrescarHoja = setSheet;
          final catalogo = MemoriaEventos.encargados[iglesiaId];
          final error = errores[iglesiaId];
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Encargados', style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    'Marca a las personas responsables. Se toman de los '
                    'directores registrados en cada iglesia.',
                    style: TextStyle(color: GemPalette.textMuted, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  if (_scope == EventScope.GLOBAL && iglesias.length > 1)
                    DropdownButtonFormField<String>(
                      // A lo ancho: un nombre largo no se sale en un
                      // teléfono angosto.
                      isExpanded: true,
                      initialValue: iglesiaId,
                      decoration: const InputDecoration(
                        labelText: 'Ver encargados de',
                      ),
                      items: [
                        for (final c in iglesias)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setSheet(() => iglesiaId = v);
                        traer(v);
                      },
                    ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: AnimatedSwitcher(
                      duration: duracionSuave(ctx, 180),
                      child: catalogo == null && error != null
                          ? Column(
                              key: const ValueKey('error'),
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                GemErrorBanner(message: error),
                                TextButton.icon(
                                  onPressed: () {
                                    setSheet(() => errores.remove(iglesiaId));
                                    traer(iglesiaId!);
                                  },
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Reintentar'),
                                ),
                              ],
                            )
                          : catalogo == null
                          ? const SizedBox(
                              key: ValueKey('cargando'),
                              height: 3 * 56 + 24,
                              child: Esqueleto(
                                filas: 3,
                                alto: 56,
                                conAvatar: false,
                              ),
                            )
                          : catalogo.isEmpty
                          ? Padding(
                              key: const ValueKey('vacio'),
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                'Esta iglesia todavía no tiene directores '
                                'registrados. Se agregan desde Iglesias.',
                                style: TextStyle(color: GemPalette.textMuted),
                              ),
                            )
                          : ListView(
                              key: ValueKey('lista-$iglesiaId'),
                              shrinkWrap: true,
                              children: [
                                for (final d in catalogo)
                                  CheckboxListTile(
                                    value: _encargados.containsKey(d.id),
                                    activeColor: GemPalette.emerald,
                                    title: Text(d.displayName),
                                    subtitle: d.role.isNotEmpty
                                        ? Text(d.role)
                                        : null,
                                    onChanged: (v) {
                                      _cambio(() {
                                        if (v == true) {
                                          _encargados[d.id] = d;
                                        } else {
                                          _encargados.remove(d.id);
                                        }
                                      });
                                      setSheet(() {});
                                    },
                                  ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Listo'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    hojaAbierta = false;
  }

  // ── Validación y guardado ────────────────────────────────────────────────

  String? _validar() {
    if (_title.text.trim().isEmpty) return 'Escribe el nombre del evento.';
    return _problemaCuando();
  }

  /// Lo que impide revisar cruces o guardar, sin contar el nombre.
  String? _problemaCuando() {
    if (_scope == EventScope.LOCAL &&
        (_churchId == null || _churchId!.isEmpty)) {
      return 'Elige la iglesia del evento.';
    }
    if (_scope == EventScope.GLOBAL && !widget.canGlobal) {
      return 'No tienes permiso para programar eventos de toda la Asociación.';
    }
    if (!_endsAt.isAfter(_startsAt)) {
      return 'La hora de fin debe ser posterior a la de inicio.';
    }
    if (!_isEditing && _repeat != null) {
      final u = _until;
      if (u == null) return 'Indica hasta qué fecha se repite.';
      // El mismo límite del servidor, para no enterarse después de cerrar.
      final limite = DateTime(u.year, u.month, u.day, 12);
      if (limite.difference(_startsAt) > const Duration(days: 366)) {
        return 'La repetición puede abarcar como mucho un año. Elige una '
            'fecha final más cercana.';
      }
    }
    return null;
  }

  Map<String, dynamic>? get _repeatRule =>
      _isEditing ? null : EventService.repeatRule(_repeat, _until);

  /// Lo escrito, listo para entregarlo al cronograma.
  EventoBorrador _borrador() {
    String? opcional(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    return EventoBorrador(
      original: widget.existing,
      title: _title.text.trim(),
      description: opcional(_description),
      location: opcional(_location),
      type: _type,
      customTypeName: _customType,
      scope: _scope,
      churchId: _churchId,
      startsAt: _startsAt,
      endsAt: _endsAt,
      repeat: _isEditing ? null : _repeat,
      until: _isEditing || _repeat == null ? null : _until,
      directors: _encargados.values.toList(),
    );
  }

  // ── Cruces ───────────────────────────────────────────────────────────────

  /// Al editar, el servidor solo revisa cruces si cambia el cuándo o el
  /// dónde; al crear, siempre.
  bool get _hayQueRevisar => _borrador().cambiaCuando;

  /// Para qué datos es una revisión: si cambian, la anterior ya no vale.
  String get _claveRevision => [
    _scope.name,
    _churchId ?? '',
    _startsAt.toIso8601String(),
    _endsAt.toIso8601String(),
    _repeatRule?['frequency'] ?? '',
    _repeatRule?['until'] ?? '',
  ].join('|');

  /// Cruces ya conocidos para los datos de ahora, si siguen frescos.
  List<ConflictsForDate>? _crucesVigentes() {
    final r = _revision;
    if (r == null || r.clave != _claveRevision || r.cruces == null) return null;
    if (DateTime.now().difference(r.momento) > _vigencia) return null;
    return r.cruces;
  }

  /// Lanza la revisión por detrás un momento después del último cambio, para
  /// no preguntar por cada toque del selector.
  void _programarRevision() {
    _relojRevision?.cancel();
    if (!_hayQueRevisar || _problemaCuando() != null) {
      if (_revision != null && mounted) setState(() => _revision = null);
      return;
    }
    final r = _revision;
    if (r != null && r.clave == _claveRevision && (r.enCurso != null || _crucesVigentes() != null)) {
      return;
    }
    _relojRevision = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _revisar().then((_) {}, onError: (Object _) {});
    });
  }

  /// Pregunta al servidor (o reutiliza lo que ya está en camino o se acaba
  /// de saber para estos mismos datos).
  Future<List<ConflictsForDate>> _revisar() {
    final clave = _claveRevision;
    final r = _revision;
    if (r != null && r.clave == clave && r.enCurso != null) return r.enCurso!;
    final vigentes = _crucesVigentes();
    if (vigentes != null) return Future.value(vigentes);
    final futuro = Locator.events.check(
      scope: _scope,
      churchId: _churchId,
      startsAt: _startsAt,
      endsAt: _endsAt,
      excludeId: widget.existing?.id,
      repeat: _repeatRule,
    );
    setState(() => _revision = _Revision(clave, enCurso: futuro));
    futuro.then(
      (cruces) {
        if (mounted && _revision?.clave == clave) {
          setState(() => _revision = _Revision(clave, cruces: cruces));
        }
      },
      onError: (Object e) {
        if (mounted && _revision?.clave == clave) {
          setState(() => _revision = _Revision(clave, error: Sincronia.motivoDe(e)));
        }
      },
    );
    return futuro;
  }

  /// Espera la revisión con el indicador de la esquina girando, salvo que la
  /// respuesta ya se conozca.
  Future<List<ConflictsForDate>> _revisarAhora() {
    _relojRevision?.cancel();
    final vigentes = _crucesVigentes();
    if (vigentes != null) return Future.value(vigentes);
    return Sincronia.I.seguir(_revisar());
  }

  Future<void> _revisarCruces() async {
    final problema = _validar();
    if (problema != null) {
      setState(() => _error = problema);
      return;
    }
    setState(() {
      _revisando = true;
      _error = null;
    });
    try {
      final cruces = await _revisarAhora();
      if (!mounted) return;
      if (cruces.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se cruza con ningún evento. Puedes guardar.'),
          ),
        );
      } else {
        await _dialogoCruces(cruces, permitirGuardar: false);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = 'No se pudieron revisar los cruces. ${Sincronia.motivoDe(e)}',
        );
      }
    } finally {
      if (mounted) setState(() => _revisando = false);
    }
  }

  /// El formulario se abrió desde "Revisar" porque el servidor encontró
  /// cruces al guardar: se muestran enseguida con la opción de guardar igual.
  Future<void> _avisarCrucesIniciales(List<ConflictsForDate> cruces) async {
    if (!mounted) return;
    final igual = await _dialogoCruces(cruces, permitirGuardar: true);
    if (!igual || !mounted || _validar() != null) return;
    if (_claveRevision != _revision?.clave) return;
    _cerrarCon(reconocer: true);
  }

  /// Muestra los cruces. Devuelve true si la persona decide guardar igual.
  Future<bool> _dialogoCruces(
    List<ConflictsForDate> cruces, {
    required bool permitirGuardar,
  }) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GemPalette.surfaceElevated,
        title: const Text('Se cruza con otros eventos'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final f in cruces) ...[
                Text(
                  '${_diaLargo(f.startsAt)} · ${_hora(f.startsAt)} – ${_hora(f.endsAt)}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                for (final c in f.conflicts)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 3),
                    child: Text(
                      '•  ${c.describir()}',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        height: 1.4,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
              ],
              Text(
                permitirGuardar
                    ? 'Puedes cambiar la fecha u hora, o guardar de todos modos. '
                          'Si guardas, el cruce queda registrado y aparecerá en '
                          'los avisos hasta que se resuelva.'
                    : 'Puedes cambiar la fecha u hora antes de guardar.',
                style: TextStyle(
                  color: GemPalette.textMuted,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(permitirGuardar ? 'Cambiar fecha' : 'Entendido'),
          ),
          if (permitirGuardar)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: GemPalette.ruby),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Guardar de todos modos'),
            ),
        ],
      ),
    );
    return r == true;
  }

  /// Guardar: revisa los cruces (esperando, con la respuesta a la vista) y,
  /// si no hay o la persona decide guardar igual, se cierra enseguida. El
  /// cronograma se encarga del resto mientras el servidor confirma.
  Future<void> _guardar() async {
    if (_guardando) return;
    final problema = _validar();
    if (problema != null) {
      setState(() => _error = problema);
      return;
    }
    var reconocer = false;
    if (_hayQueRevisar) {
      final clave = _claveRevision;
      List<ConflictsForDate> cruces;
      final conocidos = _crucesVigentes();
      if (conocidos != null) {
        cruces = conocidos;
      } else {
        setState(() {
          _guardando = true;
          _error = null;
        });
        try {
          cruces = await _revisarAhora();
        } catch (e) {
          if (mounted) {
            setState(() {
              _guardando = false;
              _error =
                  'No se pudieron revisar los cruces. ${Sincronia.motivoDe(e)}';
            });
          }
          return;
        } finally {
          if (mounted && _guardando) setState(() => _guardando = false);
        }
        if (!mounted) return;
        // Si mientras se revisaba cambió la fecha o la iglesia, se revisa
        // lo nuevo.
        if (_claveRevision != clave) return _guardar();
      }
      if (cruces.isNotEmpty) {
        final igual = await _dialogoCruces(cruces, permitirGuardar: true);
        if (!igual || !mounted) return;
        if (_claveRevision != clave) return _guardar();
        reconocer = true;
      }
    }
    _cerrarCon(reconocer: reconocer);
  }

  void _cerrarCon({required bool reconocer}) {
    if (!mounted) return;
    Navigator.of(
      context,
    ).pop(EventoGuardado(_borrador(), reconocerCruces: reconocer));
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final esGlobal = _scope == EventScope.GLOBAL;
    final iglesias = esGlobal ? widget.allChurches : widget.churches;
    final iglesiaValida =
        _churchId != null && iglesias.any((c) => c.id == _churchId);

    return DiscardGuard(
      dirty: _tocado,
      child: Scaffold(
        appBar: GemAppBar(
          title: Text(_isEditing ? 'Editar evento' : 'Nuevo evento'),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GemCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _title,
                        maxLength: 200,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del evento',
                          hintText: 'Ej. Culto de jóvenes',
                        ),
                      ),
                      const SizedBox(height: 6),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _elegirTipo,
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Tipo',
                            suffixIcon: Icon(Icons.arrow_drop_down),
                          ),
                          child: Text(
                            _customType ?? eventTypeLabel(_type),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _label('¿A quién compete?'),
                      const SizedBox(height: 6),
                      SegmentedButton<EventScope>(
                        segments: [
                          ButtonSegment(
                            value: EventScope.LOCAL,
                            label: const Text('Solo a una iglesia'),
                            icon: const Icon(Icons.church_outlined),
                            enabled: widget.churches.isNotEmpty,
                          ),
                          ButtonSegment(
                            value: EventScope.GLOBAL,
                            label: const Text('Toda la Asociación'),
                            icon: const Icon(Icons.public),
                            enabled: widget.canGlobal,
                          ),
                        ],
                        selected: {_scope},
                        onSelectionChanged: (s) => _cambio(() {
                          _scope = s.first;
                          if (_scope == EventScope.LOCAL &&
                              !widget.churches.any((c) => c.id == _churchId)) {
                            _churchId = widget.churches.isNotEmpty
                                ? widget.churches.first.id
                                : null;
                          }
                        }),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        esGlobal
                            ? 'Avisa si se cruza con cualquier otro evento.'
                            : widget.canGlobal
                            ? 'Avisa si se cruza con un evento de toda la Asociación.'
                            : 'Avisa si se cruza con un evento de toda la Asociación. '
                                  'Los eventos de toda la Asociación los programa el '
                                  'administrador principal o quien tenga el permiso.',
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String?>(
                        // La clave fuerza a reconstruir el campo cuando cambia
                        // el alcance (cambia la lista de opciones).
                        key: ValueKey(
                          'iglesia-${_scope.name}-${iglesiaValida ? _churchId : ''}',
                        ),
                        isExpanded: true,
                        initialValue: iglesiaValida ? _churchId : null,
                        decoration: InputDecoration(
                          labelText: esGlobal
                              ? 'Iglesia organizadora (opcional)'
                              : 'Iglesia',
                        ),
                        items: [
                          if (esGlobal)
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('La Asociación'),
                            ),
                          for (final c in iglesias)
                            DropdownMenuItem<String?>(
                              value: c.id,
                              child: Text(c.name),
                            ),
                        ],
                        onChanged: (v) => _cambio(() => _churchId = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                GemCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _label('Cuándo'),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.calendar_month_outlined,
                          color: GemPalette.emerald,
                        ),
                        title: const Text('Fecha'),
                        subtitle: Text(_diaLargo(_fecha)),
                        trailing: Icon(
                          Icons.edit_calendar_outlined,
                          size: 20,
                          color: GemPalette.textMuted,
                        ),
                        onTap: () async {
                          final d = await _pickDate(_fecha);
                          if (d == null || !mounted) return;
                          _cambio(() {
                            _fecha = DateTime(d.year, d.month, d.day);
                            if (_fechaFin != null &&
                                _fechaFin!.isBefore(_fecha)) {
                              _fechaFin = _fecha;
                            }
                            if (_until != null && _until!.isBefore(_fecha)) {
                              _until = null;
                            }
                          });
                        },
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: _HoraTile(
                              label: 'Empieza',
                              value: _inicio,
                              onTap: () async {
                                final t = await _pickTime(_inicio);
                                if (t != null && mounted) {
                                  _cambio(() => _inicio = t);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _HoraTile(
                              label: 'Termina',
                              value: _fin,
                              onTap: () async {
                                final t = await _pickTime(_fin);
                                if (t != null && mounted) {
                                  _cambio(() => _fin = t);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: GemPalette.emerald,
                        title: const Text('Termina otro día'),
                        subtitle: const Text(
                          'Intensivos, retiros, asambleas de varios días',
                        ),
                        value: _otroDia,
                        onChanged: (v) => _cambio(() {
                          _otroDia = v;
                          _fechaFin ??= _fecha;
                        }),
                      ),
                      if (_otroDia)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.event_outlined,
                            color: GemPalette.emerald,
                          ),
                          title: const Text('Fecha en que termina'),
                          subtitle: Text(_diaLargo(_fechaFin ?? _fecha)),
                          onTap: () async {
                            final d = await _pickDate(
                              _fechaFin ?? _fecha,
                              minimo: _fecha,
                            );
                            if (d != null && mounted) {
                              _cambio(
                                () => _fechaFin = DateTime(
                                  d.year,
                                  d.month,
                                  d.day,
                                ),
                              );
                            }
                          },
                        ),
                      if (!_isEditing) ...[
                        Divider(height: 22, color: GemPalette.borderSoft),
                        DropdownButtonFormField<String?>(
                          key: ValueKey('rep-${_fecha.toIso8601String()}'),
                          // A lo ancho: "Cada mes, el último miércoles de
                          // cada mes" no cabía en un teléfono angosto.
                          isExpanded: true,
                          initialValue: _repeat,
                          decoration: const InputDecoration(
                            labelText: '¿Se repite?',
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('No, es una sola vez'),
                            ),
                            DropdownMenuItem<String?>(
                              value: 'WEEKLY',
                              child: Text('Cada semana, $_fraseSemanal'),
                            ),
                            DropdownMenuItem<String?>(
                              value: 'MONTHLY_BY_WEEKDAY',
                              child: Text('Cada mes, $_fraseMensual'),
                            ),
                          ],
                          onChanged: (v) => _cambio(() {
                            _repeat = v;
                            if (v != null) {
                              _until ??= DateTime(_fecha.year, 12, 31);
                            }
                          }),
                        ),
                        if (_repeat != null) ...[
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              Icons.event_repeat_outlined,
                              color: GemPalette.emerald,
                            ),
                            title: const Text('Hasta qué fecha (incluida)'),
                            subtitle: Text(
                              _until == null
                                  ? 'Elige la última fecha'
                                  : _diaCorto(_until!),
                            ),
                            onTap: () async {
                              final d = await _pickDate(
                                _until ?? DateTime(_fecha.year, 12, 31),
                                minimo: _fecha,
                              );
                              if (d != null && mounted) {
                                _cambio(
                                  () =>
                                      _until = DateTime(d.year, d.month, d.day),
                                );
                              }
                            },
                          ),
                          Text(
                            'Como mucho un año. Cada fecha queda como evento '
                            'propio: después se puede mover o cancelar una sola '
                            'sin tocar las demás.',
                            style: TextStyle(
                              color: GemPalette.textMuted,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                GemCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _location,
                        maxLength: 300,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Lugar (opcional)',
                          hintText: 'Ej. Templo central, salón de jóvenes',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(child: _label('Encargados')),
                          TextButton.icon(
                            icon: const Icon(
                              Icons.person_add_alt_1_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _encargados.isEmpty ? 'Elegir' : 'Cambiar',
                            ),
                            onPressed: _elegirEncargados,
                          ),
                        ],
                      ),
                      if (_encargados.isEmpty)
                        Text(
                          'Opcional. Las personas responsables del evento.',
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 12.5,
                          ),
                        )
                      else
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final d in _encargados.values)
                              InputChip(
                                label: Text(d.displayName),
                                onDeleted: () =>
                                    _cambio(() => _encargados.remove(d.id)),
                              ),
                          ],
                        ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _description,
                        maxLength: 4000,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Descripción (opcional)',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _EstadoCruces(
                  visible: _hayQueRevisar && _problemaCuando() == null,
                  revision: _revision?.clave == _claveRevision ? _revision : null,
                  onVer: (cruces) => _dialogoCruces(cruces, permitirGuardar: false),
                  onReintentar: () => _revisar().then((_) {}, onError: (Object _) {}),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  GemErrorBanner(
                    message: _error!,
                    onDismiss: () => setState(() => _error = null),
                  ),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  icon: _revisando
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.rule_folder_outlined),
                  label: Text(_revisando ? 'Revisando…' : 'Revisar cruces'),
                  onPressed: _revisando || _guardando ? null : _revisarCruces,
                ),
                const SizedBox(height: 10),
                GemPrimaryButton(
                  label: _isEditing ? 'Guardar cambios' : 'Programar',
                  icon: Icons.check,
                  loading: _guardando,
                  onPressed: _guardando ? null : _guardar,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String s) => Text(
    s,
    style: TextStyle(
      color: GemPalette.textPrimary,
      fontWeight: FontWeight.w700,
      fontSize: 13.5,
    ),
  );
}

class _HoraTile extends StatelessWidget {
  final String label;
  final TimeOfDay value;
  final VoidCallback onTap;
  const _HoraTile({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: GemPalette.borderSoft),
          color: GemPalette.chip,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(color: GemPalette.textMuted, fontSize: 11.5),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(Icons.schedule, size: 16, color: GemPalette.emerald),
                const SizedBox(width: 6),
                // Se encoge si no cabe (letra grande en un teléfono angosto).
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value.format(context),
                      style: TextStyle(
                        color: GemPalette.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Una revisión de cruces: en camino, con su respuesta o con el motivo por
/// el que no se pudo hacer.
class _Revision {
  _Revision(this.clave, {this.enCurso, this.cruces, this.error})
    : momento = DateTime.now();

  final String clave;
  final Future<List<ConflictsForDate>>? enCurso;
  final List<ConflictsForDate>? cruces;
  final String? error;
  final DateTime momento;
}

/// Línea discreta encima de los botones con lo que se sabe de los cruces:
/// "Revisando…", "No se cruza…" o "Se cruza con…" con la opción de verlos.
class _EstadoCruces extends StatelessWidget {
  const _EstadoCruces({
    required this.visible,
    required this.revision,
    required this.onVer,
    required this.onReintentar,
  });

  final bool visible;
  final _Revision? revision;
  final ValueChanged<List<ConflictsForDate>> onVer;
  final VoidCallback onReintentar;

  @override
  Widget build(BuildContext context) {
    final r = revision;
    Widget contenido;
    if (!visible || r == null) {
      contenido = const SizedBox(width: double.infinity, key: ValueKey('nada'));
    } else if (r.enCurso != null) {
      contenido = _fila(
        const ValueKey('revisando'),
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: GemPalette.sapphire,
            value: animacionesActivas(context) ? null : 0.7,
          ),
        ),
        'Revisando cruces…',
        GemPalette.textMuted,
      );
    } else if (r.cruces != null && r.cruces!.isEmpty) {
      contenido = _fila(
        const ValueKey('sin-cruces'),
        Icon(Icons.check_circle_outline_rounded, size: 18, color: GemPalette.emerald),
        'No se cruza con otros eventos.',
        GemPalette.textMuted,
      );
    } else if (r.cruces != null) {
      final cruces = r.cruces!;
      final otros = {
        for (final f in cruces)
          for (final c in f.conflicts) c.eventId,
      }.length;
      final texto = cruces.length > 1
          ? 'Se cruza con otros eventos en ${cruces.length} fechas.'
          : otros == 1
          ? 'Se cruza con otro evento.'
          : 'Se cruza con $otros eventos.';
      contenido = _fila(
        const ValueKey('con-cruces'),
        Icon(Icons.warning_amber_rounded, size: 18, color: GemPalette.ruby),
        texto,
        GemPalette.ruby,
        accion: TextButton(onPressed: () => onVer(cruces), child: const Text('Ver')),
      );
    } else {
      contenido = _fila(
        const ValueKey('error'),
        Icon(Icons.cloud_off_rounded, size: 18, color: GemPalette.textMuted),
        'No se pudieron revisar los cruces.',
        GemPalette.textMuted,
        accion: TextButton(onPressed: onReintentar, child: const Text('Reintentar')),
      );
    }
    return Semantics(
      liveRegion: true,
      child: AnimatedSize(
        duration: duracionSuave(context),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: duracionSuave(context, 180),
          child: contenido,
        ),
      ),
    );
  }

  Widget _fila(Key key, Widget icono, String texto, Color color, {Widget? accion}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          icono,
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              texto,
              style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
          ?accion,
        ],
      ),
    );
  }
}
