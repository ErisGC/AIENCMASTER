import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../settings/admin_settings_screen.dart';
import 'account_permissions_screen.dart';
import 'invitations_screen.dart';
import '../stats/stats_screen.dart';
import '../support/support_screen.dart';
import '../../core/widgets/theme_toggle.dart';
import 'linked_devices_screen.dart';
import 'servidor_admin.dart';

class SecurityScreen extends StatefulWidget {
  const SecurityScreen({
    super.key,
    this.tutorialStep = 0,
    this.tutorialTotal = 0,
    this.onRestartTutorial,
    this.onContinueTutorial,
  });

  /// Paso por el que va el tutorial guiado y total de pasos, para ofrecer
  /// "continuar" sólo cuando quedó a medias.
  final int tutorialStep;
  final int tutorialTotal;
  final VoidCallback? onRestartTutorial;
  final VoidCallback? onContinueTutorial;

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  /// null mientras no se sabe nada (ni de la memoria del teléfono ni del
  /// servidor): solo entonces se ve la silueta de la lista.
  List<AdminAccount>? _accounts;
  int _soporteSinLeer = 0;

  bool get _esPrincipal => Locator.authState.account?.isRoot ?? false;

  /// El módulo root de la API (cuentas, permisos, dispositivos, auditoría)
  /// solo atiende al dispositivo principal. Un ROOT en otro teléfono recibe
  /// 403; antes eso tumbaba la pestaña entera, con la bandeja de soporte
  /// dentro.
  bool get _esDispositivoPrincipal => Locator.authState.isRootDevice;
  bool get _gestionaCuentas => _esPrincipal && _esDispositivoPrincipal;

  String? _errorCuentas;
  bool _sinRed = false;

  /// Cerrando sesión: espera al servidor (la cookie se borra después de
  /// avisarle), así que mientras tanto la pestaña no acepta toques.
  bool _saliendo = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _cargarSinLeer() async {
    try {
      // La principal ve cuántos hilos de su bandeja esperan respuesta; los
      // demás, si la principal les contestó y aún no lo han leído (igual que
      // el widget de soporte de la web en modo admin).
      final n = _esPrincipal
          ? await Locator.support.unread()
          : (await Locator.support.mine()).where((c) => c.unread > 0).length;
      if (mounted) setState(() => _soporteSinLeer = n);
    } catch (_) {
      // El contador es un extra: si falla, no estorba el resto.
    }
  }

  /// Carga (o refresca por detrás) lo que la pestaña necesita del servidor.
  /// Las tarjetas de navegación no dependen de nada y se ven siempre; antes
  /// cada regreso desde Invitaciones, Soporte o Permisos ponía la pestaña
  /// entera en blanco con una rueda.
  Future<void> _load() async {
    await Future.wait([
      if (_gestionaCuentas) _cargarCuentas(),
      _cargarSinLeer(),
    ]);
  }

