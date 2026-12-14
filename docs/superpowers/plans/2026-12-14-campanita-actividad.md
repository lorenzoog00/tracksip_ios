# Campanita de actividad: plan de construcción

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Una campanita en Social con el número de lo no visto, la lista "Activity" (reacciones, comentarios, respuestas, menciones, solicitudes y aceptaciones, cada una con su foto) y la pantalla de la foto con el comentario marcado. Los pushes llevan al mismo lugar y ponen el mismo número en el ícono de la app.

**Architecture:** Hay un buzón por persona, `activity/{uid}/items`. Lo escriben las mismas funciones que guardan cada evento (`reactToNight`, `addComment`, `sendFriendRequest` y `respondToFriendRequest`), justo antes de mandar el push. Toda la lógica del buzón vive en `functions/activity.js`, que no importa `interactions.js` para no hacer un require circular. Las filas se borran en las funciones que ya borran fotos, comentarios, amistades, bloqueos y cuentas, y el TTL queda de respaldo. La app escucha el buzón en `ActivityStore` y mezcla las solicitudes pendientes de `FriendsStore`. La lógica pura (filas, textos, qué está sin ver) va en `Activity.swift`.

**Tech Stack:**
- Backend: Cloud Functions v2 en Node 24, Firestore (Admin SDK), `node:test` y el emulador de Firestore (`@firebase/rules-unit-testing`).
- App: SwiftUI en iOS 18, FirebaseFirestore y Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-14-campanita-actividad-design.md`, con su mockup `2026-12-14-campanita-actividad-mockup.html`. Si el plan y el diseño no coinciden, manda el diseño, salvo lo que el plan marca como "decisión del plan".

## Global Constraints

**Infraestructura**
- Solo serverless: Cloud Functions v2 (Node 24), Firestore y Storage. El dueño paga todo; el costo recurrente debe quedar en menos de 1 USD al mes.
- No hay funciones nuevas, ni triggers nuevos, ni cambios de política de reintento. Una función nueva con reintento haría fallar el deploy normal, porque pide `--force`.
- El backend se despliega solo con el workflow deploy-backend, después de que el release entra a `main` y el dueño aprueba. Nunca a mano.

**Backend**
- `functions/` sigue el estilo de eslint `google`:
  - comillas dobles y `max-len` de 80;
  - cada `function` declarada lleva JSDoc con `@param` y `@return` (`require-jsdoc` y `valid-jsdoc`).
- Los comentarios y el JSDoc van en inglés.
- Escribir una fila nunca hace fallar el evento ni se salta su push. El error se registra con `console.error` y el evento sigue.
- Borrar filas dentro de las tres funciones que borran threads (`removePost`, `deletePhotosOfNight` y `deleteThreadsFor`) sí propaga el error, para que se reintente.
- Los pushes de hoy no cambian para los teléfonos sin el feature `"activity"`.

**App**
- La app no tiene traducciones: todo texto nuevo va en inglés.
- Swift:
  - El módulo de la app es MainActor por defecto. Los tipos puros llevan `nonisolated`.
  - Las pruebas que tocan stores llevan `@MainActor`.
- Registro de archivos:
  - Cada archivo Swift nuevo de la app se registra en `siptrack.xcodeproj/project.pbxproj` con cuatro entradas: PBXBuildFile, PBXFileReference, el hijo en su grupo y la entrada en la fase Sources del target `siptrack`.
  - Las pruebas de Swift van en archivos ya registrados en el target de pruebas.
- Sin toolchain de Swift en esta máquina. El job de macOS del PR es la primera compilación, y las pruebas de Swift solo corren en CI.
- El PR #154 toca `FirebaseManager.swift` cerca de `checkEmailVerified`. Aquí solo se toca `pushFeatures`.
- No tocar `EmailVerificationView.swift` ni `AuthSessionTests.swift`.

**Repo**
- El mensaje de commit es de una sola línea, sin cuerpo; un hook rechaza los de varias líneas.
- Commit solo de los archivos de cada tarea. Nunca `git stash`, `reset` ni cambiar de rama.
- La rama es `feat/activity-bell`, en su worktree. El PR va a `dev`.

**Pruebas del backend**
- Antes de la primera prueba de funciones: `cd functions && npm ci`.
- Unitarias: `cd functions && npm test`.
- Lint: `cd functions && npm run lint`.
- El emulador corre solo en CI, porque no hay Java local.

## Review Focus

1. **Teléfonos con 1.0.26 o anteriores.** Su token no tiene `"activity"` y deben recibir exactamente los payloads de hoy: sin `badge`, `item`, `comment_id` ni `kind`. Lo prueban las Tasks 3 y 5.
2. **Pushes con datos mal formados.** Si `item`, `comment_id`, `kind` o `username` faltan o vienen mal, el push abre lo mismo que en 1.0.26 (el thread sin marcar, o My Friends) y nunca truena. Lo prueba la Task 12.
3. **Comentarios con saltos de línea o de 200 caracteres.** Caben en la fila: los saltos se vuelven espacios, y el texto lo corta el límite de líneas. Lo prueba la Task 7.
4. **Casos de borde del "sin ver".**
   - Una fila con `at` igual a `seen_at` cuenta como vista.
   - Sin `seen_at` (nunca abrió la campanita), cuenta toda fila no abierta y toda solicitud pendiente.
   - Antes del primer snapshot el número es 0, no un número inflado.

   Lo prueba la Task 7.
5. **Un bloqueado dentro de una fila de reacción agrupada.** Sale de los nombres y del conteo en el teléfono en ese momento, aunque el servidor no haya rehecho la fila. Si no queda nadie con nombre, la fila no se enseña. Lo prueba la Task 7.

## Archivos

| Archivo | Qué hace |
|---|---|
| `functions/activity.js` (nuevo) | Ids de fila; escribir filas de comentario, aceptación y reacción; borrados; número del badge |
| `functions/testing/memory-db.js` (nuevo) | Fake de Firestore en memoria compartido por las pruebas (sale de `interactions.test.js`) |
| `functions/activity.test.js` (nuevo) | Pruebas de `activity.js` |
| `functions/interactions.js` | Filas de comentario y reacción, limpiar al borrar un comentario o threads, `badge`/`item`/`comment_id` en pushes de thread |
| `functions/night-photos.js` | Borrar filas en `removePost` y `deletePhotosOfNight` |
| `functions/social.js` | Fila `a_` al aceptar; limpiar al bloquear o quitar amistad; `kind`/`badge`/`item` en pushes de amistad; `"activity"` en `PUSH_FEATURES` |
| `functions/accounts.js` | Borrar el buzón y las filas de una cuenta borrada; rehacer filas de reacción tocadas |
| `firestore.rules`, `firestore.indexes.json`, `firebase.json` | Reglas de `activity`, índices, TTL; `testing` fuera del deploy |
| `SipTrack/Social/Activity.swift` (nuevo) | Modelos y lógica pura: parse, filas, sin ver, textos, destinos |
| `SipTrack/Social/ActivityStore.swift` (nuevo) | Listeners, `seen_at`, `opened`, número y badge del ícono |
| `SipTrack/Views/Social/ActivityView.swift` (nuevo) | La lista "Activity" y `ActivityBellButton` |
| `SipTrack/Views/Social/ActivityPhotoView.swift` (nuevo) | La foto con su conversación |
| `SipTrack/Social/FriendsStore.swift` | Guarda `created_at` de las solicitudes que llegan |
| `SipTrack/Views/Social/NightThreadSheet.swift` | `highlightCommentId` |
| `SipTrack/Views/AppTabBar.swift`, `SipTrack/Views/AppTabsView.swift` | La campanita en la fila de la píldora; el globo de Social pasa al número de actividad |
| `SipTrack/Views/Social/SocialRootView.swift`, `SipTrack/Views/RootView.swift`, `SipTrack/State/AppState.swift`, `SipTrack/SipTrackApp.swift`, `SipTrack/Core/PushRegistration.swift` | Navegación, rutas de push e inyección del store |
| `Firebase/FirebaseManager.swift` | Solo `pushFeatures` |
| `SipTrack/Core/WaterReminderManager.swift` | Pide `.badge` |

Ids nuevos de `project.pbxproj`. Ninguno existe hoy (`grep -c AC71B0E1` da 0). Las filas `…01`, `…03`, `…05` y `…07` son el PBXFileReference; las `…02`, `…04`, `…06` y `…08` son el PBXBuildFile.

| Archivo | PBXFileReference | PBXBuildFile | Grupo |
|---|---|---|---|
| `Activity.swift` | `AC71B0E1C2D3A4F5E6070801` | `AC71B0E1C2D3A4F5E6070802` | `5A7C1E3D9B2F4A60C8D1E707 /* Social */` |
| `ActivityStore.swift` | `AC71B0E1C2D3A4F5E6070803` | `AC71B0E1C2D3A4F5E6070804` | `5A7C1E3D9B2F4A60C8D1E707 /* Social */` |
| `ActivityView.swift` | `AC71B0E1C2D3A4F5E6070805` | `AC71B0E1C2D3A4F5E6070806` | `5E1C0001000000000000C001 /* Social */` (Views) |
| `ActivityPhotoView.swift` | `AC71B0E1C2D3A4F5E6070807` | `AC71B0E1C2D3A4F5E6070808` | `5E1C0001000000000000C001 /* Social */` (Views) |

Copia el formato de `PhotoFeedStore.swift`. Su PBXBuildFile `8B4E1C2D3F5A6079E1D2C501` está en las líneas 21 y 1457. Su PBXFileReference `…C502` está en las líneas 21, 312 y 644.

Para comprobar el registro: cada id de PBXFileReference aparece 3 veces en el archivo y cada id de PBXBuildFile aparece 2:

```bash
grep -o "AC71B0E1C2D3A4F5E60708[0-9][0-9]" siptrack.xcodeproj/project.pbxproj | sort | uniq -c
```

---

### Task 1: `activity.js`: ids, filas, borrados simples y número del badge

**Files:**
- Create: `functions/testing/memory-db.js`, `functions/activity.js`, `functions/activity.test.js`
- Modify: `functions/interactions.test.js` (importa el fake), `firebase.json` (ignora `testing`)

**Interfaces:**
- Produces (`functions/testing/memory-db.js`):
  - `module.exports = {memoryDb}`. Es el `memoryDb(docs)` de `interactions.test.js:23-91`, movido y ampliado con:
    - `collectionGroup(name)`: docs cuya colección padre se llama `name`, a cualquier profundidad;
    - filtros `>` y `<`;
    - `query.count().get()`, que da `{data: () => ({count})}`;
    - `ref.set(value, options)`, `ref.update(fields)` y `ref.delete()`;
    - `ref.parent`, que da `{id, path, parent: docRef | null}`;
    - `batch()`, con `set`, `update`, `delete` y `commit`.
- Produces (`functions/activity.js`, todo exportado):
  - `ACCEPTED_TTL_MS = 7 * 24 * 60 * 60 * 1000`
  - `REACTION_KEYS = ["beer", "water"]`
  - `itemsRef(db, uid)`: la colección `activity/{uid}/items`.
  - `reactionItemId(thread)` da `"r_" + thread`; `commentItemId(commentId)` da `"c_" + commentId`; `acceptedItemId(uid)` da `"a_" + uid`.
  - `photoOfThread(thread)` da `{owner, startedAt: number, photoId}` para una llave de tres partes, y `null` para la de una noche.
  - `photoFields({thread, ownerName, post})` da `{thread, owner, owner_name, started_at, photo_id, thumb_url, preview}`:
    - `thumb_url` es `post.main_feed_url`, o `post.main_url`, o `null`;
    - `preview` es `post.preview`, o `null`.
  - `writeCommentItem({db, to, kind, from, fromName, commentId, text, photo, now, expiresAt})` escribe `activity/{to}/items/c_{commentId}` con `{kind, at: now, opened: false, expires_at: expiresAt, from, from_name, comment_id, text, ...photo}`.
  - `writeAcceptedItem({db, to, from, fromName, now})` escribe `a_{from}` en el buzón de `to` con `{kind: "accepted", at: now, opened: false, expires_at: Timestamp(now + ACCEPTED_TTL_MS), from, from_name}`.
  - `deleteItemsOfThread({db, thread})` y `deleteItemsOfComment({db, commentId})` son consultas de grupo `collectionGroup("items")` por `thread` o por `comment_id`, y borran cada doc. Los errores se propagan.
  - `deleteAcceptedBetween({db, a, b})` borra `activity/{a}/items/a_{b}` y `activity/{b}/items/a_{a}`.
  - `deleteActivityOf({db, uid})` hace `recursiveDelete(activity/{uid})` y borra cada doc de `collectionGroup("items").where("from", "==", uid)`.
  - `activityBadge({db, uid})` da `Promise<?number>`:
    - `seen` es `seen_at.toMillis()` de `activity/{uid}`, o 0 si falta;
    - suma `count()` de los items con `opened == false && at > seen` y `count()` de `friend_requests` con `to == uid && created_at > seen`;
    - si algo falla, registra el error y da `null`.

- [ ] **Step 1: Mover el fake.** Mueve `memoryDb` a `functions/testing/memory-db.js`, con su JSDoc y las ampliaciones de arriba. En `interactions.test.js`, cámbialo por `const {memoryDb} = require("./testing/memory-db");`. Agrega `"testing"` a `functions.ignore` en `firebase.json`.
- [ ] **Step 2: Confirmar que nada cambió.** Corre `cd functions && npm test`. Todo PASS, como antes del cambio.
- [ ] **Step 3: Escribir las pruebas que fallan** en `functions/activity.test.js`. Usa `T = 1700000000000`, `NOW = T + 10 * 60 * 1000`, `P1 = "photoOne1"` y `THREAD = "A_" + T + "_" + P1`.
  - `"activity: row ids are fixed per photo, comment and friend"`:
    - `reactionItemId(THREAD) === "r_" + THREAD`, `commentItemId("c1") === "c_c1"` y `acceptedItemId("B") === "a_B"`;
    - `photoOfThread(THREAD)` es `{owner: "A", startedAt: T, photoId: P1}`;
    - `photoOfThread("A_" + T)` es `null`.
  - `"activity: a photo row points at the feed copy and its preview"`:
    - con `main_url` y `main_feed_url`, `thumb_url` es la de feed;
    - sin `main_feed_url`, `thumb_url` es `main_url`;
    - sin `preview`, `preview` es `null`.
  - `"activity: a comment row is unopened and carries the comment"`: escribe `kind: "reply"` de C para B. El store tiene `activity/B/items/c_c1`, con todos los campos de arriba y `opened: false`.
  - `"activity: an accepted row lasts seven days"`: `expires_at.toMillis() === NOW + 7 * 24 * 3600 * 1000`.
  - `"activity: the badge counts unopened rows and requests since seen_at"`:
    - Siembra:
      - `activity/A`: `{seen_at: Timestamp.fromMillis(NOW - 10)}`;
      - items de A: uno no abierto en `NOW` (cuenta), uno abierto en `NOW` (no), uno no abierto en `NOW - 10` (no: igual no es mayor) y uno no abierto en `NOW - 20` (no);
      - `friend_requests`: `{to: "A", created_at: NOW}` (cuenta) y `{to: "A", created_at: NOW - 20}` (no).
    - El resultado es `2`.
    - Sin el doc `activity/A`, son `5`: los tres items no abiertos y las dos solicitudes. El abierto no cuenta.
  - `"activity: the badge is null when counting fails"`: un db cuyo `collection()` lanza un error da `null`.
  - `"activity: a thread's or a comment's rows go from every inbox"`:
    - siembra filas con el mismo `thread` en `activity/B` y `activity/C`, y una de otro thread;
    - `deleteItemsOfThread` deja solo la de otro thread;
    - lo mismo para `comment_id` con `deleteItemsOfComment`.
  - `"activity: unfriending removes both accepted rows"`
  - `"activity: a deleted account's inbox and the rows it caused go"`: después de `deleteActivityOf` con `uid: "U"`:
    - no queda nada bajo `activity/U`;
    - `activity/B/items/c_x`, con `from: "U"`, se borró;
    - `activity/B/items/c_y`, con `from: "C"`, sigue.
  - `"activity: reaction keys match the thread's"`: `assert.deepEqual(REACTION_KEYS, Object.keys(require("./interactions").REACTIONS))`.
- [ ] **Step 4: Ver que fallan.** Corre `cd functions && node --test activity.test.js`. Falla con `Cannot find module './activity'`.
- [ ] **Step 5: Implementar** `functions/activity.js` con las firmas de arriba. Solo requiere `firebase-admin/firestore`.
- [ ] **Step 6: Ver que pasan.** Corre `cd functions && node --test activity.test.js && npm test && npm run lint`. Todo PASS, sin errores de lint.
- [ ] **Step 7: Commit**: `git add functions/testing functions/activity.js functions/activity.test.js functions/interactions.test.js firebase.json && git commit -m "Add the activity inbox helpers and a shared in-memory Firestore for tests"`

### Task 2: `activity.js`: la fila de reacción y el bloqueo

**Files:**
- Modify: `functions/activity.js`, `functions/activity.test.js`

**Interfaces:**
- Consumes: Task 1.
- Produces:
  - `hiddenFrom(db, uid)` da `Promise<Set<string>>`: los ids de `blocks/{uid}/blocked/*`, más los `ref.parent.parent.id` de `collectionGroup("blocked").where("uid", "==", uid)`.
  - `rebuildReactionItem({db, thread, now, bump = null})`, donde `bump` es `{ownerName, post, expiresAt}` o `null`. El algoritmo:
    1. `photoOfThread(thread)`. Si es `null`, sale sin hacer nada.
    2. `hidden = await hiddenFrom(db, owner)`, fuera de la transacción.
    3. En una transacción, lee la fila `activity/{owner}/items/r_{thread}` y `night_threads/{thread}/reactions`, ordenado por `at` descendente, con límite de 500.
    4. `people` son las reacciones con `uid !== owner`, `!hidden.has(uid)` y `REACTION_KEYS.includes(emoji)`.
    5. Si `people` está vacío, borra la fila si existe y sale.
    6. Si no hay fila y no hay `bump`, sale: quitar una reacción nunca crea una fila.
    7. `fields = {reactors: people.slice(0, 3).map(({uid, username, emoji}) => ({uid, username, emoji})), count: people.length, emojis: {beer: n, water: m}}`. Solo lleva las llaves con conteo mayor que 0.
    8. Con `bump`, escribe la fila completa: `{kind: "reaction", at: now, opened: false, expires_at: bump.expiresAt, ...photoFields({thread, ownerName: bump.ownerName, post: bump.post}), ...fields}`. Sin `bump`, hace `tx.set(row, fields, {merge: true})`, que conserva `at`, `opened`, `expires_at` y la foto.
  - `deleteItemsBetween({db, a, b})`. Para `[x, y]` en `[[a, b], [b, a]]`:
    1. borra los items de `x` con `from == y` y los items de `x` con `owner == y`;
    2. luego llama `rebuildReactionItem({db, thread})` para cada item de `x` con `kind == "reaction"`.

    Se llama después de que el bloqueo ya está escrito.

- [ ] **Step 1: Escribir las pruebas que fallan.** Siembra: noche de A en T y foto P1. B, C, D y E tienen docs `reactions/{uid}` con `username`, `emoji` y `at` de 1 a 4. `post = {main_url: "https://m", main_feed_url: "https://f", preview: "AAA"}`.
  - `"activity: a new reaction makes the owner's row with the newest three names"`: con `bump`:
    - `count: 4` y `emojis: {beer: 3, water: 1}`;
    - `reactors` son E, D y C, en ese orden;
    - `opened: false`, `at: NOW`, `thumb_url: "https://f"` y `owner_name: "alice"`.
  - `"activity: a new or changed reaction reopens an opened row"`: con la fila `opened: true, at: 5`, un `bump` deja `opened: false, at: NOW`.
  - `"activity: taking a reaction back renames without reopening"`: con la fila `opened: true, at: 5`, borra el doc de E y rehaz sin `bump`. Queda `opened: true, at: 5`, `count: 3`, y `reactors` es D, C, B.
  - `"activity: taking a reaction back never creates a row"`: sin fila y sin `bump`, sigue sin fila.
  - `"activity: the row goes when nobody is left"`: con la fila presente y sin reacciones, se borra.
  - `"activity: the owner never counts"`: con `reactions/A` presente, `count` y `reactors` no incluyen a A.
  - `"activity: people with a block either way are left out"`: con `blocks/A/blocked/B` y `blocks/C/blocked/A`, `reactors` es E, D y `count: 2`.
  - `"activity: a block removes rows both ways and renames reaction rows"`. Siembra:
    - en el buzón de A: `c_1` (`from: "B"`), `c_2` (`owner: "B"`, de otro) y `r_{THREAD}`, donde B es el único reactor;
    - en el buzón de B: `c_3` (`from: "A"`);
    - `blocks/A/blocked/B`.

    `deleteItemsBetween({db, a: "A", b: "B"})` deja vacíos ambos buzones.
- [ ] **Step 2: Ver que fallan.** Corre `cd functions && node --test activity.test.js`. Fallan con `rebuildReactionItem is not a function`.
- [ ] **Step 3: Implementar** `hiddenFrom`, `rebuildReactionItem` y `deleteItemsBetween` como dice el bloque de interfaces.
- [ ] **Step 4: Ver que pasan.** Corre `cd functions && node --test activity.test.js && npm run lint`. PASS.
- [ ] **Step 5: Commit**: `git commit -am "Rebuild the owner's reaction row from the thread, leaving out the owner and blocked people"`

### Task 3: Filas y pushes en `interactions.js`

**Files:**
- Modify: `functions/interactions.js`, `functions/interactions.test.js`

**Interfaces:**
- Consumes: Tasks 1-2.
- Produces:
  - `requirePhoto(...)` da el `data()` del post, o `null` cuando `photoId` es `null`. Antes no daba nada.
  - Un push de thread de foto lleva en `payload` también `item` y, en comentarios, `commentId`.
  - `notifyThread` manda `aps.badge`, `item` y `comment_id` solo a tokens cuyo `features` incluye `"activity"` y solo cuando `payload.item` existe.

Cambios:
- **`reactToNight`**:
  - La transacción da `changed` (`false` en la salida temprana cuando `next === previous`).
  - Después de la transacción, si `changed && photoId !== null && uid !== owner`, llama `rebuildReactionItem`, dentro de un try/catch que registra el error. Lleva `bump`, salvo cuando `outcome.emoji === null`: `{ownerName, post, expiresAt: threadExpiry(night)}`.
  - Luego viene el push de siempre, con `item: reactionItemId(thread)` en fotos.
- **`addComment`** pasa a `pushComment` también `commentId: commentRef.id`, `post`, `night` y `now`.
- **`pushComment`**:
  - Por cada destinatario que pasa `isOwnerOrFriend` y `blockedEitherWay`, y solo en fotos: primero `writeCommentItem({db, to: toUid, kind, from: uid, fromName: viewerName, commentId, text, photo: photoFields({thread, ownerName, post}), now, expiresAt: threadExpiry(night)})`, con su try/catch que registra el error.
  - Después `notifySafely`, con `{...payload, item: commentItemId(commentId), commentId}`.
- **`deleteComment`**: después de la transacción, en fotos, hace `deleteItemsOfComment({db, commentId})`, con un catch que registra el error.
- **`deleteThreadsFor`**: en el loop, calcula `night` primero. Si es un thread de foto, hace `await deleteItemsOfThread({db, thread: thread.id})` antes de su `recursiveDelete`.
- **`notifyThread`**:
  - `const activity = features.includes("activity") && payload.item != null`.
  - Si `activity`, `badge = await activityBadge({db, uid: toUid})`.
  - El push agrega `aps.badge` (si no es `null`), `item` y `comment_id` (si hay `commentId`).

- [ ] **Step 1: Escribir las pruebas que fallan** en `interactions.test.js`, con `nightDb()` y la foto P1.
  - `"a photo comment writes rows for the owner, earlier commenters and mentions before pushing"`:
    - B comenta "first". Después C comenta "hey @dina" con un `notify` que comprueba que la fila del destinatario ya existe cuando lo llaman.
    - Para el comentario de C (con su `id`) quedan:
      - `activity/A/items/c_{id}` con `{kind: "comment", from: "C", from_name: "carla", text: "hey @dina", thread, thumb_url}`;
      - `activity/B/items/c_{id}` con `kind: "reply"`;
      - `activity/D/items/c_{id}` con `kind: "mention"`.
    - No hay nada en `activity/C`.
    - Cada payload lleva `item: "c_" + id` y `commentId: id`.
  - `"no comment row for the author, a blocked person or someone who no longer sees the night"`:
    - con `blocks/B/blocked/C` presente, C comenta después de B y B no recibe fila;
    - con `friendships/A/friends/D` borrado, D mencionado no recibe fila.
  - `"the owner commenting gives earlier commenters a reply from the owner"`: B comenta y luego A comenta. La fila de B es `kind: "reply", from: "A"`.
  - `"a night comment writes no row"`: un comentario sin `photoId` no crea nada bajo `activity/`.
  - `"a photo's reactions keep one row for its owner"`:
    - B 🍻 y C 💧 en P1 dan `activity/A/items/r_A_{T}_photoOne1`, con `count: 2` y `emojis: {beer: 1, water: 1}`;
    - B en P2 da otra fila;
    - el payload de la reacción lleva `item`.
  - `"the owner's own reaction writes no row"`
  - `"taking reactions back renames the row, and the last one removes it"`
  - `"deleting a comment deletes its rows"`
  - `"deleting an owner's threads deletes the rows of their photos"`: con `deleteThreadsFor` no queda ninguna fila con ese `thread` en ningún buzón.
  - `"thread pushes carry badge, item and comment id only to activity phones"`:
    - Siembra `push_tokens/A` con `features: ["threads", "nights", "photos", "activity"]` y una fila no abierta.
    - El push queda así:

      ```js
      {aps: {alert: {body}, sound: "default", "thread-id": THREAD, badge: 1},
        route: "thread", owner: "A", started_at: T, photo_id: P1,
        item: "c_x", comment_id: "x"}
      ```

    - Con `features: ["threads", "nights", "photos"]` es exactamente el payload de hoy, sin `badge`, `item` ni `comment_id` (Review Focus 1).
  - `"a failed badge count still sends the push without a badge"`
  - `"a switched-off push still writes the row"`: con `notification_prefs/A` apagado para comentarios y `notifyThread` como notificador, no se manda nada, pero la fila `c_` de A existe.
- [ ] **Step 2: Ver que fallan.** Corre `cd functions && node --test interactions.test.js`. Fallan las nuevas y las de antes pasan.
- [ ] **Step 3: Implementar** los cambios de arriba.
- [ ] **Step 4: Ver que pasan.** Corre `cd functions && npm test && npm run lint`. PASS.
- [ ] **Step 5: Commit**: `git commit -am "Write activity rows for photo comments and reactions before their pushes"`

### Task 4: Borrar filas cuando se borra una foto o una noche

**Files:**
- Modify: `functions/night-photos.js`, `functions/night-photos.test.js`

**Interfaces:**
- Consumes: `deleteItemsOfThread({db, thread})` (Task 1).

Cambios:
- `removePost` hace `await deleteItemsOfThread({db, thread: `${uid}_${startedAt}_${photoId}`})` justo antes del `recursiveDelete` del thread.
- `deletePhotosOfNight` hace `await deleteItemsOfThread({db, thread: doc.id})` antes del `recursiveDelete` de cada thread de foto.
- Los errores se propagan.

- [ ] **Step 1: Escribir las pruebas que fallan.**
  - Amplía `fakeDb` y `cleanupDb` con `collectionGroup(name)`:
    - devuelve los docs sembrados en una opción nueva, `rows`, con el formato `{path, data}`;
    - cada `ref.delete()` de esos docs registra `{op: "delete", path}` en `calls`;
    - cada consulta queda en un arreglo nuevo, `groupQueries`.

    Las pruebas de hoy siembran `rows: []`, así que sus `calls` no cambian.
  - `"deleting a post removes its activity rows before its thread"`: el `delete` de `activity/B/items/c_x` va antes del `recursiveDelete` de `night_threads/u_{S}_{PID}`.
  - `"a deleted night's photo threads take their activity rows"`: lo mismo con `deletePhotosOfNight`.
- [ ] **Step 2: Ver que fallan.** Corre `cd functions && node --test night-photos.test.js`. Fallan las dos nuevas.
- [ ] **Step 3: Implementar** los dos cambios.
- [ ] **Step 4: Ver que pasan.** Corre `cd functions && npm test && npm run lint`. PASS.
- [ ] **Step 5: Commit**: `git commit -am "Delete a photo's activity rows with its thread"`

### Task 5: Amistades, bloqueos y borrado de cuenta

**Files:**
- Modify: `functions/social.js`, `functions/social.test.js`, `functions/accounts.js`, `functions/accounts.test.js`

**Interfaces:**
- Consumes: Tasks 1-2.
- Produces:
  - `PUSH_FEATURES = ["threads", "nights", "photos", "activity"]`.
  - `notifySafely(notify, toUid, kind, fromUsername, fromUid)` le pasa `fromUid` a `notify` solo si viene. Así los pushes de contacto siguen llamando con 3 argumentos.
  - `notifyFromPushTokens({db, send})` da `(toUid, kind, fromUsername, fromUid)`. Si `kind` es `"request"` o `"accepted"` y el token tiene `"activity"`:
    - agrega `kind` y `aps.badge` (si `activityBadge` no da `null`);
    - en `"accepted"` con `fromUid`, agrega también `item: acceptedItemId(fromUid)`.
  - `sendFriendRequest` y `respondToFriendRequest` aceptan `now = Date.now()`.

Cambios:
- **`sendFriendRequest`**, cuando la otra persona ya había mandado solicitud:
  - `writeAcceptedItem({db, to: toUid, from: uid, fromName: outcome.fromUsername, now})`, con un catch que registra el error;
  - luego `notifySafely(..., "accepted", fromUsername, uid)`.
- **`respondToFriendRequest`** al aceptar:
  - `writeAcceptedItem({db, to: fromUid, from: uid, fromName: outcome.fromUsername, now})`;
  - luego el push con `uid` como cuarto argumento.
- **`removeFriend`**: después del `commit`, `deleteAcceptedBetween`, con un catch que registra el error.
- **`blockUser`**: después del `commit`, `deleteItemsBetween({db, a: uid, b: targetUid})`, con un catch que registra el error.
- **`deleteSocialData`** (`accounts.js`):
  - después del loop de `removeFromThread`, `rebuildReactionItem({db, thread: threadRef.id})` para cada thread tocado que sea de foto (`photoOfThread` no es `null`);
  - luego `deleteActivityOf({db, uid})`, antes de borrar `push_tokens`.
  - Los errores se propagan: el borrado de cuenta no deja nombres.

- [ ] **Step 1: Escribir las pruebas que fallan.**
  - `social.test.js`, `"friend pushes add kind, badge and the accepted row only for activity phones"`, con `memoryDb`:
    - un token con `"activity"`, una solicitud nueva y una llamada `(toUid "B", "request", "alice")` mandan:

      ```js
      {aps: {alert: {body: <PUSH_COPY.request("alice")>}, sound: "default", badge: 1},
        route: "friends", username: "alice", kind: "request"}
      ```

    - `"accepted"` con `fromUid` `"A"` agrega `kind: "accepted"` e `item: "a_A"`;
    - un token sin `features` recibe exactamente `{aps: {alert: {body}, sound: "default"}, route, username}`.
  - `accounts.test.js`:
    - en `"a fresh delete …"` y `"a delete removes the user's threads …"`, `recursiveDeleted` gana `"activity/u1"` justo antes de `"night_photos/u1"`;
    - el `groupQueries` filtrado gana `["items", "from", "==", "u1"]` al final;
    - el `fakeDb` gana `collectionGroup("items")` sin docs.
  - `accounts.test.js`, prueba nueva `"a deleted account leaves no name on a friend's reaction row"`: un thread tocado `night_threads/f1_7_photoOne1` hace que la transacción lea `activity/f1/items/r_f1_7_photoOne1` después de `removeFromThread`. El fake registra las rutas de `tx.get`.
- [ ] **Step 2: Ver que fallan.** Corre `cd functions && node --test social.test.js accounts.test.js`. Fallan las nuevas y las ajustadas.
- [ ] **Step 3: Implementar** los cambios de arriba.
- [ ] **Step 4: Ver que pasan.** Corre `cd functions && npm test && npm run lint`. PASS.
- [ ] **Step 5: Commit**: `git commit -am "Keep the activity inbox in step with friends, blocks and account deletion"`

### Task 6: Reglas, índices y pruebas del emulador

**Files:**
- Modify: `firestore.rules`, `firestore.indexes.json`, `functions/integration/emulator.test.js`

**Interfaces:**
- Consumes: todo lo de las Tasks 1-5.
- Produces:
  - Las reglas del diseño, pegadas tal cual después del bloque `notification_prefs` (líneas 372-382). Usan el helper `owner(uid)` de la línea 9.
  - En `firestore.indexes.json`:
    - `indexes`:

      ```json
      {"collectionGroup": "items", "queryScope": "COLLECTION", "fields": [
        {"fieldPath": "opened", "order": "ASCENDING"}, {"fieldPath": "at", "order": "ASCENDING"}]},
      {"collectionGroup": "friend_requests", "queryScope": "COLLECTION", "fields": [
        {"fieldPath": "to", "order": "ASCENDING"}, {"fieldPath": "created_at", "order": "ASCENDING"}]}
      ```

    - `fieldOverrides`: `items.thread`, `items.comment_id` e `items.from`, cada uno con `COLLECTION` y `COLLECTION_GROUP` ascendentes, como `reactions.uid`.
    - `items.expires_at` con `"ttl": true, "indexes": []`.

- [ ] **Step 1: Escribir las pruebas del emulador.** Agrega `serverTimestamp` al import de `firebase/firestore`.
  - `"activity rules: only the owner reads, seen_at is the server's time, rows only get opened"`. Siembra con las reglas apagadas `activity/alice` y `activity/alice/items/c_1` (`{kind: "comment", opened: false, at: 1}`).
    - alice puede leer el doc y la consulta `orderBy("at", "desc"), limit(100)`. bob no puede leer ninguno de los dos.
    - alice:
      - `setDoc(activity/alice, {seen_at: serverTimestamp()})` pasa;
      - con `Timestamp.fromMillis(1)` falla;
      - con una llave extra falla.
    - `updateDoc(c_1, {opened: true})`:
      - pasa para alice;
      - falla para bob;
      - falla con `opened: false`;
      - falla si cambia también `text`.
    - Crear o borrar un item falla incluso para alice.
  - `"activity: comments and reactions on a photo fill the owner's bell, and deleting them empties it"`. Con `commentsSetup` y `seedPostedPhoto(P1, "A")`:
    - después de `addComment` hay una fila `c_` en A;
    - después de `reactToNight` hay una fila `r_` en A;
    - `deleteComment` y quitar la reacción dejan el buzón vacío;
    - `activityBadge` da los conteos correctos con las consultas reales.
  - `"activity: accepting writes an accepted row; unfriending removes it"`, por los callables de `social`.
  - `"activity: blocking removes rows both ways"`
  - `"activity: an owner deleting a post takes its rows from every inbox"`, por `deleteNightPhoto`.
  - En `"deleting an account removes every social trace of it"` (línea 349): siembra `activity/A` con items y una fila `from: "A"` en el buzón de B, y comprueba que no queda ninguna.
  - Actualiza las aserciones exactas de `notify` en las líneas 1080, 1094 y 1108. Cada `"accepted"` gana el uid de quien acepta como cuarto elemento; por ejemplo, `["A", "accepted", "bobby", "B"]`. Las de `"request"` no cambian.
- [ ] **Step 2: Validar lo local.** Corre `node -e "JSON.parse(require('fs').readFileSync('firestore.indexes.json','utf8'))"` y `cd functions && npm test && npm run lint`. PASS.
- [ ] **Step 3: Commit**: `git commit -am "Add the activity rules, indexes and TTL, with emulator tests"`
- [ ] **Step 4: Abrir el PR en borrador para que CI corra el emulador.**
  1. `git push -u origin feat/activity-bell`.
  2. `gh pr create --draft --base dev`, con el título "Activity bell" y un cuerpo corto.
  3. `ccd_pr get_status` y `bind_pr`.

  Esperado: el job de Linux (lint, unitarias y emulador) en verde. Si algo falla, se corrige aquí antes de seguir.

### Task 7: Modelo de actividad en Swift (`Activity.swift`)

**Files:**
- Create: `SipTrack/Social/Activity.swift`, registrado con los ids `…0801` y `…0802`.
- Test: `siptrackTests/SocialHubTests.swift`, que ya es `@MainActor struct`.

**Interfaces:**
- Produces, todo `nonisolated`:
  ```swift
  enum ActivityKind: String, Sendable { case reaction, comment, reply, mention, accepted }
  struct ActivityReactor: Equatable, Sendable { var uid: String; var username: String; var reaction: Reaction? }
  struct ActivityPhoto: Equatable, Sendable {
      var owner: String; var ownerName: String; var startedAt: Int64; var photoId: String
      var thumbURL: URL?; var preview: Data?
      var key: NightKey { get }      // NightKey(owner:startedAt:photoId:)
      var nightId: String { get }    // "\(owner)_\(startedAt)", like FeedItem.id
  }
  struct ActivityItem: Identifiable, Equatable, Sendable {
      var id: String; var kind: ActivityKind; var at: Date; var opened: Bool
      var from: String?; var fromName: String?; var photo: ActivityPhoto?
      var commentId: String?; var text: String?
      var reactors: [ActivityReactor]; var count: Int; var reactions: [Reaction]  // beer before water
      static func parse(_ data: [String: Any], id: String) -> ActivityItem?
  }
  struct PendingRequest: Equatable, Sendable { var profile: FriendProfile; var createdAt: Date }
  enum ActivityRow: Identifiable, Equatable, Sendable {
      case item(ActivityItem)
      case request(PendingRequest, accepted: Bool)
      var id: String { get }   // item.id, or "q_\(uid)"
      var at: Date { get }
  }
  enum ActivityFeed {
      static let listLimit = 100
      static func pendingRequests(profiles: [FriendProfile], dates: [String: Date]) -> [PendingRequest]
      static func rows(items: [ActivityItem], requests: [PendingRequest], kept: [PendingRequest],
                       visibleNights: Set<String>?, blocked: Set<String>) -> [ActivityRow]
      static func isUnseen(_ row: ActivityRow, seenAt: Date?) -> Bool
      /// 0 until both listeners have answered once (`loaded`), and 0 while the list is open (`viewing`).
      static func unseenCount(_ rows: [ActivityRow], seenAt: Date?, loaded: Bool, viewing: Bool) -> Int
      static func newIds(_ rows: [ActivityRow], since: Date?, previous: Set<String>) -> Set<String>
      static func split(_ rows: [ActivityRow], newIds: Set<String>) -> (new: [ActivityRow], earlier: [ActivityRow])
      static func badgeText(_ count: Int) -> String
  }
  enum ActivityText {
      enum Part: Equatable { case name(String), text(String) }
      static func parts(_ row: ActivityRow) -> [Part]
      static func plain(_ row: ActivityRow) -> String
      static func quote(_ text: String) -> String
      static func ago(_ interval: TimeInterval) -> String
      static func bellLabel(_ count: Int) -> String
      static func photoTitle(ownerName: String, isMine: Bool) -> String
  }
  ```

**Reglas de `ActivityItem.parse`:**
- Un `kind` desconocido da `nil`.
- `at` sale de `ThreadValue.date`.
- Las clases de foto necesitan `owner`, `started_at` y un `photo_id` alfanumérico; si no, `nil`.
- Todas las clases menos `reaction` necesitan `from` y `from_name`.
- `comment`, `reply` y `mention` necesitan `text`.
- `thumb_url` solo se acepta si es https. `preview` pasa por `PhotoPost.previewData`.
- `reactions` sale de `emojis`, con las llaves de `Reaction.allCases` cuyo conteo es mayor que 0.

**Reglas de `rows`:**
- Se van las filas con `from` bloqueado y las de foto con `owner` bloqueado.
- Se van las de foto cuya `nightId` no está en `visibleNights`; si `visibleNights` es `nil`, no se filtra por noche.
- En las de reacción:
  - se quitan los reactores bloqueados y `count` baja en lo mismo;
  - si no queda ningún reactor con nombre, la fila no se enseña.
- Las solicitudes van como `.request(r, accepted: false)`. Las de `kept` que ya no están en `requests` van como `accepted: true`.
- Todo va por `at` descendente; el empate se decide por `id` ascendente.

**Reglas del "sin ver" y de las secciones:**
- `isUnseen`:
  - una fila no abierta cuenta si `at > (seenAt ?? .distantPast)`;
  - una solicitud cuenta si `!accepted && createdAt > (seenAt ?? .distantPast)`.
- `newIds` es `previous ∪ { filas no abiertas con at > since }`; las solicitudes usan `createdAt`.
- `badgeText`: `"99+"` arriba de 99; si no, el número.

**Textos** (exactos; los nombres van como `.name` y en negritas en la vista):
- Reacción:
  - 1 persona: `beto reacted 🍻 to your photo.`
  - 2 personas: `beto and lu reacted 🍻💧 to your photo.`
  - 3 personas: `beto, lu and ana reacted 🍻 to your photo.`
  - 4 o más: `beto, lu and 3 others reacted 🍻 to your photo.`, donde el número es `count - 2`.
  - El emoji o los emojis van después de "reacted", en el orden 🍻 y luego 💧. Esto es decisión del plan: el ejemplo del diseño con dos personas no trae emoji, pero la regla del diseño y la nota del mockup sí lo ponen.
- Comentario, respuesta y mención:
  - comentario: `caro commented: "nice pic"`
  - respuesta de otro: `sofi also commented on beto's photo: "nice pic"`
  - respuesta del dueño: `beto replied on their photo: "nice pic"`
  - mención en la foto de otro: `diego mentioned you on ana's photo: "nice pic"`
  - mención en la foto de quien menciona: `ana mentioned you on their photo: "nice pic"`
- Amistad:
  - `mike sent you a friend request.`
  - `ana accepted your friend request.`
- `quote`: los saltos de línea se vuelven espacios, se juntan los espacios seguidos, se recorta y se envuelve en `"…"` rectas.
- `ago`, desde 60 s en adelante: `"2m"`, `"1h"`, `"3d"` y `"2w"`. Menos de 60 s, o negativo, da `"now"`.
- `bellLabel`: `"Activity"`, o `"Activity, 3 new"`.
- `photoTitle`:
  - `"Your photo"` si es tuya;
  - `"@ana's photo"` si es de otro;
  - `"Photo"` si el nombre está vacío.

- [ ] **Step 1: Escribir las pruebas que fallan** en `SocialHubTests.swift`:
  - `activityItemParsesEachKind`
  - `activityItemWithoutPhotoOrSenderIsDropped`
  - `activityRowsAreNewestFirstWithRequestsMixedIn`
  - `activityRowsHideNightsNoLongerShownAndBlockedPeople`
  - `blockedReactorLeavesTheGroupedRow`. Con reactores `[B, C]`, `count: 5` y B bloqueado, la fila queda con reactores `[C]` y `count: 4`. Con todos los reactores bloqueados no hay fila. Es el Review Focus 5.
  - `unseenNeedsUnopenedAndNewerThanSeenAt`. Es el Review Focus 4:
    - con `at == seenAt` es visto;
    - con `seenAt` en `nil` cuentan todas las no abiertas y todas las solicitudes;
    - `unseenCount(..., loaded: false, viewing: false)` y `unseenCount(..., loaded: true, viewing: true)` dan 0.
  - `newSectionKeepsWhatWasUnseenOnOpening`. Una fila que estaba en `previous` sigue en `new` aunque ya esté `opened`.
  - `activityBadgeTopsOutAt99Plus`. `badgeText(99) == "99"` y `badgeText(100) == "99+"`.
  - `activityTextReadsLikeTheDesign`. Cada texto de la lista de arriba, exacto, con `plain`.
  - `activityQuoteFlattensLineBreaks`. `quote("a\n\nb  c") == "\"a b c\""`. Es el Review Focus 3.
  - `activityTimesAreShort`
  - `pendingRequestsKeepTheirDates`
- [ ] **Step 2: Implementar** `Activity.swift` y registrarlo en `project.pbxproj` con sus cuatro entradas.
- [ ] **Step 3: Comprobar lo local.** Corre el `grep … | uniq -c` de "Archivos": `0801` aparece 3 veces y `0802` aparece 2. Corre `git diff --check`, que no debe dar salida.
- [ ] **Step 4: Commit**: `git add SipTrack/Social/Activity.swift siptrackTests/SocialHubTests.swift siptrack.xcodeproj/project.pbxproj && git commit -m "Add the activity rows, unseen rules and copy as plain Swift"`. CI las corre al empujar en la Task 8.

### Task 8: `ActivityStore`, fechas de solicitudes, feature y permiso de badge

**Files:**
- Create: `SipTrack/Social/ActivityStore.swift`, registrado con los ids `…0803` y `…0804`.
- Modify:
  - `SipTrack/Social/FriendsStore.swift`;
  - `SipTrack/SipTrackApp.swift` (`AppServices`, `StateObject` e `.environmentObject`);
  - `Firebase/FirebaseManager.swift` (solo `pushFeatures`);
  - `SipTrack/Core/WaterReminderManager.swift`.
- Test: `siptrackTests/FriendLinkTests.swift` (`pushFeaturesIncludeFriendNights`) y `siptrackTests/WaterReminderTests.swift` si ya prueba las opciones; si no, nada.

**Interfaces:**
- Consumes: Task 7.
- Produces:
  ```swift
  // FriendsStore
  @Published private(set) var incomingRequests: [PendingRequest] = []   // from the incoming listener's created_at

  @MainActor final class ActivityStore: ObservableObject {
      @Published private(set) var rows: [ActivityRow] = []
      @Published private(set) var unseenCount = 0      // 0 until the inbox doc and items have answered once, and while viewing
      @Published private(set) var newIds: Set<String> = []
      @Published private(set) var arrivals = 0         // +1 when an unseen row id appears after the first load (the bell's ring)
      init(friends: FriendsStore)
      func beginViewing()
      func endViewing()
      func markOpened(_ itemId: String?)
      func accept(_ request: PendingRequest) async
      func decline(_ request: PendingRequest) async
  }
  ```

**Comportamiento de `ActivityStore`:**
- **Ciclo de vida:** sigue a `FirebaseManager.shared.$isSignedIn` y a `currentUserId()`, igual que `FriendsStore`.
- **Listeners:**
  - `activity/{uid}` se lee con `data(with: .estimate)`, así un `serverTimestamp` pendiente ya cuenta;
  - `activity/{uid}/items` va `order(by: "at", descending: true).limit(to: 100)` y se parsea con `ActivityItem.parse`.
  - Si un listener falla (por ejemplo, reglas sin desplegar), queda `[]` y se marca como respondido, sin aviso en pantalla.
- **Entradas de `FriendsStore`:** `$incomingRequests`, `$feed`, `$myNights`, `$blocked` y `$nightsKnown`.
  - `visibleNights` es `nil` mientras `nightsKnown` es falso. Después son los `id` de `feed + myNights` con `night.expiresAt > now`.
- **Ver la campanita:**
  - `beginViewing()`: guarda el `seen_at` anterior como `since` y calcula `newIds`. Escribe `activity/{uid}` con `["seen_at": FieldValue.serverTimestamp()]`, con `setData` sin merge. Mientras se ve, `unseenCount = 0`.
  - Cada cambio de filas mientras se ve recalcula `newIds` con `since`.
  - `endViewing()`: vuelve a escribir `seen_at` y limpia `newIds` y `kept`.
- **Abrir una fila:** `markOpened` hace un cambio local optimista y `updateData(["opened": true])`, e ignora los errores.
- **Contestar solicitudes:**
  - `accept` llama `friends.respond(to:accept: true)` y guarda la solicitud en `kept`, para que la fila diga "Friends ✓" hasta que se cierre la pantalla;
  - `decline` llama `respond(accept: false)`.
- **Badge del ícono:**
  - con la app `.active`, cada cambio de `unseenCount` y cada `didBecomeActive` llaman `UNUserNotificationCenter.current().setBadgeCount(unseenCount)`;
  - al cerrar sesión, `setBadgeCount(0)`.

**Otros cambios de esta tarea:**
- `FirebaseManager.pushFeatures` pasa a `["threads", "nights", "photos", "activity"]`.
- `WaterReminderManager.requestPermissionIfNeeded` pide `[.alert, .sound, .badge]`.
- `AppServices` gana `let activity: ActivityStore`, construido después de `friends`. `SipTrackApp` lo inyecta con `.environmentObject(activity)` junto a `friends`.

- [ ] **Step 1: Escribir las pruebas que fallan.**
  - En `FriendLinkTests.pushFeaturesIncludeFriendNights`, agrega `#expect(FirebaseManager.pushFeatures.contains("activity"))`.
  - Si `WaterReminderTests` ya fija las opciones de permiso, ajústala a `.badge`.
- [ ] **Step 2: Implementar.** Cambia `FriendsStore`: en el listener de `to == uid`, guarda `created_at` por uid y arma `incomingRequests` en `rebuild()` con `ActivityFeed.pendingRequests`. Luego crea `ActivityStore`, cambia `AppServices` y `SipTrackApp`, y registra el archivo en `project.pbxproj`.
- [ ] **Step 3: Comprobar lo local.** Corre el `grep … | uniq -c` (`0803` aparece 3 veces y `0804` aparece 2) y `git diff --check`.
- [ ] **Step 4: Commit y push.** `git commit -m "Listen to the activity inbox and keep the bell, tab and app badge counts"`, luego `git push`. Esperado: el job de macOS compila y pasan las pruebas de las Tasks 7 y 8. Si falla, se corrige antes de seguir.

### Task 9: `ActivityPhotoView` y el comentario marcado

**Files:**
- Create: `SipTrack/Views/Social/ActivityPhotoView.swift`, registrado con los ids `…0807` y `…0808`.
- Modify: `SipTrack/Views/Social/NightThreadSheet.swift`, `SipTrack/Social/Activity.swift`.
- Test: `siptrackTests/NightThreadTests.swift`.

**Interfaces:**
- Consumes: Tasks 7-8.
- Produces:
  ```swift
  // Activity.swift
  nonisolated struct ActivityPhotoTarget: Hashable, Identifiable {
      var key: NightKey; var ownerName: String; var commentId: String?; var itemId: String?
      var id: String { get }   // key.id + (commentId ?? "")
  }
  nonisolated enum ActivityPhotoResolve {
      /// The feed's own item if loaded; else the post read from its doc on its night; nil when gone.
      static func item(target: ActivityPhotoTarget, feedItems: [PhotoFeedItem], nights: [FeedItem],
                       post: PhotoPost?, myUid: String) -> PhotoFeedItem?
      static func highlight(commentIds: [String], wanted: String?) -> String?
  }
  // NightThreadSheet
  init(key: NightKey, ownerName: String, highlightCommentId: String? = nil)
  // ActivityPhotoView
  struct ActivityPhotoView: View { init(target: ActivityPhotoTarget, feedItems: [PhotoFeedItem]) }
  ```

**Comportamiento:**
- **Marca en la hoja:**
  - Cuando `store.load == .loaded` y `highlight(...)` da un id, la hoja hace `scrollTo` a esa fila, una sola vez, con `anchor: .center`.
  - La fila del comentario lleva fondo `AppColors.accentDim` y un borde de 1 pt `AppColors.accent` mientras la hoja está abierta.
  - Late una vez (escala 1 → 1.03 → 1, unos 0.6 s), salvo con Reduce Motion.
  - Si el comentario ya no está, la hoja abre normal.
- **`ActivityPhotoView`:**
  - Resuelve la foto con `ActivityPhotoResolve.item`. Si no está en `feedItems`, lee `night_photos/{owner}/nights/{startedAt}/photos/{photoId}` y lo parsea con `PhotoPost.parse`. `nights` es `friends.feed + friends.myNights`.
  - Mientras carga, enseña un spinner. Si da `nil`, enseña el ícono `moon.zzz` y "This photo is no longer available".
  - El título es `ActivityText.photoTitle`, con el nombre que da la noche cuando `ownerName` llega vacío desde un push.
  - Enseña el `PhotoPostCard` con los mismos callbacks que `FeedView.postCard` (`FeedView.swift:351-371`):
    - `onOpenThread` vuelve a abrir la hoja sin marca;
    - `onOpenNight` empuja `FriendNightView`;
    - `onOpenProfile` empuja `FriendProfileView`;
    - `onDelete` confirma, borra y regresa;
    - `onReport` oculta, reporta y regresa;
    - `onBlock` usa `FriendActionCoordinator`.
  - Al aparecer, una sola vez, abre `NightThreadSheet(key:ownerName:highlightCommentId: target.commentId)` como `.sheet`, que ya usa el tope de 0.55.
  - Se ve como pantalla empujada: `.toolbar(.visible, for: .navigationBar)` y `.endsAboveAppTabBar()`.

- [ ] **Step 1: Escribir las pruebas que fallan** en `NightThreadTests.swift`:
  - `activityPhotoComesFromTheFeedOrItsNight`: el item del feed gana; con solo `post` y la noche, arma el item con `isMine`; sin noche da `nil`.
  - `highlightTargetsOnlyAShownComment`
  - `activityPhotoTitles`
- [ ] **Step 2: Implementar** y registrar el archivo.
- [ ] **Step 3: Comprobar lo local.** Corre el `grep … | uniq -c` (`0807` aparece 3 veces y `0808` aparece 2) y `git diff --check`.
- [ ] **Step 4: Commit**: `git commit -m "Open a photo from its activity with the comment marked"`

### Task 10: `ActivityView`

**Files:**
- Create: `SipTrack/Views/Social/ActivityView.swift`, registrado con los ids `…0805` y `…0806`.
- Test: `siptrackTests/SocialHubTests.swift`.

**Interfaces:**
- Consumes: Tasks 7-9.
- Produces: `struct ActivityView: View { init(highlightRequestFrom: String? = nil, feedItems: [PhotoFeedItem]) }`, más el helper puro `ActivityFeed.requestRowId(in rows: [ActivityRow], username: String) -> String?`, que no distingue mayúsculas.

**Comportamiento** (como el mockup aprobado):
- **Pantalla:** título "Activity" en línea, con la barra visible y `.endsAboveAppTabBar()`.
- **Secciones:**
  - "New" y "Earlier" salen de `ActivityFeed.split(rows, newIds:)`;
  - una sección vacía no se enseña;
  - las filas de "New" llevan fondo dorado tenue (`AppColors.accentDim`).
- **Fila:**
  - el avatar (`AvatarView`, de 40), o dos encimados en reacciones;
  - el texto de `ActivityText.parts`, con los nombres en negritas y hasta 3 líneas, y el tiempo `ago` en `textTertiary`;
  - a la derecha, la foto chiquita de 44 × 44 con esquinas de 8. Carga con `FeedPhotoLoader.shared.image(for:pixels:)` y, mientras tanto, enseña `previewImage` borroso; hace un fundido al llegar, sin fundido con Reduce Motion.
  - Toda la fila es un botón con resaltado al toque.
  - VoiceOver lee `plain` y el tiempo.
- **Solicitud:**
  - Accept (dorado) y Decline, del mismo ancho, debajo del texto;
  - "Friends ✓" cuando `accepted`;
  - Decline la quita en el momento.
- **Toques:**
  - una fila de foto hace `markOpened(id)` y empuja `ActivityPhotoView`;
  - una fila de amistad empuja `FriendProfileView`, con el perfil de `friends.friends` o, si no está, uno mínimo con uid y username.
- **Lista vacía:**
  - `bell` de 44 pt;
  - "No activity yet";
  - "Reactions, comments and friend requests show up here."
- **Ver la campanita:**
  - `beginViewing()` corre en `onAppear`;
  - `endViewing()` corre en `onDisappear`, solo si no se empujó nada desde esta pantalla, para que "New" sobreviva a ir y volver.
- **Con `highlightRequestFrom`:**
  - cuando la fila existe, hace `scrollTo` a ella una vez;
  - late una vez en dorado, salvo con Reduce Motion.

- [ ] **Step 1: Escribir las pruebas que fallan.**
  - `requestRowIsFoundByUsername`
  - `acceptedRequestStaysUntilTheScreenCloses`: con `rows(... kept: [r])` y `requests: []`, da `.request(r, accepted: true)`, que no cuenta como sin ver.
- [ ] **Step 2: Implementar** y registrar el archivo.
- [ ] **Step 3: Comprobar lo local.** Corre el `grep … | uniq -c` (`0805` aparece 3 veces y `0806` aparece 2) y `git diff --check`.
- [ ] **Step 4: Commit**: `git commit -m "Add the Activity list with New and Earlier, photo thumbnails and request buttons"`

### Task 11: La campanita, la fila de la píldora y la barra

**Files:**
- Modify:
  - `SipTrack/Views/AppTabBar.swift`;
  - `SipTrack/Views/AppTabsView.swift`;
  - `SipTrack/Views/Social/SocialRootView.swift`;
  - `SipTrack/Views/Social/ActivityView.swift` (aquí vive `ActivityBellButton`).
- Test: `siptrackTests/AppTabBarTests.swift`, `siptrackTests/TabBarScreenshotTests.swift`.

**Interfaces:**
- Consumes: Tasks 7, 8 y 10.
- Produces:
  ```swift
  struct ActivityBellButton: View { init(action: @escaping () -> Void) }   // reads ActivityStore
  extension View { func liveNightPill(bellAction: (() -> Void)? = nil) -> some View }
  // AppTabBar: `pendingRequests` renamed `unseenActivity`
  static func label(_ tab: AppTab, unseenActivity: Int, friendsOut: Bool, nightRunning: Bool) -> String
  ```

**Comportamiento:**
- **La campanita:**
  - un círculo de 36 pt con `AppTabBarMaterial` y el símbolo `bell.fill` de 15 pt semibold;
  - área de toque de 44 pt;
  - el globo rojo con el mismo estilo que el de la barra (11 pt bold, mínimo 17, `AppColors.danger`), arriba a la derecha, con `badgeText`;
  - accesibilidad `ActivityText.bellLabel`, como botón.
- **Animación:** cuando cambia `arrivals`, la campanita se mece (±14°, amortiguado, unos 0.6 s) y el globo hace "pop" (escala 1 → 1.25 → 1). Con Reduce Motion no hace nada de eso. No vibra.
- **`LiveNightPillSlot(bellAction:)`:**
  - Sin acción, queda igual que hoy.
  - Con acción, la fila existe siempre, con 44 pt de alto, 4 arriba y 8 abajo:
    - la campanita va a la derecha, a 16 del borde;
    - la píldora queda centrada, si hay noche, con 68 pt de margen a cada lado, para no tocar la campanita y seguir centrada.
- **`SocialRootView`:**
  - estados nuevos `@State private var showsActivity = false` y `@State private var highlightRequest: String?`. Este último lo llena la Task 12; aquí siempre es `nil`;
  - `.liveNightPill(bellAction: stage == .feed ? { showsActivity = true } : nil)`;
  - `.navigationDestination(isPresented: $showsActivity) { ActivityView(highlightRequestFrom: highlightRequest, feedItems: photoFeed.items) }`.
- **La barra:**
  - el globo de Social sale de `activity.unseenCount`, a través de `AppTabsView`;
  - el punto verde de "amigos afuera" sigue cuando el número es 0;
  - la etiqueta de Social dice `"Social, 1 new"`, `"Social, 3 new"` o `"Social, friends out now"`. Esto es decisión del plan: antes decía "friend requests".
  - La fila "N friend requests" de Social no cambia.

- [ ] **Step 1: Escribir las pruebas que fallan.**
  - En `AppTabBarTests.tabsAreNamedAndLabelledForVoiceOver`, cambia a `unseenActivity:`, con los textos `"Social, 1 new"` y `"Social, 3 new"`.
  - Agrega `bellLabelSaysHowManyAreNew`: `bellLabel(0) == "Activity"` y `bellLabel(3) == "Activity, 3 new"`.
  - En `TabBarScreenshotTests`, renombra el parámetro `pendingRequests` a `unseenActivity`. El archivo PNG se llama igual.
- [ ] **Step 2: Implementar.**
- [ ] **Step 3: Comprobar lo local.** Corre `git diff --check`.
- [ ] **Step 4: Commit**: `git commit -m "Put the activity bell beside the night pill and count activity on the Social tab"`

### Task 12: Pushes nuevos y apertura desde un push

**Files:**
- Modify:
  - `SipTrack/Core/PushRegistration.swift`;
  - `SipTrack/State/AppState.swift`;
  - `SipTrack/SipTrackApp.swift`;
  - `SipTrack/Views/RootView.swift`;
  - `SipTrack/Views/Social/SocialRootView.swift`;
  - `SipTrack/Social/Activity.swift`.
- Test: `siptrackTests/PushRegistrationTests.swift`.

**Interfaces:**
- Consumes: Tasks 7-11.
- Produces:
  ```swift
  enum PushRoute {
      case friends                                         // no kind: My friends, as in 1.0.26
      case friendRequest(username: String)
      case friendAccepted(username: String, itemId: String?)
      case add(username: String), social, appStore
      case thread(owner: String, startedAt: Int64, photoId: String, commentId: String? = nil, itemId: String? = nil)
  }
  nonisolated enum ActivityOpen: Equatable {
      case photo(ActivityPhotoTarget)
      case requests(username: String?)
      case profile(username: String, itemId: String?)
  }
  // AppState: `pendingThread: NightKey?` is replaced by
  @Published var pendingActivity: ActivityOpen? = nil
  ```

**Parse de `PushRoute(userInfo:)`:**
- `route == "friends"`:
  - con `kind == "request"` y un `username` válido (`FriendLink.isValid`, en minúsculas), da `.friendRequest`;
  - con `kind == "accepted"` y un `username` válido, da `.friendAccepted`, con `itemId` solo si cumple `^[A-Za-z0-9_]{1,200}$`;
  - en cualquier otro caso, `.friends`.
- `route == "thread"`: igual que hoy, más:
  - `comment_id`, solo si es alfanumérico de 1 a 64 caracteres;
  - `item`, con la regla de arriba.

  Si uno de los dos viene mal, ese queda `nil` y el resto abre igual.
- El caso `default` sigue dando `.friends`.

**Apertura** (`AppServices` → `PushRegistration.onOpen`):
- `.friendRequest` da `.requests(username:)`.
- `.friendAccepted` da `.profile(username:itemId:)`.
- `.thread` da `.photo(ActivityPhotoTarget(key:ownerName: "", commentId:itemId:))`.
- Los tres llaman `AdManager.shared.suppressAppOpenAd(for: 30)`.

**`RootView`:** renombra cada `pendingThread` a `pendingActivity`, y `handlePendingThread` a `handlePendingActivity`. La lógica es la misma: espera la sesión, lo descarta si no hay tabs y si no, `selectedTab = .social`.

**`SocialRootView`:**
- Quita el `.sheet(item: $pushedThread)` y `pushedThreadOwnerName`.
- `openPendingThread()` pasa a ser `openPendingActivity()`, con el mismo reinicio de stack y las mismas esperas. Luego, según el caso:
  - `.photo(t)`: `activity.markOpened(t.itemId)` y `openedPhoto = t`, con `navigationDestination(item: $openedPhoto) { ActivityPhotoView(target:feedItems:) }`.
  - `.requests(u)`: `highlightRequest = u` y `showsActivity = true`.
  - `.profile(u, id)`: `activity.markOpened(id)`. Busca a `u` en `friends.friends`, esperando hasta 20 × 100 ms a que cargue.
    - Si lo encuentra, `openedProfile = perfil`, que empuja `FriendProfileView`.
    - Si no, `showsActivity = true`.
- Limpia `appState.pendingActivity`.

- [ ] **Step 1: Escribir las pruebas que fallan** en `PushRegistrationTests.swift`:
  - `activityPushesCarryTheirRowAndComment`: un thread con `item: "c_c1"` y `comment_id: "c1"` da `.thread(owner: "A", startedAt: 1700000000000, photoId: "p1", commentId: "c1", itemId: "c_c1")`.
  - `requestAndAcceptedPushesOpenTheBellAndTheProfile`
  - `malformedActivityFieldsFallBackToTodaysRoutes` (Review Focus 2):
    - con `item: "../x"`, `itemId` es `nil`;
    - con `comment_id: "a/b"`, `commentId` es `nil`;
    - con `kind: "party"`, da `.friends`;
    - con `kind: "request"` y `username: "no way!"`, da `.friends`;
    - sin `kind`, da `.friends`.

  Las pruebas de hoy en `FriendLinkTests` y `PhotoPostsTests` siguen compilando gracias a los valores por defecto. Si alguna hace `switch` sobre `.thread(a, b, c)`, ajústala a cinco valores.
- [ ] **Step 2: Implementar.**
- [ ] **Step 3: Comprobar lo local.**
  - `git diff --check`, sin salida.
  - `grep -rn "pendingThread\|pushedThread" SipTrack siptrackTests` no da nada.
- [ ] **Step 4: Commit y push.** `git commit -m "Open activity pushes on their photo, the bell or the new friend's profile"`, luego `git push`. Esperado: CI verde en los dos jobs.

### Task 13: PR listo y CI verde

- [ ] **Step 1:** Quitar el borrador con `gh pr ready`. Actualizar el cuerpo: qué hace, cómo se probó, y que el backend se despliega solo con deploy-backend después del release.
- [ ] **Step 2:** `ccd_pr get_status`. Ofrecer Auto-fix al dueño. No hacer polling de CI.
- [ ] **Step 3:** Si CI falla, leer el error y corregirlo. En Windows, el mensaje de un test fallido está en el `xcresult` del artefacto. Si el simulador se cuelga, se reintenta una vez.
- [ ] **Step 4:** Pedir la revisión final de toda la rama a un revisor fresco y aplicar lo que encuentre.

## Después del plan (fuera de las tareas)

- El merge del PR a `dev` necesita el visto bueno del dueño.
- **Release 1.0.27:** subir `MARKETING_VERSION` en las 14 entradas de `project.pbxproj`, en `dev`. Luego abrir el PR `dev` → `main`, junto con el PR #154, con el visto bueno del dueño.
- **Backend:** deploy-backend lo despliega con la aprobación del dueño, sin `force_functions`. Los índices compuestos tardan unos minutos en construirse; mientras tanto, los pushes salen sin `badge`.
- Al final, un resumen en español de qué probar en TestFlight.
