// El área de miembros se abre por etapas: lo que la Junta todavía no abrió
// no aparece en la app del hermano (y el servidor tampoco lo deja usar).
import 'package:admin_app/core/state/locator.dart';
import 'package:admin_app/core/sync/cache_local.dart';
import 'package:admin_app/core/sync/sincronia.dart';
import 'package:admin_app/member/member_models.dart';
import 'package:admin_app/member/member_widgets.dart';
import 'package:admin_app/member/screens/perfil.dart';
import 'package:admin_app/member/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../soporte/arnes.dart';
import 'datos.dart';

/// Pantalla alta: la lista de Yo se construye completa y lo que no aparece
/// es porque no está, no porque quedó fuera de la vista.
void pantallaAlta(WidgetTester t) {
  t.view.physicalSize = const Size(1000, 3200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> entrarEnEtapa(int etapa) async {
  await CacheLocal.hermano.olvidar();
  Locator.member.fijarParaPrueba(yoDePrueba(area: areaEnEtapa(etapa)));
  await CacheLocal.hermano.usarCuenta('h1');
}

void main() {
  final admin = ServidorFalso();
  final hermano = ServidorFalso();

  setUpAll(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    return prepararApp(admin: admin, hermano: hermano);
  });
  setUp(() {
    admin.limpiar();
    hermano.limpiar();
    Sincronia.I.reiniciar();
  });

  group('Pestañas', () {
    test('cada etapa muestra solo lo que abre', () {
      List<String> en(int n) => pestanasVisibles(AreaMiembros.fromJson(areaEnEtapa(n)));
      expect(en(1), ['iglesia', 'hermanos', 'yo']);
      expect(en(2), ['iglesia', 'hermanos', 'yo']);
      expect(en(3), ['inicio', 'iglesia', 'mensajes', 'hermanos', 'yo']);
      expect(en(4), ['inicio', 'iglesia', 'mensajes', 'hermanos', 'yo']);
    });

    test('sin dato del servidor queda lo más cerrado', () {
      const a = AreaMiembros.cerrada();
      expect(a.etapa, 1);
      expect(a.directorio, isTrue);
      expect(a.chat, isFalse);
      expect(AreaMiembros.fromJson(null).muroYOracion, isFalse);
      expect(AreaMiembros.fromJson('raro').mensajesPrivados, isFalse);
    });

    test('una pestaña pedida que no está abierta lleva a la primera', () {
      final visibles = pestanasVisibles(AreaMiembros.fromJson(areaEnEtapa(1)));
      expect(indicePestana('mensajes', visibles), 0);
      expect(indicePestana('hermanos', visibles), 1);
    });

    test('la etapa viaja con la cuenta', () {
      final yo = Yo.fromJson(yoDePrueba(area: areaEnEtapa(3)));
      expect(yo.area.etapa, 3);
      expect(yo.area.muroYOracion, isTrue);
      expect(yo.area.mensajesPrivados, isFalse);
      expect(yo.privacy.directory, isTrue, reason: 'el dato de la cuenta manda');
      expect(Privacidad.fromJson(const {}).directory, isFalse, reason: 'por defecto no se muestra nada');
    });
  });

  group('Yo', () {
    testWidgets('en la etapa 1 no aparecen chats, bloqueados, silenciados ni publicaciones', (t) async {
      pantallaAlta(t);
      await entrarEnEtapa(1);
      await t.pumpWidget(envolver(const Scaffold(body: MeTab())));
      await t.pump();
      for (final no in ['Chats', 'Personas bloqueadas', 'Personas silenciadas', 'Copia de seguridad del chat', 'Ver mis publicaciones']) {
        expect(find.text(no), findsNothing, reason: no);
      }
      expect(find.text('Cuenta'), findsOneWidget, reason: 'la lista se ve completa');
      expect(find.text('Privacidad'), findsOneWidget);
      expect(find.text('Si apareces en el directorio y quién ve tus datos'), findsOneWidget);
      await dejarTerminar(t);
    });

    testWidgets('en la etapa 4 está todo', (t) async {
      pantallaAlta(t);
      await entrarEnEtapa(4);
      await t.pumpWidget(envolver(const Scaffold(body: MeTab())));
      await t.pump();
      for (final si in ['Chats', 'Personas bloqueadas', 'Personas silenciadas', 'Ver mis publicaciones']) {
        expect(find.text(si), findsOneWidget, reason: si);
      }
      await dejarTerminar(t);
    });

    testWidgets('Privacidad en la etapa 1: directorio voluntario y sin opciones del chat ni cumpleaños', (t) async {
      await entrarEnEtapa(1);
      await t.pumpWidget(envolver(const PrivacyScreen()));
      await t.pump();
      expect(find.text('Aparecer en el directorio'), findsOneWidget);
      expect(find.textContaining('viene apagado'), findsOneWidget);
      for (final no in ['Mostrar mi cumpleaños', 'Quién puede escribirme', 'Quién puede añadirme a grupos', 'Confirmaciones de lectura']) {
        expect(find.text(no), findsNothing, reason: no);
      }
      await dejarTerminar(t);
    });

    testWidgets('el editor de perfil ya no pide el cumpleaños', (t) async {
      await entrarEnEtapa(1);
      await t.pumpWidget(envolver(const EditProfileScreen()));
      await t.pump();
      expect(find.text('Cumpleaños'), findsNothing);
      expect(find.text('Celular (opcional)'), findsOneWidget);
      await dejarTerminar(t);
    });
  });

  test('el aviso fijo dice que el área no es un canal formal', () {
    expect(avisoNoEsCanalFormal, contains('no es un canal formal'));
    expect(avisoNoEsCanalFormal, contains('aienc.iglesias@gmail.com'));
  });
}
