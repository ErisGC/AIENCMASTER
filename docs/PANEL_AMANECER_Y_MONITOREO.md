# Panel: amanecer de fondo y monitoreo de administradores

Este documento fija lo que comparten la web (`apps/web/app/admin`) y la app
(`apps/admin_app`), para que las dos se vean y se comporten igual.

## 1. Amanecer de fondo

Detrás del panel corre un amanecer lento: el cielo pasa del alba a la salida
del sol y de ahí a una mañana clara, y vuelve. Abajo hay dos cordilleras
(evocan la Sierra Nevada) y el sol sube por detrás de ellas con su resplandor
y unos rayos que giran muy despacio. Unas nubes finas cruzan de lado a lado.
Es más sobrio que el mar del portal: nada de colores chillones, el cambio se
nota pero no distrae.

### Preferencia

- Web: `localStorage['aienc-amanecer']` = `on` | `off`; el script del head
  la deja como `data-amanecer` en el `<html>`. Si no hay nada guardado arranca
  encendido, salvo que el sistema pida reducir el movimiento.
- App: `SharedPreferences` `aienc_amanecer` (bool). Mismo criterio por
  defecto (`MediaQuery.disableAnimations` = apagado).

### Cómo se enciende y se apaga

- Web: clic derecho en el botón de sol y luna del panel (barra lateral, barra
  angosta y pantallas de acceso); en táctil, dejarlo presionado 550 ms. Además
  la barra lateral tiene una fila "Amanecer de fondo" con un interruptor.
- App: dejar presionado el botón de sol y luna, y un interruptor "Amanecer de
  fondo" en Seguridad.
- Aviso al cambiar: "Amanecer encendido." / "Amanecer apagado. Clic derecho
  en este botón para volver a encenderlo." (en táctil: "Deja presionado este
  botón para volver a encenderlo.").

### Ciclo (48 s, se repite)

`t` va de 0 a 1. Entre puntos se interpola con ease-in-out.

| t     | momento        | peso salida | peso mañana | centro del sol (alto de pantalla) | resplandor | rayos |
|-------|----------------|-------------|-------------|------------------------------------|------------|-------|
| 0     | alba           | 0           | 0           | 104 % (oculto)                     | 0,35       | 0     |
| 0,30  | salida del sol | 1           | 0           | 76 %                               | 1          | 0,9   |
| 0,55  | mañana         | 0           | 1           | 54 %                               | 0,75       | 0,5   |
| 0,80  | mañana         | 0           | 1           | 52 %                               | 0,7        | 0,4   |
| 1     | alba           | 0           | 0           | 104 %                              | 0,35       | 0     |

El cielo es el del alba con dos capas encima (salida y mañana) cuya opacidad
es el peso de la tabla. El sol va al 72 % del ancho. El horizonte (cima de la
cordillera cercana) queda hacia el 80 % del alto. Los rayos dan una vuelta
cada 160 s. Las nubes cruzan en 110, 140 y 170 s.

### Colores (arriba, medio, horizonte)

| capa    | modo claro                    | modo oscuro                   |
|---------|-------------------------------|-------------------------------|
| alba    | #DCE5F3, #E8E3F2, #F6E7DE     | #060C1A, #0D1630, #1D1838     |
| salida  | #CFE0F6, #F7E6D8, #FFD9AE     | #0A1630, #24204A, #4A2C48     |
| mañana  | #BFDAF7, #E2EFFB, #FFF6E4     | #0C2142, #13305A, #1A3B5E     |

- Sol: núcleo #FFF3C4 al 90 % (claro) / #FFE3A0 al 30 % (oscuro), diámetro del 9 % del lado menor; resplandor #FFD27A al 55 %
  (claro) / #E8B65A al 18 % (oscuro), radio del 38 % del lado mayor.
- Rayos: #FFD68C al 28 % (claro) / #E8C46B al 8 % (oscuro).
- Cordillera lejana: #B9C8E0 al 50 % (claro) / #0F1E36 al 80 % (oscuro).
  Cercana: #8FA6C8 al 45 % (claro) / #0A1528 al 90 % (oscuro).
