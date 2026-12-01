import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../bloqueo_hermanos.dart';
import '../member_api.dart';
import '../member_models.dart';
import '../member_session.dart';
import '../member_widgets.dart';

/// Fondo con el resplandor de la marca, común a las pantallas de entrada.
class _FondoEntrada extends StatelessWidget {
  const _FondoEntrada({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: GemPalette.current.welcomeGlow,
          ),
        ),
        child: SafeArea(child: child),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        gradient: GemPalette.primaryGradient,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: GemPalette.sapphire.withValues(alpha: 0.35),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: const Text(
        'A',
        style: TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800),
      ),
    );
  }
}

/// Regla de la contraseña nueva, la misma en el registro, el cambio
/// obligatorio y el cambio desde Cuenta (acepta tildes y la ñ).
String? problemaDeClave(String c) {
  if (c.length < 10 || !RegExp(r'\d').hasMatch(c) || !RegExp(r'[a-zA-ZáéíóúñÁÉÍÓÚÑüÜ]').hasMatch(c)) {
    return 'La contraseña debe tener al menos 10 caracteres, con letras y números.';
  }
  return null;
}

/// Progreso dentro de un botón mientras se espera al servidor.
class _ProgresoBoton extends StatelessWidget {
  const _ProgresoBoton();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4));
}

/* ───────────────────────── Elegir modo ───────────────────────── */

class ModeSelectScreen extends StatelessWidget {
  const ModeSelectScreen({super.key});

  Future<void> _elegir(AppMode m) async {
    await Locator.modo.set(m);
    if (m == AppMode.member) {
      await Locator.member.bootstrap();
    } else {
      await Locator.authState.bootstrap();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _FondoEntrada(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
        children: [
          const Center(child: _Logo()),
          const SizedBox(height: 22),
          Text(
            'AIENC',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
          ),
          const SizedBox(height: 6),
          Text(
            'Iglesia Asociación de Iglesias Evangélicas\ndel Norte de Colombia',
            textAlign: TextAlign.center,
            style: TextStyle(color: GemPalette.textMuted, height: 1.4),
          ),
          const SizedBox(height: 40),
          _OpcionModo(
            icon: Icons.people_alt_rounded,
            titulo: 'Soy hermano',
            texto: 'El muro de la asociación, motivos de oración, el directorio de hermanos, anuncios y eventos.',
            principal: true,
            onTap: () => _elegir(AppMode.member),
          ),
          const SizedBox(height: 14),
          _OpcionModo(
            icon: Icons.admin_panel_settings_rounded,
            titulo: 'Administración',
            texto: 'Para pastores y encargados autorizados. La entrada exige aprobación del dispositivo.',
            onTap: () => _elegir(AppMode.admin),
          ),
        ],
      ),
    );
  }
}

class _OpcionModo extends StatelessWidget {
  const _OpcionModo({
    required this.icon,
    required this.titulo,
    required this.texto,
    required this.onTap,
    this.principal = false,
  });

