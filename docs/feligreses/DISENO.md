# AIENC para hermanos: diseño de la expansión

Rama de trabajo: `feature/feligreses`. Nada de esto llega a producción hasta que se apruebe y se fusione en `main`.

## Propuesta por etapas (4 de diciembre de 2026)

La AIENC pidió abrir el área de miembros poco a poco ("Área de miembros de aienc.org – propuesta por etapas"). La rama quedó adaptada así:

| Etapa | Nombre | Qué abre | Estado en la rama |
|---|---|---|---|
| 1 | Área de miembros | Perfil básico y directorio voluntario; anuncios y eventos de la iglesia | Abierta. Materiales, documentos internos, inscripción a eventos y credencial esperan a que la Junta los defina |
| 2 | Interacción sobre lo oficial | Denunciar y bloquear; comentarios y reacciones en anuncios y materiales | Cerrada. Denuncias y bloqueos ya existen; los comentarios sobre lo oficial están por construir |
| 3 | Grupos | Muro de la iglesia y de la Asociación con peticiones de oración; grupos y canales del chat | Cerrada (ya construido) |
| 4 | Mensajes privados | Chat directo entre miembros | Cerrada (ya construido) |

- **Interruptor de etapa.** Tabla `member_area_settings` (una fila, etapa de 1 a 4, nota y fecha). Arranca en la etapa 1. La cambia solo la cuenta principal desde su dispositivo principal, en el panel web (`/admin/hermanos`, pestaña "Etapa del área"), con la nota de la decisión de la Junta; queda en la auditoría como `MEMBER_AREA_STAGE_CHANGED`.
- **Lo cerrado no se usa.** Cada ruta del área lleva la función que usa (`@RequiereFuncion`) y el guardia `EtapaGuard` responde 403 `MEMBER_AREA_STAGE_LOCKED` si su etapa no está abierta. El chat revisa además que lo directo pida la etapa 4. La app y el panel no muestran lo que no está abierto: la etapa llega con la cuenta en `GET /m/me` y en `GET /m/me/area`.
- **Solo por invitación.** Ya no hay solicitudes ni códigos de iglesia. La Secretaría General (permiso "Invitar al área de miembros") crea una invitación por persona, con su nombre y su correo, a partir de la lista de miembros activos que envía cada iglesia. El código sirve una vez, solo con ese correo, y vence entre 1 y 30 días. Los códigos viejos sin correo quedaron anulados por la migración `1800000000000-AreaDeMiembrosPorEtapas`.
- **Datos mínimos.** Nombre, correo, iglesia y, si la persona quiere, teléfono. Se quitó el cumpleaños (columna, privacidad y pantallas).
- **Autorización de datos.** Al registrarse se acepta el texto de autorización (Ley 1581 de 2012) y queda guardada la fecha y la versión (`dataConsentAt`, `dataConsentVersion`; versión vigente `2026-12-04`). La política de datos del sitio tiene la sección "Área de miembros".
- **Directorio privado por defecto.** Nadie aparece hasta que lo prende en Privacidad; teléfono y correo arrancan en "nadie".
- **Aviso fijo.** "El área de miembros no es un canal formal de la AIENC. Las solicitudes formales se envían al correo oficial." Se ve en el registro, en la pestaña Iglesia, al publicar y al empezar un chat.

### Lo que decide la Junta antes de abrir cada etapa

- Contenidos de la etapa 1: materiales, documentos internos, inscripción a eventos y credencial (qué son, quién los sube y quién los ve).
- Al menos dos moderadores por iglesia antes de la etapa 2, y el código de conducta que aceptan los miembros.
- Segundo factor para los administradores (hoy se aprueba el dispositivo con un número).
- Recuperar la contraseña del miembro por correo (hoy la restablece un administrador).
- Qué métricas de uso se miran para decidir si se abre la etapa siguiente.

## Decisiones aprobadas

