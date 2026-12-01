import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/cache_local.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import '../../member/chat/chat_engine.dart' show EstadoMensaje;
import '../security/servidor_admin.dart';

/// Canal de soporte, como un chat: cada persona tiene UNA conversación con el
/// administrador principal.
///
/// El principal ve la lista de personas con lo último que se dijo; los demás
/// administradores entran directo a su conversación. La sensación de chat en
/// vivo se logra refrescando la conversación abierta cada pocos segundos.
///
/// Los mensajes propios aparecen al instante con un reloj; cuando el servidor
/// los recibe, el reloj pasa a chulito. Si no se pudieron enviar, quedan
/// marcados y se reintentan con un toque.
class SupportScreen extends StatelessWidget {
  const SupportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final asRoot = Locator.authState.account?.isRoot ?? false;
    return asRoot
        ? const _InboxScreen()
        : const _ThreadScreen(conversation: null, asRoot: false);
  }
}

/// La misma conversación con algún dato cambiado (el modelo no trae copyWith).
SupportConversation _copiaConv(
  SupportConversation c, {
  String? status,
  int? unread,
}) => SupportConversation(
  id: c.id,
  subject: c.subject,
  authorKind: c.authorKind,
  authorName: c.authorName,
  status: status ?? c.status,
  lastMessageAt: c.lastMessageAt,
  unread: unread ?? c.unread,
  preview: c.preview,
  previewMine: c.previewMine,
);

/* ── Bandeja del administrador principal ── */

class _InboxScreen extends StatefulWidget {
  const _InboxScreen();

  @override
  State<_InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<_InboxScreen> {
  /// null mientras no hay nada que mostrar (primera vez en este teléfono).
  List<SupportConversation>? _items;
  String? _error;
  bool _sinRed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Lo guardado en el teléfono se ve al instante y lo nuevo llega por detrás
  /// (la esquina gira). Un refresco fallido no borra la bandeja.
  Future<void> _load() async {
    try {
      final l = await Locator.support.inbox(
        enCache: (guardadas) {
          if (!mounted || _items != null) return;
          setState(() => _items = guardadas);
        },
      );
      if (!mounted) return;
      setState(() {
        _items = l;
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_items == null) {
        setState(() => _error = userMessageFor(e));
      } else {
        final red = refrescoFallido(e);
        setState(() => _sinRed = red);
      }
    }
  }

  void _reemplazar(SupportConversation c) {
    if (!mounted || _items == null) return;
    setState(() {
      _items = [for (final x in _items!) x.id == c.id ? c : x];
    });
  }

  Future<void> _openThread(SupportConversation c) async {
    // Abrirla la marca como leída en el servidor: el punto verde se apaga ya.
    if (c.unread > 0) _reemplazar(_copiaConv(c, unread: 0));
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ThreadScreen(
          conversation: c,
          asRoot: true,
          alCambiar: (nueva) => _reemplazar(_copiaConv(nueva, unread: 0)),
        ),
      ),
    );
    if (mounted) _load();
  }

