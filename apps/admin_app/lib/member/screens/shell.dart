import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../bloqueo_hermanos.dart';
import '../member_models.dart';
import 'ajustes_comunes.dart';
import 'hermanos.dart';
import 'iglesia.dart';
import 'mensajes.dart';
import 'muro.dart';
import 'perfil.dart';

const _todas = ['inicio', 'iglesia', 'mensajes', 'hermanos', 'yo'];

/// Las pestañas que se ven según la etapa del área de miembros: el muro
/// (Inicio) llega con la etapa 3, los mensajes con los grupos del chat, y lo
/// demás está desde la 1. Lo que la Junta no ha abierto no se muestra.
List<String> pestanasVisibles(AreaMiembros area) => [
      if (area.muroYOracion) 'inicio',
      'iglesia',
      if (area.chat) 'mensajes',
      if (area.directorio) 'hermanos',
      'yo',
    ];

/// Con qué pestaña abre la pantalla principal. Sin pestaña pedida (por
/// ejemplo, al abrir la app) se empieza en la que la persona eligió en
/// Apariencia. Si la pedida no está abierta en esta etapa, la primera.
int indicePestana(String? pedida, [List<String> visibles = _todas]) {
  final t = pedida ??
      switch (Ajustes.I.pestanaInicial) {
        'mensajes' => 'mensajes',
        'iglesia' => 'iglesia',
        'hermanos' => 'hermanos',
        _ => 'inicio',
      };
  final i = visibles.indexOf(t);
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
  late String _actual = _visibles[indicePestana(widget.tabInicial, _visibles)];
  final _feed = GlobalKey<FeedTabState>();

  AreaMiembros get _area => Locator.member.yo?.area ?? const AreaMiembros.cerrada();
  List<String> get _visibles => pestanasVisibles(_area);

  @override
  void initState() {
    super.initState();
    // El bloqueo se pone antes del primer cuadro si la sesión se restauró
    // (no si la persona acaba de escribir su contraseña).
    BloqueoHermanos.I.iniciar(arranqueEnFrio: !Locator.member.entroConClave);
    Locator.member.addListener(_alCambiarCuenta);
    _iniciarChatSiToca();
  }

  @override
  void dispose() {
    Locator.member.removeListener(_alCambiarCuenta);
    super.dispose();
  }

  /// El chat (claves, dispositivo, canal en vivo) solo arranca cuando la
  /// etapa lo abre; antes el servidor lo rechazaría.
  void _iniciarChatSiToca() {
    final yo = Locator.member.yo;
    if (yo != null && yo.area.chat) Locator.chat.iniciar(yo.id);
  }

  /// La etapa llega con la cuenta: si cambia, cambian las pestañas.
  void _alCambiarCuenta() {
    if (!mounted) return;
    _iniciarChatSiToca();
    setState(() {
      if (!_visibles.contains(_actual)) _actual = _visibles.first;
    });
  }

  /// Cada página se crea una vez y conserva su estado al cambiar de pestaña.
  final Map<String, Widget> _paginas = {};
  Widget _pagina(String k) => _paginas.putIfAbsent(
        k,
        () => switch (k) {
          'inicio' => FeedTab(key: _feed),
          'iglesia' => const ChurchTab(),
          'mensajes' => const ChatsTab(),
          'hermanos' => const DirectoryTab(),
          _ => const MeTab(),
        },
      );

  @override
  void didUpdateWidget(covariant MemberShell old) {
    super.didUpdateWidget(old);
    if (widget.tabInicial != null && widget.tabInicial != old.tabInicial) {
      setState(() => _actual = _visibles[indicePestana(widget.tabInicial, _visibles)]);
    }
  }

  static const _titulos = {
    'inicio': 'AIENC',
    'iglesia': 'Mi iglesia',
    'mensajes': 'Mensajes',
    'hermanos': 'Hermanos',
    'yo': 'Yo',
  };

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
    setState(() => _actual = 'inicio');
    _feed.currentState?.subirAlInicio();
  }

  @override
  Widget build(BuildContext context) {
    final yo = Locator.member.yo;
    final visibles = _visibles;
    final i = visibles.indexOf(_actual).clamp(0, visibles.length - 1);
    return CubiertaBloqueo(
      child: Scaffold(
        appBar: AppBar(
          title: Text(_titulos[_actual] ?? 'AIENC', style: const TextStyle(fontWeight: FontWeight.w800)),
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
            if (_actual != 'yo' && yo != null)
              Padding(
                padding: const EdgeInsets.only(right: 12, left: 4),
                child: Semantics(
                  button: true,
                  label: 'Mi perfil',
                  child: GestureDetector(
                    onTap: () => setState(() => _actual = 'yo'),
                    child: const AvatarYo(size: 32),
                  ),
                ),
              ),
          ],
        ),
        body: IndexedStack(index: i, children: [for (final k in visibles) _pagina(k)]),
        floatingActionButton: switch (_actual) {
          'inicio' => FloatingActionButton.extended(
              heroTag: 'fab-publicar',
              onPressed: _publicar,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Publicar'),
            ),
          'mensajes' => FloatingActionButton(
              heroTag: 'fab-nuevo-mensaje',
              tooltip: 'Nuevo mensaje',
              onPressed: () => nuevoChat(context),
              child: const Icon(Icons.edit_square),
            ),
          _ => null,
        },
        bottomNavigationBar: NavigationBar(
          selectedIndex: i,
          onDestinationSelected: (n) {
            final k = visibles[n];
            if (k == 'inicio' && _actual == 'inicio') _feed.currentState?.subirAlInicio();
            setState(() => _actual = k);
          },
          destinations: <Widget>[
            for (final k in visibles) _destino(k),
          ],
        ),
      ),
    );
  }
}

Widget _destino(String k) => switch (k) {
      'inicio' => const NavigationDestination(
          icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Inicio'),
      'iglesia' => const NavigationDestination(
          icon: Icon(Icons.church_outlined), selectedIcon: Icon(Icons.church_rounded), label: 'Iglesia'),
      'mensajes' => const NavigationDestination(
          icon: _ConNoLeidos(child: Icon(Icons.chat_bubble_outline_rounded)),
          selectedIcon: _ConNoLeidos(child: Icon(Icons.chat_bubble_rounded)),
          label: 'Mensajes',
        ),
      'hermanos' => const NavigationDestination(
          icon: Icon(Icons.people_outline_rounded), selectedIcon: Icon(Icons.people_rounded), label: 'Hermanos'),
      _ => const NavigationDestination(
          icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Yo'),
    };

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
