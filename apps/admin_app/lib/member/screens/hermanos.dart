import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import '../muro_almacen.dart';
import 'muro.dart';

const _meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// "03-14" → "14 de mar".
String cumpleTexto(String mmdd) {
  final p = mmdd.split('-');
  if (p.length != 2) return mmdd;
  final mes = int.tryParse(p[0]) ?? 1;
  return '${int.tryParse(p[1]) ?? p[1]} de ${_meses[(mes - 1).clamp(0, 11)]}';
}

/// Para buscar sin importar tildes ni mayúsculas, como lo hace el servidor.
String _sinTildes(String s) {
  const de = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const a = 'aaaaaeeeeiiiiooooouuuunc';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = de.indexOf(ch);
    b.write(i < 0 ? ch : a[i]);
  }
  return b.toString();
}

/* ───────────────────────── Directorio ───────────────────────── */

class DirectoryTab extends StatefulWidget {
  const DirectoryTab({super.key});

  @override
  State<DirectoryTab> createState() => _DirectoryTabState();
}

class _DirectoryTabState extends State<DirectoryTab> {
  final _buscar = TextEditingController();
  Timer? _espera;
  final List<Hermano> _items = [];
  List<Hermano> _cumples = const [];
  bool _soloMiIglesia = false;
  bool _cargando = true;
  bool _cargandoMas = false;
  bool _buscando = false;
  bool _hayMas = false;
  bool _sinConexion = false;
  String? _error;

  /// Cada consulta lleva un número: una respuesta vieja (de lo que se
  /// escribía antes) no pisa la de la búsqueda actual.
  int _pedido = 0;

  /// Búsqueda y alcance de lo que hay en [_items] ("q|iglesia").
  String? _mostrado;

  MuroAlmacen get _a => MuroAlmacen.I;

  @override
  void initState() {
    super.initState();
    _a.addListener(_alCambiarAlmacen);
    _cargar();
    _cargarCumples();
  }

  @override
  void dispose() {
    _a.removeListener(_alCambiarAlmacen);
    _espera?.cancel();
    _buscar.dispose();
    super.dispose();
  }

  void _alCambiarAlmacen() {
    // Un bloqueo hecho en otra pantalla saca a esa persona de aquí.
    if (mounted) setState(() {});
  }

  String? get _iglesia => _soloMiIglesia ? Locator.member.yo?.churchId : null;
  String get _clave => '${_buscar.text.trim()}|${_iglesia ?? ''}';

  Future<void> _cargarCumples() async {
    try {
      final l = await Locator.m.birthdays(days: 14, enCache: (g) {
        if (mounted && _cumples.isEmpty) setState(() => _cumples = g);
      });
      // Si la pantalla ya se cerró (por ejemplo, al cerrar la sesión), lo que
      // llegó tarde no se guarda en la memoria del muro.
      if (!mounted) return;
      _a.recordarHermanos(l);
      setState(() => _cumples = l);
    } catch (_) {
      // La franja de cumpleaños es un extra: si falla, queda lo último.
    }
  }

  Future<void> _cargar() async {
    final mio = ++_pedido;
    final q = _buscar.text.trim();
    final iglesia = _iglesia;
    final clave = _clave;
    if (q.isNotEmpty && !_buscando) setState(() => _buscando = true);
    try {
      final p = await Locator.m.directory(
        q: q,
        churchId: iglesia,
        enCache: (g) {
          // Lo guardado (primera página sin búsqueda) se ve al instante,
          // salvo que ya esté a la vista lo de esta misma consulta.
          if (!mounted || mio != _pedido || (_mostrado == clave && _items.isNotEmpty)) return;
          setState(() {
            _items
              ..clear()
              ..addAll(g.items);
            _hayMas = g.hasMore;
            _mostrado = clave;
            _cargando = false;
          });
        },
      );
      if (!mounted || mio != _pedido) return;
      _a.recordarHermanos(p.items);
      setState(() {
        _items
          ..clear()
          ..addAll(p.items);
        _hayMas = p.hasMore;
        _mostrado = clave;
        _error = null;
        _sinConexion = false;
        _cargando = false;
        _buscando = false;
      });
    } catch (e) {
      if (!mounted || mio != _pedido) return;
      final nada = _items.isEmpty;
      setState(() {
        _cargando = false;
        _buscando = false;
        if (nada) {
          _error = Sincronia.motivoDe(e);
        } else if (Sincronia.esDeRed(e)) {
          _sinConexion = true;
        }
      });
      if (!nada && !Sincronia.esDeRed(e)) Sincronia.I.avisarFallo('No se pudo actualizar el directorio', e);
    }
  }

