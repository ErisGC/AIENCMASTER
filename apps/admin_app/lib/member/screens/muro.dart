import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/router.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import '../muro_almacen.dart';
import '../bloqueo_hermanos.dart';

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

  /// Filtro cuyos datos están en [_items] (null mientras llegan los del
  /// filtro recién elegido).
  String? _filtroMostrado;
  final List<Publicacion> _items = [];
  List<Publicacion> _urgentes = const [];
  bool _cargando = true;
  bool _hayMas = false;
  bool _cargandoMas = false;
  bool _sinConexion = false;
  String? _error;

  /// Cada recarga lleva un número: si llega tarde la respuesta de una
  /// anterior (por ejemplo, de otro filtro), se descarta.
  int _pedido = 0;
  late int _nuevasVistas;
  final _scroll = ScrollController();
  late final MuroAlmacen _a = MuroAlmacen.I;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) _masAbajo();
    });
    _nuevasVistas = _a.nuevas;
    _a.addListener(_alCambiarAlmacen);
    _a.pideRefresco.addListener(_alPedirRefresco);
    recargar();
  }

  @override
  void dispose() {
    _a.removeListener(_alCambiarAlmacen);
    _a.pideRefresco.removeListener(_alPedirRefresco);
    _scroll.dispose();
    super.dispose();
  }

  void _alCambiarAlmacen() {
    if (!mounted) return;
    if (_a.nuevas != _nuevasVistas) {
      // Se empezó a publicar algo: se sube para verlo arriba.
      _nuevasVistas = _a.nuevas;
      WidgetsBinding.instance.addPostFrameCallback((_) => subirAlInicio());
    }
    setState(() {});
  }

  /// Algo se confirmó (publicar, borrar, bloquear…): lo guardado en el
  /// teléfono quedó viejo y se trae de nuevo por detrás, sin recortar lo que
  /// ya se cargó más abajo (la persona puede estar leyendo la página 3).
  void _alPedirRefresco() {
    if (mounted) recargar(fusionar: true);
  }

  static bool _encaja(Publicacion p, String filtro) => switch (filtro) {
        'prayers' => p.kind != TipoPublicacion.post,
        'posts' => p.kind == TipoPublicacion.post,
        'church' => p.mine || (p.author.churchName != null && p.author.churchName == Locator.member.yo?.churchName),
        _ => true,
      };

  /// Trae la primera página. Lo guardado en el teléfono se ve al instante y
  /// lo nuevo llega por detrás (con el indicador de la esquina): la lista
  /// nunca se cambia por una rueda de carga.
  ///
  /// Con [fusionar] (refresco por detrás), la primera página nueva reemplaza
  /// solo su tramo y lo que ya estaba cargado más abajo se queda, así no se
  /// pierde el lugar donde se iba leyendo.
  Future<void> recargar({bool fusionar = false}) async {
    final mio = ++_pedido;
    final filtro = _filtro;
    final pedidoEn = DateTime.now();
    final urgentes = _cargarUrgentes();
    try {
      final pagina = await Locator.m.feed(
        filter: filtro,
        enCache: (g) {
          // Lo guardado solo sirve si no hay ya algo de este filtro en pantalla.
          if (!mounted || mio != _pedido || (_filtroMostrado == filtro && _items.isNotEmpty)) return;
          final l = _a.unificar(g.items);
          setState(() {
            _items
              ..clear()
              ..addAll(l);
            _hayMas = g.hasMore;
            _filtroMostrado = filtro;
            _cargando = false;
          });
        },
      );
      if (!mounted || mio != _pedido) return;
      final l = _a.unificar(pagina.items, pedidoEn: pedidoEn, delMuro: true);
      // Sin más páginas en el servidor, lo de más abajo ya no existe. Con
      // cola null, la lista se queda como está (ver _colaBajo).
      final cola = fusionar && _filtroMostrado == filtro && pagina.hasMore ? _colaBajo(l) : const <Publicacion>[];
      setState(() {
        if (cola != null) {
          _items
            ..clear()
            ..addAll(l)
            ..addAll(cola);
          // La cola conserva su propio "hay más" (el de la última página que se pidió).
          if (cola.isEmpty) _hayMas = pagina.hasMore;
        }
        _filtroMostrado = filtro;
        _cargando = false;
        _sinConexion = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || mio != _pedido) return;
      final nada = _items.isEmpty;
      setState(() {
        _cargando = false;
        if (nada) {
          _error = Sincronia.motivoDe(e);
        } else if (Sincronia.esDeRed(e)) {
          _sinConexion = true;
        }
      });
      // Con el muro a la vista, un fallo que no es de red se cuenta abajo.
      if (!nada && !Sincronia.esDeRed(e)) Sincronia.I.avisarFallo('No se pudo actualizar el muro', e);
    }
    await urgentes;
  }

  /// Lo ya cargado más abajo de [primera] (páginas 2, 3…). Lo que quedaba
  /// dentro del tramo de la primera página y el servidor ya no trae (se
  /// borró, se silenció, se bloqueó) se deja ir.
  ///
  /// Null si la página nueva no alcanza a llegar hasta lo más nuevo que ya se
  /// veía (otros publicaron más de una página desde la última carga): unir
  /// las dos dejaría entre ellas un hueco que nunca se pediría, y cambiarlas
  /// sacaría a la persona de donde va leyendo. Lo que está a la vista sigue
  /// completo y en orden (lo borrado, bloqueado o silenciado ya se filtra
  /// aquí); lo nuevo llega al refrescar arriba.
  List<Publicacion>? _colaBajo(List<Publicacion> primera) {
    if (primera.isEmpty || _items.isEmpty) return const [];
    final hasta = primera.last.createdAt;
    if (hasta.isAfter(_items.first.createdAt)) return null;
    final ya = {for (final p in primera) p.id};
    return [
      for (final p in _items)
        if (!ya.contains(p.id) && !p.createdAt.isAfter(hasta)) p,
    ];
  }

  Future<void> _cargarUrgentes() async {
    final pedidoEn = DateTime.now();
    try {
      final l = await Locator.m.urgent(enCache: (g) {
        if (!mounted || _urgentes.isNotEmpty) return;
        final u = _a.unificar(g);
        setState(() => _urgentes = u);
      });
      if (!mounted) return;
      final u = _a.unificar(l, pedidoEn: pedidoEn, delMuro: true);
      setState(() => _urgentes = u);
    } catch (_) {
      // La franja es un extra: si falla, queda lo último que se vio.
    }
  }

  Future<void> _masAbajo() async {
    if (!_hayMas || _cargandoMas || _items.isEmpty || _filtroMostrado != _filtro) return;
    _cargandoMas = true;
    final mio = _pedido;
    final pedidoEn = DateTime.now();
    try {
      final p = await Locator.m.feed(filter: _filtro, before: _items.last.createdAt);
      if (!mounted || mio != _pedido) return;
      final ya = {for (final x in _items) x.id};
      final l = _a.unificar(p.items.where((x) => !ya.contains(x.id)), pedidoEn: pedidoEn, delMuro: true);
      setState(() {
        _items.addAll(l);
        _hayMas = p.hasMore;
      });
    } catch (_) {
      // Se reintenta al seguir bajando.
    } finally {
      _cargandoMas = false;
    }
  }

  void subirAlInicio() {
    if (!_scroll.hasClients) return;
    if (animacionesActivas(context)) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(0);
    }
  }

  void _cambiarFiltro(String f) {
    if (_filtro == f) return;
    // Vista inmediata: lo que ya está cargado y encaja con el filtro. Luego
    // llega lo guardado de ese filtro y después lo del servidor.
    final quedan = _items.where((p) => _encaja(p, f)).toList();
    setState(() {
      _filtro = f;
      _items
        ..clear()
        ..addAll(quedan);
      _filtroMostrado = null;
      _hayMas = false;
      _cargando = quedan.isEmpty;
      _error = null;
    });
    recargar();
  }

  /// Lo que se publica desde el teléfono va arriba; lo recién confirmado se
  /// intercala por fecha hasta que el servidor lo traiga en su lista.
  List<Publicacion> _lista() {
    bool encaja(Publicacion p) => _encaja(p, _filtro);
    final provisionales = _a.provisionales(encaja);
    final vistos = <String>{for (final p in provisionales) p.id};
    final base = <Publicacion>[];
    for (final p in _items) {
      if (vistos.add(p.id) && _a.visible(p)) base.add(_a.vigente(p));
    }
    for (final r in _a.recientes(encaja)) {
      if (!vistos.add(r.id)) continue;
      final i = base.indexWhere((p) => p.createdAt.isBefore(r.createdAt));
      if (i >= 0) {
        base.insert(i, r);
      } else if (!_hayMas) {
        base.add(r);
      }
    }
    return [...provisionales, ...base];
  }

  void _reintentar() {
    setState(() {
      _error = null;
      _cargando = true;
    });
    recargar();
  }

  @override
  Widget build(BuildContext context) {
    final lista = _lista();
    final urgentes = [
      for (final p in _urgentes)
        if (_a.visible(p)) _a.vigente(p),
    ];
    return RefreshIndicator(
      onRefresh: recargar,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_sinConexion || (_error != null && lista.isNotEmpty))
            SliverToBoxAdapter(
              child: AvisoSinConexion(
                texto: _sinConexion ? 'Sin conexión. Ves lo último que se cargó.' : 'No se pudo cargar el muro. $_error',
              ),
            ),
          if (urgentes.isNotEmpty) SliverToBoxAdapter(child: _FranjaUrgentes(items: urgentes)),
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
                        onSelected: (_) => _cambiarFiltro(f.key),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_cargando && lista.isEmpty)
            const SliverFillRemaining(child: Esqueleto(filas: 4, alto: 112))
          else if (_error != null && lista.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Vacio(
                icon: Icons.wifi_off_rounded,
                titulo: 'No pudimos cargar el muro',
                texto: _error,
                accion: 'Reintentar',
                onAccion: _reintentar,
              ),
            )
          else if (lista.isEmpty)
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
              itemCount: lista.length + (_hayMas ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == lista.length) {
                  return const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
                  );
                }
                final p = lista[i];
                final tarjeta = PostCard(post: p);
                return KeyedSubtree(
                  key: ValueKey(p.id),
                  child: _a.provisional(p.id) ? AparecerSuave(child: tarjeta) : tarjeta,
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
            height: 132,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final p = items[i];
                return InkWell(
                  key: ValueKey(p.id),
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

/// Tarjeta de una publicación. Escucha el estado compartido del muro: lo que
/// se haga con ella (aquí o en otra pantalla) se ve de inmediato.
class PostCard extends StatefulWidget {
  const PostCard({super.key, required this.post, this.onBorrada, this.enDetalle = false});

  final Publicacion post;

  /// Se llama cuando el servidor confirmó que se borró o que se bloqueó a
  /// quien la escribió (la tarjeta ya se había ocultado al tocar).
  final VoidCallback? onBorrada;
  final bool enDetalle;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  MuroAlmacen get _a => MuroAlmacen.I;
  Publicacion get p => _a.vigente(widget.post);
  bool _expandido = false;

  void _salirDelDetalle() {
    if (mounted && widget.enDetalle) Navigator.of(context).maybePop();
  }

  Future<void> _menu() async {
    final p = this.p;
    final nombre = p.author.displayName;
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
                leading: const Icon(Icons.volume_off_outlined),
                title: Text('Silenciar a $nombre en el muro'),
                subtitle: const Text('Dejas de ver sus publicaciones aquí. No se entera.'),
                onTap: () => Navigator.pop(c, 'silenciar'),
              ),
              ListTile(
                leading: const Icon(Icons.block_rounded),
                title: Text('Bloquear a $nombre'),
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
        if (texto == null || texto == p.body) return;
        editarPublicacion(p, texto);
      case 'actualizar':
        unawaited(publicarActualizacion(context, p));
      case 'borrar':
        if (!await confirmar(context, titulo: 'Borrar', texto: '¿Borrar esta publicación?', si: 'Borrar', peligroso: true)) {
          return;
        }
        unawaited(_a.borrar(p, alConfirmar: widget.onBorrada));
        _salirDelDetalle();
      case 'denunciar':
        await denunciar(context, tipo: 'POST', id: p.id);
      case 'silenciar':
        silenciarEnMuro(p.author.id, nombre);
      case 'bloquear':
        if (!await confirmar(
          context,
          titulo: 'Bloquear',
          texto: 'No verás nada de $nombre y esa persona tampoco verá lo tuyo. Puedes deshacerlo en Ajustes.',
          si: 'Bloquear',
        )) {
          return;
        }
        bloquearHermano(p.author.id, nombre, alConfirmar: widget.onBorrada);
        _salirDelDetalle();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _a,
      builder: (context, _) {
        final p = this.p;
        final enCamino = _a.provisional(p.id);
        return MarcaPendiente(
          pendiente: enCamino || _a.guardando(p.id),
          borrando: _a.borrando(p.id),
          child: _tarjeta(context, p, enCamino),
        );
      },
    );
  }

  String _cuando(Publicacion p, bool enCamino) {
    if (!enCamino) return haceCuanto(p.createdAt);
    final avance = _a.progreso(p.id);
    // Con fotos, el avance de la subida.
    if (avance != null && avance < 1) return 'Publicando… ${(avance * 100).round()} %';
    return 'Publicando…';
  }

  Widget _tarjeta(BuildContext context, Publicacion p, bool enCamino) {
    final largo = p.body.length > 320 && !_expandido && !widget.enDetalle;
    final etiqueta = switch (p.kind) {
      TipoPublicacion.prayer => const ('Petición de oración', Icons.volunteer_activism_rounded),
      TipoPublicacion.update => const ('Actualización', Icons.update_rounded),
      TipoPublicacion.post => null,
    };
    // Mientras se publica todavía no existe en el servidor: no se puede
    // abrir, ni orar, ni comentar.
    final abrir = widget.enDetalle || enCamino ? null : () => context.push('/m/post/${p.parentId ?? p.id}');

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Material(
        color: GemPalette.surface,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: abrir,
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
                              _cuando(p, enCamino),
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
                      onPressed: enCamino ? null : _menu,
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
                    child: FotosPublicacion(urls: p.media, locales: _a.fotosLocales(p.id)),
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (p.esOracion)
                      _Accion(
                        icon: p.iPrayed ? Icons.volunteer_activism : Icons.volunteer_activism_outlined,
                        texto: p.iPrayed ? 'Orando' : 'Orar',
                        cuenta: p.prayerCount,
                        activo: p.iPrayed,
                        color: GemPalette.amethyst,
                        onTap: enCamino ? null : () => _a.alternarOracion(p),
                      ),
                    _Accion(
                      icon: p.iAmen ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      texto: 'Amén',
                      cuenta: p.amenCount,
                      activo: p.iAmen,
                      color: GemPalette.ruby,
                      onTap: enCamino ? null : () => _a.alternarAmen(p),
                    ),
                    _Accion(
                      icon: Icons.mode_comment_outlined,
                      texto: 'Comentar',
                      cuenta: p.commentCount,
                      activo: false,
                      color: GemPalette.sapphire,
                      onTap: abrir,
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
          duration: duracionSuave(context),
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

/// Pide un texto en un cuadro de diálogo. Devuelve null si se cancela.
Future<String?> pedirTexto(
  BuildContext context, {
  required String titulo,
  String inicial = '',
  String? ayuda,
  String boton = 'Guardar',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _DialogoTexto(titulo: titulo, inicial: inicial, ayuda: ayuda, boton: boton),
    );

/// El cuadro es dueño de su controlador, así se libera al cerrarse (antes
/// quedaba vivo cada vez que se abría).
class _DialogoTexto extends StatefulWidget {
  const _DialogoTexto({required this.titulo, required this.inicial, this.ayuda, required this.boton});
  final String titulo;
  final String inicial;
  final String? ayuda;
  final String boton;

  @override
  State<_DialogoTexto> createState() => _DialogoTextoState();
}

class _DialogoTextoState extends State<_DialogoTexto> {
  late final _c = TextEditingController(text: widget.inicial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo),
      content: TextField(
        controller: _c,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        maxLength: 5000,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: widget.ayuda),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            final t = _c.text.trim();
            if (t.isNotEmpty) Navigator.pop(context, t);
          },
          child: Text(widget.boton),
        ),
      ],
    );
  }
}

/// Cambia el texto de una publicación propia al instante. Si el servidor no
/// lo acepta, vuelve el texto anterior y "Revisar" reabre el cuadro con lo
/// que se había escrito.
void editarPublicacion(Publicacion p, String texto) {
  unawaited(MuroAlmacen.I.editar(
    p,
    texto,
    revisar: (t) async {
      final ctx = navegadorRaiz.currentContext;
      if (ctx == null) return;
      final nuevo = await pedirTexto(ctx, titulo: 'Editar', inicial: t);
      if (nuevo != null) editarPublicacion(MuroAlmacen.I.buscar(p.id) ?? p, nuevo);
    },
  ));
}

/// "Actualización de:" en una petición propia. Aparece de una vez en el
/// detalle y arriba del muro; [inicial] e [id] vienen de un intento que no
/// se pudo publicar (si el texto no cambió, se reusa el id y no se duplica).
Future<void> publicarActualizacion(BuildContext context, Publicacion p, {String inicial = '', String? id}) async {
  final resumen = p.body.split('\n').first;
  final texto = await pedirTexto(
    context,
    titulo: 'Actualización de: ${resumen.length > 60 ? '${resumen.substring(0, 59)}…' : resumen}',
    ayuda: 'Cuenta cómo sigue el motivo: si mejoró, si empeoró, lo que quieras compartir.',
    boton: 'Publicar',
    inicial: inicial,
  );
  if (texto == null) return;
  unawaited(MuroAlmacen.I.publicarActualizacion(
    p,
    texto,
    id: id != null && texto == inicial ? id : null,
    revisar: (t, uid) {
      final ctx = navegadorRaiz.currentContext;
      if (ctx != null) publicarActualizacion(ctx, MuroAlmacen.I.buscar(p.id) ?? p, inicial: t, id: uid);
    },
  ));
}

/// Silencia a alguien en el muro de una vez, con la opción de deshacerlo.
void silenciarEnMuro(String id, String nombre) {
  final a = MuroAlmacen.I;
  final g = a.generacion;
  unawaited(a.silenciar(id, on: true, nombre: nombre));
  avisarSiempre(
    'Ya no verás las publicaciones de $nombre en el muro.',
    accion: 'Deshacer',
    // El aviso puede seguir a la vista tras cerrar la sesión: deshacer no
    // debe tocar la cuenta de quien entre después.
    alAccion: () {
      if (a.sigue(g)) a.silenciar(id, on: false, nombre: nombre);
    },
  );
}

/// Bloquea a alguien: todo lo suyo desaparece de una vez.
void bloquearHermano(String id, String nombre, {VoidCallback? alConfirmar}) {
  final a = MuroAlmacen.I;
  final g = a.generacion;
  unawaited(a.bloquear(id, on: true, nombre: nombre, alConfirmar: alConfirmar));
  avisarSiempre(
    'Bloqueaste a $nombre.',
    accion: 'Deshacer',
    alAccion: () {
      if (a.sigue(g)) a.bloquear(id, on: false, nombre: nombre);
    },
  );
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

/// Pide el motivo y agradece enseguida; la denuncia se envía por detrás y,
/// si no llega, el aviso ofrece reintentar.
Future<void> denunciar(BuildContext context, {required String tipo, required String id}) async {
  final motivo = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    // En pantallas bajas (o con letra grande) la lista se desplaza en vez
    // de cortarse.
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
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
    ),
  );
  if (motivo == null) return;
  // Un "Reintentar" después de cerrar la sesión no la envía a nombre de
  // quien entre después.
  final g = MuroAlmacen.I.generacion;
  unawaited(optimista<void>(
    aplicar: () {
      if (MuroAlmacen.I.sigue(g)) avisarSiempre('Gracias. El pastor de esa iglesia lo revisará.');
    },
    tarea: () => MuroAlmacen.I.soloSiSigue(g, () => Locator.m.report(targetType: tipo, targetId: id, reason: motivo)),
    queFallo: 'No se envió la denuncia',
  ));
}

