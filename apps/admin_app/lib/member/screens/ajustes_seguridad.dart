import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../bloqueo_hermanos.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_widgets.dart';
import 'ajustes_comunes.dart';

/// Seguridad del modo hermano: bloqueo de la app y sesiones abiertas.
///
/// Cerrar sesiones es una acción de seguridad: se espera la respuesta del
/// servidor (con el renglón mostrando "Cerrando" y el indicador de la
/// esquina) y nunca se muestra como hecho algo que el servidor no confirmó.
class AjustesSeguridadScreen extends StatefulWidget {
  const AjustesSeguridadScreen({super.key});

  @override
  State<AjustesSeguridadScreen> createState() => _AjustesSeguridadScreenState();
}

class _AjustesSeguridadScreenState extends State<AjustesSeguridadScreen> {
  List<SesionAbierta>? _sesiones;
  String? _error;
  bool _sinConexion = false;
  bool _cambiandoBloqueo = false;
  bool _cerrandoOtras = false;
  final _cerrando = <String>{};

  static const _tras = {0: 'Al salir', 60: '1 min', 300: '5 min', 1800: '30 min'};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final l = await Locator.m.sessions(enCache: (g) {
        if (mounted && _sesiones == null) setState(() => _sesiones = g.toList());
      });
      if (!mounted) return;
      setState(() {
        _sesiones = l.toList();
        _error = null;
        _sinConexion = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_sesiones == null) {
        setState(() => _error = mensajeDe(e));
      } else if (Sincronia.esDeRed(e)) {
        setState(() => _sinConexion = true);
      } else {
        Sincronia.I.avisarFallo('No se pudo actualizar la lista de sesiones', e);
      }
    }
  }

  /* ───────────── Bloqueo ───────────── */

  Future<void> _alternarBloqueo(bool encender) async {
    if (_cambiandoBloqueo) return;
    final control = BloqueoHermanos.I;
    setState(() => _cambiandoBloqueo = true);
    try {
      if (encender && !await control.autenticador.disponible()) {
        if (mounted) await _explicarSinBloqueo();
        return;
      }
      // Encender: solo después de comprobar que la huella o el bloqueo del
      // teléfono funcionan, para no dejar a nadie por fuera. Apagar también lo
      // pide: es quitar una protección.
      final r = await control.autenticar(
        encender ? 'Confirma para activar el bloqueo de AIENC' : 'Confirma para quitar el bloqueo de AIENC',
      );
      if (!mounted) return;
      switch (r) {
        case ResultadoDesbloqueo.listo:
          await Ajustes.I.setBloqueoHermanos(encender);
          Ajustes.I.tocar();
          if (mounted) {
            avisar(context, encender ? 'Listo. Te lo pediremos al volver a la app.' : 'Quitamos el bloqueo de la app.');
          }
        case ResultadoDesbloqueo.sinBloqueo:
          if (encender) {
            await _explicarSinBloqueo();
          } else {
            // Sin bloqueo en el teléfono no hay cómo confirmar: se apaga igual.
            await Ajustes.I.setBloqueoHermanos(false);
          }
        case ResultadoDesbloqueo.esperar:
          avisar(context, 'Hubo varios intentos fallidos. Espera un momento y vuelve a intentarlo.');
        case ResultadoDesbloqueo.cancelado:
          break;
        case ResultadoDesbloqueo.error:
          avisar(context, 'No pudimos usar el bloqueo del teléfono. Intenta de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _cambiandoBloqueo = false);
    }
  }

  Future<void> _explicarSinBloqueo() => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Tu teléfono no tiene bloqueo'),
          content: const Text(
            'Para proteger la app primero configura una huella, un PIN, un patrón o una contraseña '
            'en los ajustes de seguridad de tu teléfono. Luego vuelve y actívalo aquí.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
        ),
      );

  /* ───────────── Sesiones ───────────── */

  Future<void> _cerrar(SesionAbierta s) async {
    if (_cerrando.contains(s.id)) return;
    setState(() => _cerrando.add(s.id));
    try {
      try {
        await Sincronia.I.seguir(Locator.m.closeSession(s.id));
      } on MemberApiException catch (e) {
        // Ya estaba cerrada: es lo que se quería.
        if (e.status != 404) rethrow;
      }
      Ajustes.I.tocar();
      unawaited(quitarDeListaGuardada('/m/me/sessions', {s.id}));
      if (!mounted) return;
      setState(() {
        _cerrando.remove(s.id);
        _sesiones = [...?_sesiones?.where((x) => x.id != s.id)];
      });
    } catch (e) {
      if (mounted) setState(() => _cerrando.remove(s.id));
      Sincronia.I.avisarFallo(
        'No se cerró la sesión de ${s.deviceName}',
        e,
        accion: 'Reintentar',
        alAccion: () {
          if (mounted) _cerrar(s);
        },
      );
    }
  }

  Future<void> _cerrarOtras() async {
    if (_cerrandoOtras) return;
    final ok = await confirmar(
      context,
      titulo: 'Cerrar las demás sesiones',
      texto: 'Se cierra tu cuenta en todos los otros teléfonos. En este sigues adentro. '
          'Si alguien más tenía tu cuenta abierta, tendrá que volver a entrar con la contraseña.',
      si: 'Cerrar las demás',
    );
    if (!ok || !mounted) return;
    setState(() => _cerrandoOtras = true);
    try {
      final n = await Sincronia.I.seguir(Locator.m.closeOtherSessions());
      Ajustes.I.tocar();
      final otras = {for (final s in _sesiones ?? const <SesionAbierta>[]) if (!s.current) s.id};
      unawaited(quitarDeListaGuardada('/m/me/sessions', otras));
      if (!mounted) return;
      setState(() => _sesiones = [...?_sesiones?.where((x) => x.current)]);
      avisar(
        context,
        switch (n) {
          0 => 'No había otras sesiones abiertas.',
          1 => 'Listo. Cerramos 1 sesión.',
          _ => 'Listo. Cerramos $n sesiones.',
        },
      );
    } catch (e) {
      Sincronia.I.avisarFallo('No se cerraron las demás sesiones', e);
    } finally {
      if (mounted) setState(() => _cerrandoOtras = false);
    }
  }

  IconData _icono(String? p) => switch (p?.toLowerCase()) {
        'android' => Icons.android_rounded,
        'ios' => Icons.phone_iphone_rounded,
        'web' => Icons.language_rounded,
        _ => Icons.smartphone_rounded,
      };

  String _uso(SesionAbierta s) {
    final ultimo = s.lastUsedAt;
    final desde = DateFormat("d 'de' MMM 'de' y", 'es').format(s.createdAt);
    if (ultimo == null) return 'Entró el $desde';
    return 'Usada ${haceCuanto(ultimo)} · entró el $desde';
  }

  Widget _sesion(SesionAbierta s) {
    final cerrando = _cerrando.contains(s.id) || (_cerrandoOtras && !s.current);
    return MarcaPendiente(
      key: ValueKey(s.id),
      pendiente: cerrando,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: GemPalette.sapphireWeak,
          child: Icon(_icono(s.platform), color: GemPalette.sapphire, size: 20),
        ),
        title: Row(
          children: [
            Flexible(child: Text(s.deviceName, overflow: TextOverflow.ellipsis)),
            if (s.current) ...[
              const SizedBox(width: 8),
              Etiqueta('Este teléfono', color: GemPalette.emerald),
            ],
          ],
        ),
        subtitle: Text(_uso(s)),
        trailing: s.current
            ? null
            : cerrando
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 8),
                      Text('Cerrando', style: TextStyle(color: GemPalette.textMuted)),
                    ],
                  )
                : TextButton(
                    onPressed: () => _cerrar(s),
                    child: const Text('Cerrar'),
                  ),
      ),
    );
  }

  List<Widget> _listaSesiones() {
    final l = _sesiones;
    if (l == null) {
      if (_error != null) {
        return [
          ListTile(
            leading: Icon(Icons.wifi_off_rounded, color: GemPalette.textMuted),
            title: const Text('No pudimos cargar tus sesiones'),
            subtitle: Text(_error!),
            trailing: TextButton(
              onPressed: () {
                setState(() => _error = null);
                _cargar();
              },
              child: const Text('Reintentar'),
            ),
          ),
        ];
      }
      return const [SizedBox(height: 150, child: Esqueleto(filas: 2))];
    }
    final otras = l.where((s) => !s.current).length;
    return [
      if (_sinConexion) const AvisoSinConexion(),
      for (final s in l) _sesion(s),
      if (otras > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: OutlinedButton.icon(
            onPressed: _cerrandoOtras ? null : _cerrarOtras,
            style: OutlinedButton.styleFrom(foregroundColor: GemPalette.danger),
            icon: _cerrandoOtras
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.logout_rounded),
            label: Text(_cerrandoOtras ? 'Cerrando las demás' : 'Cerrar las demás sesiones'),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final a = Ajustes.I;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Seguridad')),
        body: RefreshIndicator(
          onRefresh: _cargar,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              const SeccionAjustes('Bloqueo de la app'),
              SwitchListTile(
                title: const Text('Bloquear con huella o el bloqueo del teléfono'),
                subtitle: const Text('Al volver a la app te pedimos la huella, el rostro, el PIN o el patrón del teléfono.'),
                value: a.bloqueoHermanos,
                onChanged: _cambiandoBloqueo ? null : _alternarBloqueo,
              ),
              OpcionesAjuste<int>(
                titulo: 'Pedir desbloqueo',
                ayuda: 'Cuánto tiempo puedes estar fuera de la app sin que te lo pida.',
                opciones: _tras,
                valor: a.bloqueoHermanosTras,
                activo: a.bloqueoHermanos,
                onCambio: a.setBloqueoHermanosTras,
              ),
              const SeccionAjustes('Sesiones abiertas'),
              const AyudaAjuste('Teléfonos donde tu cuenta está abierta. Si no reconoces uno, ciérralo y cambia tu contraseña.'),
              ..._listaSesiones(),
            ],
          ),
        ),
      ),
    );
  }
}
