import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'servidor_admin.dart';

/// Panel para editar los permisos de una cuenta de administrador.
///
/// Carga:
///   - el catálogo de permisos (descripciones + templates)
///   - la cuenta target con sus permisos actuales (via accountHistory que
///     ya devuelve la cuenta enriquecida)
///
/// Para ROOT no se muestra nada editable — su nota explica el motivo.
///
/// Lo que cambia permisos espera la respuesta del servidor antes de darse por
/// hecho (es seguridad: nunca se muestra como guardado algo que el servidor no
/// aceptó), pero sin bloquear la pantalla: el botón o la tarjeta muestran que
/// están en curso y el indicador de la esquina gira.
class AccountPermissionsScreen extends StatefulWidget {
  final String accountId;
  const AccountPermissionsScreen({super.key, required this.accountId});

  @override
  State<AccountPermissionsScreen> createState() =>
      _AccountPermissionsScreenState();
}

class _AccountPermissionsScreenState extends State<AccountPermissionsScreen> {
  AdminAccount? _account;
  PermissionsCatalog? _catalog;
  List<Church>? _allChurches;

  /// Lo que el servidor confirmó y lo que se está editando. Si difieren, hay
  /// cambios sin guardar y un refresco no los pisa.
  Set<GlobalPermission> _confirmadoGlobal = {};
  Set<GlobalPermission> _draftGlobal = {};
  final Map<String, Set<ChurchPermission>> _confirmadoIglesia = {};
  // Drafts por iglesia: churchId → set de permisos en edición.
  final Map<String, Set<ChurchPermission>> _draftChurchPerms = {};

  /// Iglesias asignadas tal como se ven, incluidas las que se están
  /// asignando o quitando en este momento.
  List<ChurchAssignment> _asignaciones = [];
  final Set<String> _asignando = {};
  final Set<String> _quitando = {};
  final Set<String> _saliendo = {};

  String? _error;
  bool _sinRed = false;
  bool _savingGlobal = false;

  /// Cada iglesia se guarda por su lado: antes guardar una bloqueaba las demás.
  final Set<String> _savingChurch = {};

