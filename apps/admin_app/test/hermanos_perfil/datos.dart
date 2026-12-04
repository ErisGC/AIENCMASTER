// Datos de prueba comunes del área de perfil y ajustes del hermano.

/// La cuenta del hermano como la devuelve GET /m/me.
Map<String, dynamic> yoDePrueba({
  String nombre = 'Ana Pérez',
  String? photoUrl,
  String status = 'ACTIVE',
  Map<String, dynamic>? area,
}) =>
    {
      'id': 'h1',
      'displayName': nombre,
      'email': 'ana@ejemplo.co',
      'phone': '3001234567',
      'bio': 'Sirvo en alabanza.',
      'photoUrl': photoUrl,
      'churchId': 'c1',
      'churchName': 'Iglesia Betania',
      'status': status,
      'mustChangePassword': false,
      'privacy': {
        'phone': 'CHURCH',
        'email': 'NOBODY',
        'readReceipts': true,
        'messages': 'EVERYONE',
        'groupAdd': 'CHURCH',
        'directory': true,
      },
      'notificationPrefs': {
        'categories': {'MESSAGES': true},
        'quietHours': {
          'enabled': false,
          'start': '22:00',
          'end': '06:00',
          'days': [1, 2, 3, 4, 5, 6, 7],
        },
        'urgentBypassesQuiet': true,
        'showPreview': true,
      },
      // Todas las etapas abiertas, salvo que la prueba pida otra.
      'area': area ??
          {
            'etapa': 4,
            'funciones': {
              'directorio': true,
              'denunciasYBloqueos': true,
              'muroYOracion': true,
              'gruposDelChat': true,
              'mensajesPrivados': true,
            },
          },
    };

/// Un hermano como sale en listas (bloqueados, silenciados).
Map<String, dynamic> hermanoDePrueba(String id, String nombre) => {
      'id': id,
      'displayName': nombre,
      'churchId': 'c1',
      'churchName': 'Iglesia Betania',
    };
