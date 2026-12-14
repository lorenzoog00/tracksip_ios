# Arranque sin trabas, noches que terminan solas, fotos rápidas, Coach y más drinks

Fecha: 2026-12-14. Estado: el dueño pidió construirlo de noche ("sigue con esto y quiero despertarme y ver la build en TestFlight").

## Por qué

- Un usuario nuevo termina en Social viendo "Connecting…" para siempre y cree que la app está trabada; el registro tiene que ser lo más fácil del mundo.
- Las noches solo terminan cuando el dueño abre la app; sus amigos ven a mucha gente "en línea" al día siguiente.
- Con mucha gente, las fotos tardan y se ven negras.
- "Accept" se recorta cuando el nombre es largo.
- Si se acaba la pila y abres la app, te vuelve a pedir el peso y todo lo demás.
- Coach (IA) debe venir prendido; y faltan drinks (Aperol Spritz, Hugo Spritz, Negroni, vermut…).

## Lo que decidió el dueño

- Registro: bienvenida con un toque (Apple / Google, más email y "Not now") y luego pasos guiados con barra de progreso: usuario → sexo y peso (estatura y año opcionales) → aviso → teléfono (opcional) → Social listo.
- Fin de noche: la regla de hoy (pregunta "Still out?" a las 2 h sin nada, termina a las 7 h, la hora de fin es la última actividad + 1 h), pero la aplica el servidor aunque nadie abra la app.
- Fotos: serverless. Nada de servidor siempre prendido ni CDN con costo fijo: él paga por uso porque la app casi no tiene tráfico entre semana.
- Coach prendido por defecto. Más drinks.

## 1. Se pierde el peso tras apagarse (causa y arreglo)

**Causa (confirmada en el código y documentada fuera):** cuando el teléfono se apaga con una Live Activity en la pantalla de bloqueo (justo lo que pasa cuando se acaba la pila en una noche), iOS vuelve a lanzar la app en segundo plano apenas reinicia, antes del primer desbloqueo ("prewarming"; puede llamar a `didFinishLaunching`). `AppDelegate` construye `AppServices` → `AppState.init` → `loadAll()` lee los JSON de Documents, que antes del primer desbloqueo están cifrados. Cada lectura falla en silencio y `DataStore` devuelve valores por defecto: perfil nuevo (sin onboarding, 70 kg), cero noches, cero tragos. `AppState` nunca vuelve a leer el disco, así que al desbloquear y abrir la app (mismo proceso) la cuenta está "sin onboarding": 8 s de "Getting your account" y luego `OnboardingView`. Firebase Auth sí espera a que haya datos protegidos, por eso la sesión sigue iniciada.

Fuentes: https://framna.com/articles/solving-prewarming (reproduce exactamente "onboarding otra vez tras reiniciar con una Live Activity"), https://developer.apple.com/forums/thread/760711, https://developer.apple.com/forums/thread/764625.

Riesgos del mismo camino: al desbloquear, cualquier guardado escribe los arreglos vacíos encima de los archivos reales (agua y comida solo viven en el teléfono); y si la lectura del perfil en la nube falla, `applyCloudData` sube el perfil por defecto con `merge` y pisa el de la cuenta.

**Arreglo:**
- `DataStore` sabe si los archivos se pueden leer (`UIApplication.shared.isProtectedDataAvailable`, inyectable para pruebas) y no escribe nada hasta que `AppState` haya cargado los archivos reales.
- `AppState` no carga ni hace el trabajo de arranque (recordatorios, temporizador de BAC, pull de la nube, reportes) mientras no se pueda leer; espera `protectedDataDidBecomeAvailableNotification` (y revisa otra vez al volver al frente). Mientras tanto no fusiona datos de la nube, no toca la Live Activity y no atiende botones de la pantalla de bloqueo.
- La portada de arranque (`LaunchReadiness`) no se quita hasta que los datos del teléfono estén cargados: nunca se decide onboarding con un perfil sin leer.
- `applyCloudData` solo sube el perfil local cuando el servidor dice que el documento no existe, no cuando la lectura falló.
- Pruebas: `DataStore` en carpeta temporal (no escribe sin permiso; distingue "no existe" de "no se pudo leer") y `LaunchReadiness` con datos sin cargar.

