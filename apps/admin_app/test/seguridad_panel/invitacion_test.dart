// S69: los enlaces de invitación. El https verificado (App Links) es el
// camino bueno; el token que llega por aiencadmin:// se trata como no
// confiable: se muestra quién invita y se pide confirmar, nunca se acepta solo.
import 'dart:io';

import 'package:admin_app/core/security/enlaces.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/features/auth/invite_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../soporte/arnes.dart';

const _token = 'Qk3xV9_aZ-8mN2pL5tR7wY0cE4hJ6sU1oI3bF8dG2kA';

void main() {
  group('enlaces que abren la app', () {
    const sitio = 'https://aienc.org';

    test('https del sitio con /admin/invite/<token>', () {
      final d = destinoDeEnlace(
        Uri.parse('https://aienc.org/admin/invite/$_token'),
        sitioWeb: sitio,
      );
      expect(d, isA<AbrirInvitacion>());
      expect((d as AbrirInvitacion).token, _token);
    });

    test('esquema propio aiencadmin://invite?token=', () {
      final d = destinoDeEnlace(
        Uri.parse('aiencadmin://invite?token=$_token'),
        sitioWeb: sitio,
      );
      expect((d as AbrirInvitacion).token, _token);
      expect(
        destinoDeEnlace(Uri.parse('aiencadmin://open'), sitioWeb: sitio),
        isA<AbrirApp>(),
      );
    });

    test('otro dominio, otra ruta o un token con forma rara se descartan', () {
      expect(
        destinoDeEnlace(
          Uri.parse('https://aienc.org.evil.com/admin/invite/$_token'),
          sitioWeb: sitio,
        ),
        isNull,
      );
      expect(
        destinoDeEnlace(
          Uri.parse('https://evil.com/admin/invite/$_token'),
          sitioWeb: sitio,
        ),
        isNull,
      );
      expect(
        destinoDeEnlace(
          Uri.parse('http://aienc.org/admin/invite/$_token'),
          sitioWeb: sitio,
        ),
        isNull,
      );
      expect(
        destinoDeEnlace(
          Uri.parse('https://aienc.org/admin/otra/$_token'),
          sitioWeb: sitio,
        ),
        isNull,
      );
      expect(
        destinoDeEnlace(
          Uri.parse('https://aienc.org/admin/invite/abc%3Cscript%3Exyz123456'),
          sitioWeb: sitio,
        ),
        isNull,
      );
      // Esquema propio con un token raro: solo abre la app, sin token.
      expect(
        destinoDeEnlace(
          Uri.parse('aiencadmin://invite?token=a%20b'),
          sitioWeb: sitio,
        ),
        isA<AbrirApp>(),
      );
      expect(
        destinoDeEnlace(
          Uri.parse('intent://invite?token=$_token'),
          sitioWeb: sitio,
        ),
        isNull,
      );
    });
  });

  group('configuración de la app', () {
    test(
      'Android: App Link verificado para https://aienc.org/admin/invite/ y Flutter no empuja rutas solo',
      () {
        final m = File(
          'android/app/src/main/AndroidManifest.xml',
        ).readAsStringSync();
        final filtro = RegExp(
          r'<intent-filter android:autoVerify="true">([\s\S]*?)</intent-filter>',
        ).firstMatch(m);
        expect(filtro, isNotNull);
        expect(filtro!.group(1), contains('android:scheme="https"'));
        expect(filtro.group(1), contains('android:host="aienc.org"'));
        expect(
          filtro.group(1),
          contains('android:pathPrefix="/admin/invite/"'),
        );
        expect(m, contains('android:name="flutter_deeplinking_enabled"'));
        expect(m, contains('android:value="false"'));
      },
    );

    test(
      'iPhone: Flutter no empuja los enlaces al router (los maneja app_links)',
      () {
        final p = File('ios/Runner/Info.plist').readAsStringSync();
        expect(
          RegExp(
            r'<key>FlutterDeepLinkingEnabled</key>\s*<false/>',
          ).hasMatch(p),
          isTrue,
        );
      },
    );
  });

  group('pantalla de invitación', () {
    final admin = ServidorFalso();
    setUpAll(() => prepararApp(admin: admin));
    setUp(() {
      admin.limpiar();
      Sincronia.I.reiniciar();
      admin.al(
        'GET',
        '/admin/auth/invitations/preview',
        (_) => {
          'valid': true,
          'status': 'PENDING',
          'username': 'nuevo.admin',
          'displayName': 'Nuevo Administrador',
          'targetRole': 'ADMIN',
          'churchName': 'Iglesia Central',
          'expiresAt': '2026-12-04T15:00:00.000Z',
          'invitedByName': 'Obed Gutierrez',
        },
      );
    });

    Widget app(Widget pantalla) => envolverConRutas(
      pantalla,
      rutas: [
        GoRoute(
          path: '/welcome',
          builder: (_, _) => const Scaffold(body: Text('Bienvenida')),
        ),
        GoRoute(
          path: '/login',
          builder: (_, _) => const Scaffold(body: Text('Iniciar sesión')),
        ),
      ],
    );

    testWidgets(
      'desde un enlace: muestra quién invita y pide confirmar antes de la contraseña; no acepta sola',
      (t) async {
        await t.pumpWidget(app(const InviteScreen(initialToken: _token)));
        await avanzar(t, const Duration(milliseconds: 300));
        expect(find.text('Te invita'), findsOneWidget);
        expect(find.text('Obed Gutierrez'), findsOneWidget);
        expect(find.text('nuevo.admin'), findsOneWidget);
        expect(find.text('Sí, es mi invitación'), findsOneWidget);
        expect(
          find.widgetWithText(TextField, 'Nueva contraseña'),
          findsNothing,
        );
        expect(admin.de('POST', '/admin/auth/invitations/accept'), isEmpty);

        await t.ensureVisible(find.text('Sí, es mi invitación'));
        await t.tap(find.text('Sí, es mi invitación'));
        await t.pump();
        expect(
          find.widgetWithText(TextField, 'Nueva contraseña'),
          findsOneWidget,
        );
        expect(
          admin.de('POST', '/admin/auth/invitations/accept'),
          isEmpty,
          reason: 'aceptar sigue siendo a mano',
        );
      },
    );

    testWidgets('"No es mía" sale sin tocar la invitación', (t) async {
      await t.pumpWidget(app(const InviteScreen(initialToken: _token)));
      await avanzar(t, const Duration(milliseconds: 300));
      await t.ensureVisible(find.text('No es mía, salir'));
      await t.tap(find.text('No es mía, salir'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Bienvenida'), findsOneWidget);
      expect(admin.de('POST', '/admin/auth/invitations/accept'), isEmpty);
    });

    testWidgets(
      'pegada a mano por la persona: no hace falta la confirmación extra',
      (t) async {
        await t.pumpWidget(app(const InviteScreen()));
        await t.pump();
        await t.enterText(
          find.byType(TextField).first,
          'https://aienc.org/admin/invite/$_token',
        );
        await t.tap(find.text('Verificar invitación'));
        await avanzar(t, const Duration(milliseconds: 300));
        expect(find.text('Sí, es mi invitación'), findsNothing);
        expect(
          find.widgetWithText(TextField, 'Nueva contraseña'),
          findsOneWidget,
        );
      },
    );
  });
}
