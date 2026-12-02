import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../bloqueo_hermanos.dart';
import 'ajustes_comunes.dart';
import 'hermanos.dart';
import 'iglesia.dart';
import 'mensajes.dart';
import 'muro.dart';
import 'perfil.dart';

const _pestanas = ['inicio', 'iglesia', 'mensajes', 'hermanos', 'yo'];

/// Con qué pestaña abre la pantalla principal. Sin pestaña pedida (por
/// ejemplo, al abrir la app) se empieza en la que la persona eligió en
/// Apariencia.
int indicePestana(String? pedida) {
  final t = pedida ??
      switch (Ajustes.I.pestanaInicial) {
        'mensajes' => 'mensajes',
        'iglesia' => 'iglesia',
        'hermanos' => 'hermanos',
        _ => 'inicio',
      };
  final i = _pestanas.indexOf(t);
  return i < 0 ? 0 : i;
}

/// Pantalla principal del hermano: Inicio, Iglesia, Mensajes, Hermanos y Yo.
class MemberShell extends StatefulWidget {
  const MemberShell({super.key, this.tabInicial});
  final String? tabInicial;

  @override
  State<MemberShell> createState() => _MemberShellState();
}

class _MemberShellState extends State<MemberShell> {
  late int _i = indicePestana(widget.tabInicial);
  final _feed = GlobalKey<FeedTabState>();

  @override
  void initState() {
    super.initState();
    // El bloqueo se pone antes del primer cuadro si la sesión se restauró
    // (no si la persona acaba de escribir su contraseña).
    BloqueoHermanos.I.iniciar(arranqueEnFrio: !Locator.member.entroConClave);
    final yo = Locator.member.yo;
    if (yo != null) Locator.chat.iniciar(yo.id);
  }

  late final List<Widget> _paginas = [
    FeedTab(key: _feed),
    const ChurchTab(),
    const ChatsTab(),
    const DirectoryTab(),
    const MeTab(),
  ];

  @override
  void didUpdateWidget(covariant MemberShell old) {
    super.didUpdateWidget(old);
    if (widget.tabInicial != null && widget.tabInicial != old.tabInicial) {
      setState(() => _i = indicePestana(widget.tabInicial));
    }
  }

  static const _titulos = ['AIENC', 'Mi iglesia', 'Mensajes', 'Hermanos', 'Yo'];

  Future<void> _publicar() async {
    final oracion = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: CircleAvatar(
                backgroundColor: GemPalette.amethystWeak,
                child: Icon(Icons.volunteer_activism_rounded, color: GemPalette.amethyst),
              ),
              title: const Text('Pedir oración'),
              subtitle: const Text('Comparte un motivo para que los hermanos oren contigo.'),
              onTap: () => Navigator.pop(c, true),
            ),
            ListTile(
              leading: CircleAvatar(
                backgroundColor: GemPalette.sapphireWeak,
                child: Icon(Icons.edit_note_rounded, color: GemPalette.sapphire),
              ),
              title: const Text('Publicar algo'),
              subtitle: const Text('Un testimonio, una foto, algo que te pasó.'),
              onTap: () => Navigator.pop(c, false),
            ),
          ],
        ),
      ),
    );
    if (oracion == null || !mounted) return;
    final publicado = await context.push<Object?>('/m/publicar?oracion=$oracion');
    if (!mounted || publicado == null || publicado == false) return;
    // La publicación ya está arriba en el muro mientras se envía (el muro la
    // pone y se refresca solo cuando el servidor la confirma): solo se vuelve
    // al muro y se sube, sin esperar nada.
    setState(() => _i = 0);
    _feed.currentState?.subirAlInicio();
  }

  @override
  Widget build(BuildContext context) {
    final yo = Locator.member.yo;
    return CubiertaBloqueo(
      child: Scaffold(
        appBar: AppBar(
          title: Text(_titulos[_i], style: const TextStyle(fontWeight: FontWeight.w800)),
          actions: [
            ListenableBuilder(
              listenable: Locator.member,
              builder: (context, _) {
                final n = Locator.member.unread;
                return IconButton(
                  tooltip: n > 0 ? '$n notificaciones sin leer' : 'Notificaciones',
                  onPressed: () => context.push('/m/notificaciones'),
                  icon: Badge(
                    isLabelVisible: n > 0,
                    label: Text(n > 99 ? '99+' : '$n'),
                    child: const Icon(Icons.notifications_none_rounded),
                  ),
                );
              },
            ),
            if (_i != 4 && yo != null)
              Padding(
                padding: const EdgeInsets.only(right: 12, left: 4),
                child: Semantics(
                  button: true,
                  label: 'Mi perfil',
                  child: GestureDetector(
                    onTap: () => setState(() => _i = 4),
                    child: const AvatarYo(size: 32),
                  ),
                ),
              ),
          ],
        ),
        body: IndexedStack(index: _i, children: _paginas),
        floatingActionButton: switch (_i) {
          0 => FloatingActionButton.extended(
              heroTag: 'fab-publicar',
              onPressed: _publicar,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Publicar'),
            ),
          2 => FloatingActionButton(
              heroTag: 'fab-nuevo-mensaje',
              tooltip: 'Nuevo mensaje',
              onPressed: () => nuevoChat(context),
              child: const Icon(Icons.edit_square),
            ),
          _ => null,
        },
        bottomNavigationBar: NavigationBar(
          selectedIndex: _i,
          onDestinationSelected: (i) {
            if (i == 0 && _i == 0) _feed.currentState?.subirAlInicio();
            setState(() => _i = i);
          },
          destinations: const <Widget>[
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Inicio'),
            NavigationDestination(icon: Icon(Icons.church_outlined), selectedIcon: Icon(Icons.church_rounded), label: 'Iglesia'),
            NavigationDestination(
              icon: _ConNoLeidos(child: Icon(Icons.chat_bubble_outline_rounded)),
              selectedIcon: _ConNoLeidos(child: Icon(Icons.chat_bubble_rounded)),
              label: 'Mensajes',
            ),
            NavigationDestination(icon: Icon(Icons.people_outline_rounded), selectedIcon: Icon(Icons.people_rounded), label: 'Hermanos'),
            NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Yo'),
          ],
        ),
      ),
    );
  }
}

/// Cuántos chats tienen mensajes sin leer (en el ícono de Mensajes).
class _ConNoLeidos extends StatelessWidget {
  const _ConNoLeidos({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Locator.chat,
        builder: (context, _) {
          final n = Locator.chat.chats.where((c) => c.noLeidos > 0 && !c.archivado).length;
          return Badge(isLabelVisible: n > 0, label: Text('$n'), child: child);
        },
      );
}
