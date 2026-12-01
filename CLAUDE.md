# CLAUDE.md — Sleep Tracker

App personal para iPhone que registra el sueño por audio: ronquidos, habla, tos, movimiento y posibles pausas respiratorias. Uso exclusivo del propietario del proyecto en un iPhone 15 Pro Max de pruebas (iOS 27.2.1), no un teléfono personal. Sin App Store, sin servidores, sin venta.

El plan completo, con la investigación y las fuentes, está en `PLAN.md`. Léelo entero antes del primer cambio y vuelve a la sección correspondiente antes de empezar cada fase.

## Entorno y restricciones

- PC con Windows 11. No hay Mac, ni Xcode, ni simulador, ni vistas previas de SwiftUI.
- El código que usa frameworks de Apple (AVFoundation, SoundAnalysis, SwiftUI, AppIntents, Charts) **solo compila en el runner macOS de GitHub Actions**. En Windows no se puede comprobar ni siquiera su sintaxis contra el SDK.
- `Packages/SleepCore` usa solo Foundation y **debe compilar y pasar `swift test` en Windows**.
- La app se instala como IPA sin firmar con SideStore / iloader y un Apple ID gratuito: firma de 7 días, máximo 3 apps activas (SideStore incluida), 10 App IDs nuevos por semana.
- El iPhone se conecta por USB-C para syslog, informes de cierre y capturas (pymobiledevice3).

## Reglas de trabajo

1. **Cambios pequeños en la capa Apple.** Cada compilación en el runner tarda minutos y, si el repositorio es privado, hay unas 24 al mes. Agrupa cambios coherentes, pero no acumules cientos de líneas de código Apple sin compilar.
2. **La lógica va en `SleepCore`, con pruebas.** La capa `App/` debe ser delgada: captura, clasificación, almacenamiento e interfaz.
3. **No inventes APIs.** Antes de usar una API de Apple de la que no tengas certeza (sobre todo las de iOS 26 y 27: Liquid Glass, App Intents, Core AI), consulta la documentación oficial. Un nombre mal recordado cuesta una compilación.
4. **El workflow se lanza a mano** (`workflow_dispatch`) o por etiqueta, no en cada push.
5. **Nunca cambies el bundle ID** una vez fijado: cada cambio gasta un App ID semanal y deja la app anterior huérfana con sus datos.
6. **Credenciales.** El Apple ID, su contraseña y los códigos de verificación los escribe el propietario del proyecto. No los pidas en el chat, no los guardes en archivos ni en el repositorio.
7. **Puertas de fase.** No pases a la fase siguiente sin cumplir la puerta de salida descrita en `PLAN.md`. Si una decisión abierta bloquea el trabajo, pregunta.
8. **Antes de instalar software en el PC o crear recursos externos** (repositorio, releases), pide confirmación.
9. **Idioma.** Conversación y textos de la interfaz en español; código, identificadores, comentarios y mensajes de commit en inglés.
10. **Salud.** La app no diagnostica. En la interfaz, las pausas respiratorias y las salidas de la cama se etiquetan siempre como "posible".
11. **Al cerrar cada sesión**, actualiza la sección "Estado actual" de este archivo.
12. **Mapa de sesiones.** `PLAN.md` reparte el trabajo en 12 sesiones con su entregable y el modelo recomendado. Trabaja solo el entregable de la sesión en curso; si terminas antes, cierra en vez de adelantar la siguiente. Si la sesión pide un modelo distinto del que está activo, avísalo al empezar.

## Decisiones ya tomadas

- Swift nativo: SwiftUI, AVAudioEngine y el clasificador integrado de SoundAnalysis (`SNClassifySoundRequest`, versión 1).
- **Modo noche:** la app se queda en primer plano con la pantalla en negro puro, brillo a 0 y sin bloqueo automático. Por defecto no enciende ningún píxel. Si hay indicador opcional, es tenue y cambia de posición cada minuto. El modo boca abajo con sensor de proximidad se prueba en la Fase 1.
- La sesión de audio se activa **solo con la app en primer plano**. Categoría `.record`, modo `.measurement`. Se mantiene `UIBackgroundModes: audio` como respaldo por si el teléfono se bloquea.
- **Modo silencio:** la app no puede activar el modo de concentración. Expone tres App Intents (Iniciar noche, Terminar noche, Estado de la sesión) para un atajo "Dormir" asignado al botón de Acción. La app no emite sonidos ni vibraciones durante la sesión.
- **Datos en archivos, sin base de datos.** Una carpeta por noche en `Documents/nights/<fecha_hora>/`: `windows.csv`, `events.json`, `night.json`, `clips/` y el audio completo en AAC mono. Umbrales en `config.json`, editable sin recompilar.
- **Captura (sesión 3).** Detalle en los comentarios de `SleepCore/Config.swift` y `App/Audio/NightRecorder.swift`:
  - Ventana de 1 s con solapamiento 0,5: una fila de `windows.csv` cada 0,5 s con nivel (dBFS), las 5 clases mejores y la confianza de las clases vigiladas (`w_snoring`, `w_breathing`, ...).
  - Si el clasificador calla, se escriben filas solo con nivel: fila sin clases = falló el clasificador; hueco de filas = falló la captura.
  - Audio completo en trozos de 10 min (`audio/part-0001.m4a`, índice en `audio/segments.csv`): un `.m4a` sin cerrar no se puede leer, así un cierre inesperado pierde un trozo como mucho.
  - `session.log` por noche y `Documents/app.log` global; las mismas líneas salen por syslog (subsistema `com.misterdan100.sleeptracker`).
  - `Documents/config.json` es opcional y puede traer solo las claves a cambiar; `config.example.json` se regenera en cada arranque con los valores por defecto.
  - Tras una interrupción (llamada, alarma) la captura se reanuda cuando iOS avisa del fin o la app vuelve al frente; a ciegas solo se reintenta a los 20 min, para no competir con una alarma que sigue sonando.
