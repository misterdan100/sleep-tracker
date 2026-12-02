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
- **Modo noche:** la app se queda en primer plano con la pantalla en negro puro, brillo a 0 y sin bloqueo automático. Por defecto no enciende ningún píxel. Si hay indicador opcional, es tenue y cambia de posición cada minuto. El modo boca abajo con sensor de proximidad se prueba en la Fase 1. Tiempos y brillo en la clave `nightMode` de `config.json`; la lógica de posiciones y textos está en `SleepCore/NightMode.swift` y `SessionText.swift`.
- **App Intents (iOS 26+):** `supportedModes` en lugar de `openAppWhenRun` (obsoleto). "Iniciar noche" es `.foreground(.immediate)` y no muestra diálogo para no encender la pantalla; las otras dos son `.background`. `statusBarHidden` queda obsoleto en iOS 27.3 (sustituto `.toolbarVisibility(_, for: .statusBar)`); con el SDK 27.2 no avisa.
- La sesión de audio se activa **solo con la app en primer plano**. Categoría `.record`, modo `.measurement`. Se mantiene `UIBackgroundModes: audio` como respaldo por si el teléfono se bloquea.
- **Modo silencio:** la app no puede activar un modo de concentración y no lo intenta. La noche se inicia con el botón de la app; el silencio del teléfono lo decide el propietario. **No se usan ni el botón de Acción** (ocupado, 2026-12-01) **ni el modo Sueño** (2026-12-02). La app expone tres App Intents (Iniciar noche, Terminar noche, Estado de la sesión) para Siri o atajos propios, y no emite sonidos ni vibraciones durante la sesión.
- **Datos en archivos, sin base de datos.** Una carpeta por noche en `Documents/nights/<fecha_hora>/`: `windows.csv`, `events.json`, `night.json`, `clips/` y el audio completo en AAC mono. Umbrales en `config.json`, editable sin recompilar.
- **Captura (sesión 3).** Detalle en los comentarios de `SleepCore/Config.swift` y `App/Audio/NightRecorder.swift`:
  - Ventana de 1 s con solapamiento 0,5: una fila de `windows.csv` cada 0,5 s con nivel (dBFS), las 5 clases mejores y la confianza de las clases vigiladas (`w_snoring`, `w_breathing`, ...).
  - Si el clasificador calla, se escriben filas solo con nivel: fila sin clases = falló el clasificador; hueco de filas = falló la captura.
  - Audio completo en trozos de 10 min (`audio/part-0001.m4a`, índice en `audio/segments.csv`): un `.m4a` sin cerrar no se puede leer, así un cierre inesperado pierde un trozo como mucho.
  - `session.log` por noche y `Documents/app.log` global; las mismas líneas salen por syslog (subsistema `com.misterdan100.sleeptracker`).
  - `Documents/config.json` es opcional y puede traer solo las claves a cambiar; `config.example.json` se regenera en cada arranque con los valores por defecto.
  - Tras una interrupción (llamada, alarma) la captura se reanuda cuando iOS avisa del fin o la app vuelve al frente; a ciegas solo se reintenta a los 20 min, para no competir con una alarma que sigue sonando.
  - El clasificador de Apple **falla en cuanto la app sale del primer plano** (comprobado en iOS 27.2.1: `com.apple.SoundAnalysis` error 2) y vuelve a funcionar al regresar. En segundo plano siguen el audio completo y las filas de nivel. El reintento se espacia de 30 s a 10 min y es inmediato cuando la app vuelve al frente.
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
    UI/         RootView, RecorderModel, TonightView, NightModeView, NightScreen; previsto: NightReportView, HistoryView, LogView
    Intents/    StartNightIntent, StopNightIntent, NightStatusIntent, SleepShortcuts
  Packages/SleepCore/              Foundation pura: swift test en Windows
    Sources/SleepCore/   Window, WindowCSV, WindowAssembler, LevelAccumulator, TimeFormat, Config, NightInfo,
                         NightMode, SessionText
                         previsto: Event, EventAggregator, Rules, NightSummary
    Tests/SleepCoreTests/
  tools/                           scripts de Python para graficar y calibrar
