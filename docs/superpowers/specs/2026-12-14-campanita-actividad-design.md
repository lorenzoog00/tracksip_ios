# Campanita de actividad: diseño

Fecha: 2026-12-14 · Rama: `feat/activity-bell` (desde `dev`) · Sale en 1.0.27, junto con el PR #154

## Por qué

El dueño: «quiero el botón de campanita, este botón te dirá en qué foto te comentaron, como toda tu actividad, para tener visibilidad, porque ves que alguien te puso algo en una foto y no sabes cuál es. Hay que hacerlo serio, quiero que sea algo cabrón».

Hoy un push de comentario abre `NightThreadSheet` encima del feed, y esa hoja no enseña la foto: solo dice "Your photo". Con varias fotos en la noche, no sabes de cuál hablan. La campanita junta toda tu actividad en un lugar, cada fila enseña su foto, y tocar la fila (o el push) te lleva a esa foto con el comentario a la vista.

## Lo que decidió el dueño

- **Qué entra (opción C):** comentarios y reacciones en tus fotos; respuestas y menciones en fotos de otros; solicitudes de amistad que te llegan y las que te aceptan. No entran "@x started a night" (eso ya está en Live now) ni "@x is on TrackSip".
- **Dónde va (opción B):** un botón redondo de vidrio arriba a la derecha de Social, en la misma fila que la píldora de la noche, sin título. Sin noche, la campanita queda sola en esa esquina. Solo en Social.
- **Visto y no visto, como Instagram:** el número cuenta lo que llegó desde la última vez que abriste la campanita; abrirla lo pone en cero; lo nuevo sale en dorado solo esa vez; abrir un push cuenta como visto para su fila.
- **Cómo se construye: enfoque 1** (ver Enfoques). Se le explicó y dijo que siguiera.

Propuestas que se le hicieron y no objetó (cuentan como decididas):

- El mismo número sale en el ícono de Social de la barra de abajo y en el ícono de TrackSip en la pantalla de inicio.
- Los pushes abren lo mismo que su fila; el push de una solicitud abre la campanita.
- Una fila de foto dura lo mismo que su foto: cuando la foto se borra (a las 24 h de que acaba la noche, o porque su dueño la borró), la fila también se va. No se guardan copias de comentarios.
- Una solicitud que rechazas se quita en ese momento.

## Metas

1. La campanita en Social con el número de lo no visto.
2. La lista "Activity" con las seis clases de fila de abajo; cada fila dice quién hizo qué y enseña la foto.
3. Tocar una fila de foto abre esa foto, con el comentario marcado y a la vista, y desde ahí puedes contestar o reaccionar.
4. Los pushes llevan a donde lleva su fila.
5. El mismo número en la campanita, en el ícono de Social y en el ícono de la app.

## No metas

- Filas para noches. Las noches no llevan reacciones ni comentarios (decisión anterior del dueño); las apps viejas que todavía comentan una noche siguen mandando su push, sin fila.
- "@x started a night", "@x is on TrackSip" y los anuncios de versión.
- Campanita en Search o Settings.
- Botón "Mark all as read", borrar filas a mano o switches nuevos en Notifications. Los switches que ya existen siguen mandando sobre los pushes, no sobre las filas.
- Traducir la app: los textos de la app van en inglés, como todo lo demás.
- Rellenar filas de comentarios o reacciones que pasaron antes de este release.

## Anti-metas (sería un fracaso aunque funcione)

- Un número que se queda pegado, por ejemplo en el ícono de la app de una versión que no sabe borrarlo.
- Filas que abren "This photo is no longer available" más que rara vez.
- Ver algo de alguien con quien hay un bloqueo, en cualquier sentido.
- Que un comentario sobreviva a su foto.
- Costo recurrente de más de unos centavos, o un servidor prendido.
- Romper la 1.0.26 o anteriores: sus pushes y sus rutas siguen igual.

## Restricciones

- Solo serverless: Cloud Functions v2 (Node 24), Firestore, Storage. El dueño paga todo.
- Lo social es efímero:
  - Una noche compartida vence 24 h después de terminar (o de la última bebida).
  - Desde ese momento sus fotos y threads no se pueden leer, ni siquiera el dueño.
  - Después los borran `cleanupThreads`, `cleanupEndedThread` y `sweepNightPhotos`, más el TTL.