1. **Una sola app con dos modos.** Al abrirla se elige "Soy hermano" o "Administración". El modo administrador conserva todo lo que ya existe (aprobación de dispositivos desde la app principal, PIN o huella, reingreso con contraseña). El modo feligrés tiene su propia cuenta y su propia sesión.
2. **Red cerrada.** Nadie entra sin el visto bueno de su iglesia. Desde la propuesta por etapas, solo con la invitación personal que envía la Secretaría General (ya no hay solicitudes ni códigos de iglesia).
3. **Mayores de edad** en esta primera versión (se confirma al registrarse).
4. **Respaldo del chat con PIN personal.** Sin el PIN, el historial no se recupera; así funciona el cifrado de punta a punta.
5. **Alcance completo**, por fases.

Ajustes pedidos sobre la propuesta:

- La actualización de una petición de oración no se llama "Dios respondió": sale como **"Actualización de: (motivo)"**, y la persona cuenta si mejoró, empeoró o lo que sea.
- **Urgente con moderación.** Quien pide oración puede solicitar que sea urgente. Mientras un administrador no lo apruebe, se ve como un motivo más. Al aprobarlo aparece la marca "Urgente" y sale la notificación.
- **Directorio de hermanos** para facilitar el acercamiento, con lo que cada quien decida mostrar. Desde la propuesta por etapas es voluntario y viene apagado.
- **Eventos con recordatorio**, alimentados por lo que configuran los administradores.

## Arquitectura

- **Servidor:** la misma API NestJS (Railway) y la misma base Postgres (Neon). Módulo nuevo `members` con su propia autenticación (token opaco por sesión, guardado como hash; nada de cookies, porque es para app móvil). Las rutas de feligrés van bajo `/m/...`; las de administración de feligreses, bajo `/admin/members/...` con los guardias de siempre.
- **App:** la app Flutter actual pasa a ser "AIENC", para Android y iPhone. El modo feligrés vive en `lib/member/`. El modo administrador no cambia.
- **Archivos:** fotos de perfil y de publicaciones en Cloudinary, como el resto. Los archivos del chat se cifran en el teléfono antes de subirse, así que en la nube solo hay bytes ilegibles.
- **Notificaciones push:** Firebase Cloud Messaging (FCM sirve para Android y, por medio de APNs, para iPhone). El servidor decide si enviar según las preferencias y el horario de silencio de cada persona. Si Firebase no está configurado, todo sigue funcionando con la bandeja de notificaciones dentro de la app.
- **Tiempo real del chat:** WebSocket en la misma API, con el push como respaldo cuando la app está cerrada.

## Cifrado de punta a punta (fase 2)

- **Primitivas:** paquete `cryptography` (Apache 2.0): X25519, Ed25519, HKDF-SHA256, HMAC-SHA256 y AES-256-GCM. No se inventa ninguna primitiva.
- **Protocolo:** las especificaciones públicas de Signal. X3DH para abrir la conversación con cada dispositivo y Double Ratchet para cada mensaje, que da secreto hacia adelante. En grupos, Sender Keys: cada miembro reparte su clave de envío por los canales de persona a persona y la cambia cuando alguien sale.
- **Por qué no una librería de chat completa:** las de Signal (libsignal) y Matrix (vodozemac para Dart) tienen licencia AGPL o GPL, que obligaría a publicar el código de la app, y además exigen compilar Rust. Queda escrito como decisión.
- **Lo que el servidor sabe:** quién habla con quién y cuándo (necesario para entregar y para los chulitos), nunca el contenido.
- **Lo que no puede hacer nadie, ni la AIENC:** leer o moderar un chat privado. Solo se modera lo que alguien denuncia y decide mostrar.
- **Antes del lanzamiento:** revisión externa de la implementación del protocolo (fase 4).

### Estados del mensaje (como WhatsApp)

