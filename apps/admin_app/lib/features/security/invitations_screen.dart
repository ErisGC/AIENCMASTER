import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/config/app_config.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'servidor_admin.dart';
import '../../core/security/pantalla_segura.dart';

class InvitationsScreen extends StatefulWidget {
  const InvitationsScreen({super.key});

  @override
  State<InvitationsScreen> createState() => _InvitationsScreenState();
}

/// Lo escrito en el formulario de invitación. Viaja a la lista, que es la que
/// habla con el servidor: así el formulario se cierra enseguida y, si algo
/// falla, "Revisar" lo vuelve a abrir con todo lo escrito.
class _BorradorInvitacion {
  _BorradorInvitacion({
    required this.username,
    required this.displayName,
    required this.churchId,
    required this.churchName,
    required this.templateKey,
    required this.permisos,
  });

  final String username;
  final String displayName;
  final String churchId;
  final String? churchName;
  final String templateKey;
  final Set<ChurchPermission> permisos;
}

/// Invitación que el servidor está generando: su enlace sale una sola vez.
class _Creando {
  _Creando(this.borrador);
  final _BorradorInvitacion borrador;
  final Key clave = UniqueKey();
}

/// La misma invitación con otro estado (el modelo no trae copyWith).
AdminInvitation _conEstado(AdminInvitation i, String status) => AdminInvitation(
  id: i.id,
  username: i.username,
  displayName: i.displayName,
  targetRole: i.targetRole,
  assignedChurchId: i.assignedChurchId,
  assignedChurchName: i.assignedChurchName,
  status: status,
  expiresAt: i.expiresAt,
  acceptedAt: i.acceptedAt,
  createdAt: i.createdAt,
);

class _InvitationsScreenState extends State<InvitationsScreen> {
  /// null mientras no hay nada que mostrar (primera vez en este teléfono).
  List<AdminInvitation>? _items;
  String? _error;
  bool _sinRed = false;