```

## Comandos habituales

Herramientas en el PC (verificadas el 2026-11-30): git 2.55, gh 2.96 (cuenta `misterdan100`), Swift 6.4.3 (winget `Swift.Toolchain`) con Visual Studio Community 2022 (C++ x64/ARM64 y Windows 11 SDK 22621), Python 3.14 y uv, pymobiledevice3 11.67.2 (instalado con `uv tool` sobre Python 3.13), iTunes 12.13.10.3, iloader 2.4.3, ffmpeg 9.0.2 con ffprobe (winget `Gyan.FFmpeg`).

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

# Descargar los datos de la app (noches, app.log) a la carpeta local nights\, que git ignora
pymobiledevice3 apps pull --documents com.misterdan100.sleeptracker.<TEAMID> Documents nights\<nombre>

# Comprobar un trozo de audio
ffprobe -v error -show_entries format=duration,bit_rate:stream=codec_name,sample_rate,channels nights\<nombre>\Documents\nights\<noche>\audio\part-0001.m4a
```

Con `pymobiledevice3` usa PowerShell: Git Bash convierte las rutas que empiezan por `/` en rutas de Windows. En Git Bash `swift test` falla porque no ve `SDKROOT`.

Sin verificar todavía:

```powershell
# Informes de cierre
pymobiledevice3 crash pull .\crashes
```

Avisos conocidos de `swift test` en Windows: sin el Modo Desarrollador de Windows no puede crear el enlace simbólico `.build\debug` (aviso, no error); y aparece un aviso interno del toolchain sobre `wchar_t` en `WinSDK` que no afecta.

## Decisiones abiertas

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
- 2026-12-01, sesión 3 (Fase 1) cerrada:
  - `SleepCore`: filas de ventana, CSV, niveles, ensamblador, configuración y `night.json`; 22 pruebas pasan en Windows.
  - Capa Apple: sesión de audio, motor con tap, clasificador (protocolo + Apple v1), audio por trozos, grabador con interrupciones y pantalla de prueba. Compiló a la primera y sin advertencias.
  - Prueba corta en el iPhone con la versión 0.1.0 (2), 3 min 20 s, noche `2026-12-01_11-50-20`:
    - Primer plano: una fila cada 0,5 s sin huecos; habla hasta 0,95 y tos hasta 1,00 de confianza.
    - Teléfono bloqueado: el audio y las filas de nivel siguen; el clasificador falla (ver "Captura").
    - Interrupción (temporizador sonando): captura detenida y reanudada al volver la app al frente, 11 s sin audio. iOS no envió el aviso de fin de interrupción.
    - Audio: AAC-LC mono 48 kHz, 32 kbps aceptados (unos 115 MB por 8 h); los dos trozos se leen con ffprobe y suman la duración registrada.
    - Clasificador: ventana por defecto de 3 s, permitida de 0,5 a 15 s; 303 clases, y las 9 vigiladas existen con esos nombres.
    - Micrófono del iPhone: fuentes "Bottom", "Front" y "Back"; por defecto queda "Bottom".
  - Observaciones para las reglas (sesión 5): el ruido de fondo de la habitación (unos -64 dBFS) sale casi siempre como `music` y la clase `silence` no pasó de 0,003; el silencio habrá que decidirlo por nivel, no por clase.
  - Versión 0.1.0 (3) (run 46697226698): reintento del clasificador espaciado e inmediato al volver al frente. Comprobado en el teléfono en la sesión 4.
  - `session-3-audio` fusionada en `main`.