- `SoundClassifier` es un **protocolo** con una implementación (Apple). Cada fila de `windows.csv` lleva una columna `engine`. Esto prepara el interruptor de YAMNet de una actualización posterior.
- Los tipos de evento viven en `SleepCore` y no dependen de las etiquetas de ningún modelo.
- **Diseño:** Liquid Glass mediante componentes estándar de SwiftUI; tema oscuro fijo con fondo negro puro; vidrio solo en la capa de controles; ningún vidrio en el modo noche. Colores por evento: ronquido naranja, habla azul, tos amarillo, movimiento gris, posible pausa rojo. Cada evento tiene además símbolo y nombre.
- La versión 1 no muestra etapas del sueño.
- **Repositorio:** público, `misterdan100/sleep-tracker` (compilación en el runner gratis e ilimitada). Ningún dato de noches se sube al repositorio.
- **Bundle ID:** `com.misterdan100.sleeptracker`. Fijo para siempre (regla 5).
- **Firma:** con el Apple ID principal del propietario (decidido el 2026-12-01, aceptando el riesgo de bloqueo que menciona la FAQ de SideStore). Nunca se escribe en el repositorio.
- Autor de los commits: "Mister" con el email noreply de GitHub (configurado solo en este repositorio).
- `SleepCore`: `swift-tools-version:6.0`, pruebas con Swift Testing (`import Testing`).

## Estructura prevista

```text
sleep_tracker/
  PLAN.md
  CLAUDE.md
  project.yml                      XcodeGen: genera el .xcodeproj en el runner
  .github/workflows/build-ipa.yml
  App/                             solo compila en el runner macOS
    SleepTrackerApp.swift
    Audio/      AudioSession, CaptureEngine, SoundClassifier, AudioFileWriter, DeviceProbe, NightRecorder
    Storage/    NightStore, SessionLog; previsto: ClipExtractor
    UI/         RecorderModel, TonightView; previsto: NightModeView, NightReportView, HistoryView, LogView
    Intents/    previsto: StartNightIntent, StopNightIntent, NightStatusIntent
  Packages/SleepCore/              Foundation pura: swift test en Windows
    Sources/SleepCore/   Window, WindowCSV, WindowAssembler, LevelAccumulator, TimeFormat, Config, NightInfo
                         previsto: Event, EventAggregator, Rules, NightSummary
    Tests/SleepCoreTests/
  tools/                           scripts de Python para graficar y calibrar
```

## Comandos habituales

Herramientas en el PC (verificadas el 2026-11-30): git 2.55, gh 2.96 (cuenta `misterdan100`), Swift 6.4.3 (winget `Swift.Toolchain`) con Visual Studio Community 2022 (C++ x64/ARM64 y Windows 11 SDK 22621), Python 3.14 y uv, pymobiledevice3 11.67.2 (instalado con `uv tool` sobre Python 3.13), iTunes 12.13.10.3, iloader 2.4.3.

Verificado:

```powershell
# Pruebas de la lógica en Windows (pasa). Si falla con "could not find CLI tool `link`", la terminal no ve SDKROOT:
# $env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT','User')
swift test --package-path Packages/SleepCore

# iPhone por USB (emparejado y de confianza; Modo Desarrollador activo)
pymobiledevice3 usbmux list
pymobiledevice3 amfi developer-mode-status
pymobiledevice3 syslog live

# Compilar el IPA en GitHub (runner xcode-27, ~1-2 min) y descargarlo
gh workflow run build-ipa.yml                 # opcional: -f xcode=27.1, --ref <rama>
gh run watch <run-id> --exit-status
gh run download <run-id> --dir build\run-<run-id>
gh run view <run-id> --log-failed             # si falla: errores de xcodebuild

# Copiar el IPA a la carpeta de SideStore en el iPhone; luego en SideStore:
# Mis apps > + > En mi iPhone > SideStore > el .ipa
# <TEAMID>: sufijo del bundle ID de SideStore (pymobiledevice3 apps list -t User); no se escribe en el repositorio
pymobiledevice3 apps push --documents com.SideStore.SideStore.<TEAMID> build\SleepTracker-<ver>-<build>.ipa Documents/SleepTracker-<ver>-<build>.ipa
```

