import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'approval_sheet.dart';
import 'servidor_admin.dart';

/// Sesiones y dispositivos de la cuenta, como en WhatsApp: los ingresos que
/// esperan aprobación, este teléfono y las demás sesiones (navegadores u otros
/// teléfonos), cada una con su estado y sus acciones.
class LinkedDevicesScreen extends StatefulWidget {
  const LinkedDevicesScreen({super.key});

  @override
  State<LinkedDevicesScreen> createState() => _LinkedDevicesScreenState();
}

/// Lo que se ve de una sesión o solicitud mientras el servidor responde.
class _EnCurso {
  const _EnCurso(this.etiqueta) : nombre = null;
  const _EnCurso.nombre(String this.nombre) : etiqueta = null;

  /// "Cerrando sesión…", "Aprobando…": acciones de seguridad que esperan al
  /// servidor antes de darse por hechas.
  final String? etiqueta;

  /// Nombre nuevo que ya se ve mientras el servidor lo guarda.
  final String? nombre;
}

class _LinkedDevicesScreenState extends State<LinkedDevicesScreen> {
  /// Memoria propia de esta pantalla: guarda las sesiones pero nunca los
  /// ingresos por aprobar, cuyos números son un desafío de un solo uso.
  static const _clave = 'pantalla:sesiones:dispositivos';

  LinkedOverview? _data;
  List<PanelAccessRequest> _otras = const [];
  String? _error;
  bool _sinRed = false;

  bool get _esPrincipal => Locator.authState.isRootDevice;

  /// La lista se actualiza sola mientras está abierta: estados de las
  /// sesiones y solicitudes nuevas.
  Timer? _refresco;
  bool _cargando = false;

  /// Sube con cada cambio confirmado: una lectura que empezó antes no pisa lo
  /// que el servidor acaba de confirmar.
  int _version = 0;

  final Map<String, _EnCurso> _enCurso = {};