## 2. "Accept" recortado

- Solicitudes (`MyFriendsView`): fila en dos líneas: nombre arriba (una línea, "…"), botones "Accept" y "Decline" completos abajo; el menú ⋯ arriba a la derecha. Los botones nunca se encogen (`fixedSize`).
- Búsqueda (`UserSearchView`): el botón de acción con `fixedSize`; el nombre se trunca. `ProfileNameLabel` limita también el caso solo-usuario a una línea.

## 3. Coach prendido por defecto

- La IA manda datos a Anthropic. La regla 5.1.2(i) de Apple pide permiso explícito, así que "prendido por defecto" se hace así: los nuevos lo eligen en el paso del aviso del registro, con un interruptor de Coach que viene prendido y, junto a él, qué se manda a Anthropic; "Continue" guarda lo elegido.
- Usuarios actuales: la nube guardó "nunca eligió" como apagado (`ai_reports_enabled: false`), así que no se distingue de quien lo apagó. Todos los que lo tienen apagado ven una sola vez por cuenta y teléfono "Coach is ready" con "Turn on Coach" (principal) y "Not now", sobre una pantalla quieta, después de What's new y sólo cuando ya llegó el perfil de la nube. Nada se manda hasta que tocan "Turn on Coach". Se apaga en Settings cuando quieran.
- Costo: ya está topado por usuario (15 MXN al mes y techo diario en el servidor).

## 4. Más drinks

Agregar a `DrinkType.presets` (ids estables en kebab-case, ABV calculado de la receta como los comentarios existentes, calorías de fuentes serias): Aperol Spritz, Hugo Spritz, Negroni, vermut (rojo), Americano, Campari con soda, Old Fashioned, Manhattan, Martini, Espresso Martini, Cosmopolitan, Daiquiri, Caipirinha, Moscow Mule, Long Island Iced Tea, Tequila Sunrise, Bloody Mary, Whiskey Sour, Pisco Sour, Mimosa, Bellini, Sangría, Tinto de verano, vino rosado, Prosecco, Cava, sake, soju, sidra, stout, Batanga, Jägermeister, Fernet con Coca, Baileys, White Russian, brandy/coñac, ron solo, ginebra sola, Licor 43, Sotol, Raicilla, Bacanora. Íconos solo de los que ya existen. Revisar pruebas que cuentan presets y cualquier otra copia de la lista (watch, widgets, servidor).

## 5. Bienvenida y registro guiado

- Sin sesión: pantalla de bienvenida a pantalla completa en cada arranque en frío: "Continue with Apple", "Continue with Google", "Use email", y "Not now" pequeño. "Not now" deja ver las pestañas con estados sin cuenta claros (Social ya no muestra un spinner: muestra crear cuenta / iniciar sesión).
- Email: al registrarse, pantalla de verificación que muestra el correo, revisa sola al volver a la app, "Open Mail", "Resend" y "Use a different email" (salida).
- Con sesión y sin onboarding: un solo flujo con barra de progreso: (1) usuario (+ foto opcional), (2) sexo y peso, "+ more" para estatura y año, (3) aviso + Coach, (4) teléfono ("Not now"). Pasos ya hechos se saltan (cuenta que vuelve). Termina en Social.
- Usuarios ya con onboarding y sin usuario: siguen viendo el formulario de usuario dentro de Social (no se les interrumpe).
- Social nunca se queda en "Connecting…": si el listener del perfil falla, muestra "Couldn't connect" con "Try again" y reintenta solo.
- El aviso de rastreo (ATT) y el formulario de consentimiento salen al terminar el registro, no encima de la bienvenida.