/// "Revisar" tras un fallo al publicar: vuelve a abrir la pantalla de
/// publicar con todo lo que se había escrito, aunque la que lo pidió ya se
/// haya cerrado.
void revisarPublicacion(BorradorPublicacion b) {
  MuroAlmacen.I.guardarBorrador(b);
  final ctx = navegadorRaiz.currentContext;
  if (ctx == null) return;
  final router = GoRouter.maybeOf(ctx);
  if (router != null) {
    router.push('/m/publicar?oracion=${b.oracion}');
  } else {
    navegadorRaiz.currentState?.push(MaterialPageRoute<void>(builder: (_) => ComposeScreen(oracion: b.oracion)));
  }
}

/* ───────────────────────── Publicar ───────────────────────── */

class ComposeScreen extends StatefulWidget {
  const ComposeScreen({super.key, this.oracion = false, this.borrador});
  final bool oracion;

  /// Lo que no se alcanzó a publicar. Si no se pasa, se toma el que haya
  /// quedado pendiente de revisar.
  final BorradorPublicacion? borrador;

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _texto = TextEditingController();
  late bool _oracion = widget.oracion;
  late Visibilidad _vis = _audienciaInicial();
  bool _urgente = false;
  final List<XFile> _fotos = [];

  /// El intento que falló y se está revisando (para reusar su id).
  BorradorPublicacion? _anterior;
  bool _enviado = false;

