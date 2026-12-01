import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../member_service.dart';
import 'ajustes_apariencia.dart';
import 'ajustes_chats.dart';
import 'ajustes_datos.dart';
import 'ajustes_personas.dart';
import 'ajustes_seguridad.dart';
import 'entrada.dart';
import 'hermanos.dart';
import 'iglesia.dart';
import 'mensajes.dart';
import 'muro.dart';
import 'notificaciones.dart';
import 'perfil.dart';
import 'shell.dart';

typedef ConstructorPagina = Page<void> Function(GoRouterState state, Widget child);

/// Rutas del modo feligrés (todas bajo /m).
List<RouteBase> memberRoutes(ConstructorPagina page) => [
      GoRoute(
        path: '/m',
        pageBuilder: (_, s) => page(s, MemberShell(tabInicial: s.uri.queryParameters['tab'])),
      ),
      GoRoute(path: '/m/entrar', pageBuilder: (_, s) => page(s, const MemberLoginScreen())),
      GoRoute(path: '/m/registro', pageBuilder: (_, s) => page(s, const MemberRegisterScreen())),
      GoRoute(path: '/m/pendiente', pageBuilder: (_, s) => page(s, const MemberPendingScreen())),
      GoRoute(path: '/m/cambiar-clave', pageBuilder: (_, s) => page(s, const ForcePasswordScreen())),
      GoRoute(
        path: '/m/publicar',
        pageBuilder: (_, s) => page(s, ComposeScreen(oracion: s.uri.queryParameters['oracion'] == 'true')),
      ),
      GoRoute(
        path: '/m/post/:id',
        pageBuilder: (_, s) => page(s, PostDetailScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/m/hermano/:id',
        pageBuilder: (_, s) => page(s, MemberProfileScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/m/anuncio/:id',
        pageBuilder: (_, s) {
          final iglesia = s.uri.queryParameters['iglesia'];
          final extra = s.extra;
          return page(
            s,
            AnnouncementScreen(
              id: s.pathParameters['id']!,
              churchId: iglesia == null || iglesia.isEmpty ? null : iglesia,
              // Desde la lista llega el anuncio para pintarlo sin esperar.
              inicial: extra is AnuncioBreve && extra.id == s.pathParameters['id'] ? extra : null,
            ),
          );
        },
      ),
      GoRoute(
        path: '/m/chat/:id',
        pageBuilder: (_, s) => page(s, ChatScreen(chatId: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/m/chat/:id/info',
        pageBuilder: (_, s) => page(s, ChatInfoScreen(chatId: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/m/escribir/:memberId',
        pageBuilder: (_, s) => page(s, EscribirAScreen(memberId: s.pathParameters['memberId']!)),
      ),
      GoRoute(path: '/m/ajustes/respaldo', pageBuilder: (_, s) => page(s, const RespaldoScreen())),
      GoRoute(path: '/m/notificaciones', pageBuilder: (_, s) => page(s, const NotificationsScreen())),
      GoRoute(
        path: '/m/perfil/editar',
        pageBuilder: (_, s) {
          // "Revisar" (tras un rechazo del servidor) reabre con lo escrito.
          final extra = s.extra;
          return page(
            s,
            EditProfileScreen(borrador: extra is Map ? extra.cast<String, dynamic>() : null),
          );
        },
      ),
      GoRoute(path: '/m/ajustes/apariencia', pageBuilder: (_, s) => page(s, const AppearanceScreen())),
      GoRoute(path: '/m/ajustes/notificaciones', pageBuilder: (_, s) => page(s, const NotificationSettingsScreen())),
      GoRoute(path: '/m/ajustes/privacidad', pageBuilder: (_, s) => page(s, const PrivacyScreen())),
      GoRoute(path: '/m/ajustes/bloqueados', pageBuilder: (_, s) => page(s, const BlockedScreen())),
      GoRoute(path: '/m/ajustes/silenciados', pageBuilder: (_, s) => page(s, const MutedScreen())),
      GoRoute(path: '/m/ajustes/chats', pageBuilder: (_, s) => page(s, const AjustesChatsScreen())),
      GoRoute(path: '/m/ajustes/datos', pageBuilder: (_, s) => page(s, const AjustesDatosScreen())),
      GoRoute(path: '/m/ajustes/seguridad', pageBuilder: (_, s) => page(s, const AjustesSeguridadScreen())),
      GoRoute(path: '/m/ajustes/cuenta', pageBuilder: (_, s) => page(s, const AccountScreen())),
    ];