  /// Invitaciones que se ven revocadas mientras el servidor lo confirma.
  final Set<String> _revocando = {};
  final List<_Creando> _creando = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Primera carga o refresco por detrás: lo que ya se ve no se borra.
  Future<void> _load() async {
    try {
      final list = await Locator.invitations.list(
        enCache: (guardadas) {
          if (!mounted || _items != null) return;
          setState(() => _items = guardadas);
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

  Future<void> _newInvitation({
    _BorradorInvitacion? borrador,
    String? errorPrevio,
  }) async {
    final b = await Navigator.of(context).push<_BorradorInvitacion>(
      MaterialPageRoute(
        builder: (_) => _NewInvitationScreen(
          inicial: borrador,
          errorPrevio: errorPrevio,
        ),
      ),
    );
    if (b != null) _crear(b);
  }

  /// Crear una invitación espera al servidor: él genera el enlace secreto,
  /// que se muestra una sola vez, y revisa que el usuario no exista. Mientras
  /// tanto la invitación se ve en la lista como "Generando enlace…" y, al
  /// llegar, el enlace se abre solo.
  Future<void> _crear(_BorradorInvitacion b) async {
    final c = _Creando(b);
    if (mounted) setState(() => _creando.insert(0, c));
    CreatedInvitation? creada;
    String? motivo;
    final ok = await esperarServidor(
      tarea: () async {
        creada = await Locator.invitations.create(
          username: b.username,
          displayName: b.displayName,
          targetRole: 'ADMIN',
          assignedChurchId: b.churchId,
          churchPermissions: b.permisos.toList(),
        );
      },
      queFallo: 'No se pudo crear la invitación para @${b.username}',
      // "Revisar" vuelve al formulario con lo escrito y lo que dijo el
      // servidor (por ejemplo, que ese usuario ya existe).
      accion: 'Revisar',
      alAccion: () => _revisar(b, motivo),
      alFallar: (e) => motivo = motivoServidor(e),
    );
    if (mounted) {
      setState(() {
        _creando.remove(c);
        final inv = creada;
        if (ok && inv != null) {
          _items = [
            AdminInvitation(
              id: inv.id,
              username: inv.username,
              displayName: inv.displayName,
              targetRole: inv.targetRole,
              assignedChurchId: inv.assignedChurchId,
              assignedChurchName: b.churchName,
              status: 'PENDING',
              expiresAt: inv.expiresAt,
              acceptedAt: null,
              createdAt: DateTime.now(),
            ),
            ...?_items?.where((x) => x.id != inv.id),
          ];
        }
      });
    }
    // Tras crear queda en la memoria del teléfono; tras un fallo ambiguo
    // (se agotó el tiempo esperando), si sí se creó, aparece en vez de perderse.
    _load();
    final inv = creada;
    if (ok && inv != null) {
      final ctx = mounted ? context : contextoRaiz();
      if (ctx != null && ctx.mounted) await _showLinkDialog(ctx, inv);
    }
  }

  void _revisar(_BorradorInvitacion b, String? motivo) {
    if (mounted) {
      _newInvitation(borrador: b, errorPrevio: motivo);
      return;
    }
    // La lista ya se cerró: el formulario se abre igual, con lo escrito.
    final ctx = contextoRaiz();
    if (ctx == null) return;
    Navigator.of(ctx).push<_BorradorInvitacion>(
      MaterialPageRoute(
        builder: (_) => _NewInvitationScreen(inicial: b, errorPrevio: motivo),
      ),
    ).then((nuevo) {
      if (nuevo != null) _crear(nuevo);
    });
  }

  /// Cambia el estado aunque la pantalla ya se haya cerrado y solo repinta si
  /// se ve, para que el "Reintentar" del aviso sirva también después de salir.
  void _cambiar(VoidCallback f) {
    if (mounted) {
      setState(f);
    } else {
      f();
    }
  }

  Future<void> _revoke(AdminInvitation inv) async {
    if (_revocando.contains(inv.id)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revocar invitación'),
        content: Text(
          '¿Revocar la invitación de @${inv.username}? El enlace dejará de funcionar inmediatamente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revocar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _revocar(inv);
  }

  /// Revocar corta un acceso: la invitación sigue pendiente, con "Revocando…"
  /// en lugar del botón, hasta que el servidor lo confirma. Mostrarla revocada
  /// antes hacía creer que el enlace ya no servía aunque el servidor fallara
  /// con la persona ya en otra pantalla. Nunca se repite sola; el
  /// "Reintentar" del aviso sirve aunque ya se haya salido de aquí.
  Future<void> _revocar(AdminInvitation inv) async {
    if (_revocando.contains(inv.id)) return;
    _cambiar(() => _revocando.add(inv.id));
    final ok = await esperarServidor(
      tarea: () => Locator.invitations.revoke(inv.id),
      queFallo: 'No se pudo revocar la invitación de @${inv.username}',
      reintentar: () => _revocar(inv),
    );
    _cambiar(() {
      _revocando.remove(inv.id);
      if (ok) {
        _items = [
          for (final x in _items ?? const <AdminInvitation>[])
            x.id == inv.id ? _conEstado(x, 'REVOKED') : x,
        ];
      }
    });
    if (ok) {
      avisarListo('Invitación de @${inv.username} revocada. El enlace ya no sirve.');
      // Deja al día la memoria del teléfono, también si ya se salió.
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: GemAppBar(title: const Text('Invitaciones')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab-invitaciones',
        backgroundColor: GemPalette.emerald,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Nueva'),
        onPressed: () => _newInvitation(),
      ),
      body: items == null && _creando.isEmpty
          ? (_error != null
                ? GemListMessage(message: _error!, isError: true, onRetry: _load)
                : const Esqueleto(conAvatar: false))
          : (items ?? const []).isEmpty && _creando.isEmpty
          ? GemListMessage(
              icon: Icons.mail_outline_rounded,
              message: 'Aún no se han generado invitaciones.',
              onRetry: _load,
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                children: [
                  if (_sinRed) const AvisoSinConexion(),
                  for (final c in _creando)
                    Padding(
                      key: c.clave,
                      padding: const EdgeInsets.only(bottom: 10),
                      child: AparecerSuave(
                        child: MarcaPendiente(
                          pendiente: true,
                          child: _GenerandoTile(borrador: c.borrador),
                        ),
                      ),
                    ),
                  for (final inv in items ?? const <AdminInvitation>[])
                    Padding(
                      key: ValueKey('invitacion-${inv.id}'),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: MarcaPendiente(
                        pendiente: _revocando.contains(inv.id),
                        child: _InvitationTile(
                          inv: inv,
                          revocando: _revocando.contains(inv.id),
                          onRevoke: () => _revoke(inv),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// Describe cuánto vale la invitación a partir de la fecha que da el
/// servidor, en vez de repetir un número escrito a mano que podría mentir.
String _vigencia(DateTime expiraEn) {
  final restan = expiraEn.difference(DateTime.now());
  if (restan.isNegative) return 'Ya caducó';
  final horas = restan.inHours;
  if (horas >= 48) return 'Es válido por ${(horas / 24).round()} días';
  if (horas >= 1) return 'Es válido por $horas horas';
  return 'Caduca en menos de una hora';
}

Future<void> _showLinkDialog(BuildContext context, CreatedInvitation inv) async {
  // Construimos el deep-link a la app para que el admin lo comparta. La web
  // también acepta el mismo token via /admin/invite/[token].
  final deepLink =
      '${AppConfig.webBaseUrl}/admin/invite/${Uri.encodeComponent(inv.token)}';
  final isRoot = inv.targetRole == 'ROOT';
  var copiado = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(
          isRoot
              ? 'Invitación ROOT creada para @${inv.username}'
              : 'Invitación creada para @${inv.username}',
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isRoot)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: GemPalette.amethyst.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Esta invitación creará otra cuenta ROOT al aceptarse.',
                    style: TextStyle(
                      color: GemPalette.amethyst,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              Text(
                // La caducidad la decide el servidor; escribirla a mano hacía
                // que el texto mintiera si allí cambiaba.
                'Comparte este enlace con la persona invitada. En un celular '
                'la lleva a abrir o instalar la app, y en un computador al '
                'panel web. '
                '${_vigencia(inv.expiresAt)} y sólo se puede usar una vez. ',
                style: const TextStyle(height: 1.45),
              ),
              const SizedBox(height: 8),
              Text(
                'No volverá a mostrarse — guárdalo ahora.',
                style: TextStyle(
                  color: GemPalette.danger,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                deepLink,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              // Se copia marcado como sensible: el teclado no lo guarda ni lo sugiere.
              await PantallaSegura.copiarSensible(deepLink);
              setLocal(() => copiado = true);
            },
            child: Text(copiado ? 'Copiado ✓' : 'Copiar enlace'),
          ),
          TextButton(
            onPressed: () async {
              // El enlace no se vuelve a mostrar: si no se copió, se pregunta.
              if (!copiado) {
                final salir = await showDialog<bool>(
                  context: ctx,
                  builder: (c) => AlertDialog(
                    title: const Text('¿Ya guardaste el enlace?'),
                    content: const Text(
                      'Este enlace no se volverá a mostrar. Si lo pierdes, '
                      'tendrás que revocar esta invitación y crear otra.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('Volver'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('Cerrar de todos modos'),
                      ),
                    ],
                  ),
                );
                if (salir != true) return;
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Cerrar'),
          ),
        ],
      ),
    ),
  );
}

/// La invitación que el servidor está generando, en su lugar de la lista.
class _GenerandoTile extends StatelessWidget {
  const _GenerandoTile({required this.borrador});
  final _BorradorInvitacion borrador;

  @override
  Widget build(BuildContext context) {
    return GemCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            borrador.displayName,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            '@${borrador.username}',
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          Text(
            'Iglesia: ${borrador.churchName ?? "—"}',
            style: TextStyle(color: GemPalette.textPrimary, fontSize: 13),
          ),
          const SizedBox(height: 8),
          const EtiquetaEnCurso('Generando enlace…'),
        ],
      ),
    );
  }
}

class _InvitationTile extends StatelessWidget {
  final AdminInvitation inv;
  final VoidCallback onRevoke;

  /// El servidor está revocando: sigue pendiente y sin botón hasta confirmar.
  final bool revocando;
  const _InvitationTile({
    required this.inv,
    required this.onRevoke,
    this.revocando = false,
  });

  @override
  Widget build(BuildContext context) {
    final isPending = inv.status == 'PENDING';
    final isRoot = inv.targetRole == 'ROOT';
    final statusColor = switch (inv.status) {
      'PENDING' => GemPalette.topaz,
      'ACCEPTED' => GemPalette.emerald,
      'REVOKED' => GemPalette.danger,
      'EXPIRED' => GemPalette.textMuted,
      _ => GemPalette.textMuted,
    };
    return GemCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      inv.displayName,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '@${inv.username}',
                      style: TextStyle(
                        color: GemPalette.textMuted,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  GemBadge(
                    label: isRoot ? 'Principal' : 'Admin',
                    color: isRoot ? GemPalette.amethyst : GemPalette.sapphire,
                  ),
                  GemBadge(
                    label: invitationStatusLabel(inv.status),
                    color: statusColor,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isRoot
                ? 'Sin iglesia asignada — acceso total al sistema'
                : 'Iglesia: ${inv.assignedChurchName ?? "—"}',
            style: TextStyle(color: GemPalette.textPrimary, fontSize: 13),
          ),
          const SizedBox(height: 2),
          Text(
            'Expira: ${DateFormat("d MMM yyyy, HH:mm", 'es').format(inv.expiresAt.toLocal())}',
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
          ),
          if (isPending) ...[
            const SizedBox(height: 10),
            if (revocando)
              // Mismo alto que el botón, para que la tarjeta no salte.
              const SizedBox(
                height: 40,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: EtiquetaEnCurso('Revocando…'),
                ),
              )
            else
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.block, size: 16),
                  label: const Text('Revocar'),
                  onPressed: onRevoke,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: GemPalette.danger,
                    side: BorderSide(color: GemPalette.danger),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _NewInvitationScreen extends StatefulWidget {
  const _NewInvitationScreen({this.inicial, this.errorPrevio});

  /// Lo escrito antes, si se vuelve aquí desde "Revisar".
  final _BorradorInvitacion? inicial;
  final String? errorPrevio;

  @override
  State<_NewInvitationScreen> createState() => _NewInvitationScreenState();
}

class _NewInvitationScreenState extends State<_NewInvitationScreen> {
  /// El último rol e iglesia elegidos, para la siguiente invitación: casi
  /// siempre se invita a varias personas de la misma iglesia seguidas.
  static String? _ultimaPlantilla;
  static String? _ultimaIglesia;

  final _username = TextEditingController();
  final _displayName = TextEditingController();

  String? _churchId;
  List<Church>? _churches;

  PermissionsCatalog? _catalog;
  String _templateKey = 'PASTOR';
  Set<ChurchPermission> _churchPerms = {};

  /// Se tocó Enviar sin ningún permiso marcado: se avisa junto a las casillas.
  bool _faltanPermisos = false;

  String? _error;
  String? _errorCarga;

  @override
  void initState() {
    super.initState();
    final b = widget.inicial;
    if (b != null) {
      _username.text = b.username;
      _displayName.text = b.displayName;
      _churchId = b.churchId;
      _templateKey = b.templateKey;
      _churchPerms = {...b.permisos};
      _error = widget.errorPrevio;
    }
    _bootstrap();
  }

  @override
  void dispose() {
    _username.dispose();
    _displayName.dispose();
    super.dispose();
  }

  /// Iglesias y catálogo: con lo guardado en el teléfono el formulario abre
  /// al instante; lo nuevo llega por detrás.
  Future<void> _bootstrap() async {
    try {
      final results = await Future.wait([
        Locator.churches.list(
          enCache: (c) {
            if (mounted && _churches == null) setState(() => _ponerIglesias(c));
          },
        ),
        Locator.security.catalog(
          enCache: (cat) {
            if (mounted && _catalog == null) setState(() => _ponerCatalogo(cat));
          },
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _ponerIglesias(results[0] as List<Church>);
        _ponerCatalogo(results[1] as PermissionsCatalog);
        _errorCarga = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (_churches == null || _catalog == null) {
        setState(() => _errorCarga = userMessageFor(e));
      } else {
        refrescoFallido(e, avisar: false);
      }
    }
  }

  void _ponerIglesias(List<Church> c) {
    _churches = c;
    final ids = c.map((x) => x.id).toSet();
    // Lo elegido antes solo vale si la iglesia sigue en la lista.
    if (_churchId != null && !ids.contains(_churchId)) _churchId = null;
    if (_churchId == null &&
        widget.inicial == null &&
        _ultimaIglesia != null &&
        ids.contains(_ultimaIglesia)) {
      _churchId = _ultimaIglesia;
    }
  }

  void _ponerCatalogo(PermissionsCatalog cat) {
    final primera = _catalog == null;
    _catalog = cat;
    // Solo la primera vez se elige el rol: después se respeta lo que se tocó.
    if (!primera || widget.inicial != null || cat.templates.isEmpty) return;
    final preferida = cat.templates.firstWhere(
      (t) => t.key == (_ultimaPlantilla ?? 'PASTOR'),
      orElse: () => cat.templates.firstWhere(
        (t) => t.key == 'PASTOR',
        orElse: () => cat.templates.first,
      ),
    );
    _templateKey = preferida.key;
    _churchPerms = preferida.churchPermissions.toSet();
  }

  void _applyTemplate(PermissionTemplate t) {
    setState(() {
      _templateKey = t.key;
      _churchPerms = t.churchPermissions.toSet();
      if (_churchPerms.isNotEmpty) _faltanPermisos = false;
    });
  }

  void _togglePerm(ChurchPermission p) {
    setState(() {
      _templateKey = 'CUSTOM';
      if (_churchPerms.contains(p)) {
        _churchPerms.remove(p);
      } else {
        _churchPerms.add(p);
      }
      if (_churchPerms.isNotEmpty) _faltanPermisos = false;
    });
  }

  /// Valida aquí y se cierra: la lista se encarga de pedir el enlace.
  void _submit() {
    final user = _username.text.trim();
    final name = _displayName.text.trim();
    if (!RegExp(r'^[a-zA-Z0-9_.\-]+$').hasMatch(user) ||
        user.length < 3 ||
        user.length > 50) {
      setState(
        () => _error =
            'Usuario inválido (3–50 caracteres, sin espacios ni acentos).',
      );
      return;
    }
    if (name.length < 2 || name.length > 100) {
      setState(() => _error = 'Nombre visible inválido (2–100 caracteres).');
      return;
    }
    final churchId = _churchId;
    if (churchId == null) {
      setState(() => _error = 'Selecciona la iglesia asignada.');
      return;
    }
    // Un admin sin ningún permiso sobre su iglesia no podría hacer nada, y la
    // API lo rechaza. Se avisa junto a las casillas, que es donde se arregla.
    if (_churchPerms.isEmpty) {
      setState(() {
        _faltanPermisos = true;
        _error = null;
      });
      return;
    }
    _ultimaPlantilla = _templateKey == 'CUSTOM' ? _ultimaPlantilla : _templateKey;
    _ultimaIglesia = churchId;
    Navigator.pop(
      context,
      _BorradorInvitacion(
        username: user,
        displayName: name,
        churchId: churchId,
        churchName: _churches
            ?.where((c) => c.id == churchId)
            .map((c) => c.name)
            .firstOrNull,
        templateKey: _templateKey,
        permisos: {..._churchPerms},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final churches = _churches;
    final cat = _catalog;
    if (churches == null || cat == null) {
      return Scaffold(
        appBar: GemAppBar(title: const Text('Nueva invitación')),
        body: _errorCarga != null
            ? GemListMessage(
                message: _errorCarga!,
                isError: true,
                onRetry: _bootstrap,
              )
            : const Esqueleto(conAvatar: false, filas: 5),
      );
    }
    return Scaffold(
      appBar: GemAppBar(title: const Text('Nueva invitación')),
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
                    Text(
                      'Datos del nuevo administrador',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _username,
                      decoration: const InputDecoration(
                        labelText: 'Usuario',
                        hintText: 'pastor.juan',
                      ),
                      autocorrect: false,
                      maxLength: 50,
                    ),
                    TextField(
                      controller: _displayName,
                      decoration: const InputDecoration(
                        labelText: 'Nombre visible',
                        hintText: 'Pastor Juan Pérez',
                      ),
                      maxLength: 100,
                    ),
                    ...[
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: _churchId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Iglesia asignada',
                        ),
                        items: [
                          for (final c in churches)
                            DropdownMenuItem(
                              value: c.id,
                              child: Text('${c.name} — ${c.city}'),
                            ),
                        ],
                        onChanged: (v) => setState(() => _churchId = v),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'El nuevo admin podrá gestionar la iglesia que '
                        'selecciones. Más adelante puedes asignarle otras.',
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 28),
              if (cat.templates.isNotEmpty) ...[
                GemCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rol que va a tener',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final t in cat.templates)
                            GemPill(
                              label: t.name,
                              selected: _templateKey == t.key,
                              onTap: () => _applyTemplate(t),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        cat.templates
                            .firstWhere(
                              (t) => t.key == _templateKey,
                              orElse: () => cat.templates.first,
                            )
                            .description,
                        style: TextStyle(
                          color: GemPalette.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              GemCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Permisos efectivos sobre la iglesia',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    ...cat.catalog.where((d) => d.group == 'church').map((d) {
                      final perm = churchPermissionFromString(d.key);
                      if (perm == null) return const SizedBox.shrink();
                      return CheckboxListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: GemPalette.emerald,
                        value: _churchPerms.contains(perm),
                        onChanged: (_) => _togglePerm(perm),
                        title: Text(
                          d.label,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          d.description,
                          style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      );
                    }),
                    if (_faltanPermisos) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Marca al menos un permiso. Sin ninguno, el nuevo '
                        'admin no podría hacer nada en su iglesia.',
                        style: TextStyle(
                          color: GemPalette.danger,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                GemErrorBanner(message: _error!),
              ],
              const SizedBox(height: 16),
              GemPrimaryButton(
                label: 'Generar invitación',
                onPressed: _submit,
              ),
              const SizedBox(height: 8),
              Text(
                'El enlace se genera enseguida y se muestra una sola vez.',
                textAlign: TextAlign.center,
                style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
