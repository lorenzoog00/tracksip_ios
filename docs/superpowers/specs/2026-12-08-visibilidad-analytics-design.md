# Visibilidad: quién usa la app, qué hace y qué falla

## Para qué
Ver cuántos usuarios hay cada día, qué hacen, y si fallan el SMS, las subidas u
otras llamadas.

## Hoy
Sin analytics de uso. Solo Crashlytics. El tablero de números cuenta como activo
a quien refrescó sesión (Firebase Auth).

## Opciones consideradas
- **Firebase Analytics (elegida):** gratis y ya se usa Firebase; tablero limitado.
- **PostHog:** mejor recorrido por usuario; otro proveedor.
- **Eventos propios en Firestore:** habría que construir y mantener el tablero.

## Qué se construye
- SDK de Firebase Analytics sin identificador publicitario (IDFA).
- Un solo archivo con todos los eventos como `enum`; las vistas no escriben
  nombres de eventos a mano.
- Se identifica al usuario con su uid, igual que en Crashlytics.

| Evento | Datos |
|---|---|
| `night_started`, `drink_logged` | ninguno |
| `photo_upload_started`, `_ok`, `_failed` | paso y código de error |
| `sms_code_requested`, `_sent`, `sms_verified`, `sms_failed` | paso y código de error |
| `friend_request_sent`, `friend_request_accepted` | ninguno |
| `report_requested` | tipo de reporte |
| `backend_call_failed` | nombre de la función, código y estado HTTP |

`backend_call_failed` se registra en `callFunction`, así cubre todas las funciones
desde un solo punto. Los fallos de SMS y de fotos van además a Crashlytics como
errores no fatales, para ver el detalle.

**Nunca en un evento:** BAC, qué o cuánto se bebió, teléfono, nombre, usuario,
texto escrito por la persona ni mensajes de error completos.

## Dónde se ve
En la consola de Firebase: usuarios activos, retención y dos embudos (SMS y
fotos). Los parámetros `step`, `code` y `function` se registran como dimensiones
para poder filtrar.

## Privacidad
Actualizar `PrivacyInfo.xcprivacy`, las etiquetas de App Store y la página
`tracksip.online/policy` antes de publicar.

## Lo que hace el dueño
Activar Google Analytics en el proyecto de Firebase (implica aceptar términos),
actualizar las etiquetas de App Store y aprobar la versión.

## Fuera de alcance
Alertas por estos eventos, exportar a BigQuery, cambiar el tablero de marketing.
Las alertas del backend están en `2026-12-08-backend-resiliencia-design.md`.

## Cómo se sabe que funcionó
En DebugView aparecen los eventos al usar la app, incluido un SMS y una subida
que fallen a propósito, y ninguno lleva datos de la lista prohibida. Las pruebas
cubren los nombres y parámetros del `enum`.

## Límites
Solo reporta quien actualice la app. Los informes tardan horas en aparecer.