  /// La que la persona eligió en Ajustes para lo que publica.
  static Visibilidad _audienciaInicial() =>
      Ajustes.I.audienciaPorDefecto == 'ASSOCIATION' ? Visibilidad.association : Visibilidad.church;

  @override
  void initState() {
    super.initState();
    final b = widget.borrador ?? MuroAlmacen.I.tomarBorrador();
    if (b != null) {
      _anterior = b;
      _texto.text = b.texto;
      _oracion = b.oracion;
      _vis = b.visibilidad;
      _urgente = b.urgente;
      _fotos.addAll(b.fotos);
    }
  }

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  void _descartar() {
    setState(() {
      _anterior = null;
      _texto.clear();
      _oracion = widget.oracion;
      _vis = _audienciaInicial();
      _urgente = false;
      _fotos.clear();
    });
  }

  Future<void> _agregarFotos(ImageSource fuente) async {
    final picker = ImagePicker();
    // La calidad de las fotos que se envían es un ajuste de la app.
    final alta = Ajustes.I.calidadFotos == 'alta';
    final calidad = alta ? 92 : 82;
    final ancho = alta ? 2560.0 : 2000.0;
    if (fuente == ImageSource.camera) {
      // Volver de la cámara no debe pedir el desbloqueo.
      final f = await BloqueoHermanos.I.sinBloquear(
        () => picker.pickImage(source: fuente, imageQuality: calidad, maxWidth: ancho),
      );
      if (f != null && mounted && _fotos.length < 4) setState(() => _fotos.add(f));
      return;
    }
    final l = await BloqueoHermanos.I.sinBloquear(
      () => picker.pickMultiImage(imageQuality: calidad, maxWidth: ancho, limit: 4 - _fotos.length),
    );
    if (l.isNotEmpty && mounted) setState(() => _fotos.addAll(l.take(4 - _fotos.length)));
  }

