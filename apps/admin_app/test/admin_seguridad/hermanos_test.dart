// Hermanos en el modo administración: las decisiones sacan la fila al
// instante y la devuelven a su lugar si el servidor no las acepta; lo que
// trae un secreto (invitación, contraseña temporal) espera diciendo qué pasa.
// Las pestañas siguen la etapa del área que abrió la Junta.
import 'package:admin_app/core/sync/sincronia.dart';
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

  /// La etapa del área como la da GET /admin/members/area.
  Map<String, dynamic> areaPanel(int etapa) => {
        'etapa': etapa,
        'nota': etapa > 1 ? 'Acta 12 de la Junta' : '',
        'cambiadaEn': etapa > 1 ? hace(60) : null,
        'funciones': areaEnEtapa(etapa)['funciones'],
        'etapas': [
          {'etapa': 1, 'nombre': 'Área de miembros', 'funciones': ['directorio']},
          {'etapa': 2, 'nombre': 'Interacción sobre lo oficial', 'funciones': ['denunciasYBloqueos']},
          {'etapa': 3, 'nombre': 'Grupos', 'funciones': ['muroYOracion', 'gruposDelChat']},
          {'etapa': 4, 'nombre': 'Mensajes privados', 'funciones': ['mensajesPrivados']},
        ],
      };

  void servidor({Duration demora = const Duration(milliseconds: 10), int etapa = 4}) {
    admin.al('GET', '/admin/members/area', (_) => areaPanel(etapa));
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

  group('Etapas', () {
    testWidgets('en la etapa 1 solo se ven Hermanos y Etapa, sin solicitudes ni moderación', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor(etapa: 1);
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(tab('Hermanos'), findsOneWidget);
      expect(tab('Etapa'), findsOneWidget);
      for (final no in ['Solicitudes', 'Oración urgente', 'Denuncias', 'Confidenciales', 'Invitaciones', 'Códigos']) {
        expect(find.widgetWithText(Tab, no), findsNothing, reason: '$no no está abierta o no le toca');
      }
      await irA(t, 'Etapa');
      expect(find.text('Etapa 1 de 4'), findsOneWidget);
      expect(find.text('2. Interacción sobre lo oficial · cerrada'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('al abrir la etapa 3 aparecen oración urgente, denuncias y confidenciales', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor(etapa: 3);
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      for (final si in ['Hermanos', 'Oración urgente', 'Denuncias', 'Confidenciales', 'Etapa']) {
        expect(find.widgetWithText(Tab, si), findsOneWidget, reason: si);
      }
      await cerrar(t);
    });

    testWidgets('las invitaciones solo las ve quien tiene el permiso de la Secretaría', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ROOT', principal: false);
      servidor(etapa: 1);
      admin.al('GET', '/admin/members/invitations', (_) => <Object>[]);
      admin.al('GET', '/admin/churches', (_) => [iglesiaJson('c1', 'Betania')]);
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(tab('Invitaciones'), findsOneWidget);
      await cerrar(t);
    });

    testWidgets('una lista abre desde la memoria la segunda vez', (t) async {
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
          ], demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Confidenciales');
      await avanzar(t, const Duration(milliseconds: 1100));
      expect(find.text('Oren por mi familia'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Confidenciales');
      expect(find.text('Oren por mi familia'), findsOneWidget, reason: 'de la memoria, sin esperar');
      expect(indicadorGirando(), isTrue);
      await avanzar(t, const Duration(milliseconds: 1100));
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

    testWidgets('suspender espera al servidor y la denuncia sale solo al confirmarse', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      var denuncias = [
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
      ];
      admin.al('GET', '/admin/members/reports', (_) => denuncias);
      admin.al('POST', '/admin/members/reports/r1/resolve', (_) {
        denuncias = [];
        return {'ok': true};
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Denuncias');

      await t.tap(find.text('Suspender'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Suspender').last);
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Suspendiendo…'), findsOneWidget);
      expect(find.text('Bruno denunció · Acoso · Betania'), findsOneWidget,
          reason: 'cortar un acceso no se muestra hecho antes de que el servidor lo confirme');
      expect(find.text('Descartar'), findsNothing, reason: 'sin botones mientras tanto');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Bruno denunció · Acoso · Betania'), findsNothing);
      expect(find.text('Se suspendió a la persona denunciada.'), findsOneWidget);
      final pedidos = admin.de('POST', '/admin/members/reports/r1/resolve');
      expect(pedidos, hasLength(1));
      expect((pedidos.single.data as Map)['action'], 'SUSPEND');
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

    Future<void> suspenderACarla(WidgetTester t) async {
      await t.tap(find.byTooltip('Opciones').first);
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Suspender'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('¿Suspender a Carla?'), findsOneWidget);
      await t.tap(find.text('Suspender').last);
      await avanzar(t, const Duration(milliseconds: 300));
    }

    testWidgets('suspender espera al servidor diciendo "Suspendiendo…"', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.al('POST', '/admin/members/h3/decision', (_) => {'id': 'h3', 'status': 'SUSPENDED'},
          demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Hermanos');
      expect(find.textContaining('Suspendido'), findsOneWidget, reason: 'solo Dario');

      await suspenderACarla(t);
      expect(find.text('Suspendiendo…'), findsOneWidget);
      expect(find.textContaining('Suspendido'), findsOneWidget,
          reason: 'sigue activa hasta que el servidor lo confirme');
      final menu = find.ancestor(
        of: find.byTooltip('Opciones').first,
        matching: find.byType(PopupMenuButton<String>),
      );
      expect(t.widget<PopupMenuButton<String>>(menu).enabled, isFalse,
          reason: 'su menú espera: no se manda dos veces');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('Suspendiendo…'), findsNothing);
      expect(find.textContaining('Suspendido'), findsNWidgets(2));
      expect(find.text('Se suspendió a Carla.'), findsOneWidget);
      expect(admin.de('POST', '/admin/members/h3/decision'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('si suspender falla, sigue activa y se avisa con Reintentar', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ADMIN', principal: false);
      servidor();
      admin.falla('POST', '/admin/members/h3/decision',
          mensaje: 'Esa acción no aplica al estado actual del hermano.', demora: const Duration(milliseconds: 500));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Hermanos');

      await suspenderACarla(t);
      expect(find.text('Suspendiendo…'), findsOneWidget);
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('Suspendiendo…'), findsNothing);
      expect(find.textContaining('Suspendido'), findsOneWidget, reason: 'solo Dario');
      expect(find.text('No se pudo suspender a Carla. Esa acción no aplica al estado actual del hermano.'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(admin.de('POST', '/admin/members/h3/decision'), hasLength(1), reason: 'no se repite sola');
      await cerrar(t);
    });
  });

  group('Invitaciones', () {
    late List<Map<String, dynamic>> lista;

    Map<String, dynamic> invitacion(String id, String nombre, String pista, {String estado = 'ACTIVA'}) => {
          'id': id,
          'churchId': 'c1',
          'churchName': 'Betania',
          'displayName': nombre,
          'email': '${nombre.toLowerCase()}@correo.co',
          'hint': pista,
          'expiresAt': enDias(5),
          'revokedAt': null,
          'createdAt': hace(),
          'estado': estado,
        };

    void invitaciones() {
      lista = [invitacion('k1', 'Carla', 'WXYZ')];
      admin.al('GET', '/admin/members/invitations', (_) => lista);
      admin.al('GET', '/admin/churches', (_) => [iglesiaJson('c1', 'Betania')]);
    }

    Future<void> llenar(WidgetTester t, {String nombre = 'Elena Ruiz', String correo = 'Elena@Correo.co'}) async {
      await t.enterText(find.widgetWithText(TextField, 'Nombre completo'), nombre);
      await t.enterText(find.widgetWithText(TextField, 'Correo'), correo);
    }

    Map<String, dynamic> respuesta() => {
          'id': 'k2',
          'code': 'ABCD-EFGH-JKLM',
          'expiresAt': enDias(14),
          'displayName': 'Elena Ruiz',
          'email': 'elena@correo.co',
          'churchName': 'Betania',
        };

    testWidgets('crear espera con "Creando la invitación…" y muestra el código al llegar', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ROOT', principal: false);
      servidor();
      invitaciones();
      admin.al('POST', '/admin/members/invitations', (_) {
        lista = [invitacion('k2', 'Elena Ruiz', 'JKLM'), ...lista];
        return respuesta();
      }, demora: const Duration(seconds: 2));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Invitaciones');
      expect(find.text('Carla'), findsOneWidget);
      expect(find.textContaining('vigente hasta el'), findsOneWidget);

      await llenar(t);
      await t.tap(find.text('Crear invitación'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Creando la invitación…'), findsOneWidget);
      expect(find.text('Creando…'), findsOneWidget, reason: 'el botón no se puede volver a tocar');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(seconds: 2));
      expect(find.text('ABCD-EFGH-JKLM'), findsOneWidget);
      expect(find.text('Copiar el mensaje'), findsOneWidget);
      expect(find.text('Elena Ruiz'), findsOneWidget, reason: 'la fila nueva, sin recargar todo');
      final pedidos = admin.de('POST', '/admin/members/invitations');
      expect(pedidos, hasLength(1));
      expect(pedidos.single.data, {
        'churchId': 'c1',
        'displayName': 'Elena Ruiz',
        'email': 'elena@correo.co',
        'expiresInDays': 14,
      });
      await cerrar(t);
    });

    testWidgets('sin nombre o con un correo mal escrito no se pide nada', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ROOT', principal: false);
      servidor();
      invitaciones();
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Invitaciones');
      await llenar(t, nombre: 'E', correo: 'elena-correo.co');
      await t.tap(find.text('Crear invitación'));
      await avanzar(t, const Duration(milliseconds: 300));
      expect(find.text('Escribe el nombre completo de la persona.'), findsOneWidget);
      expect(find.text('El correo no es válido.'), findsOneWidget);
      expect(admin.de('POST', '/admin/members/invitations'), isEmpty);
      await cerrar(t);
    });

    Future<void> anularLaInvitacion(WidgetTester t) async {
      await t.tap(find.byTooltip('Anular'));
      await avanzar(t, const Duration(milliseconds: 400));
      await t.tap(find.text('Anular'));
      await avanzar(t, const Duration(milliseconds: 300));
    }

    testWidgets('anular espera al servidor con "Anulando…" y solo entonces deja de servir', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ROOT', principal: false);
      servidor();
      invitaciones();
      admin.al('DELETE', '/admin/members/invitations/k1', (_) => null,
          status: 204, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Invitaciones');

      await anularLaInvitacion(t);
      expect(find.text('Anulando…'), findsOneWidget);
      expect(find.textContaining('\nanulada'), findsNothing, reason: 'sigue sirviendo hasta que el servidor lo confirme');
      expect(find.byTooltip('Anular'), findsNothing, reason: 'no se puede tocar dos veces');
      expect(indicadorGirando(), isTrue);

      await avanzar(t, const Duration(milliseconds: 900));
      expect(find.text('Anulando…'), findsNothing);
      expect(find.textContaining('\nanulada'), findsOneWidget);
      expect(find.text('Invitación anulada. Ese código ya no sirve.'), findsOneWidget);
      expect(admin.de('DELETE', '/admin/members/invitations/k1'), hasLength(1));
      await cerrar(t);
    });

    testWidgets('si anular falla, la invitación sigue vigente con su botón y el aviso', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ROOT', principal: false);
      servidor();
      invitaciones();
      admin.falla('DELETE', '/admin/members/invitations/k1',
          status: 404, mensaje: 'Esa invitación no existe.', demora: const Duration(seconds: 1));
      await t.pumpWidget(envolver(const AdminMembersScreen()));
      await avanzar(t, const Duration(milliseconds: 200));
      await irA(t, 'Invitaciones');

      await anularLaInvitacion(t);
      expect(find.text('Anulando…'), findsOneWidget);

      await avanzar(t, const Duration(milliseconds: 900));
      expect(find.text('Anulando…'), findsNothing);
      expect(find.textContaining('\nanulada'), findsNothing);
      expect(find.byTooltip('Anular'), findsOneWidget);
      expect(find.text('No se pudo anular la invitación. Esa invitación no existe.'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(admin.de('DELETE', '/admin/members/invitations/k1'), hasLength(1), reason: 'no se repite solo');
      await cerrar(t);
    });

    testWidgets('el "Reintentar" de crear sirve aunque ya se haya salido y muestra el código', (t) async {
      pantallaAlta(t);
      await entrarNueva(role: 'ROOT', principal: false);
      servidor();
      invitaciones();
      admin.al('POST', '/admin/members/invitations', (_) {
        lista = [invitacion('k2', 'Elena Ruiz', 'JKLM'), ...lista];
        return respuesta();
      }, demora: const Duration(milliseconds: 300));
      admin.falla('POST', '/admin/members/invitations',
          status: 500, mensaje: 'Error interno', veces: 1, demora: const Duration(seconds: 1));
      await t.pumpWidget(envolverConRaiz(const AdminMembersScreen()));
      await abrirPantalla(t);
      await irA(t, 'Invitaciones');

      await llenar(t);
      await t.tap(find.text('Crear invitación'));
      await avanzar(t, const Duration(milliseconds: 200));
      expect(find.text('Creando la invitación…'), findsOneWidget);
      await cerrarPantalla(t);
      await avanzar(t, const Duration(milliseconds: 600));
      expect(find.textContaining('No se pudo crear la invitación'), findsOneWidget);

      await t.tap(find.text('Reintentar'));
      await avanzar(t, const Duration(milliseconds: 600));
      final pedidos = admin.de('POST', '/admin/members/invitations');
      expect(pedidos, hasLength(2));
      expect(pedidos[1].data, pedidos[0].data, reason: 'pide exactamente lo mismo');
      expect(find.text('ABCD-EFGH-JKLM'), findsOneWidget, reason: 'el código no se pierde: sale en un diálogo');
      await t.tap(find.text('Listo'));
      await avanzar(t, const Duration(milliseconds: 400));
      expect(find.text('ABCD-EFGH-JKLM'), findsNothing);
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