Con `pymobiledevice3` usa PowerShell: Git Bash convierte las rutas que empiezan por `/` en rutas de Windows. En Git Bash `swift test` falla porque no ve `SDKROOT`.

Sin verificar todavía:

```powershell
# Informes de cierre
pymobiledevice3 crash pull .\crashes
```

Avisos conocidos de `swift test` en Windows: sin el Modo Desarrollador de Windows no puede crear el enlace simbólico `.build\debug` (aviso, no error); y aparece un aviso interno del toolchain sobre `wchar_t` en `WinSDK` que no afecta.

## Decisiones abiertas

- Modo avión dentro del atajo "Dormir", o solo modo de concentración.
- Cuántas noches de audio completo conservar en el teléfono.
- Boca arriba o boca abajo como modo habitual (se decide tras las dos noches de la Fase 1).

## Estado actual

- 2026-11-30: plan aprobado.
- 2026-11-30, sesión 1 (Fase 0) cerrada:
  - Herramientas del PC instaladas y verificadas (ver "Comandos habituales").
  - Repositorio git con la estructura prevista: carpetas de `App/` y `tools/` vacías, sin `project.yml` ni workflow.
  - `Packages/SleepCore` sin lógica, con una prueba mínima; `swift test` pasa en Windows.
  - Nombre del propietario retirado de `PLAN.md` y `CLAUDE.md`; el iPhone figura como teléfono de pruebas.
- Pendiente fuera del código:
  - Activar el Modo Desarrollador de Windows.
  - Actualizar iTunes a 12.13.12.3 (la ventana de administrador se canceló).
  - iPhone comprobado por USB: emparejado y de confianza, Modo Desarrollador activo, LocalDevVPN instalada, syslog funciona.
  - 2026-12-01: SideStore 0.7.0-20260911.328 instalado con iloader 2.4.3 (1 app activa de 3). **Inicia sesión y renueva** tras aplicar el arreglo comunitario al error "ADI native error -45063" (cambio de Apple del 2026-11-20, issues SideStore #1745 y #1765):
    - On-Device Anisette desactivado, servidor de anisette remoto y rotación automática apagada.
    - Fetch y "Save as Overrides" en Anisette Client Configuration, con Client Info `<MacBookPro13,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`.
    - Reset adi.pb conservando las cabeceras y cierre forzado de la app.
    - No pulsar nunca "Reset to Defaults" ni revocar certificados. Si un cambio futuro de Apple vuelve a romper el inicio de sesión, empezar por esos dos issues.
  - Primer punto de la Fase 0 (SideStore instala y renueva en iOS 27.2.1) cumplido. Queda por confirmar el límite de carga en 80 %.
- 2026-12-01, sesión 2 (Fase 0) cerrada:
  - `project.yml` (XcodeGen; el `.xcodeproj` y `App/Info.plist` se generan en el runner y no se suben), app mínima en `App/SleepTrackerApp.swift` que enlaza `SleepCore`, y workflow `build-ipa.yml` (manual o etiqueta `v*`).
  - Runner `xcode-27` (macOS 27.0.1, imagen GA desde el 2026-11-23) con Xcode 27.2, SDK iOS 27.2 y Swift 6.4.2. `macos-latest` sigue en Xcode 26.6 (SDK iOS 26.5). XcodeGen 2.49.0 por Homebrew.
  - Versión mínima de iOS: 26.0 (Liquid Glass disponible; permite volver a `macos-26` si el runner de Xcode 27 falla). `SleepCore` declara la misma.
  - `CURRENT_PROJECT_VERSION` = número de ejecución del workflow; `MARKETING_VERSION` 0.1.0 en `project.yml`.
  - Primer IPA (run 46675766997, versión 0.1.0 (1)) instalado con SideStore: la app abre en el iPhone. 2 de 3 apps activas; 1 App ID usado esta semana.
  - Puerta de la Fase 0 cumplida: la app abre y `swift test` pasa.
  - Sleep Tracker renovado una vez desde SideStore y sigue abriendo (2026-12-01).
- Pendiente de la Fase 0, fuera del código: confirmar el límite de carga en 80 %.
- 2026-12-01, sesión 3 (Fase 1), en curso:
  - Código en la rama `session-3-audio`; se fusiona en `main` cuando pase la prueba corta en el iPhone.
  - `SleepCore`: filas de ventana, CSV, niveles, ensamblador, configuración y `night.json`; 22 pruebas pasan en Windows.
  - Capa Apple: sesión de audio, motor con tap, clasificador (protocolo + Apple v1), audio por trozos, grabador con interrupciones y pantalla de prueba. Compiló a la primera y sin advertencias (run 46683263161, versión 0.1.0 (2)).
  - IPA copiado a la carpeta de SideStore (`SleepTracker-0.1.0-2.ipa`). Falta instalarlo y hacer la prueba corta: primer plano, teléfono bloqueado y una interrupción.
  - Sin verificar: descargar la carpeta de la noche con `pymobiledevice3 apps pull --documents`.
  - Nada del código de audio se ha ejecutado todavía en el teléfono.
- Próxima sesión: cerrar la 3 con la prueba corta; después la 4 (modo noche y App Intents, modelo Opus).