  Future<void> _cargarCuentas() async {
    // El listado de cuentas es del módulo root: solo se pide desde el
    // dispositivo principal. Si falla, el error se muestra en su sección y
    // el resto de la pestaña (soporte, protección, tutorial) sigue visible.
    try {
      final list = await Locator.security.listAccounts(
        enCache: (guardadas) {
          if (!mounted || _accounts != null) return;
          setState(() => _accounts = guardadas);
        },
      );
      if (!mounted) return;
      setState(() {
        _accounts = list;
        _errorCuentas = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_accounts != null && Sincronia.esDeRed(e)) {
          // Se queda lo último que se supo, con el aviso discreto.
          _sinRed = true;
        } else {
          _errorCuentas = userMessageFor(e);
        }
      });
    }
  }

  Future<void> _salir() async {
    if (_saliendo) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar sesión'),
        content: const Text(
          '¿Seguro que quieres salir? Tendrás que volver a iniciar sesión.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salir'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saliendo = true);
    try {
      await Sincronia.I.seguir(Locator.authState.signOut());
    } catch (_) {
      // Cerrar sesión no depende del servidor: si algo falló, igual se sale.
    }
    if (!mounted) return;
    context.go('/welcome');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GemSectionHeader(
          eyebrow: 'Acceso',
          title: 'Seguridad',
          trailing: IconButton(
            tooltip: _saliendo ? 'Cerrando sesión' : 'Cerrar sesión',
            icon: _saliendo ? const RuedaBoton(tamano: 20) : const Icon(Icons.logout),
            onPressed: _saliendo ? null : _salir,
          ),
        ),
        Expanded(
          child: AbsorbPointer(
            absorbing: _saliendo,
            child: AnimatedOpacity(
              opacity: _saliendo ? 0.55 : 1,
              duration: duracionSuave(context),
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                  children: [
                    if (_esPrincipal && !_esDispositivoPrincipal) ...[
                      _dispositivoPrincipalCard(context),
                      const SizedBox(height: 10),
                    ],
                    if (_gestionaCuentas) ...[
                      _monitoreoCard(context),
                      const SizedBox(height: 10),
                      _TarjetaNav(
                        icono: Icons.insights_outlined,
                        degradado: GemPalette.primaryGradient,
                        titulo: 'Estadísticas',
                        detalle: 'Visitas al portal, descargas, audios escuchados y la actividad del panel',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const StatsScreen()),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_gestionaCuentas)
                      _TarjetaNav(
                        icono: Icons.mail_outline_rounded,
                        degradado: GemPalette.sapphireEmeraldGradient,
                        titulo: 'Invitaciones',
                        detalle: 'Generar enlaces para nuevos administradores y revocar los pendientes',
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const InvitationsScreen()),
                          );
                          // Por detrás: lo que se ve sigue en pantalla.
                          if (mounted) _load();
                        },
                      ),
                    const SizedBox(height: 10),
                    _TarjetaNav(
                      icono: Icons.forum_outlined,
                      degradado: LinearGradient(
                        colors: [GemPalette.amethyst, GemPalette.sapphire],
                      ),
                      titulo: _esPrincipal ? 'Bandeja de soporte' : 'Soporte',
                      contador: _soporteSinLeer,
                      detalle: _esPrincipal
                          ? 'Reportes y sugerencias que te han enviado'
                          : _soporteSinLeer > 0
                          ? 'La cuenta principal te respondió. Toca para leer.'
                          : 'Escríbele al administrador principal: fallos, faltantes o sugerencias',
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const SupportScreen()),
                        );
                        if (mounted) _cargarSinLeer();
                      },
                    ),
                    const SizedBox(height: 10),
                    _TarjetaNav(
                      icono: Icons.fingerprint,
                      degradado: LinearGradient(
                        colors: [GemPalette.emerald, GemPalette.sapphire],
                      ),
                      titulo: 'Protección de la app',
                      detalle: 'Entra con tu huella, con un PIN, o sin clave. Puedes cambiarlo cuando quieras',
                      onTap: () => context.push('/setup-lock'),
                    ),
                    const SizedBox(height: 10),
                    _TarjetaNav(
                      icono: Icons.tune_rounded,
                      degradado: LinearGradient(
                        colors: [GemPalette.topaz, GemPalette.emerald],
                      ),
                      titulo: 'Ajustes de la app',
                      detalle: 'Apariencia, letra, vibración, animaciones y cuánto tarda en bloquearse',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AdminSettingsScreen()),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _TarjetaNav(
                      icono: Icons.devices_outlined,
                      degradado: LinearGradient(
                        colors: [GemPalette.sapphire, GemPalette.amethyst],
                      ),
                      titulo: 'Sesiones y dispositivos',
                      detalle: 'Aprueba los ingresos al panel web y ve, pausa o cierra cada sesión',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const LinkedDevicesScreen()),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _amanecerCard(),
                    const SizedBox(height: 10),
                    _buildTutorialCard(),
                    const SizedBox(height: 10),
                    if (_gestionaCuentas)
                      _TarjetaNav(
                        icono: Icons.fact_check_outlined,
                        degradado: LinearGradient(
                          colors: [GemPalette.amethyst, GemPalette.sapphire],
                        ),
                        titulo: 'Historial de auditoría',
                        detalle: 'Registro de todas las acciones del sistema, con su autor y fecha',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const _GlobalAuditScreen()),
                        ),
                      ),
                    if (_gestionaCuentas) ..._seccionCuentas(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _seccionCuentas(BuildContext context) {
    final cuentas = _accounts;
    return [
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(
          'Administradores',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      const SizedBox(height: 6),
      if (_sinRed) const AvisoSinConexion(),
      if (_errorCuentas != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: GemErrorBanner(message: _errorCuentas!),
        ),
      if (cuentas == null && _errorCuentas == null)
        // Primera vez en este teléfono: la silueta, no una rueda en el centro.
        const SizedBox(
          height: 3 * 72 + 24,
          child: Esqueleto(filas: 3, padding: EdgeInsets.symmetric(vertical: 12)),
        )
      else if (cuentas != null && cuentas.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Text(
            'Todavía no hay otras cuentas de administración.',
            style: TextStyle(color: GemPalette.textMuted),
          ),
        )
      else if (cuentas != null)
        for (final a in cuentas) _accountTile(a),
    ];
  }

  /// Un ROOT fuera del dispositivo principal: se le explica dónde está el
  /// módulo de cuentas en vez de mostrarle un rechazo sin contexto.
  Widget _dispositivoPrincipalCard(BuildContext context) {
    return GemCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: GemPalette.topaz.withValues(alpha: 0.2),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.devices_other_outlined,
              color: GemPalette.topazText,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cuentas y auditoría: desde el dispositivo principal',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Por seguridad, la gestión de administradores, permisos, '
                  'dispositivos e historial solo se abre desde el dispositivo '
                  'principal: el navegador donde se creó la cuenta principal, '
                  'en el panel web. Desde este teléfono puedes atender la '
                  'bandeja de soporte, proteger la app y trabajar iglesias, '
                  'anuncios, eventos e informes.',
                  style: TextStyle(
                    color: GemPalette.textMuted,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountTile(AdminAccount a) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        padding: const EdgeInsets.all(14),
        onTap: () => _openHistory(a),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: GemPalette.sapphireWeak,
              child: Text(
                a.displayName.isNotEmpty
                    ? a.displayName.substring(0, 1).toUpperCase()
                    : '?',
                style: TextStyle(
                  color: GemPalette.textPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.displayName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '@${a.username}',
                    style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      GemBadge(
                        label: roleShortLabel(a.role),
                        color: a.role == 'ROOT'
                            ? GemPalette.amethyst
                            : GemPalette.sapphire,
                      ),
                      if (!a.isActive)
                        GemBadge(label: 'Inactiva', color: GemPalette.danger),
                    ],
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: GemPalette.textMuted),
          ],
        ),
      ),
    );
  }

  Future<void> _openHistory(AdminAccount a) async {
    final action = await showModalBottomSheet<_AccountAction>(
      context: context,
      backgroundColor: GemPalette.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: GemPalette.borderSoft,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                a.displayName,
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Ver historial'),
              onTap: () => Navigator.pop(ctx, _AccountAction.history),
            ),
            if (!a.isRoot)
              ListTile(
                leading: const Icon(Icons.shield_outlined),
                title: const Text('Gestionar permisos'),
                onTap: () => Navigator.pop(ctx, _AccountAction.permissions),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _AccountAction.history:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => _AccountHistoryScreen(accountId: a.id),
          ),
        );
        break;
      case _AccountAction.permissions:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AccountPermissionsScreen(accountId: a.id),
          ),
        );
        if (mounted) _load();
        break;
      case null:
        break;
    }
  }

  /// Entrada al monitoreo de administradores (solo el dispositivo principal).
  Widget _monitoreoCard(BuildContext context) {
    return _TarjetaNav(
      icono: Icons.monitor_heart_outlined,
      degradado: LinearGradient(
        colors: [GemPalette.sapphire, GemPalette.emerald],
      ),
      titulo: 'Monitoreo de administradores',
      detalle: 'Quién está en línea, qué hace cada cuenta, a qué horas y '
          'las alertas de acceso',
      onTap: () => context.push('/monitoring'),
    );
  }

  /// Interruptor del amanecer de fondo (para todos los administradores).
  Widget _amanecerCard() {
    return ListenableBuilder(
      listenable: Locator.amanecer,
      builder: (context, _) => GemCard(
        padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: Locator.amanecer.encendido,
          onChanged: (v) => Locator.amanecer.establecer(v),
          title: Text(
            'Amanecer de fondo',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          subtitle: Text(
            'Un cielo que amanece despacio detrás del panel. También se '
            'enciende o se apaga dejando presionado el botón de sol y luna.',
            style: TextStyle(
              color: GemPalette.textMuted,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
        ),
      ),
    );
  }

  /// Tarjeta del tutorial guiado: permite reanudarlo donde quedó o repetirlo
  /// completo en cualquier momento.
  Widget _buildTutorialCard() {
    final total = widget.tutorialTotal;
    final paso = widget.tutorialStep;
    // Sólo tiene sentido "continuar" si quedó a medias (ni al inicio ni al fin).
    final puedeContinuar =
        widget.onContinueTutorial != null && paso > 0 && paso < total;

    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(
                    colors: [GemPalette.topaz, GemPalette.amethyst],
                  ),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.school_outlined, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tutorial guiado',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      puedeContinuar
                          ? 'Lo dejaste en el paso $paso de $total'
                          : 'Un recorrido corto por las secciones de la app',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (puedeContinuar) ...[
                TextButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Continuar'),
                  onPressed: widget.onContinueTutorial,
                ),
                const SizedBox(width: 4),
              ],
              TextButton.icon(
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: const Text('Repetir desde el inicio'),
                onPressed: widget.onRestartTutorial,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _AccountAction { history, permissions }

/// Tarjeta de navegación de la pestaña: ícono con degradado, título, una
/// línea de ayuda y, si hay algo pendiente, el contador.
class _TarjetaNav extends StatelessWidget {
  const _TarjetaNav({
    required this.icono,
    required this.degradado,
    required this.titulo,
    required this.detalle,
    required this.onTap,
    this.contador = 0,
  });

  final IconData icono;
  final Gradient degradado;
  final String titulo;
  final String detalle;
  final VoidCallback onTap;
  final int contador;

  @override
  Widget build(BuildContext context) {
    return GemCard(
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: degradado,
            ),
            alignment: Alignment.center,
            child: Icon(icono, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        titulo,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (contador > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: GemPalette.danger,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          '$contador',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  detalle,
                  style: TextStyle(
                    color: GemPalette.textMuted,
                    fontSize: 12.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: GemPalette.textMuted),
        ],
      ),
    );
  }
}

class _AccountHistoryScreen extends StatefulWidget {
  final String accountId;
  const _AccountHistoryScreen({required this.accountId});

  @override
  State<_AccountHistoryScreen> createState() => _AccountHistoryScreenState();
}

class _AccountHistoryScreenState extends State<_AccountHistoryScreen> {
  AccountHistoryResponse? _data;
  String? _error;
  bool _sinRed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await Locator.security.accountHistory(
        widget.accountId,
        enCache: (guardado) {
          if (!mounted || _data != null) return;
          setState(() => _data = guardado);
        },
      );
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_data == null) {
        setState(() => _error = userMessageFor(e));
      } else {
        final red = refrescoFallido(e);
        setState(() => _sinRed = red);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: GemAppBar(title: const Text('Historial')),
      body: d == null
          ? (_error != null
                ? GemListMessage(message: _error!, isError: true, onRetry: _load)
                : const Esqueleto(conAvatar: false))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemCount: d.actions.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    if (_sinRed) return const AvisoSinConexion();
                    if (d.actions.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          'Esta cuenta todavía no tiene acciones registradas.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: GemPalette.textMuted),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  }
                  final a = d.actions[i - 1];
                  return GemCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          actionTypeLabel(a.actionType),
                          style: TextStyle(
                            color: GemPalette.emerald,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(a.description),
                        const SizedBox(height: 6),
                        Text(
                          DateFormat(
                            "d 'de' MMMM yyyy, HH:mm",
                            'es',
                          ).format(a.createdAt.toLocal()),
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// Historial de auditoría GLOBAL: todas las acciones del sistema, agrupadas
/// por día y con el autor de cada acción.
class _GlobalAuditScreen extends StatefulWidget {
  const _GlobalAuditScreen();

  @override
  State<_GlobalAuditScreen> createState() => _GlobalAuditScreenState();
}

class _GlobalAuditScreenState extends State<_GlobalAuditScreen> {
  /// null mientras no hay nada que mostrar (primera vez en este teléfono).
  List<AuditLogEntry>? _items;
  String? _error;
  bool _sinRed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await Locator.security.auditLogs(
        enCache: (guardado) {
          if (!mounted || _items != null) return;
          setState(() => _items = guardado);
        },
      );
      if (!mounted) return;
      setState(() {
        _items = list;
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

  /// Agrupa por día (más reciente primero), preservando el orden interno.
  Map<String, List<AuditLogEntry>> _grouped(List<AuditLogEntry> items) {
    final fmt = DateFormat("EEEE d 'de' MMMM yyyy", 'es');
    final map = <String, List<AuditLogEntry>>{};
    for (final e in items) {
      final key = fmt.format(e.createdAt.toLocal());
      (map[key] ??= []).add(e);
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: GemAppBar(title: const Text('Historial de auditoría')),
      body: items == null
          ? (_error != null
                ? GemListMessage(message: _error!, isError: true, onRetry: _load)
                : const Esqueleto(conAvatar: false))
          : items.isEmpty
          ? GemListMessage(
              icon: Icons.fact_check_outlined,
              message: 'Aún no hay acciones registradas.',
              onRetry: _load,
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  if (_sinRed) const AvisoSinConexion(),
                  for (final entry in _grouped(items).entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                      child: Text(
                        entry.key,
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                    for (final a in entry.value) ...[
                      GemCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              actionTypeLabel(a.actionType),
                              style: TextStyle(
                                color: GemPalette.emerald,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(a.description),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(
                                  Icons.person_outline,
                                  size: 13,
                                  color: GemPalette.textMuted,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    a.actorName ?? 'Sistema',
                                    style: TextStyle(
                                      color: GemPalette.textMuted,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                                Text(
                                  DateFormat(
                                    'HH:mm',
                                    'es',
                                  ).format(a.createdAt.toLocal()),
                                  style: TextStyle(
                                    color: GemPalette.textMuted,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ],
              ),
            ),
    );
  }
}
