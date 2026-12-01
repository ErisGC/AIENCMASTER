import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';

/* ───────────────────────── Inicio (muro) ───────────────────────── */

class FeedTab extends StatefulWidget {
  const FeedTab({super.key});

  @override
  State<FeedTab> createState() => FeedTabState();
}

class FeedTabState extends State<FeedTab> {
  static const _filtros = {
    'all': 'Todo',
    'prayers': 'Oración',
    'posts': 'Publicaciones',
    'church': 'Mi iglesia',
  };

  String _filtro = 'all';
  final List<Publicacion> _items = [];
  List<Publicacion> _urgentes = const [];
  bool _cargando = true;
  bool _hayMas = true;
  bool _cargandoMas = false;
  String? _error;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) _masAbajo();
    });
    recargar();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> recargar() async {
    setState(() {
      _cargando = _items.isEmpty;
      _error = null;
    });
    try {
      final r = await Future.wait([
        Locator.m.feed(filter: _filtro),
        Locator.m.urgent(),
      ]);
      final pagina = r[0] as dynamic;
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(pagina.items as List<Publicacion>);
        _hayMas = pagina.hasMore as bool;
        _urgentes = r[1] as List<Publicacion>;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _masAbajo() async {
    if (!_hayMas || _cargandoMas || _items.isEmpty) return;
    _cargandoMas = true;
    try {
      final p = await Locator.m.feed(filter: _filtro, before: _items.last.createdAt);
      if (!mounted) return;
      setState(() {
        _items.addAll(p.items);
        _hayMas = p.hasMore;
      });
    } catch (_) {
      // Se reintenta al seguir bajando.
    } finally {
      _cargandoMas = false;
    }
  }

  void subirAlInicio() {
    if (_scroll.hasClients) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
  }

  void _quitar(String id) => setState(() => _items.removeWhere((p) => p.id == id));

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: recargar,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_urgentes.isNotEmpty)
            SliverToBoxAdapter(child: _FranjaUrgentes(items: _urgentes)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 54,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                children: [
                  for (final f in _filtros.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(f.value),
                        selected: _filtro == f.key,
                        onSelected: (_) {
                          if (_filtro == f.key) return;
                          setState(() {
                            _filtro = f.key;
                            _items.clear();
                          });
                          recargar();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_cargando)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (_error != null && _items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Vacio(
                icon: Icons.wifi_off_rounded,
                titulo: 'No pudimos cargar el muro',
                texto: _error,
                accion: 'Reintentar',
                onAccion: recargar,
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Vacio(
                icon: Icons.forum_rounded,
                titulo: 'Todavía no hay nada aquí',
                texto: 'Sé el primero en compartir algo o en pedir oración.',
                accion: 'Publicar',
                onAccion: () => context.push('/m/publicar'),
              ),
            )
          else
            SliverList.builder(
              itemCount: _items.length + (_hayMas ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == _items.length) {
                  return const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
                  );
                }
                final p = _items[i];
                return PostCard(
                  key: ValueKey(p.id),
                  post: p,
                  onBorrada: () => _quitar(p.id),
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 90)),
        ],
      ),
    );
  }
}