  @override
  void initState() {
    super.initState();
    _load();
    _refresco = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _load(sondeo: true),
    );
  }

  @override
  void dispose() {
    _refresco?.cancel();
    super.dispose();
  }

  /// Sesiones desde el servidor; quedan en la memoria del teléfono sin los
  /// ingresos por aprobar.
  Future<LinkedOverview> _traerResumen() async {
    final data = await ApiClient.I.getJson<Map<String, dynamic>>(
      '/admin/me/devices',
    );
    CacheLocal.admin.guardar(_clave, {...data, 'pending': const []});
    return LinkedOverview.fromJson(data);
  }

  Future<List<PanelAccessRequest>> _traerOtras({required bool primera}) async {
    if (!_esPrincipal) return const [];
    final miId = Locator.authState.account?.id;
    List<PanelAccessRequest> deOtros(List<PanelAccessRequest> l) =>
        l.where((r) => r.accountId != miId).toList();
    final l = await Locator.linkedDevices.panelRequests(
      // Solo al abrir: el sondeo cada cinco segundos no enciende la esquina.
      enCache: primera
          ? (guardadas) {
              if (!mounted || _otras.isNotEmpty) return;
              setState(() => _otras = deOtros(guardadas));
            }
          : null,
    );
    return deOtros(l);
  }

  /// Al abrir: lo último guardado al instante y lo nuevo por detrás, con la
  /// esquina girando. En el sondeo, en silencio.
  Future<void> _load({bool sondeo = false}) async {
    if (_cargando) return;
    _cargando = true;
    final version = _version;
    try {
      var mostrado = false;
      if (_data == null) {
        final g = await CacheLocal.admin.leer(_clave);
        if (g is Map && mounted && _data == null) {
          setState(() => _data = LinkedOverview.fromJson(g.cast<String, dynamic>()));
          mostrado = true;
        }
      }
      // Las dos lecturas van a la vez (antes, una detrás de la otra).
      final pedido = Future.wait<Object>([
        _traerResumen(),
        _traerOtras(primera: !sondeo),
      ]);
      final r = mostrado && !sondeo
          ? await Sincronia.I.seguir(pedido, silencioso: true)
          : await pedido;
      if (!mounted || version != _version) return;
      setState(() {
        _data = r[0] as LinkedOverview;
        _otras = r[1] as List<PanelAccessRequest>;
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_data == null) {
        setState(() => _error = userMessageFor(e));
      } else {
        // Con algo en pantalla, la lista se queda. El sondeo no llena la
        // pantalla de avisos: solo marca que no hay conexión.
        final red = refrescoFallido(e, avisar: !sondeo);
        if (red != _sinRed) setState(() => _sinRed = red);
      }
    } finally {
      _cargando = false;
    }
  }

  /// Algo se confirmó: se pone lo que dijo el servidor y se descarta
  /// cualquier lectura que venía en camino con datos anteriores.
  void _confirmado(LinkedOverview? o) {
    _version++;
    if (o != null) _data = o;
  }

  /// Cambia el estado aunque la pantalla ya se haya cerrado y solo repinta si
  /// se ve. Una acción que falla después de salir debe soltar su marca de "en
  /// curso": si no, el "Reintentar" del aviso chocaba con ella y no hacía
  /// nada (por ejemplo, una sesión sospechosa que nunca se cerraba).
  void _cambiar(VoidCallback f) {
    if (mounted) {
      setState(f);
    } else {
      f();
    }
  }

  Future<void> _renombrar(LinkedDevice d) async {
    if (_enCurso.containsKey(d.id)) return;
    final nombre = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoNombre(inicial: d.customName ?? d.deviceName),
    );
    if (nombre == null || !mounted) return;
    final limpio = nombre.trim();
    // Dejarlo vacío devuelve el nombre propio del equipo: el servidor borra
    // el personalizado. Solo no hay nada que hacer si ya no tenía uno.
    final sinPropio = (d.customName?.trim() ?? '').isEmpty;
    if (limpio.isEmpty ? sinPropio : limpio == d.name) return;
    final visible = limpio.isEmpty ? d.deviceName : limpio;
    // Cambiar el nombre es seguro: se ve enseguida y se deshace si falla.
    await optimista<LinkedOverview>(
      aplicar: () => _cambiar(() => _enCurso[d.id] = _EnCurso.nombre(visible)),
      tarea: () => conMotivo(() => Locator.linkedDevices.rename(d.id, limpio)),
      confirmar: (o) {
        _cambiar(() {
          _enCurso.remove(d.id);
          _confirmado(o);
        });
        if (mounted) _load(sondeo: true);
      },
      revertir: (_) => _cambiar(() => _enCurso.remove(d.id)),
      queFallo: 'No se pudo cambiar el nombre',
    );
  }

  /// Pausar, reactivar, cerrar o quitar una sesión es seguridad: la tarjeta
  /// dice qué está pasando y no cambia de estado hasta que el servidor lo
  /// confirma. Nunca se repite sola.
  Future<void> _esperar(
    LinkedDevice d, {
    required String etiqueta,
    required Future<LinkedOverview> Function() tarea,
    required String queFallo,
    required String listo,
  }) async {
    if (_enCurso.containsKey(d.id)) return;
    _cambiar(() => _enCurso[d.id] = _EnCurso(etiqueta));
    LinkedOverview? o;
    final ok = await esperarServidor(
      tarea: () async => o = await tarea(),
      queFallo: queFallo,
      // Sirve aunque ya se haya salido de la pantalla.
      reintentar: () => _esperar(
        d,
        etiqueta: etiqueta,
        tarea: tarea,
        queFallo: queFallo,
        listo: listo,
      ),
    );
    _cambiar(() {
      _enCurso.remove(d.id);
      if (ok) _confirmado(o);
    });
    if (ok) {
      avisarListo(listo);
      if (mounted) _load(sondeo: true);
    }
  }

  Future<void> _menu(LinkedDevice d, String opcion) async {
    switch (opcion) {
      case 'renombrar':
        await _renombrar(d);
      case 'pausar':
        await _esperar(
          d,
          etiqueta: 'Pausando…',
          tarea: () => Locator.linkedDevices.pause(d.id),
          queFallo: 'No se pudo pausar la sesión',
          listo: 'Sesión pausada. Nadie puede usarla hasta que la reactives.',
        );
      case 'reactivar':
        await _esperar(
          d,
          etiqueta: 'Reactivando…',
          tarea: () => Locator.linkedDevices.resume(d.id),
          queFallo: 'No se pudo reactivar la sesión',
          listo: 'Sesión reactivada.',
        );
      case 'cerrar':
        if (await confirmarAccion(
          context,
          titulo: '¿Cerrar esta sesión?',
          texto: 'En "${d.name}" se cerrará la sesión. Para volver a entrar tendrá '
              'que aprobarse otra vez desde esta app.',
          boton: 'Cerrar sesión',
        )) {
          await _esperar(
            d,
            etiqueta: 'Cerrando sesión…',
            tarea: () => Locator.linkedDevices.signOut(d.id),
            queFallo: 'No se pudo cerrar la sesión',
            listo: 'Sesión cerrada.',
          );
        }
      case 'quitar':
        if (await confirmarAccion(
          context,
          titulo: '¿Quitar de la lista?',
          texto: 'Se quita "${d.name}" de tus dispositivos. Si tenía la sesión '
              'abierta, se cierra.',
          boton: 'Quitar',
        )) {
          await _esperar(
            d,
            etiqueta: 'Quitando…',
            tarea: () => Locator.linkedDevices.remove(d.id),
            queFallo: 'No se pudo quitar de la lista',
            listo: 'Quitado de la lista.',
          );
        }
    }
  }

  Future<void> _abrirSolicitud(LinkedRequest r) async {
    final res = await showApprovalSheet(context, r);
    if (!mounted) return;
    if (res == ApprovalOutcome.approved) {
      avisarListo('Listo: ese equipo ya entró al panel.');
    } else if (res == ApprovalOutcome.rejected) {
      avisarListo('Ingreso rechazado.');
    }
    if (res != ApprovalOutcome.dismissed) _version++;
    await _load(sondeo: true);
  }

  /// Aprobar o rechazar el acceso de otra cuenta espera al servidor: la
  /// solicitud pudo vencer o resolverse en otro lado, y nunca se dice
  /// "aprobado" sin que lo esté. Mientras tanto la tarjeta dice qué pasa y sus
  /// botones no se pueden volver a tocar.
  ///
  /// Con [reintento] (el botón del aviso) no se vuelve a preguntar si se
  /// rechaza, porque ya se confirmó; aprobar sí vuelve a pedir la huella o el
  /// PIN. Funciona aunque la pantalla ya se haya cerrado.
  Future<void> _resolverOtra(
    PanelAccessRequest r,
    bool aprobar, {
    bool reintento = false,
  }) async {
    if (_enCurso.containsKey(r.id)) return;
    final ctx = mounted ? context : contextoRaiz();
    if (ctx == null) return;
    if (!aprobar &&
        !reintento &&
        !await confirmarAccion(
          ctx,
          titulo: '¿Rechazar este acceso?',
          texto: '"${r.deviceName}" de ${r.accountName} no podrá entrar.',
          boton: 'Rechazar',
        )) {
      return;
    }
    if (aprobar) {
      if (!ctx.mounted) return;
      if (!await confirmarIdentidad(
        ctx,
        'Confirma que eres tú para aprobar el acceso',
      )) {
        return;
      }
    }
    _cambiar(
      () => _enCurso[r.id] = _EnCurso(aprobar ? 'Aprobando…' : 'Rechazando…'),
    );
    final ok = await esperarServidor(
      tarea: () => aprobar
          ? Locator.linkedDevices.panelApprove(r.id)
          : Locator.linkedDevices.panelReject(r.id),
      queFallo: aprobar
          ? 'No se pudo aprobar el acceso'
          : 'No se pudo rechazar el acceso',
      // Volver a intentarlo solo tiene sentido si no hubo respuesta; si el
      // servidor dijo que ya no está pendiente, el refresco lo muestra.
      reintentar: () => _resolverOtra(r, aprobar, reintento: true),
      reintentarSoloSinRed: true,
    );
    _cambiar(() {
      _enCurso.remove(r.id);
      if (ok) {
        _version++;
        _otras = _otras.where((x) => x.id != r.id).toList();
      }
    });
    if (ok) {
      avisarListo(aprobar ? 'Acceso aprobado.' : 'Acceso rechazado.');
      // La memoria del teléfono también la olvida.
      Locator.linkedDevices.panelRequests(enCache: (_) {}).ignore();
    }
    if (mounted) await _load(sondeo: true);
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      appBar: GemAppBar(title: const Text('Sesiones y dispositivos')),
      body: data == null
          ? (_error != null
                ? GemListMessage(message: _error!, isError: true, onRetry: _load)
                : const Esqueleto(filas: 5))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (_sinRed) const AvisoSinConexion(),
                  Text(
                    'Cuando entres al panel web desde un equipo nuevo, '
                    'la aprobación llega aquí. Al cerrar sesión en la web, '
                    'ese equipo deja de estar aprobado.',
                    style: TextStyle(color: GemPalette.textMuted, height: 1.45),
                  ),
                  if (data.pending.isNotEmpty) ...[
                    _Titulo('Esperan tu aprobación'),
                    for (final r in data.pending)
                      _TarjetaSolicitud(
                        key: ValueKey('solicitud-${r.id}'),
                        titulo: r.deviceName,
                        detalle: _detalle(r.browser, r.platform, r.ip),
                        cuando: r.requestedAt,
                        onTap: () => _abrirSolicitud(r),
                      ),
                  ],
                  if (_otras.isNotEmpty) ...[
                    _Titulo('Accesos de otras cuentas'),
                    for (final r in _otras)
                      MarcaPendiente(
                        key: ValueKey('otra-${r.id}'),
                        pendiente: _enCurso.containsKey(r.id),
                        child: _TarjetaOtra(
                          request: r,
                          enCurso: _enCurso[r.id]?.etiqueta,
                          onAprobar: () => _resolverOtra(r, true),
                          onRechazar: () => _resolverOtra(r, false),
                        ),
                      ),
                  ],
                  _Titulo('Este teléfono'),
                  for (final d in data.devices.where((d) => d.current))
                    _TarjetaDispositivo(device: d, onMenu: null),
                  _Titulo('Otras sesiones'),
                  if (data.devices.where((d) => !d.current).isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'No hay otras sesiones. Las que abras en el panel web '
                        'aparecerán aquí.',
                        style: TextStyle(color: GemPalette.textMuted),
                      ),
                    ),
                  for (final d in data.devices.where((d) => !d.current))
                    MarcaPendiente(
                      key: ValueKey('sesion-${d.id}'),
                      pendiente: _enCurso.containsKey(d.id),
                      child: _TarjetaDispositivo(
                        device: d,
                        nombre: _enCurso[d.id]?.nombre,
                        enCurso: _enCurso[d.id]?.etiqueta,
                        // Con algo en curso, el menú espera: un segundo toque
                        // no manda la misma orden dos veces.
                        onMenu: _enCurso.containsKey(d.id)
                            ? null
                            : (op) => _menu(d, op),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// Diálogo para el nombre de una sesión. Es dueño de su campo de texto, así
/// el controlador se libera cuando el diálogo termina de cerrarse (antes
/// quedaba sin liberar).
class _DialogoNombre extends StatefulWidget {
  const _DialogoNombre({required this.inicial});
  final String inicial;

  @override
  State<_DialogoNombre> createState() => _DialogoNombreState();
}

class _DialogoNombreState extends State<_DialogoNombre> {
  late final _ctrl = TextEditingController(text: widget.inicial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nombre de la sesión'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: 60,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: 'Ej. Computador de la oficina',
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

String _detalle(String browser, String platform, String? ip) => [
  if (browser.isNotEmpty) browser,
  if (platform.isNotEmpty) platform,
  if (ip != null && ip.isNotEmpty) 'IP $ip',
].join(' · ');

String _hace(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'hace un momento';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  if (d.inHours < 24) return 'hace ${d.inHours} h';
  return DateFormat("d 'de' MMM, h:mm a", 'es').format(t);
}

class _Titulo extends StatelessWidget {
  const _Titulo(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 22, 2, 10),
      child: Text(
        texto.toUpperCase(),
        style: TextStyle(
          color: GemPalette.textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.3,
        ),
      ),
    );
  }
}

/// Estado de la sesión en palabras y con su color.
(String, Color) _estado(LinkedDevice d) => switch (d.state) {
  'IN_USE' => ('En uso ahora', GemPalette.emerald),
  'OPEN' => ('Activa', GemPalette.sapphire),
  'WINDOW_CLOSED' => ('Activa · ventana cerrada', GemPalette.sapphire),
  'PAUSED' => ('Pausada', GemPalette.topaz),
  'SIGNED_OUT' => ('Sesión cerrada', GemPalette.textMuted),
  'REVOKED' => ('Revocada', GemPalette.danger),
  'REJECTED' => ('Rechazada', GemPalette.danger),
  _ => ('Pendiente', GemPalette.topaz),
};

class _TarjetaDispositivo extends StatelessWidget {
  const _TarjetaDispositivo({
    required this.device,
    required this.onMenu,
    this.nombre,
    this.enCurso,
  });
  final LinkedDevice device;
  final ValueChanged<String>? onMenu;

  /// Nombre nuevo mientras el servidor lo guarda.
  final String? nombre;

  /// Acción de seguridad en curso ("Cerrando sesión…").
  final String? enCurso;

  @override
  Widget build(BuildContext context) {
    final d = device;
    final (etiqueta, color) = _estado(d);
    final cuando = d.state == 'SIGNED_OUT'
        ? _hace(d.signedOutAt ?? d.lastSeenAt)
        : _hace(d.lastSeenAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: GemPalette.sapphire.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                d.isApp ? Icons.smartphone_outlined : Icons.computer_outlined,
                color: GemPalette.sapphire,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    nombre ?? d.name,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _detalle(d.browser, d.platform, null),
                    style: TextStyle(
                      color: GemPalette.textMuted,
                      fontSize: 12.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  if (enCurso != null)
                    EtiquetaEnCurso(enCurso!)
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        GemBadge(label: etiqueta, color: color),
                        if (d.principal)
                          GemBadge(
                            label: 'Principal',
                            color: GemPalette.amethyst,
                          ),
                        if (d.ephemeral)
                          GemBadge(
                            label: 'Ventana privada',
                            color: GemPalette.textMuted,
                          ),
                        if (cuando.isNotEmpty)
                          Text(
                            cuando,
                            style: TextStyle(
                              color: GemPalette.textMuted,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            if (d.current)
              const SizedBox(width: 12)
            else
              PopupMenuButton<String>(
                tooltip: 'Opciones',
                enabled: onMenu != null,
                onSelected: onMenu,
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'renombrar',
                    child: Text('Cambiar nombre'),
                  ),
                  if (d.isOpen)
                    const PopupMenuItem(value: 'pausar', child: Text('Pausar')),
                  if (d.isPaused)
                    const PopupMenuItem(
                      value: 'reactivar',
                      child: Text('Reactivar'),
                    ),
                  if (d.isOpen || d.isPaused)
                    const PopupMenuItem(
                      value: 'cerrar',
                      child: Text('Cerrar sesión'),
                    ),
                  const PopupMenuItem(
                    value: 'quitar',
                    child: Text('Quitar de la lista'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _TarjetaSolicitud extends StatelessWidget {
  const _TarjetaSolicitud({
    super.key,
    required this.titulo,
    required this.detalle,
    required this.cuando,
    required this.onTap,
  });
  final String titulo;
  final String detalle;
  final DateTime? cuando;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        gradientBorder: true,
        onTap: onTap,
        child: Row(
          children: [
            Icon(Icons.how_to_reg_outlined, color: GemPalette.emerald),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo, style: Theme.of(context).textTheme.titleMedium),
                  Text(
                    [
                      detalle,
                      _hace(cuando),
                    ].where((s) => s.isNotEmpty).join(' · '),
                    style: TextStyle(
                      color: GemPalette.textMuted,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              'Revisar',
              style: TextStyle(
                color: GemPalette.emerald,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TarjetaOtra extends StatelessWidget {
  const _TarjetaOtra({
    required this.request,
    required this.onAprobar,
    required this.onRechazar,
    this.enCurso,
  });
  final PanelAccessRequest request;
  final VoidCallback onAprobar;
  final VoidCallback onRechazar;

  /// "Aprobando…" o "Rechazando…" mientras el servidor responde.
  final String? enCurso;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final ocupada = enCurso != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${r.accountName} (@${r.username})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 2),
            Text(
              [
                r.deviceName,
                _detalle(r.browser, r.platform, r.ip),
                _hace(r.requestedAt),
              ].where((s) => s.isNotEmpty).join(' · '),
              style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            if (ocupada)
              SizedBox(
                height: 48,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: EtiquetaEnCurso(enCurso!),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GemPalette.danger,
                      ),
                      onPressed: onRechazar,
                      child: const Text('Rechazar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: GemPalette.emerald,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: onAprobar,
                      child: const Text('Aprobar'),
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