  final IconData icon;
  final String titulo;
  final String texto;
  final VoidCallback onTap;
  final bool principal;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: principal ? null : GemPalette.surface,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            gradient: principal ? GemPalette.primaryGradient : null,
            borderRadius: BorderRadius.circular(22),
            border: principal ? null : Border.all(color: GemPalette.borderSoft),
          ),
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(icon, size: 34, color: principal ? Colors.white : GemPalette.sapphire),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titulo,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: principal ? Colors.white : GemPalette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      texto,
                      style: TextStyle(
                        height: 1.4,
                        color: principal ? Colors.white.withValues(alpha: 0.88) : GemPalette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: principal ? Colors.white : GemPalette.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/* ───────────────────────── Entrar ───────────────────────── */

class MemberLoginScreen extends StatefulWidget {
  const MemberLoginScreen({super.key});

  @override
  State<MemberLoginScreen> createState() => _MemberLoginScreenState();
}

class _MemberLoginScreenState extends State<MemberLoginScreen> {
  final _correo = TextEditingController();
  final _clave = TextEditingController();
  bool _cargando = false;
  bool _ver = false;
  String? _error;

  @override
  void dispose() {
    _correo.dispose();
    _clave.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    if (_correo.text.trim().isEmpty || _clave.text.isEmpty) {
      setState(() => _error = 'Escribe tu correo y tu contraseña.');
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      // Entrar necesita la respuesta del servidor: el botón muestra el
      // progreso y la esquina también.
      await Sincronia.I.seguir(Locator.member.login(_correo.text, _clave.text), silencioso: true);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _FondoEntrada(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => Locator.modo.set(null),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('Cambiar modo'),
            ),
          ),
          const SizedBox(height: 18),
          const Center(child: _Logo()),
          const SizedBox(height: 18),
          Text(
            'Bienvenido, hermano',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
          ),
          const SizedBox(height: 6),
          Text(
            'Entra con el correo con que te registraste.',
            textAlign: TextAlign.center,
            style: TextStyle(color: GemPalette.textMuted),
          ),
          const SizedBox(height: 28),
          TextField(
            controller: _correo,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Correo', prefixIcon: Icon(Icons.mail_outline_rounded)),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _clave,
            obscureText: !_ver,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _entrar(),
            decoration: InputDecoration(
              labelText: 'Contraseña',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                tooltip: _ver ? 'Ocultar' : 'Mostrar',
                icon: Icon(_ver ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                onPressed: () => setState(() => _ver = !_ver),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!, style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _cargando ? null : _entrar,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _cargando
                ? const _ProgresoBoton()
                : const Text('Entrar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('¿Olvidaste la contraseña?'),
                content: const Text(
                  'Pídele al pastor o a un encargado de tu iglesia una contraseña temporal. '
                  'Al entrar con ella, la app te pedirá crear una nueva.',
                ),
                actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
              ),
            ),
            child: const Text('Olvidé mi contraseña'),
          ),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: () => context.push('/m/registro'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            child: const Text('Soy nuevo: crear mi cuenta'),
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Registro ───────────────────────── */

class MemberRegisterScreen extends StatefulWidget {
  const MemberRegisterScreen({super.key});

  @override
  State<MemberRegisterScreen> createState() => _MemberRegisterScreenState();
}

class _MemberRegisterScreenState extends State<MemberRegisterScreen> {
  final _nombre = TextEditingController();
  final _correo = TextEditingController();
  final _telefono = TextEditingController();
  final _clave = TextEditingController();
  final _codigo = TextEditingController();

  bool _conCodigo = true;
  String? _iglesiaCodigo;
  bool _revisandoCodigo = false;

  /// Se pidió revisar (al salir del campo o con Enter) mientras otra
  /// revisión seguía en curso.
  bool _revisarOtraVez = false;
  String? _codigoRevisado;
  List<IglesiaBreve>? _iglesias;
  bool _errorIglesias = false;
  String? _iglesiaId;
  bool _adulto = false;
  bool _acepta = false;
  bool _cargando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargarIglesias();
  }

  Future<void> _cargarIglesias() async {
    if (mounted && _errorIglesias) setState(() => _errorIglesias = false);
    try {
      final l = await Locator.m.churches();
      if (mounted) setState(() => _iglesias = l);
    } catch (_) {
      if (mounted) setState(() => _errorIglesias = true);
    }
  }

  @override
  void dispose() {
    for (final c in [_nombre, _correo, _telefono, _clave, _codigo]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Revisa el código al salir del campo. Solo el servidor sabe si sirve:
  /// mientras responde, un círculo pequeño en el campo; al validar, un
  /// chulito y el nombre de la iglesia.
  ///
  /// La respuesta solo se muestra si el campo sigue diciendo lo mismo que se
  /// revisó: si la persona lo cambió mientras tanto, el chulito y la iglesia
  /// serían de otro código. Si además salió del campo durante la revisión,
  /// el código nuevo se revisa al terminar.
  Future<void> _revisarCodigo() async {
    final codigo = _codigo.text.trim();
    if (_revisandoCodigo) {
      _revisarOtraVez = true;
      return;
    }
    if (codigo.isEmpty || codigo == _codigoRevisado) return;
    setState(() => _revisandoCodigo = true);
    try {
      final r = await Locator.m.checkCode(codigo);
      if (!mounted || _codigo.text.trim() != codigo) return;
      setState(() {
        _codigoRevisado = codigo;
        _iglesiaCodigo = r.churchName;
        _error = null;
      });
    } catch (e) {
      if (!mounted || _codigo.text.trim() != codigo) return;
      setState(() {
        _codigoRevisado = null;
        _iglesiaCodigo = null;
        _error = mensajeDe(e);
      });
    } finally {
      if (mounted) {
        setState(() => _revisandoCodigo = false);
        final otra = _revisarOtraVez && _codigo.text.trim() != codigo;
        _revisarOtraVez = false;
        if (otra) unawaited(_revisarCodigo());
      }
    }
  }

  String? _validar() {
    if (_nombre.text.trim().length < 2) return 'Escribe tu nombre completo.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_correo.text.trim())) {
      return 'El correo no es válido.';
    }
    final clave = problemaDeClave(_clave.text);
    if (clave != null) return clave;
    if (_conCodigo && _codigo.text.trim().isEmpty) return 'Escribe el código que te dio tu pastor.';
    if (!_conCodigo && _iglesiaId == null) return 'Elige tu iglesia.';
    if (!_adulto) return 'Por ahora la app es solo para mayores de edad.';
    if (!_acepta) return 'Debes aceptar los términos y la política de datos.';
    return null;
  }

  Future<void> _crear() async {
    final problema = _validar();
    if (problema != null) {
      setState(() => _error = problema);
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      await Sincronia.I.seguir(
        Locator.member.register(
          displayName: _nombre.text,
          email: _correo.text,
          password: _clave.text,
          phone: _telefono.text,
          code: _conCodigo ? _codigo.text : null,
          churchId: _conCodigo ? null : _iglesiaId,
        ),
        silencioso: true,
      );
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Crear mi cuenta')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            'La red es solo para hermanos de las iglesias de la AIENC. Si tu pastor te dio un código, entras de una vez; si no, tu iglesia aprobará la solicitud.',
            style: TextStyle(color: GemPalette.textMuted, height: 1.45),
          ),
          const SizedBox(height: 18),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Tengo un código'), icon: Icon(Icons.qr_code_2_rounded)),
              ButtonSegment(value: false, label: Text('Elegir iglesia'), icon: Icon(Icons.church_rounded)),
            ],
            selected: {_conCodigo},
            onSelectionChanged: (s) => setState(() {
              _conCodigo = s.first;
              _error = null;
            }),
          ),
          const SizedBox(height: 16),
          if (_conCodigo) ...[
            Focus(
              onFocusChange: (f) {
                if (!f) _revisarCodigo();
              },
              child: TextField(
                controller: _codigo,
                textCapitalization: TextCapitalization.characters,
                onChanged: (v) {
                  if (_iglesiaCodigo != null && v.trim() != _codigoRevisado) {
                    setState(() {
                      _iglesiaCodigo = null;
                      _codigoRevisado = null;
                    });
                  }
                },
                onSubmitted: (_) => _revisarCodigo(),
                decoration: InputDecoration(
                  labelText: 'Código de tu iglesia',
                  hintText: 'XXXX-XXXX-XXXX',
                  prefixIcon: const Icon(Icons.key_rounded),
                  suffixIcon: _revisandoCodigo
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : _iglesiaCodigo != null
                          ? Icon(Icons.check_circle_rounded, color: GemPalette.emerald, semanticLabel: 'Código válido')
                          : null,
                  helperText: _iglesiaCodigo == null ? null : 'Código de $_iglesiaCodigo',
                  helperStyle: TextStyle(color: GemPalette.emerald, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ] else ...[
            DropdownButtonFormField<String>(
              initialValue: _iglesiaId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Tu iglesia',
                prefixIcon: const Icon(Icons.church_rounded),
                helperText: _iglesias == null && !_errorIglesias ? 'Cargando las iglesias' : null,
                suffixIcon: _iglesias == null && !_errorIglesias
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : null,
              ),
              items: [
                for (final i in _iglesias ?? const <IglesiaBreve>[])
                  DropdownMenuItem(value: i.id, child: Text('${i.name} · ${i.city}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _iglesiaId = v),
            ),
            if (_errorIglesias)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'No pudimos traer la lista de iglesias.',
                      style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(onPressed: _cargarIglesias, child: const Text('Reintentar')),
                ],
              ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _nombre,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nombre completo', prefixIcon: Icon(Icons.person_outline_rounded)),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _correo,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Correo', prefixIcon: Icon(Icons.mail_outline_rounded)),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _telefono,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Celular (opcional)',
              prefixIcon: Icon(Icons.phone_outlined),
              helperText: 'Tú decides después quién lo ve.',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _clave,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Contraseña',
              prefixIcon: Icon(Icons.lock_outline_rounded),
              helperText: 'Al menos 10 caracteres, con letras y números.',
            ),
          ),
          const SizedBox(height: 10),
          CheckboxListTile(
            value: _adulto,
            onChanged: (v) => setState(() => _adulto = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Soy mayor de edad'),
          ),
          CheckboxListTile(
            value: _acepta,
            onChanged: (v) => setState(() => _acepta = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Acepto los términos y la política de tratamiento de datos'),
            subtitle: GestureDetector(
              onTap: () => BloqueoHermanos.I.sinBloquear(
                () => launchUrl(
                  Uri.parse('${AppConfig.webBaseUrl}/politica-de-datos'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              child: Text(
                'Leer la política',
                style: TextStyle(color: GemPalette.sapphire, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _cargando ? null : _crear,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _cargando
                ? const _ProgresoBoton()
                : const Text('Crear mi cuenta', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── Esperando aprobación ───────────────────────── */

class MemberPendingScreen extends StatefulWidget {
  const MemberPendingScreen({super.key});

  @override
  State<MemberPendingScreen> createState() => _MemberPendingScreenState();
}

class _MemberPendingScreenState extends State<MemberPendingScreen> {
  bool _revisando = false;

  Future<void> _revisar() async {
    if (_revisando) return;
    setState(() => _revisando = true);
    try {
      await Sincronia.I.seguir(Locator.member.refresh(), silencioso: true);
      if (mounted && Locator.member.phase == MemberPhase.pending) {
        avisar(context, 'Tu iglesia todavía no aprueba la solicitud.');
      }
    } catch (e) {
      if (mounted) avisar(context, mensajeDe(e));
    } finally {
      if (mounted) setState(() => _revisando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final yo = Locator.member.yo;
    return _FondoEntrada(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.hourglass_top_rounded, size: 64, color: GemPalette.topazText),
            const SizedBox(height: 18),
            Text(
              'Tu solicitud está en camino',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: GemPalette.textPrimary),
            ),
            const SizedBox(height: 10),
            Text(
              'Un encargado de ${yo?.churchName.isNotEmpty == true ? yo!.churchName : 'tu iglesia'} '
              'tiene que aprobarla. Te avisaremos apenas lo haga; si tarda, habla con tu pastor.',
              textAlign: TextAlign.center,
              style: TextStyle(color: GemPalette.textMuted, height: 1.5),
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _revisando ? null : _revisar,
              icon: _revisando
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh_rounded),
              label: Text(_revisando ? 'Revisando' : 'Ya me aprobaron'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Locator.member.logout(),
              child: const Text('Cerrar sesión'),
            ),
          ],
        ),
      ),
    );
  }
}

/* ───────────────────────── Cambio obligatorio de contraseña ───────────────────────── */

class ForcePasswordScreen extends StatefulWidget {
  const ForcePasswordScreen({super.key});

  @override
  State<ForcePasswordScreen> createState() => _ForcePasswordScreenState();
}

class _ForcePasswordScreenState extends State<ForcePasswordScreen> {
  final _actual = TextEditingController();
  final _nueva = TextEditingController();
  final _otra = TextEditingController();
  bool _cargando = false;
  String? _error;

  @override
  void dispose() {
    _actual.dispose();
    _nueva.dispose();
    _otra.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_cargando) return;
    final n = _nueva.text;
    final problema = problemaDeClave(n);
    if (problema != null) {
      setState(() => _error = problema);
      return;
    }
    if (n != _otra.text) {
      setState(() => _error = 'Las contraseñas no coinciden.');
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      await Sincronia.I.seguir(Locator.member.changePassword(_actual.text, n), silencioso: true);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDe(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Crea tu contraseña'), automaticallyImplyLeading: false),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Entraste con una contraseña temporal. Crea una nueva que solo tú sepas.',
            style: TextStyle(color: GemPalette.textMuted, height: 1.45),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _actual,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Contraseña temporal'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _nueva,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Nueva contraseña',
              helperText: 'Al menos 10 caracteres, con letras y números.',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _otra,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Repite la nueva contraseña'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: GemPalette.danger, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _cargando ? null : _guardar,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            child: _cargando ? const _ProgresoBoton() : const Text('Guardar'),
          ),
          TextButton(onPressed: () => Locator.member.logout(), child: const Text('Cerrar sesión')),
        ],
      ),
    );
  }
}