  /// Siguiente página. Un segundo toque mientras carga no pide otra vez.
  Future<void> _verMas() async {
    if (_cargandoMas || !_hayMas) return;
    final mio = _pedido;
    setState(() => _cargandoMas = true);
    try {
      final p = await Locator.m.directory(q: _buscar.text.trim(), churchId: _iglesia, offset: _items.length);
      if (!mounted || mio != _pedido) return;
      _a.recordarHermanos(p.items);
      final ya = {for (final h in _items) h.id};
      setState(() {
        _items.addAll(p.items.where((h) => !ya.contains(h.id)));
        _hayMas = p.hasMore;
      });
    } catch (e) {
      if (mounted) Sincronia.I.avisarFallo('No se pudieron cargar más hermanos', e);
    } finally {
      if (mounted) setState(() => _cargandoMas = false);
    }
  }

  Future<void> _refrescar() => Future.wait([_cargar(), _cargarCumples()]);

  void _alEscribir(String _) {
    // Lo que ya está cargado se filtra al instante; el servidor completa.
    setState(() {});
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 350), _cargar);
  }

  void _cambiarAlcance(bool soloMiIglesia) {
    if (_soloMiIglesia == soloMiIglesia) return;
    setState(() => _soloMiIglesia = soloMiIglesia);
    _cargar();
  }

  /// Lo cargado, filtrado aquí mismo por lo que se está escribiendo y por el
  /// alcance (así la lista responde antes de que conteste el servidor).
  List<Hermano> _visibles() {
    final q = _sinTildes(_buscar.text.trim());
    final iglesia = _iglesia;
    return [
      for (final h in _items)
        if (!_a.bloqueado(h.id) &&
            (iglesia == null || h.churchId == iglesia) &&
            (q.isEmpty || _sinTildes(h.displayName).contains(q)))
          h,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final lista = _visibles();
    final cumples = [
      for (final h in _cumples)
        if (!_a.bloqueado(h.id)) h,
    ];
    final buscando = _buscar.text.trim().isNotEmpty;
    return RefreshIndicator(
      onRefresh: _refrescar,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        children: [
          if (_sinConexion) const AvisoSinConexion(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              controller: _buscar,
              onChanged: _alEscribir,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Buscar un hermano por su nombre',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _buscar.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Borrar búsqueda',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _espera?.cancel();
                          _buscar.clear();
                          setState(() {});
                          _cargar();
                        },
                      ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Toda la asociación'),
                  selected: !_soloMiIglesia,
                  onSelected: (_) => _cambiarAlcance(false),
                ),
                ChoiceChip(
                  label: Text(Locator.member.yo?.churchName ?? 'Mi iglesia'),
                  selected: _soloMiIglesia,
                  onSelected: (_) => _cambiarAlcance(true),
                ),
              ],
            ),
          ),
          if (cumples.isNotEmpty && !buscando) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.cake_rounded, size: 18, color: GemPalette.topazText),
                  const SizedBox(width: 6),
                  Text('Cumpleaños de estos días',
                      style: TextStyle(fontWeight: FontWeight.w800, color: GemPalette.textPrimary)),
                ],
              ),
            ),
            SizedBox(
              height: 104,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                itemCount: cumples.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) {
                  final h = cumples[i];
                  return InkWell(
                    key: ValueKey(h.id),
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => context.push('/m/hermano/${h.id}'),
                    child: SizedBox(
                      width: 76,
                      child: Column(
                        children: [
                          Avatar(name: h.displayName, url: h.photoUrl, size: 54),
                          const SizedBox(height: 6),
                          Text(
                            h.displayName.split(' ').first,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700, color: GemPalette.textPrimary),
                          ),
                          Text(
                            h.daysUntil == 0 ? 'Hoy' : cumpleTexto(h.birthday ?? ''),
                            style: TextStyle(
                              fontSize: 12,
                              color: h.daysUntil == 0 ? GemPalette.ruby : GemPalette.textMuted,
                              fontWeight: h.daysUntil == 0 ? FontWeight.w800 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 6),
          if (_cargando && lista.isEmpty)
            const SizedBox(height: 420, child: Esqueleto(filas: 6))
          else if (_error != null && lista.isEmpty)
            Vacio(
              icon: Icons.wifi_off_rounded,
              titulo: 'No pudimos cargar el directorio',
              texto: _error,
              accion: 'Reintentar',
              onAccion: () {
                setState(() {
                  _error = null;
                  _cargando = true;
                });
                _cargar();
              },
            )
          else if (lista.isEmpty)
            _buscando
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text('Buscando…', textAlign: TextAlign.center, style: TextStyle(color: GemPalette.textMuted)),
                  )
                : Vacio(
                    icon: Icons.person_search_rounded,
                    titulo: buscando ? 'Nadie con ese nombre' : 'Todavía no hay hermanos para mostrar',
                  )
          else ...[
            for (final h in lista)
              ListTile(
                key: ValueKey(h.id),
                leading: Avatar(name: h.displayName, url: h.photoUrl),
                title: Text(h.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  [h.churchName, h.bio].whereType<String>().join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: h.phone == null
                    ? null
                    : IconButton(
                        tooltip: 'Llamar a ${h.displayName}',
                        icon: Icon(Icons.call_rounded, color: GemPalette.emerald),
                        onPressed: () => launchUrl(Uri(scheme: 'tel', path: h.phone)),
                      ),
                onTap: () => context.push('/m/hermano/${h.id}'),
              ),
            if (_hayMas)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Center(
                  child: _cargandoMas
                      ? const SizedBox(
                          height: 40,
                          child: Center(
                            child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)),
                          ),
                        )
                      : TextButton(onPressed: _verMas, child: const Text('Ver más hermanos')),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/* ───────────────────────── Perfil de un hermano ───────────────────────── */

class MemberProfileScreen extends StatefulWidget {
  const MemberProfileScreen({super.key, required this.id});
  final String id;

  @override
  State<MemberProfileScreen> createState() => _MemberProfileScreenState();
}

class _MemberProfileScreenState extends State<MemberProfileScreen> {
  MuroAlmacen get _a => MuroAlmacen.I;

  /// El perfil completo (null hasta que llega de la memoria o del servidor).
  Hermano? _h;

  /// Lo que ya se sabía de esta persona (del directorio o de una
  /// publicación), para pintar la cabecera sin esperar.
  Hermano? _semillaH;
  Autor? _semillaA;

  List<Publicacion>? _posts;
  bool _errorPosts = false;
  bool _hayMas = false;
  bool _cargandoMas = false;
  String? _error;
  bool _noEsta = false;
  bool _sinConexion = false;

  bool get _soyYo => widget.id == Locator.member.yo?.id;

  @override
  void initState() {
    super.initState();
    _semillaH = _a.hermano(widget.id);
    if (_semillaH == null) _semillaA = _a.autor(widget.id);
    _a.addListener(_alCambiar);
    _cargar();
  }

  @override
  void dispose() {
    _a.removeListener(_alCambiar);
    super.dispose();
  }

  void _alCambiar() {
    if (mounted) setState(() {});
  }

  /// Perfil y publicaciones por separado: una lista lenta no detiene la
  /// cabecera.
  Future<void> _cargar() => Future.wait([_cargarPerfil(), _cargarPosts()]);

  Future<void> _cargarPerfil() async {
    try {
      final h = await Locator.m.profile(widget.id, enCache: (g) {
        if (mounted && _h == null) setState(() => _h = g);
      });
      if (!mounted) return;
      setState(() {
        _h = h;
        _error = null;
        _sinConexion = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (e is MemberApiException && e.status == 404) {
        setState(() => _noEsta = true);
      } else if (_h == null && _semillaH == null && _semillaA == null) {
        setState(() => _error = Sincronia.motivoDe(e));
      } else if (Sincronia.esDeRed(e)) {
        setState(() => _sinConexion = true);
      } else {
        Sincronia.I.avisarFallo('No se pudo actualizar el perfil', e);
      }
    }
  }

  Future<void> _cargarPosts() async {
    final pedidoEn = DateTime.now();
    try {
      final pg = await Locator.m.memberPosts(widget.id, enCache: (g) {
        if (!mounted || _posts != null) return;
        final l = _a.unificar(g.items);
        setState(() {
          _posts = l;
          _hayMas = g.hasMore;
        });
      });
      if (!mounted) return;
      final l = _a.unificar(pg.items, pedidoEn: pedidoEn);
      setState(() {
        _posts = l;
        _hayMas = pg.hasMore;
        _errorPosts = false;
      });
    } catch (e) {
      // El perfil ya avisa de la red; aquí solo se deja de esperar si no
      // había nada que mostrar.
      if (mounted && _posts == null) setState(() => _errorPosts = true);
    }
  }

  Future<void> _masPosts() async {
    final l = _posts;
    if (_cargandoMas || !_hayMas || l == null || l.isEmpty) return;
    setState(() => _cargandoMas = true);
    final pedidoEn = DateTime.now();
    try {
      final pg = await Locator.m.memberPosts(widget.id, before: l.last.createdAt);
      if (!mounted) return;
      final ya = {for (final p in l) p.id};
      final nuevas = _a.unificar(pg.items.where((p) => !ya.contains(p.id)), pedidoEn: pedidoEn);
      setState(() {
        _posts = [...l, ...nuevas];
        _hayMas = pg.hasMore;
      });
    } catch (e) {
      if (mounted) Sincronia.I.avisarFallo('No se pudieron cargar más publicaciones', e);
    } finally {
      if (mounted) setState(() => _cargandoMas = false);
    }
  }

  bool _bloqueado(Hermano h) => _a.bloqueadoLocal(h.id) ?? h.blockedByMe;
  bool _silenciado(Hermano h) => _a.silenciadoLocal(h.id) ?? h.mutedByMe;

  Future<void> _bloquear(Hermano h) async {
    if (!_bloqueado(h)) {
      if (!await confirmar(
        context,
        titulo: 'Bloquear a ${h.displayName}',
        texto: 'No verás nada suyo y esa persona tampoco verá lo tuyo. Puedes deshacerlo cuando quieras.',
        si: 'Bloquear',
      )) {
        return;
      }
      // Todo lo suyo desaparece de una vez y el perfil se cierra.
      bloquearHermano(h.id, h.displayName);
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    // Desbloquear: el menú cambia enseguida; sus publicaciones llegan por
    // detrás cuando el servidor lo confirma.
    unawaited(_a.bloquear(
      h.id,
      on: false,
      nombre: h.displayName,
      alConfirmar: () {
        if (mounted) unawaited(_cargar());
      },
    ));
  }

  void _silenciar(Hermano h) {
    final on = !_silenciado(h);
    if (on) {
      silenciarEnMuro(h.id, h.displayName);
    } else {
      unawaited(_a.silenciar(h.id, on: false, nombre: h.displayName));
    }
  }

  /// Por qué no se le puede escribir, con lo único que se sabe: el servidor
  /// dice que no (canMessage) y si es de otra iglesia.
  String? _porQueNoMensaje(Hermano h) {
    if (h.canMessage && !_bloqueado(h)) return null;
    if (_bloqueado(h)) return 'Lo bloqueaste. Desbloquéalo para escribirle.';
    final mia = Locator.member.yo?.churchId;
    if (mia != null && h.churchId.isNotEmpty && h.churchId != mia) {
      return 'No recibe mensajes nuevos de otras iglesias.';
    }
    return 'No recibe mensajes nuevos por ahora.';
  }

  @override
  Widget build(BuildContext context) {
    final h = _h;
    final nombre = h?.displayName ?? _semillaH?.displayName ?? _semillaA?.displayName;
    final foto = h?.photoUrl ?? _semillaH?.photoUrl ?? _semillaA?.photoUrl;
    final iglesia = h?.churchName ?? _semillaH?.churchName ?? _semillaA?.churchName;

    Widget cuerpo;
    if (_noEsta) {
      cuerpo = const Vacio(
        icon: Icons.person_off_rounded,
        titulo: 'No disponible',
        texto: 'No encontramos a ese hermano o ya no lo puedes ver.',
      );
    } else if (nombre == null) {
      cuerpo = _error != null
          ? Vacio(
              icon: Icons.person_off_rounded,
              titulo: 'No disponible',
              texto: _error,
              accion: 'Reintentar',
              onAccion: () {
                setState(() => _error = null);
                _cargar();
              },
            )
          : const Esqueleto(filas: 4, alto: 80);
    } else {
      cuerpo = RefreshIndicator(
        onRefresh: _cargar,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 30),
          children: [
            if (_sinConexion) const AvisoSinConexion(),
            const SizedBox(height: 20),
            Center(child: Avatar(name: nombre, url: foto, size: 104)),
            const SizedBox(height: 14),
            Text(
              nombre,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
            ),
            if (iglesia != null)
              Text(iglesia, textAlign: TextAlign.center, style: TextStyle(color: GemPalette.textMuted)),
            if (h == null)
              const SizedBox(height: 110, child: Esqueleto(filas: 1, alto: 60, conAvatar: false))
            else
              ..._detalles(h),
            const SizedBox(height: 18),
            ..._publicaciones(),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(nombre ?? 'Hermano'),
        actions: [
          if (h != null && !_soyYo && !_noEsta)
            PopupMenuButton<String>(
              tooltip: 'Opciones',
              onSelected: (v) {
                if (v == 'bloquear') _bloquear(h);
                if (v == 'silenciar') _silenciar(h);
                if (v == 'denunciar') denunciar(context, tipo: 'MEMBER', id: h.id);
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'silenciar',
                  child: Text(_silenciado(h) ? 'Volver a ver en el muro' : 'Silenciar en el muro'),
                ),
                PopupMenuItem(value: 'bloquear', child: Text(_bloqueado(h) ? 'Desbloquear' : 'Bloquear')),
                const PopupMenuItem(value: 'denunciar', child: Text('Denunciar')),
              ],
            ),
        ],
      ),
      body: cuerpo,
    );
  }

  List<Widget> _detalles(Hermano h) {
    final noMensaje = _soyYo ? null : _porQueNoMensaje(h);
    return [
      if (h.bio != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 12, 32, 0),
          child: Text(h.bio!, textAlign: TextAlign.center, style: TextStyle(height: 1.45, color: GemPalette.textPrimary)),
        ),
      if (h.birthday != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.cake_outlined, size: 16, color: GemPalette.topazText),
              const SizedBox(width: 4),
              Text('Cumple el ${cumpleTexto(h.birthday!)}', style: TextStyle(color: GemPalette.textMuted)),
            ],
          ),
        ),
      if (!_soyYo && _silenciado(h))
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.volume_off_outlined, size: 16, color: GemPalette.textMuted),
              const SizedBox(width: 4),
              Text('Silenciado en tu muro', style: TextStyle(color: GemPalette.textMuted)),
            ],
          ),
        ),
      const SizedBox(height: 18),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: [
          if (!_soyYo)
            FilledButton.icon(
              onPressed: noMensaje == null ? () => context.push('/m/escribir/${h.id}') : null,
              icon: const Icon(Icons.chat_bubble_rounded),
              label: const Text('Mensaje'),
            ),
          if (h.phone != null)
            OutlinedButton.icon(
              onPressed: () => launchUrl(Uri(scheme: 'tel', path: h.phone)),
              icon: const Icon(Icons.call_rounded),
              label: const Text('Llamar'),
            ),
          if (h.email != null)
            OutlinedButton.icon(
              onPressed: () => launchUrl(Uri(scheme: 'mailto', path: h.email)),
              icon: const Icon(Icons.mail_outline_rounded),
              label: const Text('Correo'),
            ),
        ],
      ),
      if (noMensaje != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
          child: Text(
            noMensaje,
            textAlign: TextAlign.center,
            style: TextStyle(color: GemPalette.textMuted, fontSize: 13),
          ),
        ),
    ];
  }

  List<Widget> _publicaciones() {
    final l = _posts;
    if (l == null && _errorPosts) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Text(
                'No se pudieron cargar sus publicaciones.',
                textAlign: TextAlign.center,
                style: TextStyle(color: GemPalette.textMuted),
              ),
              TextButton(
                onPressed: () {
                  setState(() => _errorPosts = false);
                  _cargarPosts();
                },
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      ];
    }
    if (l == null) return const [SizedBox(height: 260, child: Esqueleto(filas: 2, alto: 110))];
    // Silenciar no oculta nada aquí: solo en el muro.
    final visibles = [
      for (final p in l)
        if (_a.visible(p, enMuro: false)) p,
    ];
    if (visibles.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No ha publicado nada que puedas ver.',
            textAlign: TextAlign.center,
            style: TextStyle(color: GemPalette.textMuted),
          ),
        ),
      ];
    }
    return [
      for (final p in visibles) PostCard(key: ValueKey(p.id), post: p),
      if (_hayMas)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: _cargandoMas
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                : TextButton(onPressed: _masPosts, child: const Text('Ver más publicaciones')),
          ),
        ),
    ];
  }
}