- El backend se despliega solo con el workflow deploy-backend, después de que el release entra a `main` y el dueño aprueba. Nunca a mano.
- No hay toolchain de Swift en la máquina de trabajo; el job de macOS del PR es la primera compilación.
- El módulo de la app usa MainActor por defecto y el target de pruebas no, así que las pruebas que tocan stores llevan `@MainActor`.
- El target de pruebas lista sus archivos a mano, así que las pruebas van en archivos ya registrados.
- Cada archivo Swift nuevo de la app se registra en `project.pbxproj`.
- PR #154 toca `FirebaseManager.swift` cerca de `checkEmailVerified`. Aquí solo se toca `pushFeatures`.

## Enfoques

1. **Buzón por persona, escrito por las mismas funciones que guardan cada evento (elegido).**
   - `reactToNight`, `addComment`, `sendFriendRequest` y `respondToFriendRequest` ya saben a quién avisar y a quién no (visibilidad, bloqueos).
   - Escriben la fila en el buzón de cada quien antes de mandar el push. Así el push lleva el número exacto para el ícono, y la app escucha un solo lugar en vivo.
   - Lo que cuesta: cada camino de borrado tiene que limpiar sus filas. Todos los borrados de fotos y noches pasan por tres funciones que ya existen; ahí mismo se borran las filas, y queda TTL de respaldo.
2. **El mismo buzón, escrito por triggers sobre cada comentario, reacción o solicitud.** Atrapa cualquier camino por sí solo, pero:
   - la fila llega uno o dos segundos después del push, así que el número del ícono saldría uno atrasado;
   - cada evento corre dos funciones;
   - la lógica de quién recibe qué (respuesta, mención, bloqueos) quedaría duplicada lejos de donde se deciden los pushes.
3. **Sin buzón: una función arma la lista al abrir la campanita.** No guarda nada nuevo, pero tarda en abrir. El número no se mueve solo: habría que preguntarle al servidor a cada rato, lo que gasta batería y dinero. Además, las respuestas y menciones en fotos de otros salen caras de buscar. Descartado.

## Diseño

### Datos en Firestore

`activity/{uid}` es el estado de tu campanita:

| Campo | Qué es |
|---|---|
| `seen_at` | Timestamp de la última vez que abriste la campanita. Lo escribe la app con `serverTimestamp()`. |

`activity/{uid}/items/{itemId}` es una fila. Solo la escriben las funciones; la app solo la lee y la marca como abierta.

| Campo | En qué filas | Qué es |
|---|---|---|
| `kind` | todas | `reaction`, `comment`, `reply`, `mention` o `accepted` |
| `at` | todas | ms del evento más nuevo de la fila |
| `opened` | todas | `false` al escribir o reavivar la fila; la app lo pone en `true` al abrirla por push o al tocarla |
| `expires_at` | todas | Timestamp para TTL (respaldo) |
| `from`, `from_name` | todas menos `reaction` | uid y username de quien lo hizo |
| `thread`, `owner`, `owner_name`, `started_at`, `photo_id` | de foto | qué foto es; `thread` es la llave del thread (`{owner}_{startedAt}_{photoId}`) |
| `thumb_url`, `preview` | de foto | `main_feed_url` (o `main_url`) y el `preview` de 32 px del post. Las URLs llevan su token y no cambian. |
| `comment_id`, `text` | `comment`, `reply`, `mention` | el comentario (máximo 200 caracteres, como se guardó) |
| `reactors`, `count`, `emojis` | `reaction` | los reactores más nuevos (`uid`, `username`, `emoji`; máximo 3), cuántas personas son en total y el conteo por emoji |

Los ids son fijos, para que escribir dos veces no duplique y para poder borrar sin buscar:

- `r_{thread}` para las reacciones de una foto: una fila por foto, en el buzón del dueño.
- `c_{commentId}` para un comentario: una fila por persona avisada, en el buzón de cada una.
- `a_{uid}` para "te aceptó".

**Las solicitudes pendientes no se guardan como filas.** La app las saca de `friend_requests` (`to == yo`), que `FriendsStore` ya escucha y que ya tiene `created_at`. Así aparecen también las que estaban pendientes antes del release. Además desaparecen solas al aceptar, rechazar, cancelar, bloquear o borrar la cuenta, sin código de limpieza. Esto es decisión mía (ver abajo).

### Cuándo se escribe cada fila