  String _cuando(DateTime d) {
    final hoy = DateTime.now();
    final mismoDia =
        d.year == hoy.year && d.month == hoy.month && d.day == hoy.day;
    return mismoDia
        ? DateFormat('HH:mm', 'es').format(d)
        : DateFormat('d MMM', 'es').format(d);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: GemAppBar(title: const Text('Bandeja de soporte')),
      body: items == null
          ? (_error != null
                ? GemListMessage(message: _error!, isError: true, onRetry: _load)
                : const Esqueleto())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                children: [
                  if (_sinRed) const AvisoSinConexion(),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Text(
                        'Todavía no te han escrito.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: GemPalette.textMuted),
                      ),
                    )
                  else
                    for (final c in items)
                      Padding(
                        key: ValueKey('conversacion-${c.id}'),
                        padding: const EdgeInsets.only(bottom: 10),
                        child: GemCard(
                          onTap: () => _openThread(c),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            c.authorName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5,
                                            ),
                                          ),
                                        ),
                                        if (c.lastMessageAt != null)
                                          Text(
                                            _cuando(c.lastMessageAt!),
                                            style: TextStyle(
                                              color: c.unread > 0
                                                  ? GemPalette.emerald
                                                  : GemPalette.textMuted,
                                              fontSize: 11.5,
                                              fontWeight: c.unread > 0
                                                  ? FontWeight.w700
                                                  : FontWeight.w400,
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            c.preview == null
                                                ? c.subject
                                                : '${c.previewMine ? 'Tú: ' : ''}${c.preview}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: GemPalette.textMuted,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ),
                                        if (c.unread > 0)
                                          Semantics(
                                            label: 'Sin leer',
                                            child: Container(
                                              margin: const EdgeInsets.only(
                                                left: 8,
                                              ),
                                              width: 10,
                                              height: 10,
                                              decoration: BoxDecoration(
                                                color: GemPalette.emerald,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (c.status == 'BLOCKED')
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          'Bloqueada',
                                          style: TextStyle(
                                            color: GemPalette.danger,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.chevron_right,
                                color: GemPalette.textMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
    );
  }
}

/* ── Conversación ── */

/// Un mensaje propio que todavía no llegó al servidor o que no se pudo
/// enviar. Se ve con sus fotos locales mientras suben.
class _Saliente {
  _Saliente({required this.texto, required this.fotos})
    : id = const Uuid().v4(),
      creado = DateTime.now();

  final String id;
  final String texto;
  final List<File> fotos;
  final DateTime creado;
  EstadoMensaje estado = EstadoMensaje.enviando;

  /// Id que le dio el servidor al confirmarlo (solo en respuestas).
  String? servidorId;

  /// Número de la última lectura empezada cuando se confirmó: una lectura
  /// posterior ya lo trae, una anterior todavía no.
  int confirmadoEnLectura = 0;

  /// Por qué no se envió.
  String? motivo;
}

class _ThreadScreen extends StatefulWidget {
  /// La conversación abierta. Para un administrador que aún no ha escrito es
  /// null: su primer mensaje la crea.
  final SupportConversation? conversation;
  final bool asRoot;

  /// Avisa a la bandeja cuando cambia el estado (bloqueada o abierta).
  final ValueChanged<SupportConversation>? alCambiar;

  const _ThreadScreen({
    required this.conversation,
    required this.asRoot,
    this.alCambiar,
  });

  @override
  State<_ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<_ThreadScreen> {
  final _bodyCtrl = TextEditingController();
  final _scroll = ScrollController();
  final _picker = ImagePicker();

  SupportConversation? _conv;

  /// Lo que dijo el servidor. null mientras no hay nada que mostrar.
  List<SupportMessage>? _messages;
  final List<_Saliente> _salientes = [];
  final List<File> _files = [];
  String? _error;
  bool _sinRed = false;
  Timer? _timer;

  /// Cuántas lecturas se han empezado (ver [_Saliente.confirmadoEnLectura]).
  int _lecturas = 0;
  bool _enviandoCola = false;
  bool _leyendo = false;

  /// Bloquear o desbloquear en curso: el sondeo no pisa el estado que ya se ve.
  bool _cambiandoEstado = false;

  /// Sube con cada cambio de estado hecho aquí (al aplicarlo, al confirmarlo y
  /// al deshacerlo). Una lectura que empezó antes trae el estado de antes y no
  /// debe pisar el que ya se ve, aunque el cambio ya esté confirmado: la
  /// petición del cambio es pequeña y suele volver antes que la lectura de la
  /// conversación entera, que entonces devolvía el compositor por unos
  /// segundos a una conversación recién bloqueada.
  int _versionEstado = 0;

  @override
  void initState() {
    super.initState();
    _conv = widget.conversation;
    _load();
    // Refresco corto: es lo que da la sensación de conversación en vivo.
    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _load(quiet: true),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _bodyCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _rutaHilo(String id) => widget.asRoot
      ? '/admin/support/inbox/$id'
      : '/admin/support/conversations/$id';

  /// Lo último guardado de esta conversación, para pintarla al instante.
  Future<SupportThread?> _hiloGuardado(String id) async {
    try {
      final g = await CacheLocal.admin.leer(CacheLocal.claveDe(_rutaHilo(id)));
      if (g is Map) return SupportThread.fromJson(g.cast<String, dynamic>());
    } catch (_) {
      // Lo guardado no sirvió: se espera al servidor.
    }
    return null;
  }

  /// Trae la conversación y la deja guardada (cifrada) en el teléfono. Es la
  /// misma lectura del servicio, sin encender la esquina cada cinco segundos.
  Future<SupportThread> _traerHilo(String id) async {
    final ruta = _rutaHilo(id);
    final data = await ApiClient.I.getJson<Map<String, dynamic>>(ruta);
    CacheLocal.admin.guardar(CacheLocal.claveDe(ruta), data);
    return SupportThread.fromJson(data);
  }

  /// La conversación propia que quedó guardada en el teléfono, para empezar
  /// a pintar sin esperar al servidor.
  Future<SupportConversation?> _propiaGuardada() async {
    try {
      final g = await CacheLocal.admin.leer(
        CacheLocal.claveDe('/admin/support/conversations'),
      );
      if (g is List && g.isNotEmpty && g.first is Map) {
        return SupportConversation.fromJson(
          (g.first as Map).cast<String, dynamic>(),
        );
      }
    } catch (_) {
      // Lo guardado no sirvió: se pregunta al servidor.
    }
    return null;
  }

  /// La conversación propia de un administrador (no principal), si ya existe.
  /// Al abrir queda guardada; el sondeo pregunta sin guardar.
  Future<SupportConversation?> _propia({required bool quiet}) async {
    final mias = await Locator.support.mine(enCache: quiet ? null : (_) {});
    return mias.isEmpty ? null : mias.first;
  }

  Future<void> _load({bool quiet = false}) async {
    if (_leyendo && quiet) return;
    _leyendo = true;
    final lectura = ++_lecturas;
    final versionEstado = _versionEstado;
    try {
      var mostrado = _messages != null;
      // El administrador entra directo a su conversación; si aún no tiene,
      // la pantalla queda lista para el primer mensaje.
      if (!widget.asRoot && _conv == null) {
        final guardada = quiet ? null : await _propiaGuardada();
        if (guardada != null) {
          _conv = guardada;
          // Se confirma por detrás y queda guardada para la próxima vez.
          _propia(quiet: false).then((_) {}, onError: (Object _) {});
        } else {
          final p = await _propia(quiet: quiet);
          if (!mounted) return;
          if (p == null) {
            // Puede que el primer mensaje ya la haya creado mientras tanto.
            if (_conv == null) {
              setState(() => _messages ??= const []);
              return;
            }
          } else {
            _conv = p;
          }
        }
      }
      final conv = _conv;
      if (conv == null) {
        if (mounted) setState(() => _messages ??= const []);
        return;
      }
      if (_messages == null) {
        final g = await _hiloGuardado(conv.id);
        if (g != null && mounted && _messages == null) {
          setState(() {
            // Lo guardado es anterior a cualquier cambio de estado hecho aquí.
            _conv = _cambiandoEstado || _versionEstado > 0
                ? _copiaConv(g.conversation, status: _conv?.status)
                : g.conversation;
            _messages = g.messages;
          });
          _scrollToEnd();
          mostrado = true;
        }
      }
      final pedido = _traerHilo(conv.id);
      final t = mostrado && !quiet
          ? await Sincronia.I.seguir(pedido, silencioso: true)
          : await pedido;
      if (!mounted) return;

      // Sólo se repinta si de verdad cambió algo. El refresco cada cinco
      // segundos reconstruía la lista aunque no hubiera nada nuevo.
      final hayNovedad = _hayMensajesNuevos(t.messages);
      // El estado que trae la lectura solo vale si empezó después del último
      // cambio hecho aquí y no hay otro en curso; si no, queda el que se ve.
      final estadoViejo =
          _cambiandoEstado || versionEstado != _versionEstado;
      final cambioEstado =
          !estadoViejo && t.conversation.status != _conv?.status;
      final llegaron = _confirmadosQueLlegaron(t.messages, lectura);
      if (!hayNovedad &&
          !cambioEstado &&
          llegaron.isEmpty &&
          _error == null &&
          !_sinRed &&
          _messages != null) {
        return;
      }

      setState(() {
        _conv = estadoViejo
            ? _copiaConv(t.conversation, status: _conv?.status)
            : t.conversation;
        _messages = t.messages;
        _salientes.removeWhere(llegaron.contains);
        _error = null;
        _sinRed = false;
      });

      // Y sólo se baja al final si el usuario ya estaba al final: si no, era
      // imposible leer el historial porque saltaba solo cada cinco segundos.
      if (hayNovedad && _estabaAlFinal) _scrollToEnd();
    } catch (e) {
      if (!mounted) return;
      if (_messages == null) {
        if (!quiet) setState(() => _error = userMessageFor(e));
      } else {
        final red = refrescoFallido(e, avisar: !quiet);
        if (red != _sinRed) setState(() => _sinRed = red);
      }
    } finally {
      _leyendo = false;
    }
  }

  /// Mensajes propios ya confirmados que esta lectura trae del servidor: su
  /// burbuja local se cambia por la del servidor sin parpadeo.
  Set<_Saliente> _confirmadosQueLlegaron(
    List<SupportMessage> servidor,
    int lectura,
  ) {
    final ids = servidor.map((m) => m.id).toSet();
    return {
      for (final s in _salientes)
        if (s.estado == EstadoMensaje.enviado &&
            (s.servidorId != null
                ? ids.contains(s.servidorId)
                : lectura > s.confirmadoEnLectura))
          s,
    };
  }

  /// Compara contra lo que ya está en pantalla: cantidad y último mensaje.
  /// Los mensajes propios en camino no cuentan: no vienen del servidor.
  bool _hayMensajesNuevos(List<SupportMessage> entrantes) {
    final actuales = _messages ?? const <SupportMessage>[];
    if (entrantes.length != actuales.length) return true;
    if (entrantes.isEmpty) return false;
    return entrantes.last.id != actuales.last.id;
  }

  /// Cerca del final (con holgura para no exigir precisión al dedo). Si aún no
  /// hay scroll —conversación corta o primera carga—, cuenta como "al final".
  bool get _estabaAlFinal {
    if (!_scroll.hasClients) return true;
    final pos = _scroll.position;
    return pos.pixels >= pos.maxScrollExtent - 120;
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _pickImage() async {
    // La calidad sigue el ajuste de la app: normal pesa menos y sube rápido.
    final alta = Ajustes.I.calidadFotos == 'alta';
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: alta ? 2400 : 1600,
      imageQuality: alta ? 90 : 80,
    );
    if (picked != null && mounted) {
      setState(() => _files.add(File(picked.path)));
    }
  }

  /// El mensaje aparece enseguida con un reloj y el campo queda libre para
  /// seguir escribiendo; se envían en orden por detrás.
  void _send() {
    final texto = _bodyCtrl.text.trim();
    if (texto.isEmpty && _files.isEmpty) return;
    final s = _Saliente(texto: texto, fotos: List.of(_files));
    _bodyCtrl.clear();
    Ajustes.I.tocar();
    setState(() {
      _salientes.add(s);
      _files.clear();
      _error = null;
    });
    // Tras enviar siempre se baja al final: es el mensaje propio recién
    // escrito y el usuario espera verlo.
    _scrollToEnd();
    _procesarCola();
  }

  /// Envía los mensajes en camino, uno tras otro y en el orden en que se
  /// escribieron. Sigue aunque la pantalla se cierre: lo escrito no se pierde.
  Future<void> _procesarCola() async {
    if (_enviandoCola) return;
    _enviandoCola = true;
    try {
      while (true) {
        final s = _salientes
            .where((x) => x.estado == EstadoMensaje.enviando)
            .firstOrNull;
        if (s == null) break;
        await _enviarUno(s);
      }
    } finally {
      _enviandoCola = false;
    }
  }

  Future<void> _enviarUno(_Saliente s) async {
    for (var intento = 0; ; intento++) {
      try {
        // Los archivos se vuelven a abrir en cada intento: un envío fallido
        // ya consumió los anteriores.
        final adjuntos = <MultipartFile>[
          for (final f in s.fotos) await MultipartFile.fromFile(f.path),
        ];
        final conv = _conv;
        if (conv == null) {
          // Primer mensaje: crea la conversación (si ya existía una, el
          // servidor suma el mensaje a esa).
          final creada = await Locator.support.start(
            body: s.texto,
            files: adjuntos,
          );
          _conv = creada;
        } else {
          final m = await Locator.support.reply(
            conv.id,
            body: s.texto,
            asRoot: widget.asRoot,
            files: adjuntos,
          );
          s.servidorId = m.id;
        }
        s.estado = EstadoMensaje.enviado;
        s.confirmadoEnLectura = _lecturas;
        if (mounted) setState(() {});
        // Trae la conversación (y la deja guardada) para cambiar la burbuja
        // local por la del servidor.
        _load(quiet: true);
        return;
      } catch (e) {
        // Sin red, se repite solo: el mensaje no llegó, no se duplica. Un
        // tiempo agotado esperando respuesta no se repite (pudo llegar).
        if (Sincronia.noLlego(e) && intento < Sincronia.reintentosRed.length) {
          await Future<void>.delayed(Sincronia.reintentosRed[intento]);
          continue;
        }
        s.estado = EstadoMensaje.fallido;
        s.motivo = motivoServidor(e);
        if (mounted) {
          setState(() {});
        } else {
          // La conversación ya se cerró: se avisa abajo para no perderlo.
          Sincronia.I.avisarFallo(
            'No se pudo enviar tu mensaje de soporte',
            e,
            accion: 'Reintentar',
            alAccion: () => _reintentar(s),
          );
        }
        return;
      }
    }
  }

  void _reintentar(_Saliente s) {
    if (s.estado != EstadoMensaje.fallido) return;
    s.estado = EstadoMensaje.enviando;
    s.motivo = null;
    if (mounted) setState(() {});
    _procesarCola();
  }

  void _descartar(_Saliente s) {
    setState(() => _salientes.remove(s));
  }

  Future<void> _opcionesFallido(_Saliente s) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (s.motivo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  s.motivo!,
                  style: TextStyle(color: GemPalette.textMuted),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Reintentar'),
              onTap: () => Navigator.pop(ctx, 'reintentar'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: GemPalette.danger),
              title: const Text('Descartar el mensaje'),
              onTap: () => Navigator.pop(ctx, 'descartar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (r == 'reintentar') _reintentar(s);
    if (r == 'descartar') _descartar(s);
  }

  void _verFoto(SupportAttachment a) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) => _FotoScreen(url: a.url, nombre: a.name),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  /// Bloquear y desbloquear se ven enseguida; si el servidor no lo acepta,
  /// vuelve como estaba y se avisa con Reintentar.
  Future<void> _cambiarEstado(String nuevo) async {
    final conv = _conv;
    if (conv == null || _cambiandoEstado || conv.status == nuevo) return;
    if (nuevo == 'BLOCKED') {
      final ok = await confirmarAccion(
        context,
        titulo: '¿Bloquear a ${conv.authorName}?',
        texto: 'Ya no podrá escribirte por este canal.',
        boton: 'Bloquear',
        peligro: false,
      );
      if (!ok || !mounted) return;
    }
    final anterior = conv.status;
    void poner(String status) {
      final c = _conv;
      if (c == null) return;
      final nueva = _copiaConv(c, status: status);
      if (mounted) setState(() => _conv = nueva);
      widget.alCambiar?.call(nueva);
    }

    await optimista<void>(
      aplicar: () {
        _cambiandoEstado = true;
        _versionEstado++;
        poner(nuevo);
      },
      tarea: () => conMotivo(() => Locator.support.setStatus(conv.id, nuevo)),
      confirmar: (_) {
        _cambiandoEstado = false;
        _versionEstado++;
      },
      revertir: (_) {
        _cambiandoEstado = false;
        _versionEstado++;
        poner(anterior);
      },
      queFallo: nuevo == 'BLOCKED'
          ? 'No se pudo bloquear la conversación'
          : 'No se pudo desbloquear la conversación',
    );
  }

  @override
  Widget build(BuildContext context) {
    final bloqueada = _conv?.status == 'BLOCKED';
    final mensajes = _messages;
    final total = (mensajes?.length ?? 0) + _salientes.length;
    final enterEnvia = Ajustes.I.enterEnvia;
    return Scaffold(
      appBar: GemAppBar(
        title: Text(widget.asRoot ? (_conv?.authorName ?? '') : 'Soporte'),
        actions: [
          if (widget.asRoot && _conv != null)
            PopupMenuButton<String>(
              tooltip: 'Opciones',
              onSelected: _cambiarEstado,
              itemBuilder: (_) => [
                if (bloqueada)
                  const PopupMenuItem(
                    value: 'OPEN',
                    child: Text('Desbloquear'),
                  )
                else
                  const PopupMenuItem(
                    value: 'BLOCKED',
                    child: Text('Bloquear a esta persona'),
                  ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (_sinRed) const AvisoSinConexion(),
          Expanded(
            child: mensajes == null && _salientes.isEmpty
                ? (_error != null
                      ? GemListMessage(
                          message: _error!,
                          isError: true,
                          onRetry: _load,
                        )
                      : const Esqueleto(conAvatar: false))
                : total == 0
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SizedBox(height: 40),
                      Icon(
                        Icons.forum_outlined,
                        size: 48,
                        color: GemPalette.textMuted,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        widget.asRoot
                            ? 'Esta conversación todavía no tiene mensajes.'
                            : 'Escríbele al administrador principal: qué falla, '
                                  'qué falta o qué se te ocurre. Puedes adjuntar '
                                  'fotos. Todo queda en esta misma conversación.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          height: 1.5,
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    itemCount: total,
                    itemBuilder: (_, i) {
                      final n = mensajes?.length ?? 0;
                      if (i < n) {
                        final m = mensajes![i];
                        final mio = widget.asRoot
                            ? m.senderKind == 'ROOT'
                            : m.senderKind == 'AUTHOR';
                        return _Burbuja(
                          key: ValueKey('m-${m.id}'),
                          mio: mio,
                          texto: m.body,
                          creado: m.createdAt,
                          estado: mio ? EstadoMensaje.enviado : null,
                          adjuntos: [
                            for (final a in m.attachments)
                              a.kind == 'audio'
                                  ? TextButton.icon(
                                      icon: const Icon(
                                        Icons.play_circle_outline,
                                        size: 18,
                                      ),
                                      label: const Text('Escuchar nota'),
                                      onPressed: () => launchUrl(
                                        Uri.parse(a.url),
                                        mode: LaunchMode.externalApplication,
                                      ),
                                    )
                                  : _FotoEnBurbuja(
                                      url: a.url,
                                      onTap: () => _verFoto(a),
                                    ),
                          ],
                        );
                      }
                      final s = _salientes[i - n];
                      return AparecerSuave(
                        key: ValueKey('s-${s.id}'),
                        child: _Burbuja(
                          mio: true,
                          texto: s.texto,
                          creado: s.creado,
                          estado: s.estado,
                          onTap: s.estado == EstadoMensaje.fallido
                              ? () => _opcionesFallido(s)
                              : null,
                          adjuntos: [
                            for (final f in s.fotos)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxHeight: 280,
                                  ),
                                  child: Image.file(f, fit: BoxFit.cover),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (_error != null && (mensajes != null || _salientes.isNotEmpty))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: GemErrorBanner(message: _error!),
            ),
          if (_files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Text(
                    _files.length == 1
                        ? '1 foto lista para enviar'
                        : '${_files.length} fotos listas para enviar',
                    style: TextStyle(color: GemPalette.emerald, fontSize: 12),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => setState(_files.clear),
                    child: const Text('Quitar'),
                  ),
                ],
              ),
            ),
          if (bloqueada)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Esta conversación está bloqueada.',
                style: TextStyle(color: GemPalette.textMuted),
              ),
            )
          else
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.image_outlined),
                      onPressed: _pickImage,
                      tooltip: 'Adjuntar foto',
                    ),
                    Expanded(
                      child: TextField(
                        controller: _bodyCtrl,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        // Con el ajuste "Enter envía", la tecla manda el
                        // mensaje en vez de saltar de línea.
                        keyboardType: enterEnvia
                            ? TextInputType.text
                            : TextInputType.multiline,
                        textInputAction: enterEnvia
                            ? TextInputAction.send
                            : TextInputAction.newline,
                        onSubmitted: enterEnvia ? (_) => _send() : null,
                        decoration: const InputDecoration(
                          hintText: 'Escribe un mensaje',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      icon: const Icon(Icons.send_rounded),
                      onPressed: _send,
                      tooltip: 'Enviar',
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Burbuja de un mensaje. Los propios llevan su estado: reloj mientras se
/// envía, chulito cuando el servidor lo recibió y una alerta si no se pudo.
class _Burbuja extends StatelessWidget {
  const _Burbuja({
    super.key,
    required this.mio,
    required this.texto,
    required this.creado,
    required this.adjuntos,
    this.estado,
    this.onTap,
  });

  final bool mio;
  final String texto;
  final DateTime? creado;
  final List<Widget> adjuntos;
  final EstadoMensaje? estado;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('d MMM, HH:mm', 'es');
    final fallido = estado == EstadoMensaje.fallido;
    final suave = mio ? Colors.white70 : GemPalette.textMuted;
    final burbuja = Container(
      margin: EdgeInsets.only(bottom: fallido ? 4 : 10),
      padding: const EdgeInsets.all(11),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.78,
      ),
      decoration: BoxDecoration(
        color: mio ? GemPalette.sapphire : GemPalette.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: fallido ? Border.all(color: GemPalette.danger, width: 1.5) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (texto.isNotEmpty)
            Text(
              texto,
              style: TextStyle(
                color: mio ? Colors.white : GemPalette.textPrimary,
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
          for (final a in adjuntos)
            Padding(padding: const EdgeInsets.only(top: 6), child: a),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (creado != null)
                  Text(
                    df.format(creado!),
                    style: TextStyle(fontSize: 10.5, color: suave),
                  ),
                if (estado != null) ...[
                  const SizedBox(width: 5),
                  _IconoEstado(estado: estado!, color: suave),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return Align(
      alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mio
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          onTap == null
              ? burbuja
              : Semantics(
                  button: true,
                  label: 'Mensaje no enviado. Toca para reintentar',
                  child: GestureDetector(onTap: onTap, child: burbuja),
                ),
          if (fallido)
            Padding(
              padding: const EdgeInsets.only(bottom: 10, right: 4),
              child: Text(
                'No se envió. Toca para reintentar',
                style: TextStyle(
                  color: GemPalette.danger,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _IconoEstado extends StatelessWidget {
  const _IconoEstado({required this.estado, required this.color});
  final EstadoMensaje estado;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // El reloj y el chulito van del mismo gris suave que la hora; la alerta,
    // en blanco para que se lea sobre el azul (el borde rojo ya la marca).
    final (icono, texto) = switch (estado) {
      EstadoMensaje.enviando => (Icons.schedule_rounded, 'Enviando'),
      EstadoMensaje.fallido => (Icons.error_outline_rounded, 'No enviado'),
      _ => (Icons.done_rounded, 'Enviado'),
    };
    return AnimatedSwitcher(
      duration: duracionSuave(context, 180),
      child: Icon(
        icono,
        key: ValueKey(estado),
        size: 14,
        color: estado == EstadoMensaje.fallido ? Colors.white : color,
        semanticLabel: texto,
      ),
    );
  }
}

/// Foto dentro de una burbuja: un espacio del color del fondo mientras
/// carga (en vez de un hueco que salta) y un aviso si no se pudo traer.
class _FotoEnBurbuja extends StatelessWidget {
  const _FotoEnBurbuja({required this.url, required this.onTap});
  final String url;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Ver la foto en grande',
      child: GestureDetector(
        onTap: onTap,
        child: Hero(
          tag: url,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: Image.network(
                Ajustes.I.foto(url),
                fit: BoxFit.cover,
                loadingBuilder: (_, child, progreso) => progreso == null
                    ? child
                    : Container(
                        height: 160,
                        width: 220,
                        color: GemPalette.chip,
                      ),
                errorBuilder: (_, _, _) => Container(
                  height: 80,
                  width: 220,
                  alignment: Alignment.center,
                  color: GemPalette.chip,
                  child: Text(
                    'No se pudo cargar la foto.',
                    style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/* ── Foto en grande ── */

/// La foto a pantalla completa, como en WhatsApp: se acerca con dos dedos o
/// con doble toque, se recorre arrastrando y se cierra con la X o con atrás.
class _FotoScreen extends StatefulWidget {
  const _FotoScreen({required this.url, required this.nombre});
  final String url;
  final String nombre;

  @override
  State<_FotoScreen> createState() => _FotoScreenState();
}

class _FotoScreenState extends State<_FotoScreen>
    with SingleTickerProviderStateMixin {
  final _zoom = TransformationController();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _hacia;
  TapDownDetails? _dobleToque;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      final h = _hacia;
      if (h != null) _zoom.value = h.value;
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// Doble toque: acerca donde se tocó, o vuelve al tamaño normal.
  void _alternarZoom() {
    final acercada = _zoom.value.getMaxScaleOnAxis() > 1.05;
    final Matrix4 destino;
    if (acercada) {
      destino = Matrix4.identity();
    } else {
      final p = _dobleToque?.localPosition ?? Offset.zero;
      const escala = 2.6;
      destino = Matrix4.identity()
        ..translateByDouble(-p.dx * (escala - 1), -p.dy * (escala - 1), 0, 1)
        ..scaleByDouble(escala, escala, 1, 1);
    }
    _hacia = Matrix4Tween(
      begin: _zoom.value,
      end: destino,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.duration = duracionSuave(context);
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        // El tema general pinta los íconos oscuros; sobre negro no se veían.
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Cerrar',
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.open_in_new),
            tooltip: 'Abrir el original',
            onPressed: () => launchUrl(
              Uri.parse(widget.url),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      ),
      body: GestureDetector(
        onDoubleTapDown: (d) => _dobleToque = d,
        onDoubleTap: _alternarZoom,
        child: InteractiveViewer(
          transformationController: _zoom,
          minScale: 1,
          maxScale: 6,
          child: Center(
            child: Hero(
              tag: widget.url,
              child: Image.network(
                widget.url,
                fit: BoxFit.contain,
                semanticLabel: widget.nombre,
                loadingBuilder: (_, child, progreso) => progreso == null
                    ? child
                    : const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
                errorBuilder: (_, _, _) => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No se pudo cargar la foto.',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
