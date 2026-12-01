import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import 'muro.dart';

const _meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// "03-14" → "14 de mar".
String cumpleTexto(String mmdd) {
  final p = mmdd.split('-');
  if (p.length != 2) return mmdd;
  final mes = int.tryParse(p[0]) ?? 1;
  return '${int.tryParse(p[1]) ?? p[1]} de ${_meses[(mes - 1).clamp(0, 11)]}';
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
  bool _hayMas = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
    Locator.m.birthdays(days: 14).then((l) {
      if (mounted) setState(() => _cumples = l);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _espera?.cancel();
    _buscar.dispose();
    super.dispose();
  }

  Future<void> _cargar({bool mas = false}) async {
    if (!mas) setState(() => _cargando = true);
    try {
      final p = await Locator.m.directory(
        q: _buscar.text,
        churchId: _soloMiIglesia ? Locator.member.yo?.churchId : null,
        offset: mas ? _items.length : 0,
      );
      if (!mounted) return;
      setState(() {
        if (!mas) _items.clear();
        _items.addAll(p.items);
        _hayMas = p.hasMore;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  void _alEscribir(String _) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 350), _cargar);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        children: [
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
                        tooltip: 'Borrar',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _buscar.clear();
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
                  onSelected: (_) {
                    setState(() => _soloMiIglesia = false);
                    _cargar();
                  },
                ),
                ChoiceChip(
                  label: Text(Locator.member.yo?.churchName ?? 'Mi iglesia'),
                  selected: _soloMiIglesia,
                  onSelected: (_) {
                    setState(() => _soloMiIglesia = true);
                    _cargar();
                  },
                ),
              ],
            ),
          ),
          if (_cumples.isNotEmpty && _buscar.text.isEmpty) ...[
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
                itemCount: _cumples.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) {
                  final h = _cumples[i];
                  return InkWell(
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
                            h.daysUntil == 0 ? '¡Hoy!' : cumpleTexto(h.birthday ?? ''),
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
          if (_cargando && _items.isEmpty)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_error != null && _items.isEmpty)
            Vacio(icon: Icons.wifi_off_rounded, titulo: 'No pudimos cargar el directorio', texto: _error, accion: 'Reintentar', onAccion: _cargar)
          else if (_items.isEmpty)
            const Vacio(icon: Icons.person_search_rounded, titulo: 'Nadie con ese nombre')
          else ...[
            for (final h in _items)
              ListTile(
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
                  child: TextButton(onPressed: () => _cargar(mas: true), child: const Text('Ver más hermanos')),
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
  Hermano? _h;
  List<Publicacion> _posts = const [];
  String? _error;

  bool get _soyYo => widget.id == Locator.member.yo?.id;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Future.wait([Locator.m.profile(widget.id), Locator.m.memberPosts(widget.id)]);
      if (!mounted) return;
      setState(() {
        _h = r[0] as Hermano;
        _posts = (r[1] as dynamic).items as List<Publicacion>;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    }
  }

  Future<void> _bloquear(Hermano h) async {
    final bloquear = !h.blockedByMe;
    if (bloquear &&
        !await confirmar(
          context,
          titulo: 'Bloquear a ${h.displayName}',
          texto: 'No verás nada suyo y esa persona tampoco verá lo tuyo. Puedes deshacerlo cuando quieras.',
          si: 'Bloquear',
        )) {
      return;
    }
    try {
      await Locator.m.block(h.id, bloquear);
      if (!mounted) return;
      if (bloquear) {
        avisar(context, 'Bloqueado.');
        context.pop();
      } else {
        await _cargar();
      }
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _h;
    return Scaffold(
      appBar: AppBar(
        title: Text(h?.displayName ?? 'Hermano'),
        actions: [
          if (h != null && !_soyYo)
            PopupMenuButton<String>(
              tooltip: 'Opciones',
              onSelected: (v) {
                if (v == 'bloquear') _bloquear(h);
                if (v == 'denunciar') denunciar(context, tipo: 'MEMBER', id: h.id);
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'bloquear', child: Text(h.blockedByMe ? 'Desbloquear' : 'Bloquear')),
                const PopupMenuItem(value: 'denunciar', child: Text('Denunciar')),
              ],
            ),
        ],
      ),
      body: h == null
          ? (_error != null
              ? Vacio(icon: Icons.person_off_rounded, titulo: 'No disponible', texto: _error)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 30),
                children: [
                  const SizedBox(height: 20),
                  Center(child: Avatar(name: h.displayName, url: h.photoUrl, size: 104)),
                  const SizedBox(height: 14),
                  Text(
                    h.displayName,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
                  ),
                  if (h.churchName != null)
                    Text(h.churchName!, textAlign: TextAlign.center, style: TextStyle(color: GemPalette.textMuted)),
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
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (!_soyYo)
                        FilledButton.icon(
                          onPressed: () => context.push('/m/escribir/${h.id}'),
                          icon: const Icon(Icons.chat_bubble_rounded),
                          label: const Text('Mensaje'),
                        ),
                      if (h.phone != null) ...[
                        OutlinedButton.icon(
                          onPressed: () => launchUrl(Uri(scheme: 'tel', path: h.phone)),
                          icon: const Icon(Icons.call_rounded),
                          label: const Text('Llamar'),
                        ),
                      ],
                      if (h.email != null)
                        OutlinedButton.icon(
                          onPressed: () => launchUrl(Uri(scheme: 'mailto', path: h.email)),
                          icon: const Icon(Icons.mail_outline_rounded),
                          label: const Text('Correo'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (_posts.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No ha publicado nada que puedas ver.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: GemPalette.textMuted),
                      ),
                    )
                  else
                    for (final p in _posts) PostCard(post: p),
                ],
              ),
            ),
    );
  }
}