**Reacción** (`reactToNight`, solo en fotos):
- Rehace la fila `r_{thread}` del dueño en una transacción: lee el resumen del thread y las reacciones más nuevas, y escribe la fila.
- Una reacción nueva o cambiada reaviva la fila (`at = ahora`, `opened = false`).
- Quitar una reacción actualiza nombres y conteo sin reavivarla. Si ya no queda nadie, borra la fila.
- No hay fila cuando el dueño reacciona a su propia foto, y el dueño no cuenta entre los reactores.
- Los nombres que enseña la fila dejan fuera a quien tenga un bloqueo con el dueño.
- Diez 🍻 en una foto son una sola fila y cuentan como uno en el número.

**Comentario** (`addComment`, solo en fotos):
- Escribe una fila `c_{commentId}` para cada destinatario que ya decide `pushComment`:
  - el dueño recibe `comment` (si no es el autor);
  - quien comentó antes en esa foto recibe `reply`;
  - el mencionado recibe `mention`.
- El autor nunca recibe fila. Se salta a quien ya no ve la noche y a quien tiene un bloqueo con el autor.
- Las filas se escriben antes de los pushes, para que el número del push ya las cuente.
- Las preferencias de notificación no cambian las filas.

**Aceptación** (`respondToFriendRequest` con `accept`, y `sendFriendRequest` cuando la otra persona ya te había mandado solicitud): fila `a_{uid}` en el buzón de quien mandó la solicitud. Dura 7 días.

Si escribir una fila falla, se registra el error y el evento sigue: el comentario o la reacción ya están guardados y son la fuente de verdad, igual que con los pushes.

### Cuándo se borra

| Pasa esto | Se borra o cambia |
|---|---|
| Se borra un thread de foto (la foto se borró; la noche venció, se borró o se hizo incógnito; o se borró la cuenta del dueño) | Todas las filas con ese `thread`, en todos los buzones (consulta de grupo por `thread`), justo antes del `recursiveDelete` del thread. Todos esos caminos pasan por tres funciones: `removePost` y `deletePhotosOfNight` (`night-photos.js`), y `deleteThreadsFor` (`interactions.js`). Las dos primeras corren dentro de `cleanupThreads` y `cleanupEndedThread`, que ya se reintentan solas, o en el `deleteNightPhoto` del propio dueño. No hay trigger nuevo: una función nueva con reintento haría fallar el deploy normal (pide `--force`). |
| Se borra un comentario | Sus filas `c_{commentId}`, en todos los buzones |
| Alguien quita su reacción | Se rehace `r_{thread}` |
| Bloqueo | Las filas entre los dos, en ambos sentidos, y se rehacen las filas de reacción afectadas |
| Se quita una amistad | Las `a_` entre los dos |
| Se borra una cuenta | Su buzón completo. En los buzones de otros: sus filas de comentario y sus `a_`, y se rehacen las filas de reacción donde estaba. |
| Respaldo | TTL en `items.expires_at`: las filas de foto vencen cuando vence su thread (noche + 48 h); las `a_`, a los 7 días |

Además, **la app solo enseña las filas de foto cuya noche sigue visible**, igual que el feed. Para eso usa la lista de noches que ya tiene `FriendsStore` (las tuyas y las de tus amigos). Así, una noche vencida no deja filas muertas mientras el TTL la alcanza, que puede tardar hasta un día.

### Visto y no visto

- Una fila está **sin ver** si `at > seen_at` y `opened == false`. Una solicitud pendiente está sin ver si `created_at > seen_at`.
- **El número** es cuántas filas visibles están sin ver, más las solicitudes sin ver. Sale igual en la campanita, en el ícono de Social y en el ícono de la app; arriba de 99 dice "99+".
- **Abrir la campanita** escribe `seen_at` y pone el número en cero.
  - Lo que estaba sin ver queda en la sección "New", en dorado, mientras la pantalla esté abierta.
  - Lo que llegue con la pantalla abierta entra a "New".
  - Al salir se vuelve a escribir `seen_at`.