| Estado | Cuándo | Se ve |
|---|---|---|
| Enviando | Se tocó enviar; ya está en pantalla | reloj |
| Enviado | El servidor lo recibió | ✓ gris |
| Entregado | Llegó al teléfono del otro | ✓✓ gris |
| Leído | El otro lo abrió | ✓✓ azul |

El mensaje aparece apenas se toca enviar. Si no hay señal queda en cola y sale solo; si falla, se ofrece reintentar. En grupos, "leído" es cuando todos lo leyeron, y en la información del mensaje se ve quién. Quien apague la confirmación de lectura tampoco ve la de los demás.

## Datos (fases 1 y 3)

| Tabla | Para qué |
|---|---|
| `members` | Cuenta del hermano: iglesia, nombre, correo, teléfono, contraseña (hash), estado (pendiente, activo, suspendido, rechazado), perfil, privacidad, preferencias, fecha y versión de la autorización de datos |
| `member_sessions` | Sesiones de la app (hash del token, dispositivo, vencimiento) |
| `member_join_codes` | Invitaciones personales (hash del código, nombre, correo, un uso, vencimiento) |
| `member_area_settings` | Etapa vigente del área, con la nota de la decisión |
| `member_posts` | Publicaciones, peticiones de oración y actualizaciones (`kind` = POST, PRAYER, UPDATE; `parentId` para la actualización) |
| `member_post_prayers` | "Estoy orando por ti" (una por persona) |
| `member_post_reactions` | "Amén" (una por persona) |
| `member_comments` | Comentarios |
| `member_reports` / `member_blocks` | Denuncias y bloqueos (exigidos por Apple y Google) |
| `member_notifications` | Bandeja de notificaciones dentro de la app |
| `member_push_tokens` | Tokens de FCM por sesión |

### Quién ve qué

- **Mi iglesia:** los hermanos de la iglesia de quien publica.
- **Toda la asociación:** todos los hermanos activos.
- **Solo los pastores:** quien publica y los administradores de su iglesia (motivos confidenciales).
- Lo de alguien a quien bloqueé, o que me bloqueó, no se ve en ninguno de los dos sentidos.
- Lo ocultado por un moderador solo lo sigue viendo su autor, con un aviso.

### Directorio

- Muestra nombre, foto, iglesia y presentación solo de quien eligió aparecer (por defecto, nadie).
- **Teléfono y correo:** visibles para nadie, para mi iglesia o para todos; por defecto, para nadie.

### Notificaciones

- **Categorías:** anuncios generales, anuncios de mi iglesia, eventos, oración, oración urgente, comentarios, "Amén" y oraciones por mis publicaciones, mensajes, grupos y avisos de la cuenta.
- **Horario de silencio:** días de la semana y franja horaria, en hora de Colombia.
- **"Urgente":** la oración urgente aprobada y los avisos marcados así por la cuenta principal pueden atravesar el silencio si la persona lo permite (encendido por defecto).
- **Vista previa:** se puede ocultar en la pantalla bloqueada. Los mensajes cifrados nunca viajan legibles en el push: el teléfono los descifra al llegar.

## Fases

1. **Base feligrés:** cuentas, unión a iglesias, perfil, directorio, anuncios y eventos con recordatorio, push con preferencias y personalización de colores.
2. **Mensajería cifrada:** chats, grupos y canales; voz, fotos, cámara y archivos; estados del mensaje; respaldo con PIN.
3. **Muro y oración:** publicaciones, peticiones, actualizaciones, urgente moderado, comentarios, "Amén", denuncias y bloqueos.
4. **Lanzamiento:** pruebas de carga, revisión de seguridad, fichas de Play Store y App Store, términos y política revisados por el abogado.

El trabajo arranca por las fases 1 y 3 en el servidor, porque el chat se apoya en las cuentas, los perfiles y las notificaciones.

## Para publicar en tiendas (lo aporta la AIENC)