class _FranjaUrgentes extends StatelessWidget {
  const _FranjaUrgentes({required this.items});
  final List<Publicacion> items;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(Icons.priority_high_rounded, size: 18, color: GemPalette.ruby),
                const SizedBox(width: 4),
                Text(
                  'Oración urgente',
                  style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.ruby),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final p = items[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => context.push('/m/post/${p.id}'),
                  child: Container(
                    width: 250,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      color: GemPalette.rubyWeak,
                      border: Border.all(color: GemPalette.ruby.withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Avatar(name: p.author.displayName, url: p.author.photoUrl, size: 26),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                p.author.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: Text(
                            p.body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: GemPalette.textPrimary, height: 1.35),
                          ),
                        ),
                        Text(
                          '${p.prayerCount} orando',
                          style: TextStyle(fontSize: 12, color: GemPalette.ruby, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Tarjeta de publicación ───────────────────────── */

class PostCard extends StatefulWidget {
  const PostCard({super.key, required this.post, this.onBorrada, this.enDetalle = false});

  final Publicacion post;
  final VoidCallback? onBorrada;
  final bool enDetalle;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  Publicacion get p => widget.post;
  bool _expandido = false;

  /// "Estoy orando" y "Amén" responden al toque; si el servidor falla, se
  /// deshace el cambio.
  Future<void> _orar() async {
    HapticFeedback.lightImpact();
    final antes = (p.iPrayed, p.prayerCount);
    setState(() {
      p.iPrayed = !p.iPrayed;
      p.prayerCount += p.iPrayed ? 1 : -1;
    });
    try {
      final r = await Locator.m.pray(p.id, p.iPrayed);
      if (mounted) {
        setState(() {
          p.iPrayed = r.iPrayed;
          p.prayerCount = r.prayerCount;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        p.iPrayed = antes.$1;
        p.prayerCount = antes.$2;
      });
      avisar(context, mensajeDe(e));
    }
  }

  Future<void> _amen() async {
    HapticFeedback.selectionClick();
    final antes = (p.iAmen, p.amenCount);
    setState(() {
      p.iAmen = !p.iAmen;
      p.amenCount += p.iAmen ? 1 : -1;
    });
    try {
      final r = await Locator.m.amen(p.id, p.iAmen);
      if (mounted) {
        setState(() {
          p.iAmen = r.iAmen;
          p.amenCount = r.amenCount;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        p.iAmen = antes.$1;
        p.amenCount = antes.$2;
      });
      avisar(context, mensajeDe(e));
    }
  }

  Future<void> _menu() async {
    final accion = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (p.mine) ...[
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Editar'),
                onTap: () => Navigator.pop(c, 'editar'),
              ),
              if (p.kind == TipoPublicacion.prayer)
                ListTile(
                  leading: const Icon(Icons.update_rounded),
                  title: const Text('Publicar una actualización'),
                  onTap: () => Navigator.pop(c, 'actualizar'),
                ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: GemPalette.danger),
                title: Text('Borrar', style: TextStyle(color: GemPalette.danger)),
                onTap: () => Navigator.pop(c, 'borrar'),
              ),
            ] else ...[
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Denunciar esta publicación'),
                onTap: () => Navigator.pop(c, 'denunciar'),
              ),
              ListTile(
                leading: const Icon(Icons.block_rounded),
                title: Text('Bloquear a ${p.author.displayName}'),
                onTap: () => Navigator.pop(c, 'bloquear'),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || accion == null) return;
    switch (accion) {
      case 'editar':
        final texto = await pedirTexto(context, titulo: 'Editar', inicial: p.body);
        if (texto == null) return;
        try {
          await Locator.m.edit(p.id, texto);
          if (mounted) avisar(context, 'Guardado.');
          if (mounted) setState(() {});
        } catch (e) {
          if (mounted) avisar(context, mensajeDe(e));
        }
      case 'actualizar':
        if (mounted) unawaited(publicarActualizacion(context, p));
      case 'borrar':
        if (!await confirmar(context, titulo: 'Borrar', texto: '¿Borrar esta publicación?', si: 'Borrar', peligroso: true)) {
          return;
        }
        try {
          await Locator.m.remove(p.id);
          widget.onBorrada?.call();
          if (mounted && widget.enDetalle) context.pop();
        } catch (e) {
          if (mounted) avisar(context, mensajeDe(e));
        }
      case 'denunciar':
        if (mounted) await denunciar(context, tipo: 'POST', id: p.id);
      case 'bloquear':
        if (!await confirmar(
          context,
          titulo: 'Bloquear',
          texto: 'No verás nada de ${p.author.displayName} y esa persona tampoco verá lo tuyo. Puedes deshacerlo en Ajustes.',
          si: 'Bloquear',
        )) {
          return;
        }
        try {
          await Locator.m.block(p.author.id, true);
          widget.onBorrada?.call();
          if (mounted) avisar(context, 'Bloqueado.');
        } catch (e) {
          if (mounted) avisar(context, mensajeDe(e));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final largo = p.body.length > 320 && !_expandido && !widget.enDetalle;
    final etiqueta = switch (p.kind) {
      TipoPublicacion.prayer => const ('Petición de oración', Icons.volunteer_activism_rounded),
      TipoPublicacion.update => const ('Actualización', Icons.update_rounded),
      TipoPublicacion.post => null,
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Material(
        color: GemPalette.surface,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: widget.enDetalle ? null : () => context.push('/m/post/${p.parentId ?? p.id}'),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: p.urgent ? GemPalette.ruby.withValues(alpha: 0.5) : GemPalette.borderSoft,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => context.push('/m/hermano/${p.author.id}'),
                      child: Avatar(name: p.author.displayName, url: p.author.photoUrl),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.author.displayName,
                            style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
                          ),
                          Text(
                            [
                              p.author.churchName,
                              haceCuanto(p.createdAt),
                              if (p.visibility == Visibilidad.pastors) 'solo pastores',
                              if (p.edited) 'editado',
                            ].whereType<String>().join(' · '),
                            style: TextStyle(fontSize: 12.5, color: GemPalette.textMuted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Más opciones',
                      icon: Icon(Icons.more_horiz_rounded, color: GemPalette.textMuted),
                      onPressed: _menu,
                    ),
                  ],
                ),
                if (etiqueta != null || p.urgent || (p.mine && p.urgentStatus == 'REQUESTED')) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (p.urgent) Etiqueta('Urgente', color: GemPalette.ruby, icon: Icons.priority_high_rounded),
                      if (etiqueta != null) Etiqueta(etiqueta.$1, color: GemPalette.amethyst, icon: etiqueta.$2),
                      if (p.mine && p.urgentStatus == 'REQUESTED')
                        Etiqueta('Urgencia en revisión', color: GemPalette.topazText, icon: Icons.schedule_rounded),
                    ],
                  ),
                ],
                if (p.kind == TipoPublicacion.update && p.parentSummary != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Actualización de: ${p.parentSummary}',
                    style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
                  ),
                ],
                if (p.hidden) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: GemPalette.topazWeak,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Un moderador ocultó esta publicación: ${p.hiddenReason ?? 'revisa con tu pastor'}. Solo tú la ves.',
                      style: TextStyle(color: GemPalette.topazText, fontSize: 13),
                    ),
                  ),
                ],
                if (p.body.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      largo ? '${p.body.substring(0, 300).trimRight()}…' : p.body,
                      style: TextStyle(fontSize: 15.5, height: 1.45, color: GemPalette.textPrimary),
                    ),
                  ),
                  if (largo)
                    TextButton(
                      onPressed: () => setState(() => _expandido = true),
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32)),
                      child: const Text('Ver más'),
                    ),
                ],
                if (p.media.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FotosPublicacion(urls: p.media),
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (p.esOracion)
                      _Accion(
                        icon: p.iPrayed ? Icons.volunteer_activism : Icons.volunteer_activism_outlined,
                        texto: p.iPrayed ? 'Orando' : 'Estoy orando',
                        cuenta: p.prayerCount,
                        activo: p.iPrayed,
                        color: GemPalette.amethyst,
                        onTap: _orar,
                      ),
                    _Accion(
                      icon: p.iAmen ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      texto: 'Amén',
                      cuenta: p.amenCount,
                      activo: p.iAmen,
                      color: GemPalette.ruby,
                      onTap: _amen,
                    ),
                    _Accion(
                      icon: Icons.mode_comment_outlined,
                      texto: 'Comentar',
                      cuenta: p.commentCount,
                      activo: false,
                      color: GemPalette.sapphire,
                      onTap: widget.enDetalle ? null : () => context.push('/m/post/${p.parentId ?? p.id}'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Accion extends StatelessWidget {
  const _Accion({
    required this.icon,
    required this.texto,
    required this.cuenta,
    required this.activo,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String texto;
  final int cuenta;
  final bool activo;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = activo ? color : GemPalette.textMuted;
    return Flexible(
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: c,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
          child: Icon(icon, key: ValueKey(activo), size: 20),
        ),
        label: Text(
          cuenta > 0 ? '$texto · $cuenta' : texto,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/* ───────────────────────── Ayudantes ───────────────────────── */

Future<String?> pedirTexto(
  BuildContext context, {
  required String titulo,
  String inicial = '',
  String? ayuda,
  String boton = 'Guardar',
}) {
  final c = TextEditingController(text: inicial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(titulo),
      content: TextField(
        controller: c,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        maxLength: 5000,
        decoration: InputDecoration(hintText: ayuda),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            final t = c.text.trim();
            if (t.isNotEmpty) Navigator.pop(ctx, t);
          },
          child: Text(boton),
        ),
      ],
    ),
  );
}

Future<void> publicarActualizacion(BuildContext context, Publicacion p) async {
  final resumen = p.body.split('\n').first;
  final texto = await pedirTexto(
    context,
    titulo: 'Actualización de: ${resumen.length > 60 ? '${resumen.substring(0, 59)}…' : resumen}',
    ayuda: 'Cuenta cómo sigue el motivo: si mejoró, si empeoró, lo que quieras compartir.',
    boton: 'Publicar',
  );
  if (texto == null || !context.mounted) return;
  try {
    await Locator.m.addUpdate(p.id, texto);
    if (context.mounted) avisar(context, 'Actualización publicada. Les avisamos a quienes oraban.');
  } catch (e) {
    if (context.mounted) avisar(context, mensajeDe(e));
  }
}

const motivosDenuncia = {
  'OFENSIVO': 'Es ofensivo o irrespetuoso',
  'ACOSO': 'Acoso o intimidación',
  'SPAM': 'Publicidad o spam',
  'CONTENIDO_SEXUAL': 'Contenido sexual',
  'VIOLENCIA': 'Violencia o amenazas',
  'SUPLANTACION': 'Se hace pasar por otra persona',
  'OTRO': 'Otro motivo',
};

Future<void> denunciar(BuildContext context, {required String tipo, required String id}) async {
  final motivo = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('¿Por qué lo denuncias?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          for (final m in motivosDenuncia.entries)
            ListTile(title: Text(m.value), onTap: () => Navigator.pop(c, m.key)),
        ],
      ),
    ),
  );
  if (motivo == null || !context.mounted) return;
  try {
    await Locator.m.report(targetType: tipo, targetId: id, reason: motivo);
    if (context.mounted) avisar(context, 'Gracias. El pastor de esa iglesia lo revisará.');
  } catch (e) {
    if (context.mounted) avisar(context, mensajeDe(e));
  }
}

/* ───────────────────────── Publicar ───────────────────────── */

class ComposeScreen extends StatefulWidget {
  const ComposeScreen({super.key, this.oracion = false});
  final bool oracion;

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _texto = TextEditingController();
  late bool _oracion = widget.oracion;
  Visibilidad _vis = Visibilidad.church;
  bool _urgente = false;
  final List<XFile> _fotos = [];
  bool _enviando = false;
  double _progreso = 0;

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  Future<void> _agregarFotos(ImageSource fuente) async {
    final picker = ImagePicker();
    if (fuente == ImageSource.camera) {
      final f = await picker.pickImage(source: fuente, imageQuality: 82, maxWidth: 2000);
      if (f != null && _fotos.length < 4) setState(() => _fotos.add(f));
      return;
    }
    final l = await picker.pickMultiImage(imageQuality: 82, maxWidth: 2000, limit: 4 - _fotos.length);
    if (l.isNotEmpty) setState(() => _fotos.addAll(l.take(4 - _fotos.length)));
  }

  Future<void> _publicar() async {
    final body = _texto.text.trim();
    if (body.isEmpty && _fotos.isEmpty) {
      avisar(context, 'Escribe algo antes de publicar.');
      return;
    }
    setState(() {
      _enviando = true;
      _progreso = 0;
    });
    try {
      await Locator.m.create(
        oracion: _oracion,
        body: body,
        visibilidad: _vis,
        pedirUrgente: _oracion && _urgente && _vis != Visibilidad.pastors,
        fotos: _fotos,
        onProgress: (a, b) {
          if (b > 0 && mounted) setState(() => _progreso = a / b);
        },
      );
      if (!mounted) return;
      avisar(
        context,
        _oracion && _urgente
            ? 'Publicada. El pastor revisará si la marca como urgente.'
            : 'Publicado.',
      );
      context.pop(true);
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final yo = Locator.member.yo;
    return Scaffold(
      appBar: AppBar(
        title: Text(_oracion ? 'Pedir oración' : 'Nueva publicación'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton(
              onPressed: _enviando ? null : _publicar,
              child: const Text('Publicar'),
            ),
          ),
        ],
        bottom: _enviando
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(value: _progreso > 0 ? _progreso : null),
              )
            : null,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Publicación'), icon: Icon(Icons.edit_note_rounded)),
              ButtonSegment(value: true, label: Text('Petición de oración'), icon: Icon(Icons.volunteer_activism_rounded)),
            ],
            selected: {_oracion},
            onSelectionChanged: (s) => setState(() => _oracion = s.first),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Avatar(name: yo?.displayName ?? '', url: yo?.photoUrl),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<Visibilidad>(
                  initialValue: _vis,
                  decoration: const InputDecoration(labelText: 'Quién lo ve', isDense: true),
                  items: [
                    for (final v in Visibilidad.values)
                      if (_oracion || v != Visibilidad.pastors)
                        DropdownMenuItem(value: v, child: Text(visibilidadTexto(v))),
                  ],
                  onChanged: (v) => setState(() => _vis = v ?? Visibilidad.church),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _texto,
            autofocus: true,
            minLines: 5,
            maxLines: 14,
            maxLength: 5000,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: _oracion
                  ? '¿Por qué quieres que oremos? Escribe el motivo en la primera línea.'
                  : '¿Qué quieres compartir con los hermanos?',
              border: InputBorder.none,
            ),
          ),
          if (_fotos.isNotEmpty)
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _fotos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(_fotos[i].path),
                        width: 96,
                        height: 96,
                        fit: BoxFit.cover,
                        cacheWidth: 240,
                      ),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: IconButton.filledTonal(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Quitar',
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () => setState(() => _fotos.removeAt(i)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Row(
            children: [
              IconButton(
                tooltip: 'Fotos de la galería',
                onPressed: _fotos.length >= 4 ? null : () => _agregarFotos(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
              ),
              IconButton(
                tooltip: 'Tomar foto',
                onPressed: _fotos.length >= 4 ? null : () => _agregarFotos(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
              ),
              Text('${_fotos.length}/4', style: TextStyle(color: GemPalette.textMuted)),
            ],
          ),
          if (_oracion && _vis != Visibilidad.pastors)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _urgente,
              onChanged: (v) => setState(() => _urgente = v),
              title: const Text('Pedir que sea urgente'),
              subtitle: const Text(
                'Un pastor lo revisa. Mientras tanto se ve como un motivo más; si lo aprueba, se marca "Urgente" y se avisa a los hermanos.',
              ),
            ),
          if (_vis == Visibilidad.pastors)
            Text(
              'Solo lo verán los pastores de tu iglesia. Es para motivos confidenciales.',
              style: TextStyle(color: GemPalette.textMuted, height: 1.4),
            ),
          const SizedBox(height: 8),
          Text(
            'Si una foto muestra a otras personas, súbela solo con su permiso (con menores, el de sus padres).',
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5, height: 1.4),
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Detalle ───────────────────────── */

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({super.key, required this.id});
  final String id;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  Publicacion? _p;
  String? _error;
  final _comentario = TextEditingController();
  bool _enviando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _comentario.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final p = await Locator.m.post(widget.id);
      if (mounted) setState(() => _p = p);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    }
  }

  Future<void> _comentar() async {
    final t = _comentario.text.trim();
    if (t.isEmpty || _p == null) return;
    setState(() => _enviando = true);
    try {
      final c = await Locator.m.comment(_p!.id, t);
      _comentario.clear();
      if (mounted) {
        setState(() {
          _p!.comments.add(c);
          _p!.commentCount++;
        });
      }
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  String _quienesOran(Publicacion p) {
    if (p.prayerCount == 0) return 'Todavía nadie marcó que está orando.';
    final nombres = p.praying.take(2).map((a) => a.displayName.split(' ').first).toList();
    final resto = p.prayerCount - nombres.length;
    final base = nombres.join(', ');
    if (resto <= 0) return '$base ${p.prayerCount == 1 ? 'está' : 'están'} orando.';
    return '$base y $resto más están orando.';
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return Scaffold(
      appBar: AppBar(title: Text(p?.esOracion == true ? 'Petición de oración' : 'Publicación')),
      body: p == null
          ? (_error != null
              ? Vacio(icon: Icons.search_off_rounded, titulo: 'No disponible', texto: _error)
              : const Center(child: CircularProgressIndicator()))
          : Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _cargar,
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 20),
                      children: [
                        PostCard(post: p, enDetalle: true),
                        if (p.esOracion)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                            child: Text(
                              _quienesOran(p),
                              style: TextStyle(color: GemPalette.amethyst, fontWeight: FontWeight.w700),
                            ),
                          ),
                        if (p.mine && p.kind == TipoPublicacion.prayer)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                await publicarActualizacion(context, p);
                                await _cargar();
                              },
                              icon: const Icon(Icons.update_rounded),
                              label: const Text('Publicar una actualización'),
                            ),
                          ),
                        if (p.updates.isNotEmpty) ...[
                          const _Titulo('Actualizaciones'),
                          for (final u in p.updates)
                            _Burbuja(
                              titulo: 'Actualización de: ${u.parentSummary ?? ''}',
                              cuerpo: u.body,
                              fecha: u.createdAt,
                            ),
                        ],
                        _Titulo(p.comments.isEmpty ? 'Sin comentarios todavía' : 'Comentarios'),
                        for (final c in p.comments)
                          _ComentarioTile(
                            c: c,
                            puedeBorrar: c.mine || p.mine,
                            onBorrado: () => setState(() {
                              p.comments.remove(c);
                              p.commentCount--;
                            }),
                          ),
                      ],
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    decoration: BoxDecoration(
                      color: GemPalette.surface,
                      border: Border(top: BorderSide(color: GemPalette.borderSoft)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _comentario,
                            minLines: 1,
                            maxLines: 4,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: const InputDecoration(
                              hintText: 'Escribe un comentario…',
                              isDense: true,
                            ),
                          ),
                        ),
                        IconButton.filled(
                          tooltip: 'Enviar',
                          onPressed: _enviando ? null : _comentar,
                          icon: const Icon(Icons.send_rounded),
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

class _Titulo extends StatelessWidget {
  const _Titulo(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
        child: Text(texto, style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
      );
}

class _Burbuja extends StatelessWidget {
  const _Burbuja({required this.titulo, required this.cuerpo, required this.fecha});
  final String titulo;
  final String cuerpo;
  final DateTime fecha;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: GemPalette.amethystWeak,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titulo, style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
            const SizedBox(height: 4),
            Text(cuerpo, style: TextStyle(color: GemPalette.textPrimary, height: 1.4)),
            const SizedBox(height: 6),
            Text(haceCuanto(fecha), style: TextStyle(fontSize: 12, color: GemPalette.textMuted)),
          ],
        ),
      );
}