- **Abrir un push o tocar una fila** pone `opened: true` en esa fila. El push de una solicitud abre la campanita, y con eso ya cuenta como vista.
- **Ícono de la app:**
  - Cada push de actividad lleva `aps.badge` con el número, calculado en el servidor justo después de escribir la fila. Son dos `count()`: filas `opened == false && at > seen` y solicitudes `to == uid && created_at > seen`.
  - Va solo a teléfonos que registraron el feature `"activity"`, así que la 1.0.26 nunca recibe un número que no sabría borrar.
  - Con la app abierta, la app pone el badge con su propio número; al cerrar sesión lo pone en 0.
  - Los demás pushes (noche empezada, contactos, versión nueva) no llevan `badge` y no lo tocan.
  - Si el switch de un tipo de push está apagado, no hay push, y el ícono se pone al día la próxima vez que se abre la app.
  - Si el conteo falla, por ejemplo mientras se construye un índice nuevo, el push sale sin `badge`. Nunca se queda sin mandar.
  - **Permiso de badge.** Hoy, el recordatorio de agua y el "Notify me" de What's new piden permiso solo para `[.alert, .sound]`, y únicamente el permiso de solicitudes incluye `.badge`. Desde 1.0.27, todos los permisos piden también `.badge`. iOS no vuelve a preguntar a quien ya contestó. Quien dio permiso sin badge no verá el número en el ícono de la app, pero sí en la campanita y en la barra. No se agrega ningún aviso para ir a Ajustes.

### Pushes

Los textos de hoy no cambian. Lo nuevo va solo a teléfonos con `"activity"`, y la 1.0.26 lo ignora:

- **Reacción, comentario, respuesta y mención en foto:** `route` sigue siendo `"thread"`. Se agregan `item` (el id de la fila) y, en comentarios, `comment_id`. La app nueva abre la pantalla de la foto con ese comentario marcado y pone `opened` en la fila.
- **Solicitud:** `route` sigue siendo `"friends"` y se agrega `kind: "request"` (más el `username` que ya trae). La app nueva abre la campanita, baja hasta esa solicitud y la hace latir una vez en dorado; la 1.0.26 sigue abriendo My Friends.
- **Aceptación:** `route` sigue siendo `"friends"` y se agrega `kind: "accepted"`. La app nueva abre el perfil de esa persona (por `username`, que el push ya trae) y marca la fila; la 1.0.26 sigue abriendo My Friends.
- `PUSH_FEATURES` (servidor) y `FirebaseManager.pushFeatures` (app) agregan `"activity"`.

### Reglas e índices

```
match /activity/{uid} {
  allow get: if owner(uid);
  allow create, update: if owner(uid)
      && request.resource.data.keys().hasOnly(['seen_at'])
      && request.resource.data.seen_at == request.time;
  match /items/{itemId} {
    allow read: if owner(uid);
    allow update: if owner(uid)
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly(['opened'])
        && request.resource.data.opened == true;
  }
}
```

Nadie más lee ni escribe. Crear y borrar filas es solo del servidor.

Índices nuevos en `firestore.indexes.json`:
- `fieldOverrides` de grupo de colección para `items.thread` y `items.comment_id` (y `items.from`, si el borrado de cuenta lo usa).
- TTL en `items.expires_at`.
- Compuestos `items (opened ASC, at ASC)` y `friend_requests (to ASC, created_at ASC)` para los conteos.
- La lista ordenada por `at` usa el índice simple.

### La app

El mockup aprobado está en `2026-12-14-campanita-actividad-mockup.html`, junto a este documento: la opción B, la lista y la pantalla de la foto. Si el mockup y este texto no coinciden, manda este texto.

**Campanita (`ActivityBellButton`)**
- Un círculo de vidrio (`AppTabBarMaterial`) de 36 pt, con área de toque de 44 pt.
- Va a la derecha de la fila de la píldora, solo en la raíz de Social. Sin noche, esa fila sigue existiendo, con solo la campanita a la derecha y su propia altura, y la fila Live now empieza debajo. La campanita no flota encima del feed.
- Lleva el mismo globo rojo con número que hoy usa la barra para las solicitudes.
- Tocarla empuja `ActivityView` en el `NavigationStack` de Social.
- Accesibilidad: "Activity, 3 new".

**`ActivityStore`** (`@MainActor`, vive desde que hay sesión con username, como `FriendsStore`)
- Escucha `activity/{yo}` y `activity/{yo}/items` ordenado por `at` descendente, con límite de 100.
- Mezcla las solicitudes pendientes de `FriendsStore`, que necesita guardar su `created_at`.
- Filtra las filas de noches que ya no se ven y las de gente bloqueada.
- Expone las filas, `unreadCount`, `markSeen()` y `markOpened(id)`.
- Si las reglas todavía no están desplegadas (permiso denegado), queda vacío sin errores en pantalla.
- La lógica pura (armar filas, texto, quién está sin ver) va en un tipo `nonisolated` con funciones estáticas, como `PhotoFeedOrdering`, para probarla.