## 6. Fotos rápidas (serverless)

- `postNightPhoto` (ya revisa con SafeSearch la foto principal) genera con `sharp`, desde la foto revisada: `main_feed_url` (lado largo ≤ 1080 px, JPEG ~72), `inset_feed_url` (≤ 1080 px también: en el feed un toque la cambia a la grande) y `preview` (JPEG de ≤ 32 px en base64, en el documento del post). Caché `private, max-age=31536000, immutable` (las URLs nunca cambian).
- App: el feed usa `main_feed_url ?? main_url` y `inset_feed_url ?? inset_url`; la vista completa usa `main_url`. Dibuja el `preview` borroso al instante (adiós cuadro negro) y luego la foto con un fundido. Cargador propio: caché en memoria de imágenes ya decodificadas y reducidas al tamaño de pantalla, caché en disco (URLCache), una sola descarga por URL, y precarga de los siguientes posts al bajar y de los primeros al volver a la app.
- Publicar más rápido: calentar `postNightPhoto` también cuando hay una noche activa y la app vuelve al frente (como ya pasa al abrir la cámara, máximo una vez por minuto). Sin instancias mínimas.
- Costo fijo: US$0. Bajan los bytes descargados unas 5–8 veces.

## 7. Noches que terminan solas

- La app escribe `active_at` (ms, como `started_at`) en `users/{uid}/night_events/{id}` en una escritura aparte y tolerante a fallos, en cada trago, agua o comida y al responder "I'm still out". Las reglas lo permiten.
- Función programada nueva cada 15 min: busca noches empezadas hace entre 7 y 31 h sin `ended_at` (consulta de grupo sobre `night_events.started_at`), calcula la última actividad = máx(`started_at`, `active_at`, último trago de esa noche) y si pasaron ≥ 7 h la termina en una transacción: `ended_at` = última actividad + 1 h y `ended_by: "idle"` en la noche, `ended_at` y `expires_at` = fin + 24 h en `shared_nights/{uid}` (si es esa noche) y la copia en `ended/`. Manda a la Live Activity un push `event: "end"`; por eso el documento de la Live Activity se conserva hasta que la noche termina, aunque la curva ya haya llegado a cero.
- La app adopta el fin con el texto de "Nothing logged for 7 hours…" cuando `ended_by == "idle"`.
- No dispara "X empezó una noche" al terminar. Sin parámetros nuevos (el deploy no interactivo se cae con uno sin valor). Costo: ≈ US$0.10 al mes (un trabajo de Cloud Scheduler) más lecturas mínimas.

## Enfoques considerados

- Fotos: servidor siempre prendido (≈ US$13/mes) o CDN con balanceador (≈ US$18/mes + tráfico): descartados por el dueño (serverless). Variantes hechas en el teléfono: descartado porque SafeSearch revisaría una foto distinta a la que ven los amigos; se derivan en el servidor de la foto ya revisada.
- Fin de noche solo en los teléfonos de los amigos (ocultar noches viejas): no termina la noche ni la Live Activity; el dueño pidió que el servidor la termine.
- Pila: bajar la protección de archivos ("always"): menos seguro y Apple lo desaconseja; se espera a que haya datos protegidos.

## Entrega

- Ramas: `feat/smooth-start` (pila, Accept, Coach, drinks), una rama de backend (noches y fotos en el servidor, reglas, índices) y una rama de registro + fotos en la app. Cada una con PR a `dev`; CI (macOS) es lo único que compila Swift.
- Release 1.0.26 (`MARKETING_VERSION` en los 14 lugares) de `dev` a `main` → TestFlight.
- El backend se despliega solo al aprobar `production` en GitHub (el dueño, en la mañana). La app funciona sin él: campos nuevos opcionales, escritura de `active_at` aparte.
