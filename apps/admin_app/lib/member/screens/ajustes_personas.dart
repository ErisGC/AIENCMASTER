import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/widgets/fluidez.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import 'ajustes_comunes.dart';
import '../muro_almacen.dart';

/// Personas bloqueadas: no te pueden escribir ni ver lo tuyo.
class BlockedScreen extends StatelessWidget {
  const BlockedScreen({super.key});

  @override
  Widget build(BuildContext context) => _ListaPersonas(
        titulo: 'Personas bloqueadas',
        ruta: '/m/blocks',
        traer: (enCache) => Locator.m.blocked(enCache: enCache),
        quitar: (id) => Locator.m.block(id, false),
        boton: 'Desbloquear',
        queFallo: 'No se desbloqueó',
        campoPerfil: 'blockedByMe',
        vacio: 'No has bloqueado a nadie',
        vacioTexto: 'Si bloqueas a alguien desde su perfil, aparece aquí.',
      );
}

/// Personas silenciadas: sus publicaciones no salen en el muro, sin
/// bloquearlas.
class MutedScreen extends StatelessWidget {
  const MutedScreen({super.key});

  @override
  Widget build(BuildContext context) => _ListaPersonas(
        titulo: 'Personas silenciadas',
        ruta: '/m/mutes',
        traer: (enCache) => Locator.m.muted(enCache: enCache),
        quitar: (id) => Locator.m.mute(id, false),
        boton: 'Volver a ver',
        queFallo: 'No se quitó el silencio',
        campoPerfil: 'mutedByMe',
        vacio: 'No has silenciado a nadie',
        vacioTexto: 'Silenciar a alguien desde su perfil oculta sus publicaciones del muro. '
            'Te puede seguir escribiendo y su perfil se sigue viendo.',
        ayuda: 'No ves sus publicaciones en el muro. Ellos no se enteran.',
      );
}

class _ListaPersonas extends StatefulWidget {
  const _ListaPersonas({
    required this.titulo,
    required this.ruta,
    required this.traer,
    required this.quitar,
    required this.boton,
    required this.queFallo,
    required this.campoPerfil,
    required this.vacio,
    required this.vacioTexto,
    this.ayuda,
  });

  final String titulo;

  /// Ruta del servidor (también es la clave de la memoria local).
  final String ruta;
  final Future<List<Hermano>> Function(void Function(List<Hermano>) enCache) traer;
  final Future<void> Function(String id) quitar;
  final String boton;
  final String queFallo;

  /// Campo del perfil público que cambia al quitar a alguien de la lista.
  final String campoPerfil;
  final String vacio;
  final String vacioTexto;
  final String? ayuda;

  @override
  State<_ListaPersonas> createState() => _ListaPersonasState();
}

class _ListaPersonasState extends State<_ListaPersonas> {
  List<Hermano>? _l;
  String? _error;
  bool _sinConexion = false;

  /// Ids que se están quitando (se pliegan y no se pueden tocar otra vez).
  final _quitando = <String>{};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final l = await widget.traer((guardada) {
        if (mounted && _l == null) setState(() => _l = guardada.toList());
      });
      if (!mounted) return;
      setState(() {
        // Lo que se está quitando sigue plegado aunque el servidor aún lo liste.
        _l = l.toList();
        _error = null;
        _sinConexion = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_l == null) {
        setState(() => _error = mensajeDe(e));
      } else if (Sincronia.esDeRed(e)) {
        setState(() => _sinConexion = true);
      } else {
        Sincronia.I.avisarFallo('No se pudo actualizar la lista', e);
      }
    }
  }

  void _reintentar() {
    setState(() => _error = null);
    _cargar();
  }

  void _quitar(Hermano h) {
    if (_quitando.contains(h.id)) return;
    // Se copian: la pantalla se puede cerrar antes de que el servidor responda.
    final quitar = widget.quitar;
    final ruta = widget.ruta;
    final campo = widget.campoPerfil;
    optimista<void>(
      aplicar: () {
        if (mounted) setState(() => _quitando.add(h.id));
      },
      tarea: () => quitar(h.id),
      confirmar: (_) {
        // Se quita de la lista y de lo guardado en el teléfono, y su perfil
        // guardado deja de marcarlo.
        unawaited(quitarDeListaGuardada(ruta, {h.id}));
        // Lo suyo vuelve al muro sin esperar a la próxima recarga.
        MuroAlmacen.I.olvidarDecisiones(h.id);
        unawaited(parcharGuardado('/m/members/${h.id}', (j) => j[campo] = false));
        if (!mounted) return;
        setState(() {
          _quitando.remove(h.id);
          _l = [...?_l?.where((x) => x.id != h.id)];
        });
      },
      revertir: (_) {
        if (mounted) setState(() => _quitando.remove(h.id));
      },
      queFallo: '${widget.queFallo} a ${h.displayName}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    Widget cuerpo;
    if (l == null) {
      cuerpo = _error != null
          ? Vacio(icon: Icons.wifi_off_rounded, titulo: 'No pudimos cargar', texto: _error, accion: 'Reintentar', onAccion: _reintentar)
          : const Esqueleto(filas: 4);
    } else if (l.isEmpty) {
      cuerpo = RefreshIndicator(
        onRefresh: _cargar,
        child: ListView(children: [
          if (_sinConexion) const AvisoSinConexion(),
          Vacio(icon: Icons.check_circle_outline_rounded, titulo: widget.vacio, texto: widget.vacioTexto),
        ]),
      );
    } else {
      cuerpo = RefreshIndicator(
        onRefresh: _cargar,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            if (_sinConexion) const AvisoSinConexion(),
            if (widget.ayuda != null) AyudaAjuste(widget.ayuda!),
            for (final h in l)
              MarcaPendiente(
                key: ValueKey(h.id),
                borrando: _quitando.contains(h.id),
                child: ListTile(
                  leading: Avatar(name: h.displayName, url: h.photoUrl == null ? null : urlAvatar(h.photoUrl!, 42)),
                  title: Text(h.displayName),
                  subtitle: h.churchName == null ? null : Text(h.churchName!),
                  trailing: TextButton(
                    onPressed: () => _quitar(h),
                    child: Text(widget.boton),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.titulo)),
      body: cuerpo,
    );
  }
}