**`ActivityView`** (como el mockup aprobado)
- Título "Activity", secciones "New" y "Earlier". Dentro de cada sección, todo va por tiempo, lo más nuevo arriba, solicitudes incluidas. Ninguna fila se fija arriba.
- Cada fila lleva:
  - el avatar (`AvatarView`), o dos encimados en las reacciones;
  - el texto, con nombres en negritas y tiempo corto ("2m", "1h", "3d");
  - a la derecha, la foto chiquita (`thumb_url` vía `FeedPhotoLoader`, con `preview` mientras carga).
- Textos (inglés):
  - `beto reacted 🍻 to your photo.`
  - `beto and lu reacted to your photo.`
  - `beto, lu and 3 others reacted 🍻 to your photo.` El emoji va después de "reacted"; si hay de los dos, van los dos (`reacted 🍻💧`).
  - `caro commented: "…"`
  - `sofi also commented on beto's photo: "…"`
  - `beto replied on their photo: "…"` (cuando quien comenta es el dueño)
  - `diego mentioned you on ana's photo: "…"`
  - `mike sent you a friend request.` con Accept (dorado) y Decline debajo del texto, del mismo ancho. Al tocar uno cambia en el momento: "Friends ✓", o la fila se va si rechazaste.
  - `ana accepted your friend request.`
- Lista vacía: la campanita en grande, "No activity yet" y "Reactions, comments and friend requests show up here."
- Tocar una fila de foto abre `ActivityPhotoView`; tocar una fila de amistad abre `FriendProfileView` de esa persona.

**`ActivityPhotoView`** (la foto con su conversación)
- Título "Your photo" o "@ana's photo". Arriba, la foto con el mismo `PhotoPostCard` del feed: inset, doble toque 🍻 y menú.
- Al abrir sube `NightThreadSheet` en el tope de 0.55, con un `highlightCommentId` nuevo. Cuando cargan los comentarios, baja hasta ese comentario y lo marca en dorado mientras la hoja está abierta.
- Las filas de reacción abren la hoja sin marcar nada.
- La foto sale de `PhotoFeedStore` si ya está cargada; si no, se lee su doc.
- Si ya no existe: "This photo is no longer available". Si el comentario se borró, la hoja abre normal.

**Pushes en la app**
- `PushRoute.thread` gana `commentId` e `itemId` opcionales.
- El `.friends` de hoy se divide en tres casos: solicitud (abre la campanita), aceptación (abre el perfil) y el caso viejo sin `kind` (My Friends).
- `openPendingThread()` deja de presentar la hoja suelta sobre el feed: empuja `ActivityPhotoView`, con el mismo reinicio de stack y la misma espera de hoy.

**Barra e ícono**
- El globo rojo del ícono de Social pasa de "solicitudes pendientes" a `unreadCount`. El punto verde de "amigos afuera" se queda cuando no hay nada sin ver.
- La fila "N friend requests" de Social se queda como está.
- La app pone `UNUserNotificationCenter.setBadgeCount` con el número mientras está activa.

### Pulido

El dueño pidió "algo cabrón", así que:
- Cuando llega algo con Social en pantalla, la campanita se mece (un "ring" corto) y el globo hace "pop".
- La foto chiquita aparece desde el `preview` borroso.
- Al abrir desde un push, el comentario marcado late una vez en dorado.
- Las filas responden al toque.
- Con Reduce Motion activado, nada se mece ni late: los cambios son directos.
- Sin vibración por actividad que el usuario no provocó.

### Compatibilidad y despliegue

- La 1.0.26 y anteriores no cambian: sin badge, mismas rutas, mismos textos. Las filas se escriben también para sus usuarios; no les estorban, y cuando actualicen ya tienen su actividad.
- Si la 1.0.27 habla con un backend que todavía no se despliega, la campanita queda vacía y sin número, sin errores.
- Para probarla en TestFlight, el backend tiene que estar desplegado. Eso pasa al entrar el release a `main`, con la aprobación del dueño en deploy-backend.
- No hay funciones nuevas ni política de reintento nueva, así que basta la corrida normal de deploy-backend; no hace falta `force_functions`. Los índices compuestos nuevos tardan unos minutos en construirse, y mientras tanto los pushes salen sin `badge`.

