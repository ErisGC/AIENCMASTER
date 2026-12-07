import 'package:admin_app/core/services/monitoring_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lectura de las respuestas del monitoreo (docs/PANEL_AMANECER_Y_MONITOREO.md).
/// La pantalla no debe caerse si el servidor manda un campo nulo, de otro tipo
/// o se le olvida alguno: todo cae a un valor neutro.
Map<String, dynamic> adminCompleto() => {
  'id': 'a1',
  'username': 'pastor',
  'displayName': 'Pastor Juan Pérez',
  'role': 'ADMIN',
  'isActive': true,
  'profilePhotoUrl': null,
  'creado': '2026-10-01T12:00:00.000Z',
  'ultimoIngreso': '2026-12-06T13:00:00.000Z',
  'ultimaActividad': '2026-12-07T14:30:00.000Z',
  'estado': 'en_linea',
  'iglesias': [
    {'id': 'i1', 'name': 'IGLESIA EMAÚS'},
  ],
  'permisos': {
    'globales': ['MANAGE_ANNOUNCEMENTS'],
    'porIglesia': 3,
  },
  'dispositivos': {'total': 2, 'activos': 1, 'web': 1, 'app': 1},
  'totales': {'acciones': 40, 'cambios': 30, 'ingresos': 5, 'fallidos': 1},
  'porCategoria': {'anuncios': 10, 'eventos': 0, 'raro': 'x'},
  'serie': [0, 1, '2', null],
  'ultimaAccion': {
    'actionType': 'ANNOUNCEMENT_CREATED',
    'etiqueta': 'Publicó un anuncio',
    'descripcion': 'Culto de jóvenes',
    'categoria': 'anuncios',
    'createdAt': '2026-12-07T14:30:00.000Z',
  },
  'ips': 2,
};