  bool get _listo =>
      _account != null && _catalog != null && _allChurches != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Primera carga o refresco por detrás. Lo guardado en el teléfono se ve al
  /// instante; lo nuevo del servidor se mezcla sin tocar lo que se está
  /// editando en otras tarjetas.
  Future<void> _load() async {
    try {
      final results = await Future.wait([
        Locator.security.accountHistory(
          widget.accountId,
          enCache: (h) {
            if (!mounted || _account != null) return;
            setState(() => _aplicarCuenta(h.account));
          },
        ),
        Locator.security.catalog(
          enCache: (c) {
            if (!mounted || _catalog != null) return;
            setState(() => _catalog = c);
          },
        ),
        Locator.churches.list(
          enCache: (l) {
            if (!mounted || _allChurches != null) return;
            setState(() => _allChurches = l);
          },
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _aplicarCuenta((results[0] as AccountHistoryResponse).account);
        _catalog = results[1] as PermissionsCatalog;
        _allChurches = results[2] as List<Church>;
        _error = null;
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (!_listo) {
        setState(() => _error = userMessageFor(e));
      } else {
        final red = refrescoFallido(e);
        setState(() => _sinRed = red);
      }
    }
  }

  static bool _mismos<T>(Set<T> a, Set<T> b) =>
      a.length == b.length && a.containsAll(b);

  /// Pone en pantalla la cuenta que dio el servidor sin perder los borradores
  /// de las tarjetas que tienen cambios sin guardar.
  void _aplicarCuenta(AdminAccount a) {
    _account = a;
    final global = a.globalPermissions.toSet();
    if (!_savingGlobal && _mismos(_draftGlobal, _confirmadoGlobal)) {
      _draftGlobal = {...global};
    }
    _confirmadoGlobal = global;

    final vistas = <ChurchAssignment>[];
    for (final x in a.churchAssignments) {
      final confirmado = x.permissions.toSet();
      final draft = _draftChurchPerms[x.churchId];
      final sinCambios =
          draft == null ||
          (!_savingChurch.contains(x.churchId) &&
              _mismos(draft, _confirmadoIglesia[x.churchId] ?? const {}));
      if (sinCambios) _draftChurchPerms[x.churchId] = {...confirmado};
      _confirmadoIglesia[x.churchId] = confirmado;
      vistas.add(x);
    }
    // Las que se están asignando aún no vienen del servidor: siguen al final.
    for (final x in _asignaciones) {
      if (_asignando.contains(x.churchId) &&
          !vistas.any((v) => v.churchId == x.churchId)) {
        vistas.add(x);
      }
    }
    _asignaciones = vistas;
    final ids = vistas.map((v) => v.churchId).toSet();
    _draftChurchPerms.removeWhere((k, _) => !ids.contains(k));
    _confirmadoIglesia.removeWhere((k, _) => !ids.contains(k));
  }

  /// Cambia el estado aunque la pantalla ya se haya cerrado y solo repinta si
  /// se ve. Así una acción que termina, o que se reintenta desde el aviso,
  /// después de salir deja todo en orden y su "Reintentar" sigue sirviendo
  /// (antes no hacía nada y quien lo tocaba creía que se había repetido).
  void _cambiar(VoidCallback f) {
    if (mounted) {
      setState(f);
    } else {
      f();
    }
  }

  Future<void> _saveGlobal() async {
    if (_savingGlobal) return;
    final cuenta = widget.accountId;
    final enviar = {..._draftGlobal};
    _cambiar(() => _savingGlobal = true);
    final ok = await esperarServidor(
      tarea: () => Locator.security.updateGlobalPermissions(
        cuenta,
        enviar.toList(),
      ),
      queFallo: 'No se pudieron guardar los permisos globales',
      // Vuelve a mandar lo que se ve (o lo que se veía al salir).
      reintentar: _saveGlobal,
    );
    _cambiar(() {
      _savingGlobal = false;
      if (ok) _confirmadoGlobal = enviar;
    });
    if (ok) {
      avisarListo('Permisos globales actualizados.');
      // También deja al día la memoria del teléfono si ya se salió.
      _load();
    }
  }

  Future<void> _saveChurch(String churchId) async {
    if (_savingChurch.contains(churchId) || _quitando.contains(churchId)) return;
    final cuenta = widget.accountId;
    final perms = {...(_draftChurchPerms[churchId] ?? <ChurchPermission>{})};
    _cambiar(() => _savingChurch.add(churchId));
    final ok = await esperarServidor(
      tarea: () => Locator.security.updateChurchPermissions(
        cuenta,
        churchId: churchId,
        permissions: perms.toList(),
      ),
      queFallo: 'No se pudieron guardar los permisos de la iglesia',
      reintentar: () => _saveChurch(churchId),
    );
    _cambiar(() {
      _savingChurch.remove(churchId);
      if (ok) _confirmadoIglesia[churchId] = perms;
    });
    if (ok) {
      avisarListo('Permisos de iglesia actualizados.');
      _load();
    }
  }

  Future<void> _removeChurch(ChurchAssignment a) async {
    if (_quitando.contains(a.churchId) || _asignando.contains(a.churchId)) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitar iglesia'),
        content: Text(
          '¿Quitar la asignación a ${a.churchName ?? "esta iglesia"}? El admin dejará de tener acceso de inmediato.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _quitar(a);
  }

  /// Quitar el acceso es seguridad: la tarjeta queda en "Quitando…" hasta
  /// que el servidor lo confirma; solo entonces se pliega.
  Future<void> _quitar(ChurchAssignment a) async {
    if (_quitando.contains(a.churchId)) return;
    final cuenta = widget.accountId;
    _cambiar(() => _quitando.add(a.churchId));
    final ok = await esperarServidor(
      tarea: () => Locator.security.removeChurchAssignment(
        cuenta,
        churchId: a.churchId,
      ),
      queFallo: 'No se pudo quitar la iglesia',
      reintentar: () => _quitar(a),
    );
    if (!ok) {
      _cambiar(() => _quitando.remove(a.churchId));
      return;
    }
    if (mounted) {
      setState(() => _saliendo.add(a.churchId));
      await Future<void>.delayed(duracionSuave(context));
    } else {
      // La tarjeta ya no está a la vista para plegarse: el aviso lo cuenta.
      avisarListo('Se quitó ${a.churchName ?? "la iglesia"} de esta cuenta.');
    }
    _cambiar(() {
      _quitando.remove(a.churchId);
      _saliendo.remove(a.churchId);
      _asignaciones = _asignaciones
          .where((x) => x.churchId != a.churchId)
          .toList();
      _draftChurchPerms.remove(a.churchId);
      _confirmadoIglesia.remove(a.churchId);
    });
    _load();
  }

  Future<void> _addChurch({_AssignResult? inicial, String? errorPrevio}) async {
    final cat = _catalog;
    final todas = _allChurches;
    if (cat == null || todas == null) return;
    // Desde el "Revisar" de un aviso la pantalla pudo cerrarse: el formulario
    // se abre igual, con lo elegido, sobre lo que se esté viendo.
    final ctx = mounted ? context : contextoRaiz();
    if (ctx == null || !ctx.mounted) return;
    final assigned = _asignaciones.map((a) => a.churchId).toSet();
    final available = todas.where((c) => !assigned.contains(c.id)).toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        const SnackBar(
          content: Text('Esta cuenta ya tiene todas las iglesias asignadas.'),
        ),
      );
      return;
    }
    final result = await Navigator.of(ctx).push<_AssignResult>(
      MaterialPageRoute(
        builder: (_) => _AssignChurchScreen(
          churches: available,
          catalog: cat,
          inicial: inicial,
          errorPrevio: errorPrevio,
        ),
      ),
    );
    if (result == null) return;
    await _asignar(result);
  }

  /// La tarjeta nueva aparece enseguida como "Asignando…" y queda quieta
  /// hasta que el servidor la acepta. Si falla, desaparece y "Revisar" abre
  /// otra vez el formulario con lo elegido.
  Future<void> _asignar(_AssignResult r) async {
    if (_asignando.contains(r.churchId)) return;
    final cuenta = widget.accountId;
    final nombre = _allChurches
        ?.where((c) => c.id == r.churchId)
        .map((c) => c.name)
        .firstOrNull;
    final provisional = ChurchAssignment(
      id: 'local-${r.churchId}',
      churchId: r.churchId,
      churchName: nombre,
      permissions: r.permissions,
    );
    _cambiar(() {
      _asignando.add(r.churchId);
      _asignaciones = [
        ..._asignaciones.where((x) => x.churchId != r.churchId),
        provisional,
      ];
      _draftChurchPerms[r.churchId] = {...r.permissions};
      _confirmadoIglesia[r.churchId] = {...r.permissions};
    });
    String? motivo;
    final ok = await esperarServidor(
      tarea: () => Locator.security.assignChurch(
        cuenta,
        churchId: r.churchId,
        permissions: r.permissions,
      ),
      queFallo: 'No se pudo asignar la iglesia',
      // "Revisar" vuelve al formulario con lo elegido y el motivo, también
      // si la pantalla ya se cerró.
      accion: 'Revisar',
      alAccion: () => _addChurch(inicial: r, errorPrevio: motivo),
      alFallar: (e) => motivo = motivoServidor(e),
    );
    _cambiar(() {
      _asignando.remove(r.churchId);
      if (!ok) {
        _asignaciones = _asignaciones
            .where((x) => x.churchId != r.churchId)
            .toList();
        _draftChurchPerms.remove(r.churchId);
        _confirmadoIglesia.remove(r.churchId);
      }
    });
    // Fuera de la pantalla nadie ve la tarjeta quedarse: el aviso lo cuenta.
    if (ok && !mounted) avisarListo('Se asignó ${nombre ?? "la iglesia"}.');
    // Si la respuesta se perdió pero sí quedó asignada, el refresco la trae.
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GemAppBar(title: const Text('Permisos')),
      body: !_listo
          ? (_error != null
                ? GemListMessage(message: _error!, isError: true, onRetry: _load)
                : const Esqueleto(conAvatar: false, filas: 5))
          : _buildBody(),
    );
  }

  Widget _buildBody() {
    final account = _account!;
    final cat = _catalog!;
    if (account.isRoot) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: GemCard(
            gradientBorder: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(account.displayName,
                    style: Theme.of(context).textTheme.titleLarge),
                Text('@${account.username}',
                    style: TextStyle(
                        color: GemPalette.textMuted, fontSize: 13)),
                const SizedBox(height: 12),
                const Text(
                  'Esta es la cuenta principal del sistema. Tiene todos los '
                  'permisos globales y sobre todas las iglesias por defecto. '
                  'Los permisos no se editan aquí — la cuenta principal es '
                  'el control total.',
                  style: TextStyle(height: 1.5),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final globalDescriptors =
        cat.catalog.where((d) => d.group == 'global').toList();
    final churchDescriptors =
        cat.catalog.where((d) => d.group == 'church').toList();
    final globalSinGuardar = !_mismos(_draftGlobal, _confirmadoGlobal);

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_sinRed) const AvisoSinConexion(),
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(account.displayName,
                      style: Theme.of(context).textTheme.titleLarge),
                  Text('@${account.username}',
                      style: TextStyle(
                          color: GemPalette.textMuted, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── Permisos globales ──
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Permisos globales',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Estos permisos aplican a todo el sistema (no a una '
                    'iglesia en particular).',
                    style:
                        TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  ...globalDescriptors.map((d) {
                    final perm = globalPermissionFromString(d.key);
                    if (perm == null) return const SizedBox.shrink();
                    return CheckboxListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: GemPalette.emerald,
                      value: _draftGlobal.contains(perm),
                      // Mientras se guarda no se cambia: lo que viaja es lo
                      // que se ve.
                      onChanged: _savingGlobal
                          ? null
                          : (v) => setState(() {
                                if (v == true) {
                                  _draftGlobal.add(perm);
                                } else {
                                  _draftGlobal.remove(perm);
                                }
                              }),
                      title: Text(d.label,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14)),
                      subtitle: Text(d.description,
                          style: TextStyle(
                              color: GemPalette.textMuted, fontSize: 12)),
                    );
                  }),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: globalSinGuardar && !_savingGlobal
                            ? Text(
                                'Cambios sin guardar',
                                style: TextStyle(
                                  color: GemPalette.topazText,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      GemPrimaryButton(
                        label: 'Guardar permisos globales',
                        loading: _savingGlobal,
                        onPressed: _saveGlobal,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── Iglesias asignadas ──
            GemCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('Iglesias asignadas',
                            style:
                                Theme.of(context).textTheme.titleMedium),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Asignar otra'),
                        onPressed: () => _addChurch(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (_asignaciones.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Esta cuenta aún no tiene iglesias asignadas. Asigna '
                        'al menos una para que pueda operar.',
                        style: TextStyle(color: GemPalette.textMuted),
                      ),
                    )
                  else
                    for (final a in _asignaciones)
                      MarcaPendiente(
                        key: ValueKey('asignacion-${a.churchId}'),
                        borrando: _saliendo.contains(a.churchId),
                        pendiente: _asignando.contains(a.churchId) ||
                            _quitando.contains(a.churchId),
                        child: _ChurchAssignmentCard(
                          assignment: a,
                          descriptors: churchDescriptors,
                          currentPerms: _draftChurchPerms[a.churchId] ??
                              <ChurchPermission>{},
                          sinGuardar: !_mismos(
                            _draftChurchPerms[a.churchId] ??
                                const <ChurchPermission>{},
                            _confirmadoIglesia[a.churchId] ??
                                const <ChurchPermission>{},
                          ),
                          enCurso: _asignando.contains(a.churchId)
                              ? 'Asignando…'
                              : _quitando.contains(a.churchId)
                              ? 'Quitando…'
                              : null,
                          onToggle: (p, v) => setState(() {
                            final s = _draftChurchPerms.putIfAbsent(
                                a.churchId, () => <ChurchPermission>{});
                            if (v) {
                              s.add(p);
                            } else {
                              s.remove(p);
                            }
                          }),
                          onSave: () => _saveChurch(a.churchId),
                          saving: _savingChurch.contains(a.churchId),
                          onRemove: () => _removeChurch(a),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChurchAssignmentCard extends StatelessWidget {
  final ChurchAssignment assignment;
  final List<PermissionDescriptor> descriptors;
  final Set<ChurchPermission> currentPerms;
  final void Function(ChurchPermission, bool) onToggle;
  final VoidCallback onSave;
  final VoidCallback onRemove;
  final bool saving;
  final bool sinGuardar;

  /// "Asignando…" o "Quitando…": la tarjeta espera al servidor y no se toca.
  final String? enCurso;

  const _ChurchAssignmentCard({
    required this.assignment,
    required this.descriptors,
    required this.currentPerms,
    required this.onToggle,
    required this.onSave,
    required this.onRemove,
    required this.saving,
    this.sinGuardar = false,
    this.enCurso,
  });

  @override
  Widget build(BuildContext context) {
    final quieta = enCurso != null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GemCard(
        gradientBorder: false,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    assignment.churchName ??
                        assignment.churchId.substring(0, 8),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                if (quieta)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: EtiquetaEnCurso(enCurso!),
                  )
                else
                  TextButton.icon(
                    icon: Icon(Icons.delete_outline,
                        size: 16, color: GemPalette.danger),
                    label: Text('Quitar',
                        style: TextStyle(color: GemPalette.danger)),
                    onPressed: saving ? null : onRemove,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            ...descriptors.map((d) {
              final perm = churchPermissionFromString(d.key);
              if (perm == null) return const SizedBox.shrink();
              return CheckboxListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: GemPalette.emerald,
                value: currentPerms.contains(perm),
                onChanged: quieta || saving
                    ? null
                    : (v) => onToggle(perm, v ?? false),
                title: Text(d.label,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13.5)),
                subtitle: Text(d.description,
                    style: TextStyle(
                        color: GemPalette.textMuted, fontSize: 11.5)),
              );
            }),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: sinGuardar && !saving && !quieta
                      ? Text(
                          'Cambios sin guardar',
                          style: TextStyle(
                            color: GemPalette.topazText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                GemPrimaryButton(
                  label: 'Guardar',
                  loading: saving,
                  onPressed: quieta ? null : onSave,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AssignResult {
  final String churchId;
  final List<ChurchPermission> permissions;
  final String templateKey;
  _AssignResult(this.churchId, this.permissions, [this.templateKey = 'CUSTOM']);
}

class _AssignChurchScreen extends StatefulWidget {
  final List<Church> churches;
  final PermissionsCatalog catalog;

  /// Lo que se había elegido, si se vuelve aquí desde "Revisar".
  final _AssignResult? inicial;
  final String? errorPrevio;

  const _AssignChurchScreen({
    required this.churches,
    required this.catalog,
    this.inicial,
    this.errorPrevio,
  });

  @override
  State<_AssignChurchScreen> createState() => _AssignChurchScreenState();
}

class _AssignChurchScreenState extends State<_AssignChurchScreen> {
  String? _churchId;
  String _templateKey = 'PASTOR';
  late Set<ChurchPermission> _perms;
  String? _error;

  @override
  void initState() {
    super.initState();
    final previo = widget.inicial;
    if (previo != null) {
      // Solo si la iglesia sigue disponible: si no, el selector no la tiene.
      if (widget.churches.any((c) => c.id == previo.churchId)) {
        _churchId = previo.churchId;
      }
      _templateKey = previo.templateKey;
      _perms = previo.permissions.toSet();
      _error = widget.errorPrevio;
      return;
    }
    final pastor = widget.catalog.templates.firstWhere(
      (t) => t.key == 'PASTOR',
      orElse: () => widget.catalog.templates.first,
    );
    _templateKey = pastor.key;
    _perms = pastor.churchPermissions.toSet();
  }

  void _applyTemplate(PermissionTemplate t) {
    setState(() {
      _templateKey = t.key;
      _perms = t.churchPermissions.toSet();
    });
  }

  void _togglePerm(ChurchPermission p) {
    setState(() {
      _templateKey = 'CUSTOM';
      if (_perms.contains(p)) {
        _perms.remove(p);
      } else {
        _perms.add(p);
      }
    });
  }

  void _submit() {
    if (_churchId == null) {
      setState(() => _error = 'Selecciona una iglesia.');
      return;
    }
    Navigator.pop(
      context,
      _AssignResult(_churchId!, _perms.toList(), _templateKey),
    );
  }

  @override
  Widget build(BuildContext context) {
    final descriptors =
        widget.catalog.catalog.where((d) => d.group == 'church').toList();
    return Scaffold(
      appBar: GemAppBar(title: const Text('Asignar iglesia')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GemCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Iglesia',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _churchId,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'Selecciona…'),
                      items: [
                        for (final c in widget.churches)
                          DropdownMenuItem(
                            value: c.id,
                            child: Text('${c.name} — ${c.city}'),
                          ),
                      ],
                      onChanged: (v) => setState(() => _churchId = v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              GemCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Rol',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final t in widget.catalog.templates)
                          GemPill(
                            label: t.name,
                            selected: _templateKey == t.key,
                            onTap: () => _applyTemplate(t),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              GemCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Permisos',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 4),
                    ...descriptors.map((d) {
                      final p = churchPermissionFromString(d.key);
                      if (p == null) return const SizedBox.shrink();
                      return CheckboxListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: GemPalette.emerald,
                        value: _perms.contains(p),
                        onChanged: (_) => _togglePerm(p),
                        title: Text(d.label,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13.5)),
                        subtitle: Text(d.description,
                            style: TextStyle(
                                color: GemPalette.textMuted, fontSize: 11.5)),
                      );
                    }),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                GemErrorBanner(message: _error!),
              ],
              const SizedBox(height: 16),
              GemPrimaryButton(
                label: 'Asignar iglesia',
                onPressed: _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
