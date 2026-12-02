// S04: el bloqueo con huella (o PIN) no se puede saltar arrancando sin red y
// tocando "Reintentar" en la pantalla de contraseña.
import 'package:admin_app/core/security/llave_dispositivo.dart';
import 'package:admin_app/core/services/local_auth_service.dart';
import 'package:admin_app/core/state/auth_state.dart';
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/features/auth/reauth_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../soporte/arnes.dart';
import 'apoyo.dart';

void main() {
  final admin = ServidorFalso();
  setUpAll(() => prepararApp(admin: admin));

  late AuthFalsa auth;
  late LocalAuthService local;
  late AuthState estado;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    admin.limpiar();
    Sincronia.I.reiniciar();
    auth = AuthFalsa();
    local = LocalAuthService(
      derivarPin: derivarRapido,
      llave: LlaveDispositivo(almacen: AlmacenEnMemoria()),
    );
    estado = AuthState(auth: auth, localAuth: local);
  });

  Future<void> conHuella() async {
    await local.setLockMode(LockMode.bio);
    await local.setLastUser('pastor');
  }

  group('modo huella', () {
    test(
      'arrancar sin red deja la app bloqueada (no en la pantalla de contraseña ni en el panel)',
      () async {
        await conHuella();
        auth.sinRed = true;
        await estado.bootstrap();
        expect(estado.phase, AuthPhase.locked);
        expect(estado.account, isNull);
      },
    );

    test(
      'el ataque: sin red, luego red y "Reintentar" ya no abre el panel sin huella',
      () async {
        await conHuella();
        auth.sinRed = true;
        await estado.bootstrap();
        // La otra puerta que tenía: "Entrar con mi contraseña" desde el bloqueo.
        estado.usePasswordInstead();
        expect(estado.phase, AuthPhase.needsPassword);

        auth.sinRed = false;
        final r = await estado.recheckSession();
        expect(r, RecheckOutcome.lockRequired);
        expect(
          estado.phase,
          AuthPhase.locked,
          reason: 'la sesión sigue viva, pero falta la huella',
        );
        expect(estado.phase, isNot(AuthPhase.authenticated));
      },
    );

    test(
      'desde "Entrar con mi contraseña" (huella no disponible), reintentar vuelve al bloqueo',
      () async {
        await conHuella();
        await estado.bootstrap();
        expect(estado.phase, AuthPhase.locked);
        estado.usePasswordInstead();
        final r = await estado.recheckSession();
        expect(r, RecheckOutcome.lockRequired);
        expect(estado.phase, AuthPhase.locked);
      },
    );

    test(
      'con la huella pasada y sin red sigue bloqueada; con red entra',
      () async {
        await conHuella();
        auth.sinRed = true;
        await estado.bootstrap();
        // La pantalla de bloqueo ya comprobó la huella y llama a unlock().
        expect(await estado.unlock(), UnlockOutcome.networkError);
        expect(estado.phase, AuthPhase.locked);

        auth.sinRed = false;
        expect(await estado.unlock(), UnlockOutcome.authenticated);
        expect(estado.phase, AuthPhase.authenticated);
        expect(estado.account?.username, 'pastor');
      },
    );

    test('con red, arrancar pide la huella como siempre', () async {
      await conHuella();
      await estado.bootstrap();
      expect(estado.phase, AuthPhase.locked);
      expect(estado.account, isNotNull);
    });
  });

  group('modo PIN', () {
    test('reintentar desde la contraseña pasa por el PIN', () async {
      await local.setLastUser('pastor');
      await estado.cambiarProteccion(LockMode.pin, pin: '482915');
      await estado.bootstrap();
      expect(estado.phase, AuthPhase.locked);
      expect(await local.verifyPin('482915'), isTrue);
      expect(await estado.unlock(pin: '482915'), UnlockOutcome.authenticated);

      // La sesión venció a mitad del uso (o tocaba la contraseña).
      await estado.sessionExpired();
      expect(estado.phase, AuthPhase.needsPassword);
      final r = await estado.recheckSession();
      expect(r, RecheckOutcome.lockRequired);
      expect(estado.phase, AuthPhase.locked);
    });
  });

  test(
    'sin bloqueo configurado, reintentar entra directo (no hay factor que saltar)',
    () async {
      await local.setLockMode(LockMode.none);
      final r = await estado.recheckSession();
      expect(r, RecheckOutcome.authenticated);
      expect(estado.phase, AuthPhase.authenticated);
    },
  );

  group('pantalla de contraseña', () {
    testWidgets(
      'con huella, el botón dice que la pide y al reintentar se pasa al bloqueo',
      (t) async {
        final p = await SharedPreferences.getInstance();
        await p.setString('local_lock_mode', 'bio');
        await p.setString('local_last_user', 'pastor');
        addTearDown(() async {
          await p.remove('local_lock_mode');
          await p.remove('local_last_user');
        });
        await entrarComoAdmin();
        await Locator.authState.sessionExpired();
        expect(Locator.authState.phase, AuthPhase.needsPassword);
        admin.al(
          'GET',
          '/admin/auth/session',
          (_) => {'status': 'ACTIVE', 'account': cuentaApi()},
        );

        await t.pumpWidget(envolverConRutas(const ReauthScreen()));
        await avanzar(t, const Duration(milliseconds: 200));
        expect(find.text('Reintentar con mi huella'), findsOneWidget);
        expect(find.text('Reintentar sin contraseña'), findsNothing);

        await t.tap(find.text('Reintentar con mi huella'));
        await avanzar(t, const Duration(milliseconds: 300));
        expect(Locator.authState.phase, AuthPhase.locked);
        await dejarTerminar(t);
      },
    );
  });
}