- **Cuentas de desarrollador:** Apple USD 99 al año y Google USD 25 una vez, a nombre de la AIENC, con número D-U-N-S.
- **Proyecto de Firebase** a nombre de la AIENC, para el push.
- **Un iPhone para pruebas.**
- **Identificador de la app:** se cambiará de `co.aienc.admin` a uno definitivo (por ejemplo `org.aienc.app`) antes de crear las fichas.

## Estado (1 de diciembre de 2026)

Todo está en la rama `feature/feligreses`. No se ha fusionado en `main` ni desplegado.

### Hecho y probado

- **Servidor.** Módulo `members`, con las migraciones `1795000000000-AddMembers` y `1796000000000-AddChat`:
  - cuentas, códigos, aprobación, perfil, privacidad y directorio;
  - muro y oración, urgente moderado y "Actualización de";
  - notificaciones (bandeja, preferencias, horario de silencio, FCM listo para configurar);
  - moderación y denuncias;
  - chat cifrado (claves, sobres por dispositivo, tiempo real, estados, archivos cifrados, respaldo).
  - **Pruebas:** jest (199), `api_feligreses.py` (46 comprobaciones) y `api_chat.py` (31).
- **App** (`lib/member/`):
  - entrada por modo, muro, oración, iglesia (anuncios y eventos con recordatorio), hermanos, notificaciones y ajustes (apariencia, notificaciones, privacidad, cuenta, respaldo);
  - chat completo: directo, grupos y canales; texto, fotos, documentos y notas de voz; chulitos; número de seguridad;
  - en el modo administrador, la pantalla "Hermanos" (invitaciones, hermanos, etapa y, según la etapa, urgentes, denuncias y confidenciales).
  - **Pruebas:**
    - `test/e2e_test.dart`: 8 pruebas del protocolo.
    - `test/chat_engine_test.dart`: 3 pruebas con teléfonos simulados contra la API.
    - `integration_test/modo_feligres_test.dart` y `integration_test/chat_test.dart`, en el emulador.
- **Web:** `/admin/hermanos` (etapa del área, invitaciones, hermanos y, según la etapa, urgentes, denuncias y confidenciales).
- **iPhone:** proyecto `ios/` generado con los textos de permisos. Se compila en macOS.

### Pendiente

1. **Push con la app cerrada.** Falta el proyecto de Firebase de la AIENC: `google-services.json` y `GoogleService-Info.plist` en la app, y `FCM_SERVICE_ACCOUNT` en Railway. Mientras tanto, las notificaciones llegan a la campanita y el chat funciona en tiempo real con la app abierta.
2. **Fotos, documentos y notas de voz del chat contra Cloudinary real.** El cifrado y descifrado están probados, pero el entorno local no tiene credenciales de Cloudinary. Hay que probarlo en un ambiente de staging.
3. **Pantalla "Hermanos" del modo administrador.** No se probó en un teléfono, porque entrar como administrador exige aprobar el dispositivo. La versión web y la API sí están probadas.
4. **Compilación de iPhone.** Exige un Mac o un servicio de compilación con macOS, y la cuenta de Apple Developer de la AIENC.
5. **Fase 4:**
   - revisión externa de la implementación del cifrado;
   - pruebas de carga;
   - fichas de Play Store y App Store;
   - cambiar el identificador a uno definitivo (por ejemplo `org.aienc.app`);
   - términos revisados por el abogado.
6. **Tiempo real en más de una instancia.** El canal en vivo usa la memoria de una sola instancia de la API, como hoy en Railway. Si se escala a varias, pasa a Redis.

### Notas del entorno de desarrollo (Windows)

- Las herramientas de Android no leen rutas con tilde ("Rubén"). Por eso se compila y se prueba desde el acceso `C:\aienc2`, que apunta a este repositorio, con `C:\flutter\bin\flutter.bat`.
- `flutter_secure_storage` está en 10.3.4, con `flutter_secure_storage_windows` fijado en 4.1.0, por el `win32` 5.15 que ya estaba fijado.