- Nubes: blanco al 35 % (claro) / #8FA3C8 al 8 % (oscuro).

Con el amanecer encendido, los textos que van directo sobre el fondo se
afirman (como en el portal) para seguir por encima de 4,5:1. El halo y los
rayos del modo oscuro van tenues a propósito: con más intensidad el texto
blanco bajaba de 4,5:1 (medido con el peor punto: halo, rayos y nube sobre
el horizonte de la mañana). El disco del sol en modo oscuro va al 30 %: es lo único que
no alcanza 4,5:1 si un texto suelto le cae encima (queda en 3,7:1 con el
blanco), por eso los textos largos van sobre tarjetas. En la web las tarjetas se vuelven de vidrio
esmerilado (blanco al 62 % / #0A1220 al 55 %).

## 2. Monitoreo de administradores (solo la cuenta principal)

Rutas de la API con `AdminOriginGuard, AdminAuthGuard, RootRoleGuard,
RootDeviceGuard`. Fechas `AAAA-MM-DD`, días y horas en hora de Colombia
(`America/Bogota`). Sin `from`/`to`: últimos 30 días. Máximo 366 días.

### Categorías

| clave     | etiqueta            | qué entra                                                        |
|-----------|---------------------|------------------------------------------------------------------|
| acceso    | Accesos             | ingresos, salidas, solicitudes de acceso, dispositivos propios  |
| fallido   | Intentos fallidos   | contraseña mala, bloqueos, número equivocado, accesos negados    |
| anuncios  | Anuncios            | anuncios generales y de iglesia                                  |
| eventos   | Eventos             | eventos y tipos de evento                                        |
| informes  | Informes            | informes y sus documentos                                        |
| iglesias  | Iglesias            | fichas, directivos, estudios                                     |
| cuentas   | Cuentas y permisos  | invitaciones, permisos, cuentas, dispositivos revocados          |
| portal    | Portal              | apariencia del portal                                            |
| perfil    | Perfil              | foto de perfil                                                   |
| otros     | Otros               | lo que no cae en las anteriores                                  |

"Cambios" = anuncios + eventos + informes + iglesias + cuentas + portal + perfil.

### `GET /admin/monitoring/overview?from&to`

```json
{
  "desde": "2026-11-08",
  "hasta": "2026-12-07",
  "generado": "2026-12-07T15:00:00.000Z",
  "dias": ["2026-11-08", "..."],
  "categorias": [{ "clave": "anuncios", "etiqueta": "Anuncios", "total": 12 }],
  "totales": {
    "acciones": 120, "cambios": 80, "ingresos": 20, "fallidos": 3,
    "adminsConActividad": 4, "enLinea": 1, "alertas": 2
  },
  "serie": [{ "dia": "2026-11-08", "total": 3, "cambios": 2, "ingresos": 1, "fallidos": 0 }],
  "mapaCalor": [[0, 0, "...24 horas"], "...7 filas, la 0 es lunes"],
  "admins": [
    {
      "id": "uuid", "username": "pastor", "displayName": "Pastor X",
      "role": "ADMIN", "isActive": true, "profilePhotoUrl": null,
      "creado": "ISO", "ultimoIngreso": "ISO | null", "ultimaActividad": "ISO | null",
      "estado": "en_linea | reciente | inactivo | desactivado",
      "iglesias": [{ "id": "uuid", "name": "IGLESIA ..." }],
      "permisos": { "globales": ["MANAGE_ANNOUNCEMENTS"], "porIglesia": 3 },
      "dispositivos": { "total": 2, "activos": 1, "web": 1, "app": 1 },
      "totales": { "acciones": 40, "cambios": 30, "ingresos": 5, "fallidos": 0 },
      "porCategoria": { "anuncios": 10, "eventos": 0 },
      "serie": [0, 1, 0],
      "ultimaAccion": { "actionType": "ANNOUNCEMENT_CREATED", "etiqueta": "Publicó un anuncio",
                        "descripcion": "...", "categoria": "anuncios", "createdAt": "ISO" },
      "ips": 2
    }
  ],
  "alertas": [
    {
      "id": "texto estable", "nivel": "alta | media | baja", "tipo": "fallidos_repetidos",
      "titulo": "3 intentos fallidos de @pastor", "detalle": "...",
      "adminId": "uuid | null", "adminNombre": "Pastor X | null", "createdAt": "ISO"
    }
  ]
}
```

- `estado`: `en_linea` si algún dispositivo aprobado se vio en los últimos
  5 minutos; `reciente` si tuvo actividad en los últimos 7 días; `inactivo`
  si no; `desactivado` si la cuenta está apagada.
- `serie` de cada admin: acciones por día, alineada con `dias`.
- Los admins vienen ordenados: en línea primero, luego por última actividad.

Alertas (dentro del rango):

| tipo                 | nivel | cuándo                                                             |
|----------------------|-------|--------------------------------------------------------------------|
| fallidos_repetidos   | alta  | 3 o más intentos fallidos de la misma cuenta (o usuario) en un día |
| acceso_denegado      | media | intentó entrar a zonas de la principal, o desde otro origen        |
| numero_equivocado    | media | eligió el número equivocado al aprobar un ingreso                  |
| cuenta_desactivada   | media | intentó entrar con la cuenta desactivada                           |
| demasiados_intentos  | media | lo frenó el límite de intentos                                     |
| borrados_en_lote     | media | 5 o más borrados de la misma cuenta en un día                      |
| fuera_de_horario     | baja  | cambios entre las 00:00 y las 05:00                                 |
| dispositivo_nuevo    | baja  | se vinculó un dispositivo nuevo                                    |
| ip_nueva             | baja  | ingresó desde una dirección que no había usado antes               |
| sin_actividad        | baja  | cuenta activa sin actividad en 30 días                              |

### `GET /admin/monitoring/timeline?from&to&actor&categoria&q&soloAlertas&antes&limite`

`limite` por defecto 50, máximo 200. `antes` = `createdAt` ISO del último
renglón recibido (paginación hacia atrás). `q` busca en la descripción.

```json
{
  "items": [
    {
      "id": "uuid", "createdAt": "ISO", "actionType": "ANNOUNCEMENT_CREATED",
      "etiqueta": "Publicó un anuncio", "categoria": "anuncios",
      "descripcion": "...", "targetType": "ANNOUNCEMENT", "targetId": "uuid | null",
      "iglesia": { "id": "uuid", "name": "..." },
      "actor": { "id": "uuid", "displayName": "...", "username": "...", "role": "ADMIN" },
      "dispositivo": { "id": "uuid", "nombre": "Chrome en Windows", "tipo": "WEB" },
      "ip": "1.2.3.4", "navegador": "Chrome en Windows", "alerta": false
    }
  ],
  "siguiente": "ISO | null"
}
```

### `GET /admin/monitoring/accounts/:id?from&to`

```json
{
  "admin": { "...igual que en overview..." },
  "dias": ["..."],
  "serie": [{ "dia": "...", "total": 0, "cambios": 0, "ingresos": 0, "fallidos": 0 }],
  "mapaCalor": [["7x24"]],
  "porCategoria": [{ "clave": "anuncios", "etiqueta": "Anuncios", "total": 3 }],
  "acciones": [{ "actionType": "ANNOUNCEMENT_CREATED", "etiqueta": "Publicó un anuncio", "total": 3 }],
  "iglesias": [{ "id": "uuid", "name": "...", "total": 4 }],
  "dispositivos": [
    { "id": "uuid", "nombre": "...", "tipo": "WEB", "estado": "APPROVED",
      "navegador": "Chrome en Windows", "ip": "...", "ultimaVez": "ISO | null",
      "creado": "ISO", "enLinea": false }
  ],
  "ips": [{ "ip": "...", "veces": 4, "ultimaVez": "ISO" }],
  "horario": { "primeraHora": "07:12", "ultimaHora": "21:40", "horaPico": 9, "diasActivos": 12 },
  "alertas": ["...igual que en overview, solo de esta cuenta..."]
}
```

`primeraHora` y `ultimaHora` son la hora más temprana y la más tardía en
que la cuenta hizo algo dentro del rango (hora de Colombia).
