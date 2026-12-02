import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/local_auth_service.dart';
import '../../core/state/locator.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import '../security/approval_sheet.dart' show confirmarIdentidad;

/// Elección de cómo proteger la app. Es OPCIONAL y se pregunta UNA sola vez:
/// la decisión queda guardada y en los siguientes ingresos se respeta.
/// Se puede cambiar después desde Seguridad.
class SetupLockScreen extends StatefulWidget {
  const SetupLockScreen({super.key});

  @override
  State<SetupLockScreen> createState() => _SetupLockScreenState();
}

class _SetupLockScreenState extends State<SetupLockScreen> {
  final _pinCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _bioAvailable = false;
  bool _showPinForm = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Locator.localAuth.biometricsAvailable().then((b) {
      if (mounted) setState(() => _bioAvailable = b);
    });
  }

  @override
  void dispose() {
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  /// Si ya hay un bloqueo puesto, cambiarlo o quitarlo exige primero el
  /// factor actual (el PIN, con su límite de intentos, o la huella). Antes
  /// cualquiera con el teléfono desbloqueado unos segundos podía quitar la
  /// protección o poner su propio PIN, y de paso anular la confirmación que
  /// piden las aprobaciones de ingresos. La primera configuración tras
  /// iniciar sesión (sin bloqueo todavía) no pide nada.
  Future<bool> _confirmarFactorActual() async {
    if (await Locator.localAuth.lockMode() == LockMode.none) return true;
    if (!mounted) return false;
    final ok = await confirmarIdentidad(
      context,
      'Confirma que eres tú para cambiar la protección de la app',
    );
    if (!ok && mounted) {
      setState(
        () => _error =
            'No se confirmó tu identidad. La protección de la app no cambió.',
      );
    }
    return ok;
  }

  /// Opción 1: huella. Pedimos una confirmación real antes de activarla, para
  /// no dejar al usuario con un bloqueo que su teléfono no puede satisfacer.
  Future<void> _useBiometrics() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // Primero el factor de ahora (de PIN a huella también pide el PIN).
      if (!await _confirmarFactorActual()) return;
      final ok = await Locator.localAuth.authenticate(
        reason: 'Confirma tu huella para activarla en AIENC',
      );
      if (!ok) {
        setState(() => _error =
            'No se pudo verificar la huella. Puedes intentarlo de nuevo o continuar sin protección.');
        return;
      }
      // Al elegir huella el PIN deja de existir: las cookies se pasan de la
      // llave del PIN a la del teléfono ANTES de borrarlo, para no perder la
      // sesión.
      await Locator.authState.cambiarProteccion(LockMode.bio);
      if (!mounted) return;
      context.go('/');
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo activar la huella.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Opción 2: PIN de 6 dígitos (para teléfonos sin huella o si se prefiere).
  Future<void> _savePin() async {
    if (_saving) return;
    final pin = _pinCtrl.text;
    if (pin.length != 6) {
      setState(() => _error = 'El PIN debe tener exactamente 6 dígitos.');
      return;
    }
    if (pin != _confirmCtrl.text) {
      setState(() => _error = 'Los PIN no coinciden.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!await _confirmarFactorActual()) return;
      // Cifra en reposo las cookies ya guardadas con la llave derivada del PIN
      // (y de la llave del teléfono), sin perder la sesión activa.
      await Locator.authState.cambiarProteccion(LockMode.pin, pin: pin);
      if (!mounted) return;
      context.go('/');
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo guardar el PIN.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Opción 3: sin protección. Se recuerda para no volver a preguntar.
  Future<void> _skip() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!await _confirmarFactorActual()) return;
      // Igual que con la huella: si venía de PIN, las cookies pasan a la
      // llave del teléfono antes de borrarlo para no perder la sesión.
      await Locator.authState.cambiarProteccion(LockMode.none);
      if (!mounted) return;
      context.go('/');
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo cambiar la protección.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GemAppBar(title: const Text('Proteger la app')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GemCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '¿Cómo quieres entrar a la app?',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Esto es opcional y solo se pregunta una vez. Puedes '
                      'cambiarlo después desde Seguridad. Pase lo que pase, '
                      'todo lo que hagas queda registrado en la auditoría.',
                      style:
                          TextStyle(color: GemPalette.textMuted, height: 1.5),
                    ),
                    const SizedBox(height: 18),

                    if (_bioAvailable) ...[
                      GemPrimaryButton(
                        label: 'Entrar con mi huella',
                        loading: _saving,
                        onPressed: _useBiometrics,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Recomendado: usa la huella o el rostro que ya tienes '
                        'configurado en el teléfono.',
                        style: TextStyle(
                            color: GemPalette.textMuted, fontSize: 12),
                      ),
                      const SizedBox(height: 16),
                    ] else ...[
                      Text(
                        'Este teléfono no tiene huella o rostro configurado. '
                        'Puedes usar un PIN o entrar sin protección.',
                        style: TextStyle(
                            color: GemPalette.textMuted, fontSize: 12),
                      ),
                      const SizedBox(height: 16),
                    ],

                    if (!_showPinForm)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.pin_outlined, size: 18),
                        label: const Text('Prefiero un PIN de 6 dígitos'),
                        onPressed: _saving
                            ? null
                            : () => setState(() => _showPinForm = true),
                      ),

                    if (_showPinForm) ...[
                      TextField(
                        controller: _pinCtrl,
                        decoration: const InputDecoration(
                          labelText: 'PIN (6 dígitos)',
                        ),
                        keyboardType: TextInputType.number,
                        obscureText: true,
                        maxLength: 6,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                      ),
                      TextField(
                        controller: _confirmCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Confirmar PIN',
                        ),
                        keyboardType: TextInputType.number,
                        obscureText: true,
                        maxLength: 6,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                      ),
                      const SizedBox(height: 10),
                      GemPrimaryButton(
                        label: 'Guardar PIN',
                        loading: _saving,
                        onPressed: _savePin,
                      ),
                    ],

                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      GemErrorBanner(message: _error!),
                    ],

                    const SizedBox(height: 18),
                    TextButton(
                      onPressed: _saving ? null : _skip,
                      child: const Text('Entrar sin protección'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