class _ComentarioTile extends StatelessWidget {
  const _ComentarioTile({required this.c, required this.puedeBorrar, required this.onBorrado});
  final Comentario c;
  final bool puedeBorrar;
  final VoidCallback onBorrado;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => context.push('/m/hermano/${c.author.id}'),
            child: Avatar(name: c.author.displayName, url: c.author.photoUrl, size: 34),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              decoration: BoxDecoration(color: GemPalette.chip, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.author.displayName,
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: GemPalette.textPrimary)),
                  const SizedBox(height: 2),
                  Text(c.body, style: TextStyle(color: GemPalette.textPrimary, height: 1.4)),
                  const SizedBox(height: 4),
                  Text(haceCuanto(c.createdAt), style: TextStyle(fontSize: 11.5, color: GemPalette.textMuted)),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Opciones',
            icon: Icon(Icons.more_vert_rounded, size: 18, color: GemPalette.textMuted),
            itemBuilder: (_) => [
              if (puedeBorrar) const PopupMenuItem(value: 'borrar', child: Text('Borrar')),
              if (!c.mine) const PopupMenuItem(value: 'denunciar', child: Text('Denunciar')),
            ],
            onSelected: (v) async {
              if (v == 'borrar') {
                try {
                  await Locator.m.removeComment(c.id);
                  onBorrado();
                } catch (e) {
                  if (context.mounted) avisar(context, mensajeDe(e));
                }
              } else {
                await denunciar(context, tipo: 'COMMENT', id: c.id);
              }
            },
          ),
        ],
      ),
    );
  }
}
