// Hermanos en el modo administración: las decisiones sacan la fila al
// instante y la devuelven a su lugar si el servidor no las acepta; lo que
// trae un secreto (código, contraseña temporal) espera diciendo qué pasa.
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/core/widgets/fluidez.dart';
import 'package:admin_app/features/members/admin_members_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

void main() {
  final admin = ServidorFalso();

  setUpAll(() => prepararApp(admin: admin));
  setUp(() {
    admin.limpiar();
    Sincronia.I.reiniciar();
  });

  late List<Map<String, dynamic>> hermanos;

  Map<String, dynamic> hermano(String id, String nombre, String estado) => {
        'id': id,
        'displayName': nombre,
        'email': '${nombre.toLowerCase()}@correo.co',
        'phone': null,
        'status': estado,
        'churchId': 'c1',
        'churchName': 'Betania',
        'createdAt': hace(100),
        'lastSeenAt': null,
      };

  void servidor({Duration demora = const Duration(milliseconds: 10)}) {
    hermanos = [
      hermano('h1', 'Ana', 'PENDING'),
      hermano('h2', 'Bruno', 'PENDING'),
      hermano('h3', 'Carla', 'ACTIVE'),
      hermano('h4', 'Dario', 'SUSPENDED'),
    ];
    admin.al('GET', '/admin/members/summary', (_) => {
          'pending': hermanos.where((h) => h['status'] == 'PENDING').length,
          'urgent': 0,
          'reports': 0,
          'active': hermanos.where((h) => h['status'] == 'ACTIVE').length,
        });
    admin.al('GET', '/admin/members', (p) {
      final estado = p.queryParameters['status'];
      return [
        for (final h in hermanos)
          if (estado == null || h['status'] == estado) h,
      ];
    }, demora: demora);
  }

  Finder tab(String texto) => find.widgetWithText(Tab, texto);

  Future<void> irA(WidgetTester t, String pestana) async {
    await t.ensureVisible(tab(pestana));
    await t.tap(tab(pestana));
    await avanzar(t, const Duration(milliseconds: 600));
  }

  group('Solicitudes', () {
    testWidgets('abren desde la memoria la segunda vez', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor(demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await t.pump();
      expect(find.byType(Esqueleto), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Ana'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await t.pump();
      await t.pump();
      expect(find.text('Ana'), findsOneWidget);
      expect(find.byType(Esqueleto), findsNothing);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
      await cerrar(t);
    });

    testWidgets('aprobar saca la fila al instante, baja el contador y no se manda dos veces', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.al('POST', '/admin/members/h1/decision', (_) {
        hermanos = [for (final h in hermanos) h['id'] == 'h1' ? {...h, 'status': 'ACTIVE'} : h];
        return {'id': 'h1', 'status': 'ACTIVE'};
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('2'), findsOneWidget, reason: 'contador de solicitudes');

      await t.tap(find.byTooltip('Aprobar').first);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Ana'), findsNothing, reason: 'sale de la cola sin esperar');
      expect(find.text('1'), findsOneWidget, reason: 'el contador baja enseguida');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Ana'), findsNothing);
      expect(find.text('Bruno'), findsOneWidget);
      expect(admin.de('POST', '/admin/members/h1/decision'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('si el servidor la rechaza, la fila vuelve a su mismo lugar con el motivo', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.falla('POST', '/admin/members/h1/decision',
          mensaje: 'Esa acción no aplica al estado actual del hermano.', demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));

      await t.tap(find.byTooltip('Aprobar').first);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Ana'), findsNothing);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.text('Ana'), findsOneWidget);
      expect(t.getTopLeft(find.text('Ana')).dy, lessThan(t.getTopLeft(find.text('Bruno')).dy),
          reason: 'en el mismo lugar de antes');
      expect(find.text('2'), findsOneWidget, reason: 'el contador vuelve');
      expect(find.text('No se pudo aprobar a Ana. Esa acción no aplica al estado actual del hermano.'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      await cerrar(t);
    });
  });

  group('Denuncias', () {
    testWidgets('suspender pregunta antes', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.al('GET', '/admin/members/reports', (_) => [
            {
              'id': 'r1',
              'targetType': 'MEMBER',
              'targetId': 'h3',
              'reason': 'Acoso',
              'evidence': null,
              'churchName': 'Betania',
              'reporterName': 'Bruno',
              'target': {'authorName': 'Carla'},
            },
          ]);
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Denuncias');
      await t.tap(find.text('Suspender'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('¿Suspender a la persona denunciada?'), findsOneWidget);
      await t.tap(find.text('Cancelar'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Bruno denunció · Acoso · Betania'), findsOneWidget);
      expect(admin.de('POST', '/admin/members/reports/r1/resolve'), isEmpty);
      await cerrar(t);
    });
  });

  group('Hermanos', () {
    testWidgets('la contraseña temporal espera al servidor y se muestra una vez', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.al('POST', '/admin/members/h3/reset-password', (_) => {'temporaryPassword': 'Temp-4821'},
          demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Hermanos');
      expect(find.text('Carla'), findsOneWidget);

      await t.tap(find.byTooltip('Opciones').first);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Contraseña temporal'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Generar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Generando contraseña…'), findsOneWidget);
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Temp-4821'), findsOneWidget);
      expect(find.text('Generando contraseña…'), findsNothing);
      await t.tap(find.text('Listo'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Temp-4821'), findsNothing);
      expect(admin.de('POST', '/admin/members/h3/reset-password'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('suspender se ve enseguida tras confirmarlo', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.al('POST', '/admin/members/h3/decision', (_) => {'id': 'h3', 'status': 'SUSPENDED'},
          demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Hermanos');
      expect(find.textContaining('Suspendido'), findsOneWidget, reason: 'solo Dario');

      await t.tap(find.byTooltip('Opciones').first);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Suspender'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('¿Suspender a Carla?'), findsOneWidget);
      await t.tap(find.text('Suspender').last);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.textContaining('Suspendido'), findsNWidgets(2), reason: 'sin esperar al servidor');
      await avanzar(t, const Duration(seconds: 2));
      expect(find.textContaining('Suspendido'), findsNWidgets(2));
      expect(admin.de('POST', '/admin/members/h3/decision'), hasLength(1));
      await cerrar(t);
    });
  });

  group('Códigos', () {
    late List<Map<String, dynamic>> lista;

    Map<String, dynamic> codigo(String id, String pista) => {
          'id': id,
          'churchId': 'c1',
          'churchName': 'Betania',
          'hint': pista,
          'label': '',
          'maxUses': 30,
          'uses': 2,
          'expiresAt': enDias(5),
          'revokedAt': null,
          'createdAt': hace(),
          'active': true,
        };

    void codigos() {
      lista = [codigo('k1', 'WXYZ')];
      admin.al('GET', '/admin/members/codes', (_) => lista);
      admin.al('GET', '/admin/churches', (_) => [iglesiaJson('c1', 'Betania')]);
    }

    testWidgets('crear espera con "Generando código…" y muestra el código al llegar', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      codigos();
      admin.al('POST', '/admin/members/codes', (_) {
        lista = [codigo('k2', 'JKLM'), ...lista];
        return {
          'id': 'k2',
          'code': 'ABCD-EFGH-JKLM',
          'expiresAt': enDias(14),
          'maxUses': 30,
        };
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Códigos');
      expect(find.text('····-····-·XYZ'), findsOneWidget);

      await t.tap(find.text('Crear código'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Generando código…'), findsOneWidget);
      expect(find.text('Generando…'), findsOneWidget, reason: 'el botón no se puede volver a tocar');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('ABCD-EFGH-JKLM'), findsOneWidget);
      expect(find.text('····-····-·KLM'), findsOneWidget, reason: 'la fila nueva, sin recargar todo');
      expect(admin.de('POST', '/admin/members/codes'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('anular se ve enseguida; si falla, vuelve con el aviso', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      codigos();
      admin.falla('DELETE', '/admin/members/codes/k1',
          status: 404, mensaje: 'Ese código no existe.', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Códigos');

      await t.tap(find.byTooltip('Anular'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Anular'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.textContaining('ya no sirve'), findsOneWidget, reason: 'sin esperar al servidor');
      expect(find.byTooltip('Anular'), findsNothing);

      await avanzar(t, const Duration(milliseconds: 900));
      expect(find.textContaining('ya no sirve'), findsNothing);
      expect(find.byTooltip('Anular'), findsOneWidget);
      expect(find.text('No se pudo anular el código. Ese código no existe.'), findsOneWidget);
      await cerrar(t);
    });
  });

  group('Confidenciales', () {
    testWidgets('ocultar se ve enseguida y se confirma', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.al('GET', '/admin/members/confidential', (_) => [
            {
              'id': 'p1',
              'kind': 'PRAYER',
              'body': 'Oren por mi familia',
              'visibility': 'PASTORS',
              'createdAt': hace(),
              'hiddenAt': null,
              'churchName': 'Betania',
              'authorName': 'Ana',
            },
          ]);
      admin.al('POST', '/admin/members/posts/p1/hidden', (_) => null,
          status: 204, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Confidenciales');
      expect(find.text('Oren por mi familia'), findsOneWidget);

      await t.tap(find.text('Ocultar'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Oculta'), findsOneWidget);
      expect(find.text('Volver a mostrar'), findsOneWidget);
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Oculta'), findsOneWidget);
      expect(admin.de('POST', '/admin/members/posts/p1/hidden'), hasLength(1));
      await cerrar(t);
    });
  });
}
