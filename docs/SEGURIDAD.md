# Seguridad de AIENC: auditoría de diciembre de 2026

En diciembre de 2026 se auditó todo el sistema: servidor, web y app. Nueve revisores trabajaron por frentes. Cada hallazgo lo intentó refutar otro revisor antes de darlo por real.

- Hallazgos confirmados: 62 (7 altos, 17 medios y 38 menores).
- Hallazgos refutados: 8.
- Los 62 quedaron corregidos, cada uno con pruebas que demuestran que el ataque ya no funciona y que el uso normal sigue igual.

## El conducto regular (lo único que queda abierto)

- El sitio público y las lecturas públicas que necesita.
- La entrada al panel con contraseña y aprobación del dispositivo, desde la app o desde un navegador ya aprobado.
- Las invitaciones de administración y la recuperación de la cuenta principal, tal como están diseñadas.
- La entrada de hermanos con aprobación de su iglesia o con un código del pastor.
- Las rutas autenticadas que usan la web y la app.

Todo lo demás quedó cerrado:

- los atajos de desarrollo;
- el arranque inicial cuando ya existe la cuenta principal;
- las rutas que la web no usa a través de su proxy;
- las subidas anónimas grandes;
- los reintentos sin límite.

## Lo más grave que se cerró

- **Asignaciones de iglesia:** quitarle una iglesia a un administrador ya no se deshace en el siguiente reinicio del servidor. Antes volvía con todos los permisos.
- **Archivos sin cuenta:** nadie sin cuenta puede tumbar el servidor subiendo archivos grandes. Cada ruta lee el archivo con sus propios límites y revisa permisos y tipo antes de leerlo.
- **Contraseñas:** cambiar la contraseña o borrar la cuenta tiene límite de intentos. Ya no se puede adivinar sin freno ni saturar el servidor por ahí.
- **Texto de publicaciones:** el filtro de texto ya no se puede trabar con una publicación diseñada para eso (ReDoS).
- **Copia del chat:** se descarga solo con la contraseña de la cuenta y se cifra con una clave de 8 caracteres o más, usando Argon2id de 64 MiB.
- **Estadísticas:** no se pueden inflar ni llenar la base.
- **Dependencias:** se actualizaron Fastify, Nest, Next 16.4.6 y sharp. Las de producción no tienen vulnerabilidades conocidas. Solo quedan 3 avisos moderados internos de TypeORM, que no se pueden explotar porque solo leen rutas propias.

El detalle por hallazgo está en el historial de git (commit `59ba1be` y siguientes) y en las pruebas de:

- `apps/api/src` (archivos `*.security.spec.ts`, `*.hardening.spec.ts` y otros);
- `apps/admin_app/test/seguridad_panel` y `apps/admin_app/test/seguridad_hermanos`.

## Lo que tiene que hacer Rubén en producción

Estas acciones viven en cuentas que solo él maneja.

### Antes de desplegar

1. **Railway, variables:**
   - Poner `NODE_ENV=production`.
   - Borrar `ADMIN_DEVICE_VERIFICATION_DISABLED`. Si existe fuera de desarrollo local, la API se niega a arrancar.
   - Poner `ADMIN_BOOTSTRAP_ENABLED=false` y `ADMIN_ROOT_RECOVERY_ENABLED=false`.
   - Confirmar que `DATABASE_URL` es la de Neon. El certificado ahora se verifica siempre.
2. **`PROXY_IP_SECRET`:** 32 bytes aleatorios o más, el mismo valor en los dos lados. Primero en Railway (y desplegar), después en Vercel. Sin este secreto, las peticiones que pasan por la web llegan con la IP de Vercel y los límites por IP no distinguen a esos visitantes.
3. **Vercel:** confirmar `CLOUDINARY_CLOUD_NAME` (la nube que se ve en las URL es `dsxe4hm0t`).

### Secretos que siguen pendientes de antes

- Revocar el token de Railway que quedó expuesto.
- Rotar la contraseña de la base en Neon.
- Cambiar el secreto de arranque.

### Cloudinary, en este orden

1. Permitir las transformaciones que usa el sistema:
   - `w_200,c_limit,q_auto:eco,f_auto`, `w_400,…`, `w_900,…` y `w_1600,…`;
   - `pg_1,w_640,q_auto,f_jpg`;
   - `fl_attachment`.
2. Activar *Strict transformations*.
3. Dejar *Fetched URL* y *Auto-upload* restringidos.

### Revisión de datos después del despliegue

Correr esta consulta para ver los accesos que el migrador viejo ya había devuelto. Lo que no corresponda se retira desde el panel, y ahora sí queda retirado.

```sql
SELECT a.username, c.name, x."createdAt", x.permissions
FROM admin_church_assignments x
JOIN admin_accounts a ON a.id = x."adminAccountId"
JOIN churches c ON c.id = x."churchId"
WHERE a.role <> 'ROOT' AND x."churchId" = a."assignedChurchId"
  AND x."createdAt" > a."createdAt" + interval '1 minute'
  AND NOT EXISTS (SELECT 1 FROM admin_action_logs l WHERE l."targetId" = x.id::text
    AND l."actionType" IN ('ADMIN_CHURCH_ASSIGNED','ADMIN_CHURCH_PERMISSIONS_UPDATED'));
```

Revisar también esta lista y cerrar la sesión de lo que no sea un teléfono real:

```sql
SELECT * FROM admin_devices WHERE "clientKind" = 'APP' AND browser <> 'AIENC Admin app';
```

### Unas semanas después

Cuando los navegadores habituales ya tengan su llave de dispositivo, poner `ADMIN_DEVICE_KEY_STRICT=true`.

### Enlaces de invitación verificados (opcional, recomendado)

Publicar `https://aienc.org/.well-known/assetlinks.json` con la huella SHA-256 de la llave de publicación del APK. Sale con `keytool -printcert -jarfile` sobre el APK. Mientras no esté publicado, las invitaciones siguen por el enlace propio de la app, con confirmación manual.

### GitHub

- Crear un Environment con aprobación para los secretos de firma.
- Proteger las etiquetas `admin-app-v*`.

## Cambios que se notan en el uso

- **Panel web:**
  - Pide la contraseña después de 24 horas sin uso y, en todo caso, cada 15 días.
  - Si se borran las cookies de un navegador aprobado, hay que aprobarlo de nuevo.
- **Rechazos y revocaciones:** después de un "No fui yo" o de revocar un dispositivo, la cuenta no puede pedir accesos nuevos durante una hora, salvo que la principal le cambie la contraseña.
- **Capturas de pantalla:** no se pueden tomar en el modo administración ni en los chats. La vista de Recientes no muestra el contenido.
- **Soporte sin cuenta:** los visitantes solo pueden mandar hasta 3 fotos pequeñas por mensaje. No pueden mandar notas de voz.
- **Contraseñas temporales de hermanos:** vencen a las 72 horas, y mientras no se cambien solo sirven para cambiarla.
- **Sesiones de hermanos:** duran como máximo un año. Al volver a entrar se pierde el chat guardado en el teléfono si no hay copia.