void main() {
  group('MonOverview', () {
    test('lee una respuesta completa', () {
      final o = MonOverview.fromJson({
        'desde': '2026-11-08',
        'hasta': '2026-12-07',
        'generado': '2026-12-07T15:00:00.000Z',
        'dias': ['2026-12-05', '2026-12-06', 'malo', '2026-12-07'],
        'categorias': [
          {'clave': 'anuncios', 'etiqueta': 'Anuncios', 'total': 12},
        ],
        'totales': {
          'acciones': 120,
          'cambios': 80,
          'ingresos': 20,
          'fallidos': 3,
          'adminsConActividad': 4,
          'enLinea': 1,
          'alertas': 2,
        },
        'serie': [
          {'dia': '2026-12-06', 'total': 3, 'cambios': 2, 'ingresos': 1},
          {'dia': null, 'total': 9},
        ],
        'mapaCalor': [
          [1, 2, 3],
        ],
        'admins': [adminCompleto(), <String, dynamic>{}],
        'alertas': [
          {
            'id': 'x',
            'nivel': 'alta',
            'tipo': 'fallidos_repetidos',
            'titulo': '3 intentos fallidos de @pastor',
            'detalle': 'Entre las 9 y las 10',
            'adminId': 'a1',
            'adminNombre': 'Pastor Juan Pérez',
            'createdAt': '2026-12-07T10:00:00.000Z',
          },
        ],
      });

      expect(o.desde, DateTime(2026, 11, 8));
      expect(o.hasta, DateTime(2026, 12, 7));
      expect(o.generado, isNotNull);
      // El día mal escrito se descarta.
      expect(o.dias, [
        DateTime(2026, 12, 5),
        DateTime(2026, 12, 6),
        DateTime(2026, 12, 7),
      ]);
      expect(o.categorias.single.etiqueta, 'Anuncios');
      expect(o.totales.acciones, 120);
      expect(o.totales.alertas, 2);
      // El renglón sin día no entra a la serie; los campos que faltan son 0.
      expect(o.serie, hasLength(1));
      expect(o.serie.single.fallidos, 0);
      expect(o.serie.single.valor('cambios'), 2);
      // La cuenta sin id no se muestra.
      expect(o.admins, hasLength(1));
      expect(o.alertas.single.nivel, NivelAlerta.alta);
      expect(o.alertas.single.adminId, 'a1');
    });

    test('una respuesta vacía no rompe nada', () {
      final o = MonOverview.fromJson({});
      expect(o.desde, isNull);
      expect(o.dias, isEmpty);
      expect(o.totales.acciones, 0);
      expect(o.serie, isEmpty);
      expect(o.admins, isEmpty);
      expect(o.alertas, isEmpty);
      expect(o.mapaCalor, hasLength(7));
      expect(o.mapaCalor.every((f) => f.length == 24), isTrue);
    });

    test('el mapa de calor incompleto se rellena con ceros', () {
      final o = MonOverview.fromJson({
        'mapaCalor': [
          [1, 2],
          [3],
          'no es fila',
          [null, '4'],
        ],
      });
      final m = o.mapaCalor;
      expect(m, hasLength(7));
      expect(m[0].take(3), [1, 2, 0]);
      expect(m[1][0], 3);
      expect(m[2].every((v) => v == 0), isTrue);
      expect(m[3].take(2), [0, 4]);
      expect(m[6][23], 0);
    });
  });

  group('MonAdmin', () {
    test('lee la cuenta completa', () {
      final a = MonAdmin.fromJson(adminCompleto());
      expect(a.nombre, 'Pastor Juan Pérez');
      expect(a.iniciales, 'PJ');
      expect(a.esPrincipal, isFalse);
      expect(a.estado, EstadoAdmin.enLinea);
      expect(a.iglesias.single.name, 'IGLESIA EMAÚS');
      expect(a.permisosGlobales, ['MANAGE_ANNOUNCEMENTS']);
      expect(a.permisosPorIglesia, 3);
      expect(a.dispositivosApp, 1);
      expect(a.totales.cambios, 30);
      // Lo que no es número se ignora.
      expect(a.porCategoria, {'anuncios': 10, 'eventos': 0});
      expect(a.serie, [0, 1, 2, 0]);
      expect(a.ultimaAccion?.etiqueta, 'Publicó un anuncio');
      expect(a.ips, 2);
    });

    test('con campos nulos usa valores neutros', () {
      final a = MonAdmin.fromJson({
        'id': 'a2',
        'username': 'diacono',
        'displayName': null,
        'role': null,
        'isActive': null,
        'estado': null,
        'iglesias': null,
        'permisos': null,
        'dispositivos': 'raro',
        'totales': null,
        'porCategoria': null,
        'serie': null,
        'ultimaAccion': null,
        'ips': null,
      });
      expect(a.nombre, 'diacono');
      expect(a.iniciales, 'D');
      expect(a.role, 'ADMIN');
      expect(a.isActive, isTrue);
      expect(a.estado, EstadoAdmin.inactivo);
      expect(a.iglesias, isEmpty);
      expect(a.permisosGlobales, isEmpty);
      expect(a.dispositivosTotal, 0);
      expect(a.porCategoria, isEmpty);
      expect(a.serie, isEmpty);
      expect(a.ultimaAccion, isNull);
      expect(a.ultimoIngreso, isNull);
    });

    test('la cuenta principal se reconoce por el rol', () {
      expect(
        MonAdmin.fromJson({'id': 'r', 'role': 'ROOT'}).esPrincipal,
        isTrue,
      );
    });
  });

  test('estados y niveles desconocidos caen al más tranquilo', () {
    expect(EstadoAdmin.desde('en_linea'), EstadoAdmin.enLinea);
    expect(EstadoAdmin.desde('reciente'), EstadoAdmin.reciente);
    expect(EstadoAdmin.desde('desactivado'), EstadoAdmin.desactivado);
    expect(EstadoAdmin.desde('otro'), EstadoAdmin.inactivo);
    expect(NivelAlerta.desde('alta'), NivelAlerta.alta);
    expect(NivelAlerta.desde('media'), NivelAlerta.media);
    expect(NivelAlerta.desde(null), NivelAlerta.baja);
  });

  group('MonTimeline', () {
    test('lee renglones con cuenta, equipo e iglesia', () {
      final t = MonTimeline.fromJson({
        'items': [
          {
            'id': 'e1',
            'createdAt': '2026-12-07T14:30:00.000Z',
            'actionType': 'ANNOUNCEMENT_CREATED',
            'etiqueta': 'Publicó un anuncio',
            'categoria': 'anuncios',
            'descripcion': 'Culto de jóvenes',
            'targetType': 'ANNOUNCEMENT',
            'targetId': null,
            'iglesia': {'id': 'i1', 'name': 'IGLESIA EMAÚS'},
            'actor': {
              'id': 'a1',
              'displayName': 'Pastor Juan',
              'username': 'pastor',
              'role': 'ADMIN',
            },
            'dispositivo': {
              'id': 'd1',
              'nombre': 'Chrome en Windows',
              'tipo': 'WEB',
            },
            'ip': '1.2.3.4',
            'navegador': 'Chrome en Windows',
            'alerta': false,
          },
          {'id': 'e2', 'actionType': 'LOGIN_FAILED', 'alerta': true},
        ],
        'siguiente': '2026-12-07T14:29:00.000Z',
      });
      expect(t.items, hasLength(2));
      expect(t.siguiente, '2026-12-07T14:29:00.000Z');
      final a = t.items.first;
      expect(a.actorNombre, 'Pastor Juan');
      expect(a.dispositivoNombre, 'Chrome en Windows');
      expect(a.iglesia?.name, 'IGLESIA EMAÚS');
      expect(a.targetId, isNull);
      final b = t.items.last;
      // Sin etiqueta se muestra el tipo; sin categoría, "otros".
      expect(b.etiqueta, 'LOGIN_FAILED');
      expect(b.categoria, 'otros');
      expect(b.actorId, isNull);
      expect(b.iglesia, isNull);
      expect(b.alerta, isTrue);
    });

    test('sin "siguiente" no hay más páginas', () {
      final t = MonTimeline.fromJson({'items': [], 'siguiente': null});
      expect(t.items, isEmpty);
      expect(t.siguiente, isNull);
    });
  });

  test('MonAdminDetalle lee el detalle y tolera faltantes', () {
    final d = MonAdminDetalle.fromJson({
      'admin': adminCompleto(),
      'dias': ['2026-12-07'],
      'serie': [
        {
          'dia': '2026-12-07',
          'total': 4,
          'cambios': 3,
          'ingresos': 1,
          'fallidos': 0,
        },
      ],
      'porCategoria': [
        {'clave': 'anuncios', 'etiqueta': 'Anuncios', 'total': 3},
      ],
      'acciones': [
        {
          'actionType': 'ANNOUNCEMENT_CREATED',
          'etiqueta': 'Publicó un anuncio',
          'total': 3,
        },
      ],
      'iglesias': [
        {'id': 'i1', 'name': 'IGLESIA EMAÚS', 'total': 4},
      ],
      'dispositivos': [
        {
          'id': 'd1',
          'nombre': 'Redmi',
          'tipo': 'APP',
          'estado': 'APPROVED',
          'ultimaVez': null,
          'creado': '2026-11-01T10:00:00.000Z',
          'enLinea': true,
        },
      ],
      'ips': [
        {'ip': '1.2.3.4', 'veces': 4, 'ultimaVez': '2026-12-07T14:00:00.000Z'},
      ],
      'horario': {
        'primeraHora': '07:12',
        'ultimaHora': '21:40',
        'horaPico': null,
        'diasActivos': 12,
      },
    });
    expect(d.admin.id, 'a1');
    expect(d.serie.single.total, 4);
    expect(d.mapaCalor, hasLength(7));
    expect(d.acciones.single.total, 3);
    expect(d.iglesias.single.total, 4);
    expect(d.dispositivos.single.enLinea, isTrue);
    expect(d.dispositivos.single.ultimaVez, isNull);
    expect(d.ips.single.veces, 4);
    expect(d.horario.primeraHora, '07:12');
    expect(d.horario.horaPico, isNull);
    expect(d.horario.diasActivos, 12);
    expect(d.alertas, isEmpty);
  });

  test('MonFiltro cambia y borra campos', () {
    const f = MonFiltro(actor: 'a1', categoria: 'anuncios');
    final g = f.copyWith(categoria: () => null, soloAlertas: true);
    expect(g.actor, 'a1');
    expect(g.categoria, isNull);
    expect(g.soloAlertas, isTrue);
    final h = g.copyWith(q: () => 'culto');
    expect(h.q, 'culto');
    expect(h.soloAlertas, isTrue);
  });

  test('diaApi escribe la fecha como la espera la API', () {
    expect(diaApi(DateTime(2026, 3, 7, 23, 59)), '2026-03-07');
  });
}