### Costo

| Evento | Costo en Firestore |
|---|---|
| Comentario | Una escritura por persona avisada (casi siempre 1 a 3) |
| Reacción | Una transacción chica: unas lecturas y una escritura |
| Push de actividad | Tres lecturas: el doc y dos `count()` |
| Abrir la campanita | Una escritura |
| Abrir la app | Hasta 100 lecturas, y una más por cada fila nueva |
| Borrar una foto o una noche | Una consulta y unos borrados más, dentro de la función que ya corre |

Con el uso de hoy cabe en la cuota gratis diaria de Firestore y Functions. Con diez veces más gente serían centavos al mes: **menos de 1 USD al mes**, sin servidor prendido.

### Pruebas

- **`node --test`:** `functions/activity.test.js` (nuevo) y casos en `interactions.test.js` y `social.test.js`. Cubren:
  - el fan-out por clase y la regla de destinatarios (autor, bloqueos, visibilidad);
  - la fila de reacción: agrupar, reavivar, quitar, nombres sin bloqueados y que el dueño no cuente;
  - los borrados: comentario, las tres funciones que borran threads, bloqueo, quitar amistad y borrado de cuenta;
  - que el payload del push lleve `badge`, `item` y `comment_id` solo con `"activity"`, y con el número correcto.

  El fake `memoryDb` crece lo que haga falta (`count()`, consultas de grupo).
- **Emulador** (`functions/integration/emulator.test.js`, corre en CI):
  - Reglas de `activity`: solo el dueño lee; `seen_at` solo con `request.time`; `opened` solo a `true`; nadie crea ni borra.
  - Los handlers contra el Firestore real del emulador, para consultas de grupo, `count()` y transacciones.
- **Swift Testing**, en archivos ya registrados:
  - `PushRegistrationTests.swift`: rutas nuevas.
  - `SocialHubTests.swift` o `NightThreadTests.swift`: armar filas, textos, sin ver, filtros y "99+".
  - `AppTabBarTests.swift`: la etiqueta de Social con actividad.

## Decisiones mías (para que el dueño las revise)

1. **Las solicitudes salen de `friend_requests`, no del buzón.** Una solicitud pendiente se queda en la campanita hasta que la contestes, aunque pasen más de 7 días; los 7 días aplican solo a "te aceptó". Se lo dije como "las filas de amistad duran 7 días", y esto lo mejora para las pendientes.
2. **Las respuestas en fotos de otros van una por comentario**, igual que los pushes de hoy. Si en una fiesta se vuelve ruidoso, se agrupan después.
3. **La lista guarda las 100 filas más nuevas.** De todos modos se borran solas en uno a tres días.
4. **Tocar una fila de amistad abre el perfil.** La fila de solicitud trae sus propios botones.
5. **El número llega a "99+".**
6. **Las filas sin ver de una noche ya vencida pueden contar en el número de un push, a lo mucho un día**, mientras el TTL alcanza a la noche. La app lo corrige en cuanto se abre.
7. **Quien dio permiso de notificaciones sin badge no ve el número en el ícono de la app**, porque iOS no deja volver a preguntar. Sí lo ve en la campanita y en la barra. No se agrega ningún aviso para ir a Ajustes.
8. **No hay trigger nuevo para borrar filas.** Se borran en las tres funciones que ya borran fotos y noches, así el deploy normal funciona sin `--force`.
9. **El push de una solicitud abre la campanita en esa solicitud**, que late en dorado una vez. La lista no fija nada arriba: todo va por tiempo.

## Lo que queda al constructor

- Nombres finales de tipos y archivos, y en qué archivo va cada pieza.
- El mecanismo exacto para borrar las filas de una cuenta borrada (consulta de grupo por `from`, o recorrer lo conocido).
- Cómo guarda `FriendsStore` el `created_at` de las solicitudes.
- Cómo se integra la campanita con `LiveNightPillSlot` sin mover la píldora en las otras pestañas.
- Tiempos y curvas de las animaciones, y tamaños exactos dentro de lo dicho.
- Cuántas lecturas hace la transacción que rehace la fila de reacción, mientras respete las reglas de arriba.
