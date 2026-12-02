# Fluidez de la app: acciones inmediatas, indicador y memoria local

Aplica a los dos modos de la app (administración y hermanos).

## La regla

Ninguna acción deja a la persona esperando al servidor:

1. El cambio se ve en pantalla apenas se toca (crear, editar, borrar, aprobar, enviar).
2. Mientras el servidor lo confirma, un círculo pequeño gira en la esquina de arriba a la derecha, debajo de la barra de título.
3. Cuando todo queda guardado, el círculo muestra un chulito breve y desaparece.
4. Si el servidor lo rechaza, el cambio se deshace exactamente como estaba. Abajo sale un aviso con el motivo y la opción de reintentar, o de revisar lo escrito para no perderlo.

En los mensajes (chat de hermanos y soporte del panel) el estado se ve en cada mensaje: reloj, chulito gris, dos grises y dos azules.

## Lo que sí espera al servidor

Hay acciones que solo el servidor puede decidir o cuyo resultado se muestra una sola vez. Esas acciones esperan la respuesta, con un aviso inmediato en el botón y en la esquina:

- entrar, registrarse, cambiar o recuperar la contraseña y borrar la cuenta;
- aprobar o rechazar dispositivos, cerrar o pausar sesiones, cambiar permisos o asignar iglesias;
- crear invitaciones (el enlace sale una vez), generar contraseñas temporales y crear códigos para unirse;
- revisar los cruces de un evento antes de guardarlo;
- guardar y recuperar la copia del chat.

Ninguna de estas acciones se reintenta sola.

## Reintentos sin duplicados

- **Reintento automático:** solo ocurre cuando el pedido no alcanzó a llegar al servidor (sin red o sin conexión).
- **Identificadores del teléfono:** las publicaciones, comentarios, actualizaciones de oración y grupos llevan un identificador generado en el teléfono. Si el envío se repite, el servidor devuelve lo que ya existía.
- **Fallos ambiguos sin identificador:** en las creaciones del panel que no tienen identificador, la lista se refresca por detrás después de un fallo ambiguo, para que aparezca lo que sí alcanzó a guardarse.

## Memoria local

Cada lista guarda lo último que vio para mostrarlo al instante la próxima vez, mientras llega lo nuevo:

- **Cifrado:** va cifrada con AES-256-GCM. La clave maestra vive en el Keystore de Android o el Keychain de iPhone.
- **Separación:** está separada por modo y por cuenta.
- **Al cerrar sesión o cambiar de cuenta:** se borra.
- **Respuestas tardías:** una respuesta que llega después de un cambio de cuenta se descarta.
- **Contenido eliminado:** si el servidor responde que algo ya no existe o que no hay permiso (403, 404 o 410), se borra también de la memoria.
- **Lo que nunca se guarda:** retos de aprobación, códigos de un solo uso y contraseñas temporales.

## Piezas del código

| Pieza | Archivo |
|---|---|
| Acción inmediata con confirmación y reversión (`optimista`), seguimiento del indicador (`Sincronia.I.seguir`) | `apps/admin_app/lib/core/sync/sincronia.dart` |
| Indicador de la esquina (montado una vez en `main.dart`) | `apps/admin_app/lib/core/sync/indicador_sincronia.dart` |
| Memoria local cifrada por cuenta | `apps/admin_app/lib/core/sync/cache_local.dart` |
| Lecturas con `enCache` | servicios en `apps/admin_app/lib/core/services/` y `apps/admin_app/lib/member/member_service.dart` |
| Esqueletos, aparición suave, marca de pendiente y aviso sin conexión | `apps/admin_app/lib/core/widgets/fluidez.dart` |
| Ajustes locales de la app | `apps/admin_app/lib/core/ajustes/ajustes_app.dart` |
| Arnés de pruebas con servidor falso y demoras | `apps/admin_app/test/soporte/arnes.dart` |

## Ajustes nuevos

**En los dos modos:**

- Tema claro, oscuro o automático (sigue al teléfono).
- Tamaño de letra, letra en negrita y reducir animaciones.
- Vibración al confirmar.

**En el modo administración:**

- Bloqueo al salir de la app: 30 segundos, 1 minuto o 2 minutos. Dos minutos es el máximo.
- Memoria de este teléfono: ver cuánto ocupa y borrarla.
- Restablecer ajustes.

**En el modo hermano:**

- **Al abrir la app:** pestaña con la que empieza.
- **Chats:**
  - Enter envía.
  - Sonidos.
  - Calidad de las fotos.
  - Velocidad de las notas de voz.
  - Fondo de las conversaciones.
- **Privacidad:**
  - Quién puede escribirme.
  - Quién puede añadirme a grupos.
  - Aparecer en el directorio.
- **Personas:** silenciadas en el muro, además de las bloqueadas.
- **Datos y almacenamiento:**
  - Ahorro de datos: fotos más livianas, y los archivos del chat se bajan solo al tocarlos.
  - Espacio que ocupa la app.
  - Liberar memoria.
- **Seguridad:**
  - Bloqueo con huella o con el bloqueo del teléfono, y cuánto esperar antes de pedirlo.
  - Sesiones abiertas: cerrar una o cerrar todas las demás.
- **Por conversación:** silenciar (8 horas, 1 semana o siempre), fijar (hasta 3) y archivar.

## Cómo se prueba

- **Pruebas de pantallas:** usan un servidor falso con demoras (`test/soporte/arnes.dart`). Comprueban tres cosas:
  - que el cambio se ve antes de que responda el servidor;
  - que la esquina gira y luego desaparece;
  - que un rechazo deshace todo y avisa.
- **Comando:**

```powershell
cd C:\aienc2\apps\admin_app
C:\flutter\bin\flutter.bat test --no-pub --exclude-tags api
```