  /// Cierra enseguida: la publicación aparece arriba del muro mientras sube.
  void _publicar() {
    if (_enviado) return;
    final body = _texto.text.trim();
    if (body.isEmpty && _fotos.isEmpty) {
      avisar(context, 'Escribe algo antes de publicar.');
      return;
    }
    BorradorPublicacion con(String id) => BorradorPublicacion(
          id: id,
          oracion: _oracion,
          texto: body,
          visibilidad: _vis,
          urgente: _urgente,
          fotos: List.of(_fotos),
        );
    var b = con(MuroAlmacen.nuevoId());
    final antes = _anterior;
    // Lo mismo que ya se intentó: mismo id, por si el primer envío sí llegó.
    if (antes != null && antes.mismoContenido(b)) b = con(antes.id);
    _enviado = true;
    unawaited(MuroAlmacen.I.publicar(b, revisar: revisarPublicacion));
    Navigator.of(context).pop(true);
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
              onPressed: _publicar,
              child: const Text('Publicar'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_anterior != null)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              decoration: BoxDecoration(
                color: GemPalette.topazWeak,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.history_rounded, size: 18, color: GemPalette.topazText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Esto no se alcanzó a publicar. Revísalo y vuelve a intentarlo.',
                      style: TextStyle(color: GemPalette.topazText, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                  TextButton(onPressed: _descartar, child: const Text('Descartar')),
                ],
              ),
            ),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Publicación'), icon: Icon(Icons.edit_note_rounded)),
              ButtonSegment(value: true, label: Text('Petición de oración'), icon: Icon(Icons.volunteer_activism_rounded)),
            ],
            selected: {_oracion},
            onSelectionChanged: (s) => setState(() {
              _oracion = s.first;
              // "Solo los pastores" es solo para peticiones.
              if (!_oracion && _vis == Visibilidad.pastors) _vis = _audienciaInicial();
            }),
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
                  onChanged: (v) => setState(() => _vis = v ?? _audienciaInicial()),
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
          const AvisoNoEsCanalFormal(relleno: EdgeInsets.only(bottom: 10)),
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
                        errorBuilder: (_, _, _) => Container(width: 96, height: 96, color: GemPalette.chip),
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
  MuroAlmacen get _a => MuroAlmacen.I;

  /// La publicación (la copia vigente del muro si ya se había visto: así se
  /// pinta sin esperar).
  Publicacion? _p;

  /// Lo que solo trae el detalle. Null mientras llega.
  List<Publicacion>? _actualizaciones;
  List<Comentario>? _comentarios;
  List<Autor> _orando = const [];

  String? _error;
  bool _sinConexion = false;
  bool _yaNoEsta = false;

  final _comentario = TextEditingController();
  final _scroll = ScrollController();

  /// Comentarios que van en camino, los recién confirmados (chulito breve) y
  /// los que se están borrando.
  final Set<String> _enviando = {};
  final Set<String> _listos = {};
  final Set<String> _borrandoC = {};
  final Set<Timer> _relojes = {};

  /// Comentarios propios que el servidor confirmó en esta pantalla, con la
  /// hora de la confirmación. Una respuesta del detalle que salió antes no
  /// los conoce: sin esto, el comentario desaparecería al llegar.
  final Map<String, (Comentario, DateTime)> _confirmados = {};

  /// El último comentario que no se alcanzó a confirmar. Si se vuelve a
  /// enviar el mismo texto va con el mismo id: si el primer envío sí llegó,
  /// el servidor no lo duplica.
  ({String texto, String id})? _fallido;

  /// Cuándo salió el pedido cuya respuesta se ve ahora. Una respuesta que
  /// salió antes y llega después (un refresco rápido le ganó a la carga
  /// inicial lenta) ya no aporta nada y quitaría lo que mostró la nueva.
  DateTime? _vistoEn;

  @override
  void initState() {
    super.initState();
    _p = _a.buscar(widget.id);
    _a.addListener(_alCambiar);
    _cargar();
  }

  @override
  void dispose() {
    _a.removeListener(_alCambiar);
    for (final r in _relojes) {
      r.cancel();
    }
    _comentario.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _alCambiar() {
    if (mounted) setState(() {});
  }

  /// Con [silencioso] (para ver si un comentario que falló sí quedó
  /// publicado) no gira la esquina ni avisa si falla: ya hay un aviso abajo.
  Future<void> _cargar({bool silencioso = false}) async {
    final pedidoEn = DateTime.now();
    try {
      final d = silencioso
          ? await Locator.m.post(widget.id)
          : await Locator.m.post(widget.id, enCache: (g) {
              if (!mounted || _comentarios != null) return;
              _aplicar(g, null);
            });
      if (!mounted || _yaHayMasNuevo(pedidoEn)) return;
      _vistoEn = pedidoEn;
      _aplicar(d, pedidoEn);
      if (_sinConexion || _error != null) {
        setState(() {
          _sinConexion = false;
          _error = null;
        });
      }
    } catch (e) {
      // Si ya se ve lo de un pedido posterior, este fallo no cambia nada.
      if (!mounted || silencioso || _yaHayMasNuevo(pedidoEn)) return;
      if (e is MemberApiException && e.status == 404) {
        setState(() => _yaNoEsta = true);
      } else if (_p == null) {
        setState(() => _error = Sincronia.motivoDe(e));
      } else if (Sincronia.esDeRed(e)) {
        setState(() => _sinConexion = true);
      } else {
        Sincronia.I.avisarFallo('No se pudo actualizar la publicación', e);
      }
    }
  }

  bool _yaHayMasNuevo(DateTime pedidoEn) {
    final v = _vistoEn;
    return v != null && pedidoEn.isBefore(v);
  }

  void _aplicar(Publicacion d, DateTime? pedidoEn) {
    final p = _a.unificar([d], pedidoEn: pedidoEn).first;
    final enServidor = {for (final c in d.comments) c.id};
    if (pedidoEn != null) {
      // Lo confirmado antes de que saliera este pedido ya lo conoce el
      // servidor: si lo trae, se ve desde ahí; si no, se borró allá.
      _confirmados.removeWhere((_, v) => v.$2.isBefore(pedidoEn));
      // El que falló en duda sí había llegado: ya está publicado, así que su
      // texto sale de la caja (si nadie lo cambió).
      final f = _fallido;
      if (f != null && enServidor.contains(f.id)) {
        _fallido = null;
        if (_comentario.text.trim() == f.texto) _comentario.clear();
      }
    }
    // Se conservan, en su sitio, los propios que van en camino y los
    // confirmados que esta respuesta (más vieja) todavía no conoce.
    final propios = [
      for (final c in _comentarios ?? const <Comentario>[])
        if (!enServidor.contains(c.id) && (_enviando.contains(c.id) || _confirmados.containsKey(c.id))) c,
    ];
    setState(() {
      _p = p;
      _comentarios = [
        ...d.comments.where((c) => !_a.comentarioBorrado(c.id)),
        ...propios,
      ];
      _actualizaciones = List.of(d.updates);
      _orando = d.praying;
    });
  }

  void _bajarAlFinal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final fin = _scroll.position.maxScrollExtent;
      if (animacionesActivas(context)) {
        _scroll.animateTo(fin, duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
      } else {
        _scroll.jumpTo(fin);
      }
    });
  }

  /// El comentario aparece de una vez con un reloj; al confirmarse, un
  /// chulito breve. Si no se pudo, se quita y el texto vuelve a la caja.
  void _comentar() {
    final t = _comentario.text.trim();
    final p = _p;
    if (t.isEmpty || p == null) return;
    // El mismo texto que no se alcanzó a confirmar va con el mismo id; si lo
    // cambió, es otro comentario.
    final f = _fallido;
    final id = f != null && f.texto == t ? f.id : MuroAlmacen.nuevoId();
    _fallido = null;
    _enviarComentario(p, t, id);
  }

  /// "Reintentar" del aviso, con el mismo id. Si mientras tanto el refresco
  /// mostró que el primer envío sí llegó, no hay nada que repetir.
  void _reintentarComentario(Publicacion p, String t, String id) {
    if (mounted) {
      if (_comentarios?.any((c) => c.id == id) ?? false) return;
      if (_fallido?.id == id) _fallido = null;
    }
    _enviarComentario(p, t, id);
  }

  /// ¿El pedido pudo llegar aunque falló? (se perdió la respuesta o el
  /// servidor falló a medias). Un rechazo claro o un pedido que no salió del
  /// teléfono no dejan nada creado.
  static bool _quizaLlego(Object e) {
    if (Sincronia.noLlego(e)) return false;
    if (e is MemberApiException) return e.status == 0 || e.status >= 500;
    return true;
  }

  void _enviarComentario(Publicacion p, String t, String id) {
    // Un doble toque no manda dos veces el mismo comentario a la vez.
    if (_enviando.contains(id)) return;
    final g = _a.generacion;
    final provisional = Comentario(id: id, body: t, createdAt: DateTime.now(), mine: true, author: autorYo());
    unawaited(optimista<Comentario>(
      aplicar: () {
        // Tras cerrar la sesión, un reintento no toca nada.
        if (!_a.sigue(g)) return;
        _a.ocupar(p.id);
        _a.sumarComentario(p.id, 1);
        if (!mounted) return;
        if (_comentario.text.trim() == t) _comentario.clear();
        setState(() {
          _comentarios = [...?_comentarios?.where((c) => c.id != id), provisional];
          _enviando.add(id);
        });
        _bajarAlFinal();
      },
      tarea: () => _a.soloSiSigue(g, () => Locator.m.comment(p.id, t, id: id)),
      confirmar: (c) {
        if (!_a.sigue(g)) return;
        _a.soltar(p.id);
        if (!mounted) return;
        setState(() {
          _comentarios = [
            for (final x in _comentarios ?? const <Comentario>[])
              if (x.id == id) c else x,
          ];
          _enviando.remove(id);
          _listos.add(c.id);
          _confirmados[c.id] = (c, DateTime.now());
        });
        late final Timer reloj;
        reloj = Timer(const Duration(milliseconds: 1400), () {
          _relojes.remove(reloj);
          if (mounted) setState(() => _listos.remove(c.id));
        });
        _relojes.add(reloj);
      },
      revertir: (e) {
        if (!_a.sigue(g)) return;
        _a.soltar(p.id);
        _a.sumarComentario(p.id, -1);
        if (!mounted) return;
        setState(() {
          _comentarios = [...?_comentarios?.where((c) => c.id != id)];
          _enviando.remove(id);
        });
        _fallido = (texto: t, id: id);
        if (_comentario.text.trim().isEmpty) _comentario.text = t;
        // Si el pedido pudo llegar, se mira en silencio: si quedó publicado,
        // aparece y la caja se limpia.
        if (_quizaLlego(e)) unawaited(_cargar(silencioso: true));
      },
      queFallo: 'No se publicó tu comentario',
      accion: 'Reintentar',
      alAccion: () => _reintentarComentario(p, t, id),
    ));
  }

  /// Se pliega enseguida y se quita al confirmarse; si el servidor no lo
  /// borra, vuelve a su sitio.
  Future<void> _borrarComentario(Comentario c) async {
    final p = _p;
    if (p == null || _borrandoC.contains(c.id)) return;
    if (!await confirmar(context, titulo: 'Borrar comentario', texto: '¿Borrar este comentario?', si: 'Borrar', peligroso: true)) {
      return;
    }
    final g = _a.generacion;
    unawaited(optimista<void>(
      aplicar: () {
        if (!_a.sigue(g)) return;
        _a.ocupar(p.id);
        _a.sumarComentario(p.id, -1);
        if (mounted) setState(() => _borrandoC.add(c.id));
      },
      tarea: () => _a.soloSiSigue(g, () => Locator.m.removeComment(c.id)),
      confirmar: (_) {
        if (!_a.sigue(g)) return;
        _a.soltar(p.id);
        _a.marcarComentarioBorrado(c.id);
        _confirmados.remove(c.id);
        if (!mounted) return;
        setState(() {
          _borrandoC.remove(c.id);
          _comentarios = [...?_comentarios?.where((x) => x.id != c.id)];
        });
      },
      revertir: (_) {
        if (!_a.sigue(g)) return;
        _a.soltar(p.id);
        _a.sumarComentario(p.id, 1);
        if (mounted) setState(() => _borrandoC.remove(c.id));
      },
      queFallo: 'No se borró el comentario',
    ));
  }

  String _quienesOran(Publicacion p) {
    final n = p.prayerCount;
    if (n == 0) return 'Todavía nadie marcó que está orando.';
    final nombres = _orando.take(2).map((a) => a.displayName.split(' ').first).toList();
    if (nombres.isEmpty) return n == 1 ? '1 persona está orando.' : '$n personas están orando.';
    final resto = n - nombres.length;
    final base = nombres.join(', ');
    if (resto <= 0) return '$base ${n == 1 ? 'está' : 'están'} orando.';
    return '$base y $resto más están orando.';
  }

  /// Actualizaciones del servidor más las que se acaban de publicar aquí.
  List<Publicacion> _todasActualizaciones(Publicacion p) {
    final vistos = <String>{};
    final l = <Publicacion>[
      for (final u in [...?_actualizaciones, ..._a.actualizacionesNuevas(p.id)])
        if (vistos.add(u.id) && _a.visible(u, enMuro: false)) _a.vigente(u),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return l;
  }

  @override
  Widget build(BuildContext context) {
    final p = _p == null ? null : _a.vigente(_p!);
    // Si se bloqueó o borró desde aquí mismo, la pantalla ya se está
    // cerrando: no se cambia su contenido mientras sale.
    final saliendo = !(ModalRoute.isCurrentOf(context) ?? true);
    final noEsta = _yaNoEsta || (p != null && !saliendo && (_a.borrada(p.id) || _a.bloqueado(p.author.id)));
    Widget cuerpo;
    if (noEsta) {
      cuerpo = const Vacio(
        icon: Icons.search_off_rounded,
        titulo: 'Ya no está disponible',
        texto: 'Esta publicación se borró o ya no la puedes ver.',
      );
    } else if (p == null) {
      cuerpo = _error != null
          ? Vacio(
              icon: Icons.wifi_off_rounded,
              titulo: 'No disponible',
              texto: _error,
              accion: 'Reintentar',
              onAccion: () {
                setState(() => _error = null);
                _cargar();
              },
            )
          : const Esqueleto(filas: 3, alto: 96);
    } else {
      cuerpo = _contenido(p);
    }
    return Scaffold(
      appBar: AppBar(title: Text(p?.esOracion == true ? 'Petición de oración' : 'Publicación')),
      body: cuerpo,
    );
  }

  Widget _contenido(Publicacion p) {
    final acts = _todasActualizaciones(p);
    final comentarios = [
      for (final c in _comentarios ?? const <Comentario>[])
        if (!_a.bloqueado(c.author.id)) c,
    ];
    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _cargar,
            child: ListView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 20),
              children: [
                if (_sinConexion) const AvisoSinConexion(),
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
                      onPressed: () => publicarActualizacion(context, p),
                      icon: const Icon(Icons.update_rounded),
                      label: const Text('Publicar una actualización'),
                    ),
                  ),
                if (acts.isNotEmpty) ...[
                  const _Titulo('Actualizaciones'),
                  for (final u in acts)
                    MarcaPendiente(
                      key: ValueKey('u${u.id}'),
                      pendiente: _a.provisional(u.id),
                      borrando: _a.borrando(u.id),
                      child: _Burbuja(
                        titulo: 'Actualización de: ${u.parentSummary ?? resumenMotivo(p.body)}',
                        cuerpo: u.body,
                        fecha: u.createdAt,
                        enCamino: _a.provisional(u.id),
                      ),
                    ),
                ],
                if (_comentarios == null) ...[
                  const _Titulo('Comentarios'),
                  const SizedBox(height: 150, child: Esqueleto(filas: 2, alto: 60)),
                ] else ...[
                  _Titulo(comentarios.isEmpty ? 'Sin comentarios todavía' : 'Comentarios'),
                  for (final c in comentarios)
                    MarcaPendiente(
                      key: ValueKey('c${c.id}'),
                      borrando: _borrandoC.contains(c.id),
                      child: _ComentarioTile(
                        c: c,
                        puedeBorrar: c.mine || p.mine,
                        enviando: _enviando.contains(c.id),
                        listo: _listos.contains(c.id),
                        onBorrar: () => _borrarComentario(c),
                      ),
                    ),
                ],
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
                  onPressed: _comentar,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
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
  const _Burbuja({required this.titulo, required this.cuerpo, required this.fecha, this.enCamino = false});
  final String titulo;
  final String cuerpo;
  final DateTime fecha;
  final bool enCamino;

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
            Text(
              enCamino ? 'Publicando…' : haceCuanto(fecha),
              style: TextStyle(fontSize: 12, color: GemPalette.textMuted),
            ),
          ],
        ),
      );
}