- Pendiente de la Fase 1, fuera de la sesión 3: grabar un tramo con cada micrófono (selector de la pantalla de prueba). La alarma con la app en pantalla ya se comprobó en la sesión 4: no deja la captura esperando los 20 min.
- 2026-12-01/02, sesión 4 (Fase 1) cerrada, rama `session-4-night-mode` fusionada en `main`:
  - `SleepCore`: configuración del modo noche, protección contra marcas (posición del indicador y desplazamiento de los controles) y textos de las acciones; 37 pruebas pasan en Windows.
  - Capa Apple: pantalla negra (`NightModeView`), brillo, bloqueo automático y proximidad (`NightScreen`), `RecorderModel` compartido con las acciones, y las tres App Intents. Versión 0.1.0 (4) (run 46700556251) compiló a la primera y sin advertencias; IPA instalado.
  - Prueba en el iPhone con 0.1.0 (4), noche `2026-12-01_12-54-51`, iniciada con el botón de la app, boca abajo con proximidad:
    - 44 min 45 s en modo noche, 44 min 38 s con el sensor tapado: **0 filas sin clases y ningún hueco**. El clasificador aguanta con la pantalla negra y el panel apagado.
    - Interrupción a los 44 min 45 s (motivo 0) por una alarma del Reloj: iOS avisó del fin, pero reactivar la sesión falló con `'!pla'` (561015905) en segundo plano; se reanudó al volver al frente, 18,9 s sin audio.
    - Reintento inmediato del clasificador al volver al frente (cambio de la versión 3): comprobado, las clases vuelven en 1 s.
    - **Fallo:** tras apagar la alarma, el propietario no pudo sacar los controles: la pantalla siguió negra y grabando, y tuvo que cerrar la app desde el selector de apps. El registro no tiene ningún "controls shown", así que la pulsación larga de 2 s nunca se reconoció; con brillo 0 y texto al 35 % tampoco se habrían leído de día. La noche quedó sin "night ended" y `night.json` con los contadores de las 13:39:56.
    - Fondo de la habitación: unos -64 dBFS, clase principal `music` en el 91 % de las filas, igual que en la sesión 3.
  - Silencio redefinido sin el botón de Acción: automatizaciones de Atajos con el modo Sueño (`PLAN.md`, "Modo silencio"); textos de la app actualizados.
  - Arreglo de los controles en 0.1.0 (5) (run 46738852502, sin advertencias, IPA en la carpeta de SideStore, probado): aparecen con doble toque, con 1 s de pulsación y siempre que la app vuelve al frente; mientras se ven, el brillo sube a `controlsBrightness` (0,3) y el texto va al 80 % (`controlsOpacity`). Cada toque en la pantalla negra se registra ("touch on the night screen", como mucho cada 5 s).
  - Prueba en el iPhone con 0.1.0 (5), noche `2026-12-01_15-41-49` (3 min, boca arriba, iniciada y terminada con los botones de la app): el propietario confirma que todo funciona.
    - Los tres caminos a los controles funcionan: doble toque, pulsación de 1 s y volver a la app (6 veces en 3 min). "Detener noche" cierra la noche con "ended (user)".
    - Alarma del Reloj con la app en pantalla y el teléfono desbloqueado: **llega como aviso en la parte de arriba, no a pantalla completa**, y la app sigue activa. La captura se corta; iOS avisa del fin a los 13 s, el primer intento falla con `'!pla'` incluso en primer plano, y el reintento de 5 s la reanuda: 20,5 s sin audio, sin tocar nada.
    - En la primera prueba (boca abajo, panel apagado por el sensor) la app sí pasó a segundo plano tras la alarma; no está claro si la alarma salió a pantalla completa o si fue un gesto del propietario.
    - Filas sin clases: solo en los tramos en segundo plano (prueba de volver a la app) y en la interrupción.
  - 0.1.0 (6) (run 46753726553, sin advertencias, probado): en modo noche, una interrupción (alarma o llamada) muestra los controles con el brillo de `controlsBrightness`, para que el aviso de la alarma se vea; siguen visibles mientras dure y se ocultan 10 s después de reanudarse la captura.
  - Prueba en el iPhone con 0.1.0 (6), noche `2026-12-02_16-48-09` (1 min 24 s, iniciada con el botón de la app, alarma del Reloj al minuto): los controles aparecen en el mismo instante en que la alarma corta la captura ("controls shown (interruption)"); iOS avisa del fin a los 5 s, el primer intento falla otra vez con `'!pla'` y el reintento de 5 s reanuda: 15,5 s sin audio. Solo 4 filas sin clases, todas del corte. El propietario confirma que se ve bien.
  - Cierre (2026-12-02): el propietario no usa el modo Sueño, así que las automatizaciones salen de la ruta principal y quedan como opcionales. Las tres App Intents compilan y están en el bundle (`Metadata.appintents`), pero **nunca se han ejecutado en el teléfono**. Textos de la sección "Silencio" cambiados sin compilar (solo cadenas); entran en la próxima compilación.
  - Entregable de la sesión 4 cumplido en lo que el propietario usa: modo noche que parece apagado, controles accesibles, proximidad, alarma visible y captura que se reanuda sola.
- Pendiente para una sesión posterior: cerrar al arrancar una noche que quedó abierta por un cierre de la app (hoy queda sin "ended" y con `night.json` desactualizado).
- Pendiente de la Fase 1 (fuera de la sesión 4): las dos noches completas, boca arriba y boca abajo, que necesita la sesión 5.
- Próxima sesión: la 5 (diagnóstico con los registros de las dos noches y correcciones, modelo Fable).
