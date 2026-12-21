# Cómo trabajamos en TrackSip

**La regla:** `dev` se prueba en local (simulador o iPhone). `main` es TestFlight.
Nada llega a TestFlight sin pasar por un pull request a `main` con todas las pruebas en verde.

```
feature/mi-cambio ──PR──▶ dev ──make release──▶ release/x.y.z ──PR──▶ main ──▶ TestFlight
      (local)          (CI: compila)              (CI: todas las pruebas)      (tu Mac)
                                                                         └──▶ main vuelve a dev
```

## 1. Empezar un cambio

```bash
git switch dev && git pull
git switch -c feature/nombre-corto     # o fix/…, refactor/…
```

Una rama = una cosa. Si el cambio crece, pártelo en varios PRs.

## 2. Probarlo en local

| Comando | Qué hace |
|---|---|
| `make sim` | Compila y abre la app en el simulador (`SIM="iPhone Air" make sim` para otro) |
| `make device` | Compila y la instala en tu iPhone (cable o Wi-Fi, con Modo de desarrollador) |
| `make test` | Todas las pruebas unitarias en el simulador |
| `make shots` | Solo las pruebas de capturas de pantalla |
| `make check` | Lo mismo que revisa el CI: el candado de arquitectura y que todo compile |

**Una sola vez por Mac (o por simulador nuevo):** el servidor solo acepta apps verificadas
(App Check). La versión de desarrollo usa un *debug token*: regístralo en Firebase Console →
App Check → Apps → iOS → *Manage debug tokens*, y guárdalo en `~/.tracksip/appcheck-debug-token`
(fuera del repo: es secreto). `make sim` lo pone en cada arranque. Sin eso, reaccionar,
comentar o publicar fallan con "could not be verified (App Check)".

En Xcode es lo mismo: elige el destino arriba y ⌘R (correr), ⌘U (pruebas), ⌘B (compilar).

## 3. Pull request a `dev`

```bash
git push -u origin feature/nombre-corto
gh pr create --base dev
```

- El CI compila la app y sus pruebas en tu Mac (unos 5 min) y corre el candado de arquitectura.
- Pantalla nueva o cambiada: etiqueta `screenshots` → el CI guarda las capturas para compararlas.
- Lógica delicada (BAC, noches, sync): corre `make test` antes de abrir el PR.
- Verde → merge. `dev` nunca sube a TestFlight.

## 4. Release: `dev` → `main` → TestFlight

Cuando `dev` está como quieres que lo vean tus testers:

```bash
make release VERSION=1.0.37
```

Eso:
1. Verifica que la versión sea mayor que la de `main` (Apple rechaza versiones repetidas).
2. Crea `release/1.0.37` desde `dev` y sube la versión en los 14 lugares del proyecto.
3. Abre el PR a `main` con la lista de lo que incluye.

El CI de ese PR corre **todas** las pruebas. Cuando esté verde, merge:
- `testflight.yml` compila, firma y sube a TestFlight desde tu Mac.
- `sync-dev.yml` regresa `main` a `dev`, para que `dev` siempre tenga la versión publicada.

## 5. Atajos y emergencias

- **Subir lo que tengo ahora sin merge:** `make testflight` (usa `scripts/release-local.sh`).
- **Mi Mac está apagada o de viaje:** `gh variable delete MAC_RUNNER` → todo corre en las Macs de GitHub.
  Al volver: `gh variable set MAC_RUNNER --body self-hosted`.
- **Arreglo urgente en producción:** rama desde `dev`, PR a `dev`, y `make release` con la siguiente versión.

## Reglas de oro

1. Nunca trabajes directo en `dev` ni en `main`: siempre una rama y un PR.
2. Nunca cambies la versión a mano: la cambia `make release`.
3. Un PR en rojo no se mergea. Si no sabes por qué falla: `gh pr checks <número>`.
4. Antes de pedir release, pruébalo en tu iPhone: el simulador no tiene cámara real, ni Watch, ni ubicación real.