class _ComentarioTile extends StatelessWidget {
  const _ComentarioTile({
    required this.c,
    required this.puedeBorrar,
    required this.onBorrar,
    this.enviando = false,
    this.listo = false,
  });
  final Comentario c;
  final bool puedeBorrar;
  final VoidCallback onBorrar;

  /// Va en camino (reloj) o se acaba de confirmar (chulito breve).
  final bool enviando;
  final bool listo;

  @override
  Widget build(BuildContext context) {
    final estado = enviando
        ? Icon(Icons.schedule_rounded, key: const ValueKey('enviando'), size: 13, color: GemPalette.textMuted, semanticLabel: 'Enviando')
        : listo
            ? Icon(Icons.done_rounded, key: const ValueKey('listo'), size: 14, color: GemPalette.emerald, semanticLabel: 'Enviado')
            : const SizedBox(key: ValueKey('nada'), width: 0, height: 14);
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
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        enviando ? 'Enviando…' : haceCuanto(c.createdAt),
                        style: TextStyle(fontSize: 11.5, color: GemPalette.textMuted),
                      ),
                      const SizedBox(width: 4),
                      AnimatedSwitcher(
                        duration: duracionSuave(context),
                        transitionBuilder: (w, a) => FadeTransition(opacity: a, child: w),
                        child: estado,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Opciones',
            enabled: !enviando,
            icon: Icon(Icons.more_vert_rounded, size: 18, color: GemPalette.textMuted),
            itemBuilder: (_) => [
              if (puedeBorrar) const PopupMenuItem(value: 'borrar', child: Text('Borrar')),
              if (!c.mine) const PopupMenuItem(value: 'denunciar', child: Text('Denunciar')),
            ],
            onSelected: (v) {
              if (v == 'borrar') {
                onBorrar();
              } else {
                denunciar(context, tipo: 'COMMENT', id: c.id);
              }
            },
          ),
        ],
      ),
    );
  }
}
