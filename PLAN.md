# Sleep Tracker personal para iPhone — investigación y plan de desarrollo

> **Para Claude Code.** Este archivo es una exportación del documento de plan (30 de noviembre de 2026).
> Documento vivo: https://claude.ai/artifact/ULFZpCdR9Wnh3n3szFRvF2
> Las reglas de trabajo y las decisiones ya tomadas están resumidas en `CLAUDE.md`. Si este archivo y el documento vivo difieren, pregunta al propietario del proyecto.


## Resumen

La app es viable como herramienta personal: un iPhone puede escuchar toda la noche con la pantalla bloqueada, clasificar ronquidos, habla y tos en el propio dispositivo, y todo el ciclo de compilar e instalar se hace desde Windows sin Mac. Lo que no es realista con solo audio es obtener etapas de sueño fiables ni diagnosticar apnea.

| Lo que pediste | Viabilidad | Cómo se logra |
| --- | --- | --- |
| Ronquidos: cuándo, cuánto y qué tan fuerte | Alta | Clasificador de sonidos integrado en iOS más nivel sonoro en dB |
| Hablar dormido y tos | Alta | El mismo clasificador (clases de habla, susurro y tos) |
| Movimiento en la cama | Media | Ráfagas de ruido de roce; opcional, acelerómetro con el teléfono sobre el colchón |
| Levantarse | Media-baja | Heurística: ráfaga de actividad seguida de ausencia de respiración audible |
| Etapas del sueño | Baja | Solo una estimación gruesa tranquilo / inquieto / despierto |
| Apnea | No diagnosticable | Marcar patrones ronquido → silencio → jadeo y guardar el clip para llevarlo a un médico |

**Ruta recomendada:** app nativa en Swift para un iPhone 15 Pro Max de pruebas (no personal) con iOS 27.2.1 (SwiftUI, AVAudioEngine y SoundAnalysis). De noche se queda abierta con la pantalla en negro puro, y al activar el modo Sueño una automatización de Atajos inicia el registro. Se compila en GitHub Actions como IPA sin firmar y se instala con iloader y SideStore usando un Apple ID gratuito.

**Una corrección a la premisa:** estas apps sí gastan batería. Sleep Cycle declara cerca de 30 % por noche y, igual que Pillow, recomienda dejar el teléfono conectado al cargador. El plan asume el iPhone enchufado.

**Dos comprobaciones van primero.** La Fase 0 confirma que SideStore instala en iOS 27.2.1, algo que su documentación aún no garantiza. La Fase 1 son dos noches de prueba del modo de pantalla negra, que miden estabilidad, batería y silencio.

## Cómo escuchan toda la noche las apps comerciales

Usan el modo de audio en segundo plano de iOS: mientras la app tenga una sesión de audio activa grabando, el sistema no la suspende aunque la pantalla esté bloqueada. No hay ningún truco adicional.

**El mecanismo en iOS**

- La app declara `audio` en `UIBackgroundModes` y configura `AVAudioSession` en categoría de grabación. La [documentación de Apple](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/record) indica que con eso la grabación continúa al bloquear la pantalla.
- Un ingeniero de soporte de Apple confirmó en 2026 que esa combinación basta para permanecer activa indefinidamente en iOS 26, sin CallKit ni tareas especiales ([hilo del foro](https://developer.apple.com/forums/thread/826462)). Dio dos condiciones: activar la sesión solo con la app en primer plano y evitar APIs de alto nivel que activan o desactivan la sesión por su cuenta.
- El audio se lee con un *tap* de `AVAudioEngine` sobre el micrófono, que entrega bloques de muestras a la app. Cada bloque se mide (nivel en dB) y se pasa al clasificador.
- La grabación solo sobrevive si se inició en primer plano. Si se cierra la app desde el selector de apps, se detiene.

**Batería: sí gastan, pero lo controlan**

| App | Lo que declara |
| --- | --- |
| [Sleep Cycle](https://support.sleepcycle.com/hc/en-us/articles/206704539-Do-I-have-to-keep-the-charger-connected-all-night) | Cerca de 30 % de batería por noche en promedio; recomienda cargador |
| [Pillow](https://intercom.help/pillow_app/en/articles/3733496-why-do-i-have-to-keep-my-iphone-or-ipad-plugged-during-the-night) | Recomienda mantenerlo enchufado; el seguimiento y la grabación bajan bastante la batería |
| [Snore IQ](https://producthunt.com/products/snore-iq-on-device-ai-snore-detection) (desarrollador independiente) | 8–13 % por noche tras optimizar ciclos de trabajo y tamaño de buffers |

El consumo se mantiene razonable porque la pantalla está apagada, no hay red, el modelo es pequeño y corre en el dispositivo, se clasifica por ventanas en vez de muestra a muestra, y no se guarda toda la noche sino fragmentos. SnoreLab, por ejemplo, [guarda 20 muestras por noche](https://www.snorelab.com/how-snorelab-works) por defecto.

**Dónde va el teléfono y qué sensores usan**

- [Sleep Cycle](https://www.sleepcycle.com/features/the-technology-that-powers-sleep-cycle/) recomienda el micrófono con el teléfono junto a la cama: detecta respiración, movimientos y ronquidos por sonido. Su método alterno combina micrófono y acelerómetro.
- [Pillow](https://intercom.help/pillow_app/en/articles/12135715-how-does-pillow-track-sleep-and-monitor-awakening-times) usa sobre todo el Apple Watch (pulso y movimiento). Sin reloj recurre al micrófono y los sensores de movimiento del iPhone, y reconoce que así es menos preciso.

**Puntos frágiles conocidos**

- Una llamada o una alarma interrumpe la sesión de audio. Hay reportes de que reactivarla en segundo plano después de una llamada [puede fallar](https://developer.apple.com/forums/thread/813278). El modo de concentración Sueño reduce el riesgo, y la app debe registrar cualquier hueco en el informe.

## Cómo clasifican los sonidos

Todas siguen la misma receta: cortar el audio en ventanas de alrededor de un segundo, convertir cada ventana en un espectrograma y pasarla por una red neuronal que devuelve probabilidades por tipo de sonido. Después agrupan ventanas consecutivas en eventos (un episodio de ronquido, una frase, una tos).

**Lo que usan las apps comerciales**

- [Sleep Cycle](https://sleepcycle.com/sleep-talk/ai-that-listens-understanding-sleep-through-sound) describe un modelo propio entrenado con años de audio real de sueño. Atiende a la duración de cada respiración, los cambios de postura y la regularidad del ronquido.
- [SleepWatch](https://formative.jmir.org/2025/1/e67861) publicó que su detector es una red profunda entrenada con más de 60 000 sonidos etiquetados como ronquido o no ronquido. En banco de pruebas alcanzó 95,6 % de exactitud.
- Pillow indica en su ficha de la App Store que procesa las grabaciones con aprendizaje automático en el dispositivo.

Ninguna publica su modelo. Tú no necesitas entrenar uno para empezar.

**Lo que usará tu app: tres opciones, en orden de preferencia**

| Opción | Qué es | Ventaja | Costo |
| --- | --- | --- | --- |
| A. Clasificador integrado de Apple, en vivo | `SNClassifySoundRequest` versión 1 del framework SoundAnalysis (iOS 15+) | Cero entrenamiento y cero dependencias; [303 clases](https://zenn.dev/shu223/articles/soundanalysis-builtin) que incluyen `speech`, `whispering`, `breathing`, `snoring`, `gasp`, `cough`, `sneeze` y `sigh` | Un [reporte en el foro de Apple](https://developer.apple.com/forums/thread/811582) dice que falla al pasar a segundo plano en iOS 17; nadie lo confirmó ni lo desmintió |
| B. El mismo clasificador, por la mañana | Grabar la noche en un archivo comprimido y analizarlo al abrir la app con `SNAudioFileAnalyzer` | Evita el posible fallo en segundo plano; permite reanalizar noches viejas con reglas nuevas | Varios minutos de proceso al despertar y unos 100 MB por noche mientras se conserva el audio |
| C. YAMNet en Core ML | Modelo abierto de Google, [521 clases de AudioSet](https://www.tensorflow.org/hub/tutorials/yamnet) (ronquido, respiración, jadeo, tos, habla) | Corre en segundo plano sin depender del clasificador de Apple | Hay que calcular en la app el espectrograma mel a 16 kHz que [espera el modelo convertido](https://huggingface.co/Yehor/YAMNet-CoreML) |

El clasificador de Apple es multietiqueta: cada clase recibe una confianza independiente, así que una ventana puede marcar ronquido y habla a la vez.

**Qué tan fiable es detectar ronquidos con un teléfono**

- Una [validación de SnoreLab contra poligrafía](https://pmc.ncbi.nlm.nih.gov/articles/PMC8304057) encontró buena concordancia sobre todo en ronquido intenso.
- Otra app, Snore Clock, acertó el 95 % de las veces en [su estudio](https://pmc.ncbi.nlm.nih.gov/articles/PMC8857100), pero solo el 65 % de lo que marcó como ronquido lo era.

La lección para el diseño: los falsos positivos son normales, así que cada evento debe guardar su clip de audio para verificarlo de oído.

## Etapas del sueño, movimiento y apnea

Con solo el micrófono de un teléfono, distinguir dormido de despierto funciona bien; separar sueño ligero, profundo y REM no. Las apps que muestran etapas las infieren de la respiración y el movimiento con modelos entrenados contra miles de estudios de sueño clínicos, algo que un proyecto personal no puede replicar.

**Lo que logra la investigación publicada**

| Estudio | Datos | Resultado |
| --- | --- | --- |
| [Hong et al., 2022](https://www.pubmed.gov/35783665/) | Audio grabado durante polisomnografía en hospital | 70 % de coincidencia en 4 etapas; 68 % con audio de teléfono |
| [Tran et al., 2023](https://www.jmir.org/2023/1/e46216) | 45 noches en casa con iPhone, contra polisomnografía | 4 etapas: 59,4 %. Vigilia / REM / no REM: 76,2 %. Dormido / despierto: 88,5 % |

El segundo estudio entrenó su modelo con 812 noches de hospital y 829 grabaciones caseras, y aun así le cuesta separar sueño ligero de profundo. Sus autores advierten que asume una sola persona durmiendo en la habitación.

**Qué hará la app en cada caso**

- **Etapas:** la versión 1 no las muestra. Ofrece una línea de tiempo de tres estados (tranquilo, inquieto, probablemente despierto) calculada a partir de la actividad sonora. Si más adelante quieres etapas reales, la vía es un reloj con sensor de pulso, que es el método principal de Pillow.
- **Movimiento:** con el teléfono en la mesa de noche, se infiere de ráfagas de ruido que no son ronquido, habla ni tos. Como mejora opcional, el acelerómetro con el teléfono sobre el colchón.
- **Levantarse:** no hay una señal directa. Se aproxima con una ráfaga de actividad seguida de varios minutos sin respiración audible. Se etiquetará como "posible".
- **Apnea:** la app no la diagnostica ni la descarta. Un [estudio de 2024](https://doaj.org/article/a61f7b62ffe940e6a3c67bd2c68524d9) comparó el puntaje de SnoreLab con polisomnografía simultánea y no halló correlación significativa; concluye que no sirve para tamizaje. Lo que sí puede hacer tu app es marcar el patrón sospechoso (ronquido o respiración rítmica, silencio de 10 segundos o más, y reanudación con jadeo) y guardar el clip.

Si esos clips muestran pausas repetidas, o tienes somnolencia diurna, el diagnóstico lo da un estudio de sueño; los clips son un buen material para llevar a esa consulta.

## Flujo de trabajo en Windows sin Mac

El flujo que propones (GitHub + iloader + SideStore) es el que funciona hoy y es el que recomiendo. El código se escribe en Windows, un runner macOS de GitHub lo compila, y el iPhone lo firma e instala con tu Apple ID gratuito.

1. **Escribir.** Claude Code edita el proyecto en `C:\dev\sleep_tracker` y lo sube a un repositorio de GitHub.
2. **Probar la lógica en local.** Las reglas que convierten ventanas en eventos viven en un paquete Swift sin dependencias de Apple. Se prueban en Windows con `swift test` usando el toolchain de Swift para Windows.
3. **Compilar en la nube.** Un workflow de GitHub Actions genera el proyecto con XcodeGen a partir de un `project.yml`, ejecuta `xcodebuild archive` con la firma desactivada y empaqueta el `.app` en un `.ipa` sin firmar.
4. **Preparar el iPhone, una sola vez.** Instalar iTunes (la versión de Apple) e iloader en el PC; con el iPhone por USB, iloader instala SideStore. En el teléfono: confiar en tu Apple ID, activar el Modo Desarrollador e instalar LocalDevVPN desde la App Store.
5. **Instalar la app.** Descargar el `.ipa` del workflow e instalarlo con iloader por USB, o abrirlo desde SideStore en el propio teléfono.
6. **Renovar cada semana.** SideStore vuelve a firmar la app desde el teléfono con LocalDevVPN encendido, sin PC.

Esqueleto del workflow (sin probar; Claude Code lo ajusta en la Fase 0):

```yaml
name: build-ipa
on: workflow_dispatch
jobs:
  build:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - run: brew install xcodegen && xcodegen generate
      - run: >
          xcodebuild archive -project SleepTracker.xcodeproj -scheme SleepTracker
          -configuration Release -destination 'generic/platform=iOS'
          -archivePath build/SleepTracker.xcarchive
          CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
      - run: |
          mkdir Payload
          cp -r build/SleepTracker.xcarchive/Products/Applications/SleepTracker.app Payload/
          zip -r SleepTracker.ipa Payload
      - uses: actions/upload-artifact@v4
        with: { name: SleepTracker-ipa, path: SleepTracker.ipa }
```

**Límites del Apple ID gratuito** ([FAQ de SideStore](https://docs.sidestore.io/docs/faq))

| Límite | Valor | Efecto en este proyecto |
| --- | --- | --- |
| Vigencia de la firma | 7 días | Si no se renueva, la app deja de abrir; los datos se conservan mientras no la borres |
| Apps activas a la vez | 3, contando SideStore | Usas 2: SideStore y la tuya |
| App IDs nuevos por semana | 10 | No cambiar el bundle ID entre compilaciones |
| Cuenta de desarrollador de pago | 99 USD al año | Sube la vigencia a 365 días; opcional |

**Estado actual de las herramientas**

- [iloader](https://docs.sidestore.io/docs/installation/prerequisites) es el instalador que usa la guía oficial de SideStore. Funciona en Windows de 64 bits y necesita iTunes para detectar el teléfono. Se instala con `winget install -e --id nabdev.iloader`; la versión listada a fines de octubre de 2026 es la [2.4.1](https://wingetly.io/apps/nabdev/iloader).
- SideStore pide iOS 15 o superior. Una [guía de octubre de 2026](https://libshortcut.com/blog/install-ipa-with-sidestore/) señala que iOS 26.4 cambió la validación de la conexión local y que, si aparecen errores de VPN, hay que reinstalar con iloader.
- En octubre de 2026 hubo varias versiones de iloader para corregir fallos de inicio de sesión con Apple ID, según [un resumen de esos cambios](https://builds.io/blog/technologies/ios-technologies/iloader-sidestore-install-guide/). Aprobar el inicio de sesión desde un dispositivo de confianza evita el problema con los códigos SMS.
- La FAQ de SideStore menciona bloqueos de Apple ID asociados a servidores de autenticación antiguos. Por prudencia, considera usar un Apple ID secundario solo para firmar.

**Costo de compilar**

- Repositorio público: los runners estándar, incluido macOS, son [gratuitos y sin límite](https://dev.to/kalemi/is-github-actions-free-9g0).
- Repositorio privado en plan Free: 12 USD de uso incluido al mes desde el 28 de octubre de 2026. A 0,062 USD por minuto de macOS son unos 193 minutos, cerca de 24 compilaciones de 8 minutos.

**Depurar sin Xcode**

- La app lleva su propia pantalla de registro y escribe un archivo de log exportable.
- [pymobiledevice3](https://pypi.org/project/pymobiledevice3) corre en Windows y permite ver el syslog del iPhone en vivo (`pymobiledevice3 syslog live`) y descargar informes de cierre inesperado (`pymobiledevice3 crash pull`).

**Alternativa a evaluar después: xtool**

[xtool](https://github.com/xtool-org/xtool) compila, firma e instala apps iOS hechas como paquete SwiftPM desde Linux o desde Windows a través de WSL. Daría un ciclo local sin esperar al runner. Exige una [descarga única de Xcode](https://topzeedev.com/blog/mobile-development/xtool-build-iphone-apps-without-a-mac/) con tu Apple ID para extraer el SDK de iOS. No lo he verificado en tu equipo; conviene probarlo solo cuando la Fase 1 esté resuelta.

**Por qué Swift nativo y no React Native o Flutter:** las dos piezas críticas, la captura con AVAudioEngine y el clasificador de SoundAnalysis, son APIs nativas. Un framework multiplataforma obligaría a escribir igual esos módulos en Swift y añadiría otra capa que depurar a ciegas.

## Arquitectura propuesta

La app es una tubería dentro del iPhone: captura, mide, clasifica, agrupa en eventos y guarda. Nada se envía a servidores.

```text
Sesión de audio (AVAudioSession .record; app abierta en negro, segundo plano de respaldo)
        |
        v
AVAudioEngine (tap sobre el micrófono, bloques mono)
        |
        +--> Medidor de nivel (RMS en dB cada segundo) ------+
        |                                                     |
        +--> Clasificador de sonidos (SoundAnalysis v1) ------+--> Motor de eventos (SleepCore)
        |                                                              |
        +--> Grabador (AAC mono, noche completa) ----------------------+--> Carpeta de la noche
                                                                             (windows.csv, events.json,
                                                                              night.json, clips/, audio)
                                                                                |
                                                          +---------------------+---------------------+
                                                          v                                           v
                                                 Informe en la app                              Exportar al PC
```

Una sola sesión de grabación alimenta tres consumidores. El motor de eventos solo recibe números (dB y confianzas), nunca audio; por eso se puede probar en Windows con los CSV exportados de tus noches.

**Decisiones de diseño**

- **Archivos en vez de base de datos.** Cada noche es una carpeta con CSV, JSON y clips. Se copia al PC tal cual y Claude Code la analiza con Python sin tocar la app.
- **Umbrales fuera del código.** Viven en un `config.json`; calibrarlos no exige recompilar ni gastar minutos de runner.
- **Reanálisis.** Mientras se conserve el audio completo, una noche vieja se puede volver a procesar con reglas nuevas.
- **Privacidad.** El audio no sale del teléfono salvo que tú lo exportes; los clips se borran desde la app.

**Estructura del repositorio**

```text
sleep_tracker/
  project.yml                      XcodeGen: genera el .xcodeproj en el runner
  CLAUDE.md                        reglas de trabajo para Claude Code
  .github/workflows/build-ipa.yml
  App/                             solo compila en el runner macOS
    SleepTrackerApp.swift
    Audio/      AudioSession, CaptureEngine, LevelMeter, SoundClassifier, NightRecorder
    Storage/    NightStore, ClipExtractor
    UI/         TonightView, NightModeView, NightReportView, HistoryView, LogView
    Intents/    StartNightIntent, StopNightIntent, NightStatusIntent
  Packages/SleepCore/              Foundation pura: swift test en Windows
    Sources/SleepCore/   Window, Event, EventAggregator, Rules, NightSummary, Config
    Tests/SleepCoreTests/
  tools/                           scripts de Python para graficar y calibrar
```

## Modo noche: pantalla negra en primer plano

La app permanece abierta toda la noche con la pantalla en negro puro y, por defecto, sin un solo píxel propio encendido. En un panel OLED cada píxel emite su propia luz y no hay retroiluminación ([Apple](https://support.apple.com/109039)), así que el negro puro se ve como pantalla apagada. Este modo además esquiva el riesgo del clasificador, porque la app nunca pasa a segundo plano.

**Cómo se construye**

| Elemento | Implementación |
| --- | --- |
| Que no se bloquee | `isIdleTimerDisabled = true` mientras dura la sesión |
| Negro puro | Vista a pantalla completa en #000000, sin animaciones ni redibujado periódico |
| Brillo | Guardar el brillo actual, bajarlo a 0 al entrar en negro y restaurarlo al salir |
| Sin elementos fijos del sistema | Ocultar la barra de estado y el indicador de inicio |
| Toques accidentales | La pantalla negra ignora los toques; una pulsación larga de 2 segundos muestra controles tenues durante 10 segundos |
| Teléfono boca abajo (opcional) | Sensor de proximidad con `isProximityMonitoringEnabled`: al cubrirlo, iOS apaga el panel por completo y la app sigue en primer plano |
| Bloqueo accidental | La grabación continúa gracias al modo de audio en segundo plano y el cambio queda anotado en el registro |

**Protección contra el quemado**

- Por defecto la app no enciende nada: no hay imagen que se pueda quemar.
- Si activas un indicador opcional (la hora o un punto de "grabando"), se dibuja en gris oscuro, a brillo mínimo, y salta cada minuto a una posición distinta de toda la pantalla.
- Los controles temporales aparecen cada vez con un pequeño desplazamiento, para que tampoco repitan píxeles.
- Según [Apple](https://support.apple.com/109039), el quemado aparece en casos extremos: la misma imagen de alto contraste a brillo alto durante periodos prolongados. El modo noche es la situación opuesta.

**Lo que la app no controla**

- **El punto naranja del micrófono.** Lo dibuja iOS mientras el micrófono está en uso y [no existe API pública para ocultarlo](https://developer.apple.com/forums/thread/697281). Queda fijo en la zona de la Dynamic Island, sin rotación posible. A brillo mínimo el riesgo es bajo, pero no puedo asegurar que sea nulo tras meses de uso diario. La única forma de eliminarlo es el modo boca abajo, que apaga el panel entero.
- **El sensor de proximidad en este modelo.** Un desarrollador reporta que en el iPhone 15 Pro Max [tarda unos 3 segundos en activarse](https://developer.apple.com/forums/thread/765420). Nadie documenta cómo se comporta durante 8 horas; hay que probarlo.
- **El consumo.** El panel encendido en negro previsiblemente gasta más que el teléfono bloqueado. Se mide en la Fase 1, con el cargador puesto.

**Recomendación:** empezar boca arriba con pantalla negra, que es lo más simple, y probar una segunda noche boca abajo. Si el sensor de proximidad aguanta la noche, ese pasa a ser el modo por defecto porque no deja nada encendido.

## Modo silencio

iOS no permite que una app active por sí sola el No molestar. Lo que sí se puede es que un solo gesto haga las dos cosas, silenciar el teléfono e iniciar la noche: activar el modo Sueño a mano, y que una automatización personal de Atajos inicie la noche al detectarlo. El botón de Acción no se usa porque el propietario lo tiene asignado a otras cosas (decidido el 2026-12-01).

**Tres capas de silencio**

| Capa | Qué calla | Quién la activa |
| --- | --- | --- |
| 1. La sesión de grabación | Sonidos del sistema y vibraciones que la app podría disparar; iOS los [desactiva por defecto al grabar](https://developer.apple.com/forums/thread/672371). La guía de audio de Apple indica además que, con una sesión de grabación activa, [no suenan los avisos de mensajes entrantes](https://developer.apple.com/Library/ios/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/ConfiguringanAudioSession/ConfiguringanAudioSession.html) | La app, sola, al iniciar la noche |
| 2. Modo de concentración Sueño | Notificaciones, llamadas y el encendido de pantalla que provocan | Tú, desde el Centro de control, con el teléfono desbloqueado |
| 3. Modo avión (opcional) | Todo lo que llega por red | La automatización, si lo quieres; la app no necesita conexión de noche |

**Cómo se inicia y se termina la noche**

| Ruta | Gesto | Qué pasa |
| --- | --- | --- |
| Principal | Activar Sueño en el Centro de control | La automatización "Al activar Sueño" ejecuta "Iniciar noche": la app se abre, empieza a grabar y pasa a pantalla negra |
| Manual | Botón "Iniciar noche" de la app | Igual, pero el modo Sueño lo activas tú aparte, antes o después |
| Por voz | "Iniciar noche en Sleep Tracker" a Siri | Igual que la manual |
| Final | Desactivar Sueño, o "Detener noche" en la app | La automatización "Al desactivar Sueño" ejecuta "Terminar noche" y muestra el resumen |

**Las dos automatizaciones, una vez** (Atajos > Automatización > Nueva automatización > Modo de concentración > Sueño)

1. "Al activarse", con "Ejecutar inmediatamente": opcionalmente "Activar modo avión", y después "Iniciar noche".
2. "Al desactivarse", con "Ejecutar inmediatamente": "Terminar noche".

Si usas el horario de sueño de Salud, Sueño se activa solo a la hora de acostarte, quizá con el teléfono bloqueado. "Iniciar noche" necesita abrir la app, y está por ver si iOS lo permite con el teléfono bloqueado o pide desbloquear. Mientras no se compruebe, lo seguro es activar Sueño a mano con el teléfono desbloqueado. Con el horario, la segunda automatización también termina la noche sola a la hora de despertar.

**Lo que aporta la app**

- Tres acciones para Atajos mediante App Intents: Iniciar noche, Terminar noche y Estado de la sesión. Sirven a las automatizaciones, a Siri y a cualquier atajo propio.
- Categoría de audio `record`, nunca `playAndRecord`, y ningún sonido ni vibración propios durante la sesión.
- En la pantalla Esta noche, una sección "Silencio" que explica las dos automatizaciones y recuerda activar Sueño si inicias la noche con el botón.

**Configurar el modo de concentración, una vez**

- Usar el modo Sueño o crear uno propio para las noches con registro.
- No permitir personas ni apps, y desactivar las notificaciones urgentes y las llamadas repetidas.
- Si necesitas estar localizable para emergencias, permite solo uno o dos contactos.

**Lo que seguirá sonando**

- Las alarmas del Reloj atraviesan el modo de concentración. Es lo deseable para despertar; la app anota la hora en que la alarma interrumpe la grabación.
- Las alertas de emergencia del gobierno, donde existan, se desactivan aparte en Ajustes > Notificaciones.

Esta última lista es conocimiento general de iOS, no algo que haya verificado en iOS 27.2.1. La Fase 1 incluye una prueba: enviarte una notificación y una llamada con el modo activo y comprobar que no suenan, no vibran y no encienden la pantalla.

**Alternativas descartadas**

- El botón de Acción, que era la ruta original: el propietario lo usa para otras acciones.
- Una automatización de Atajos que active el modo de concentración [cada vez que se abre la app](https://support.apple.com/en-gu/guide/shortcuts/apde31e9638b/ios). Silenciaría el teléfono también cuando solo entras a ver un informe.
- Un control propio en el Centro de control o en la pantalla bloqueada: necesita una extensión de widget, que gasta un App ID más con la firma gratuita y compila aparte. Queda como mejora posible si la automatización falla.
- Toque posterior (Accesibilidad > Tocar): se dispara sin querer al dejar el teléfono en la mesa.

## iPhone 15 Pro Max e iOS 27.2.1

El hardware aporta tres cosas útiles: la pantalla OLED, los cuatro micrófonos y el límite de carga. iOS 27 no anuncia nada nuevo para clasificar sonido o medir sueño, y sí trae un riesgo para la instalación con SideStore.

**Hardware**

| Recurso | Uso en la app | Estado |
| --- | --- | --- |
| Botón de Acción | No se usa: el propietario lo tiene asignado a otras cosas | Descartado el 2026-12-01 |
| Pantalla OLED | Modo noche en negro puro | Diseñado; consumo por medir |
| Sensor de proximidad | Apagado total del panel con el teléfono boca abajo | Por probar durante una noche |
| [Cuatro micrófonos](https://geekschalk.com/?p=3845): dos abajo, uno delante y uno detrás | iOS los expone como [fuentes de entrada seleccionables](https://developer.apple.com/library/ios/qa/qa1799/_index.html). La Fase 1 graba un tramo con cada una y se queda con la que mejor capte desde la mesa de noche | Por probar |
| [Límite de carga](https://support.apple.com/108055) entre 80 % y 100 % | Ponerlo en 80 % reduce el desgaste de dormir cada noche enchufado | Ajuste tuyo, en Batería |
| USB-C | Copiar las noches al PC y leer el syslog por cable | Disponible |
| Acelerómetro | Movimiento, si alguna vez pones el teléfono sobre el colchón | Opcional, Fase 5 |
| Apple Intelligence (15 Pro en adelante) | Resumen en texto de la noche generado en el teléfono con el framework Foundation Models | Opcional, Fase 5 |

**iOS 27 para desarrolladores**

- La [página de novedades de Apple](https://developer.apple.com/ios/whats-new/) presenta Core AI, un framework nuevo para ejecutar modelos propios en el dispositivo. Solo importa si se llega a la opción C (YAMNet); en ese caso hay que revisar su documentación antes de elegir entre Core ML y Core AI.
- Esa página no menciona cambios en SoundAnalysis ni en la ejecución en segundo plano. El plan de captura y clasificación no cambia.
- La versión mínima de la app se fija en la Fase 0 según el Xcode que traiga el runner de GitHub. Como es solo para tu teléfono, no hay que dar soporte a versiones antiguas.

**SideStore en iOS 27: el punto a verificar primero**

- iOS 27.2.1 es la versión vigente, publicada el 9 de noviembre de 2026.
- Durante las betas de iOS 27 hubo fallos de SideStore (error 1006) que se resolvían [actualizando al canal nightly y regenerando el archivo de emparejamiento](https://builds.io/blog/technologies/ios-technologies/ios-27-beta-sideloading-broken-fix/).
- Una [ficha de iloader de octubre](https://silzee.com/sideloading-tools/iloader) advierte que el soporte de iOS 27.2 no está confirmado de forma independiente y que hay reportes de errores de firma.
- Un [repositorio comunitario](https://github.com/Owlock/sidestore-grandslam-fix) describe bucles de inicio de sesión en SideStore 0.7.0 nightly tras un cambio de Apple del 20 de noviembre de 2026, con un arreglo manual.
- Existe una herramienta nueva, [SideInstaller](https://github.com/FrizzleM/SideInstaller), que dice instalar SideStore en iOS 27 desde el propio teléfono. Tiene días de publicada y pide las credenciales del Apple ID; no la recomiendo hasta que tenga más recorrido.

Ninguna de estas fuentes es oficial de SideStore, cuya documentación aún no menciona iOS 27. Por eso la Fase 0 empieza por instalar SideStore y una app de prueba antes de escribir código.

**Plan B si SideStore no funciona en tu teléfono:** cuenta de desarrollador de Apple (99 USD al año), firma en el runner de GitHub y entrega por TestFlight. No depende de herramientas de terceros. No he verificado ese flujo de punta a punta desde Windows; se detallaría solo si hace falta.

## Diseño de la interfaz

La interfaz usa Liquid Glass a través de los componentes estándar de SwiftUI, con dos reglas propias: tema oscuro siempre y nada de vidrio en el modo noche. Una precisión: Liquid Glass llegó con iOS 26; iOS 27 lo refina y lo vuelve obligatorio.

**Liquid Glass en iOS 27**

- Los controles y elementos de navegación estándar de SwiftUI [adoptan el material automáticamente](https://developer.apple.com/documentation/technologyoverviews/liquid-glass). No hay que programarlo.
- Para vistas propias existen el modificador `glassEffect()`, el contenedor `GlassEffectContainer` y los estilos de botón `.glass` y `.glassProminent` ([sesión de Apple](https://developer.apple.com/videos/play/wwdc2025/323/)).
- Apple pide [limitar el efecto](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) a los elementos funcionales más importantes.
- iOS 27 trae bordes más definidos y un vidrio más claro en modo oscuro. Añade un control del sistema con el que cada usuario gradúa el vidrio de transparente a opaco ([resumen para diseñadores](https://designfornative.com/what-designers-need-to-know-about-ios-27/)).
- Con Xcode 27 desaparece la opción de desactivarlo: los componentes nativos siempre se ven con Liquid Glass en iOS 27.

Consecuencia práctica: el runner de GitHub debe traer un Xcode con el SDK de iOS 26 o posterior. La Fase 0 lo comprueba.

**Principios**

1. **Oscura siempre.** La app se usa al acostarse y al despertar. Fondo negro puro en todas las pantallas, que además da continuidad con el modo noche.
2. **Vidrio solo en la capa de controles.** Barra de pestañas, barras de herramientas, hojas y el botón principal. Las gráficas, cifras y listas van sobre fondo opaco para que se lean bien.
3. **Modo noche sin vidrio.** Negro puro; los controles temporales son texto tenue sin material, porque el vidrio encendería píxeles sin aportar nada.
4. **Una acción principal por pantalla** y un solo color de acento.
5. **El color nunca va solo.** Cada tipo de evento tiene color, símbolo y nombre fijos en toda la app.
6. **Accesibilidad.** Tamaño de texto dinámico, y pruebas con Reducir transparencia, Aumentar contraste y los dos extremos del control de vidrio de iOS 27.

**Pantallas**

| Pantalla | Contenido | Liquid Glass |
| --- | --- | --- |
| Navegación | Tres pestañas: Esta noche, Historial y Ajustes | Barra de pestañas estándar |
| Esta noche | Estado del cargador, del silencio y del micrófono; medidor de nivel; botón Iniciar | Botón principal con estilo `.glassProminent` |
| Modo noche | Negro; con pulsación larga, hora y botón Detener tenues | Ninguno |
| Informe | Cifras clave, línea de tiempo de la noche y lista de eventos | Barra de herramientas estándar (exportar); reproductor del clip en una hoja inferior |
| Historial | Tendencia por noche y lista de noches con sus notas | Barra de herramientas estándar |
| Ajustes | Umbrales, modo silencio, retención de audio, registro técnico y, más adelante, motor de análisis | Formulario estándar |

**Color, tipografía e iconos**

| Elemento | Decisión |
| --- | --- |
| Fondo | Negro puro |
| Acento | Índigo, solo en la acción principal y la selección |
| Ronquido | Naranja |
| Habla | Azul |
| Tos | Amarillo |
| Movimiento | Gris |
| Posible pausa respiratoria | Rojo |
| Tipografía | La del sistema; cifras del resumen grandes, redondeadas y de ancho fijo |
| Iconos | SF Symbols, uno por tipo de evento |
| Icono de la app | Imagen plana de 1024 px. El icono por capas de Liquid Glass se arma con Icon Composer, que viene con Xcode, así que queda fuera sin Mac |

**Gráficas**

- **Línea de tiempo de la noche.** Eje horizontal con la hora; el nivel sonoro como área tenue; encima, bandas de color por tipo de evento. Tocar una banda abre su clip.
- **Historial.** Barras con el porcentaje de ronquido por noche y una línea de promedio.
- Ambas con Swift Charts y sobre fondo opaco.

**Cómo se revisa el diseño sin Mac**

- En Windows no hay vistas previas de SwiftUI ni simulador. Cada cambio visual se ve en el iPhone después de compilar.
- pymobiledevice3 puede tomar capturas del iPhone por USB, lo que permite a Claude Code revisar la pantalla real desde el PC. En iOS 17 o posterior exige abrir primero un túnel de desarrollador; se verifica en la Fase 0.
- Para no gastar compilaciones en decisiones de aspecto, conviene acordar antes unas maquetas de las cinco pantallas.

## Plan de desarrollo por fases

Son cinco fases cortas, cada una con una puerta de salida comprobable en el iPhone. La Fase 1 va antes que cualquier interfaz porque decide la arquitectura.

**Regla de trabajo para Claude Code:** en Windows solo compila el paquete de lógica. Todo lo que toque AVFoundation, SoundAnalysis o SwiftUI se compila en el runner, así que conviene mantener esa capa delgada y avanzar en cambios pequeños para que cada error de compilación sea fácil de ubicar.

### Fase 0: cadena de herramientas

Objetivo: una app mínima hecha en Windows abre en tu iPhone.

- [ ] Antes de nada: confirmar que SideStore instala y renueva en el iPhone (iOS 27.2.1) después del cambio de Apple del 20 de noviembre, con cualquier IPA de prueba; si falla, reinstalarlo con iloader o decidir el plan B. Contar las apps activas: el límite es 3, incluida SideStore
- [ ] Crear el repositorio en GitHub y decidir si es público o privado
- [ ] Estructura: `project.yml`, `App/`, `Packages/SleepCore/`, `.github/workflows/build-ipa.yml`, `CLAUDE.md`
- [ ] Instalar en Windows: Git, toolchain de Swift, iTunes, iloader, Python con pymobiledevice3
- [ ] En el iPhone: Modo Desarrollador, LocalDevVPN y límite de carga en 80 %
- [ ] App SwiftUI mínima con `NSMicrophoneUsageDescription`, `UIBackgroundModes: audio` y `UIFileSharingEnabled` en el Info.plist
- [ ] Anotar la versión de Xcode del runner (hace falta el SDK de iOS 26 o posterior para Liquid Glass) y fijar la versión mínima de iOS
- [ ] El workflow produce el IPA; instalarlo y renovarlo una vez desde SideStore

Puerta: la app abre en el iPhone y `swift test` pasa en Windows.

### Fase 1: experimento de una noche

Objetivo: comprobar que el modo noche (app abierta, pantalla negra) registra y clasifica 8 horas seguidas, y medir batería, temperatura y silencio.

- [ ] Botón Iniciar / Detener; sesión en categoría `record`, modo `measurement`, activada en primer plano
- [ ] Modo noche: sin bloqueo automático, vista negra, brillo a 0, barra de estado e indicador de inicio ocultos, pulsación larga para mostrar controles
- [ ] Tap de AVAudioEngine y nivel RMS en dB cada segundo
- [ ] `SNClassifySoundRequest` versión 1 en vivo; volcar `knownClassifications` a un archivo para ver las clases disponibles en iOS 27
- [ ] Listar las fuentes de micrófono disponibles y grabar un tramo con cada una
- [ ] CSV con una fila por ventana: hora, dB y las 5 clases con mayor confianza
- [ ] En paralelo, grabar la noche completa en AAC mono de baja tasa
- [ ] Registrar interrupciones, errores del analizador, pasos entre primer y segundo plano, y batería y estado térmico al inicio y al final
- [ ] Acciones de Atajos "Iniciar noche" y "Terminar noche"; automatizaciones al activar y desactivar el modo Sueño
- [ ] Prueba de silencio antes de dormir: una notificación y una llamada con el modo activo
- [ ] Noche 1: boca arriba, pantalla negra, con cargador
- [ ] Noche 2: boca abajo, con el sensor de proximidad activado
- [ ] Exportar las dos carpetas al PC

Puerta y decisión:

| Lo que muestre el registro | Decisión |
| --- | --- |
| CSV sin huecos y con clases toda la noche en modo noche | Arquitectura definitiva: clasificación en vivo con la app abierta |
| El sensor de proximidad mantiene el panel apagado las 8 horas | Boca abajo pasa a ser el modo por defecto |
| El teléfono se calienta o la batería baja aun enchufado | Usar boca abajo; si persiste, volver al modo bloqueado con las opciones A, B o C |
| El clasificador falla incluso con la app abierta | Opción C: YAMNet |
| La grabación misma se corta | Revisar el syslog con pymobiledevice3 antes de seguir |
| Algo suena, vibra o enciende la pantalla | Ajustar el modo de concentración o añadir el modo avión a la automatización |

### Fase 2: motor de eventos

Objetivo: convertir filas del CSV en eventos con sentido. Todo en `SleepCore`, probado en Windows.

- [ ] Modelos `Window`, `Event` (tipo, inicio, fin, confianza máxima, dB medio y pico) y `NightSummary`
- [ ] Agregador con umbrales e histéresis que une ventanas contiguas de la misma clase
- [ ] Reglas para episodio de ronquido, habla, tos, movimiento, posible salida de la cama y posible pausa respiratoria
- [ ] Umbrales en un `config.json` editable sin recompilar
- [ ] Pruebas unitarias alimentadas con los CSV de tus propias noches
- [ ] Script de Python en el PC que grafica una noche para calibrar umbrales oyendo los clips

Puerta: en 3 noches tuyas, los episodios de ronquido marcados coinciden con lo que se oye en el audio.

### Fase 3: informe de la noche

Objetivo: ver qué pasó al despertar.

- [ ] Navegación con tres pestañas y componentes estándar de SwiftUI, para que adopten Liquid Glass sin código propio
- [ ] Tema oscuro fijo; colores, símbolos y nombres de los tipos de evento definidos en un solo archivo
- [ ] Recortar y guardar un clip por evento, con un máximo configurable
- [ ] Resumen: tiempo en cama, minutos y porcentaje de ronquido, número de episodios, pico en dB, eventos de habla, tos, movimientos y pausas posibles
- [ ] Línea de tiempo con Swift Charts: nivel sonoro y bandas de color por tipo de evento
- [ ] Lista de eventos con reproducción del clip y un botón para marcar falsos positivos
- [ ] Ajustes, con la fila "Motor de análisis" reservada y `SoundClassifier` definido como protocolo
- [ ] Pruebas de accesibilidad: Reducir transparencia, Aumentar contraste y los extremos del control de vidrio de iOS 27
- [ ] Capturas del iPhone por USB para revisar el diseño desde el PC

Puerta: el informe de una noche real se genera completo y los clips se reproducen.

### Fase 4: historial, exportación y robustez

- [ ] Historial con la tendencia del porcentaje de ronquido por noche
- [ ] Notas por noche (alcohol, postura, congestión) para cruzarlas con los resultados
- [ ] Exportar una noche como ZIP y borrar el audio completo después de N noches
- [ ] Reanudar tras interrupciones, avisar si el teléfono no está enchufado y recordar la renovación semanal

Puerta: 7 noches seguidas sin pérdida de datos.

### Fase 5: opcionales

- Acelerómetro con el teléfono sobre el colchón para medir movimiento
- Frecuencia respiratoria y línea de estados tranquilo / inquieto / despierto
- Escribir el sueño en Apple Health, previa verificación de que el Apple ID gratuito admite HealthKit
- Probar xtool en WSL para acortar el ciclo de compilación

## Mapa de sesiones de Claude Code

La versión 1 se reparte en 12 sesiones, una por entregable. El calendario lo marcan las noches de prueba más que el código: 2 noches en la Fase 1, 3 para la puerta de la Fase 2 y 7 seguidas para la de la Fase 4.

| # | Fase | Entregable de la sesión | Modelo |
| --- | --- | --- | --- |
| 1 | 0 | Revisar el PC, crear repositorio y estructura, `SleepCore` vacío con `swift test` | Opus |
| 2 | 0 | Workflow de GitHub, XcodeGen y primer IPA instalado en el iPhone | Opus; Fable si fallan 2 o 3 compilaciones seguidas |
| 3 | 1 | Sesión de audio, AVAudioEngine, clasificador, CSV, grabación completa e interrupciones | Fable |
| 4 | 1 | Modo noche (negro, brillo, proximidad) y App Intents para las automatizaciones | Opus |
| 5 | 1 | Diagnóstico con los registros de las dos noches y correcciones | Fable |
| 6 | 2 | Diseño del motor de eventos: reglas, histéresis y patrón de posible pausa | Fable |
| 7 | 2 | Pruebas unitarias con los CSV reales y scripts de Python para graficar | Opus |
| 8 | 2 | Calibración de umbrales contra 3 noches reales | Fable |
| 9 | 3 | Almacenamiento, recorte de clips y pantalla de informe | Opus |
| 10 | 3 | Línea de tiempo con Swift Charts, ajustes y pulido de diseño | Opus |
| 11 | 4 | Historial, notas, exportación y retención de audio | Opus |
| 12 | 4 | Robustez y correcciones de la semana de prueba | Opus; Fable si aparece un fallo difícil de reproducir |

**Criterio para elegir modelo**

- **Fable cuando el error es caro y no se puede probar en local.** La sesión 3 es la más delicada: código de Apple escrito sin compilar en Windows, y un fallo cuesta una noche de prueba.
- **Fable para razonar sobre datos ambiguos.** Las sesiones 5 y 8 leen registros de 8 horas, separan causas y fijan umbrales sin sobreajustar a pocas noches.
- **Fable para diseñar reglas.** La sesión 6 concentra la lógica propia del proyecto.
- **Opus para lo estándar o con retroalimentación rápida.** Configuración, pantallas con componentes de SwiftUI, gráficas, ajustes, exportación y scripts.
- **Regla de escalado.** Si Opus falla dos veces en lo mismo, cambiar a Fable en vez de insistir.

Es una estimación: el número de sesiones puede crecer si el workflow o el modo noche dan problemas.

**Cómo encadenar las sesiones**

- Empezar cada una con "Lee CLAUDE.md y continúa con la sesión N de PLAN.md".
- Cerrarla cuando cumpla su entregable, con commit y con la sección "Estado actual" de `CLAUDE.md` actualizada.
- Antes de las sesiones 5 y 8, copiar al PC las carpetas de las noches para que Claude Code las analice.

La actualización de YAMNet serían 2 o 3 sesiones más; la del espectrograma mel con Core ML, con Fable.

## Después de la versión 1: actualizaciones posteriores

Al cerrar la Fase 4 la app queda completa para el uso diario. A partir de ahí se pueden seguir desarrollando características y entregarlas como actualizaciones, sin rehacer la base. Una actualización es un IPA nuevo con el mismo identificador de app, instalado encima; las noches guardadas se conservan.

**Primera candidata: interruptor de motor de análisis**

Un selector en Ajustes para elegir con qué modelo se clasifica el audio:

| Opción del interruptor | Qué hace |
| --- | --- |
| Apple (por defecto) | El clasificador integrado de SoundAnalysis, el de la versión 1 |
| YAMNet | El modelo abierto de Google convertido a Core ML, con sus 521 clases |
| Ambos | Analiza la misma noche con los dos y muestra dónde coinciden y dónde no |

Lo que exige añadirlo:

- Incluir el modelo YAMNet convertido en el paquete de la app.
- Calcular en la app el espectrograma mel a 16 kHz que ese modelo espera como entrada.
- Una tabla que traduzca las clases de YAMNet a los tipos de evento de la app (ronquido, habla, tos, movimiento, posible pausa).
- Revisar si en iOS 27 conviene cargarlo con Core ML o con el nuevo Core AI.

Si la Fase 1 obligara a usar la opción C, YAMNet entraría ya en la versión 1 y este interruptor solo añadiría la elección.

**Lo que la versión 1 deja preparado**

- **Clasificador intercambiable.** `SoundClassifier` se define como protocolo con una sola implementación, la de Apple. YAMNet será la segunda, sin tocar el resto.
- **Eventos independientes del modelo.** Los tipos de evento viven en `SleepCore`; cada motor solo aporta su tabla de traducción.
- **Columna de motor en los datos.** Cada fila de `windows.csv` indica qué motor la produjo, para poder comparar.
- **Audio completo conservado.** Permite volver a analizar noches ya grabadas con un motor nuevo.
- **Sitio reservado en Ajustes.** La fila "Motor de análisis" existe desde el diseño, desactivada hasta esa actualización.

**Otras candidatas**

- Reanálisis de noches guardadas con umbrales o motores nuevos, desde la propia app.
- Informe exportable en PDF con el resumen y la línea de tiempo, para llevar a una consulta.
- Cruce de las notas de cada noche con el ronquido (alcohol, postura, congestión).
- Los opcionales de la Fase 5: acelerómetro, frecuencia respiratoria, Apple Health y resumen con Foundation Models.

El orden se decide con los datos de las primeras semanas de uso.

## Riesgos, limitaciones y decisiones abiertas

Hay dos riesgos principales: que SideStore no instale en iOS 27.2.1 y que el modo noche no aguante 8 horas. Las Fases 0 y 1 los resuelven antes de construir la interfaz.

| Riesgo | Mitigación |
| --- | --- |
| SideStore o iloader fallan en iOS 27.2.1 | Verificarlo al inicio de la Fase 0; plan B, cuenta de desarrollador de 99 USD al año y TestFlight |
| El modo noche consume o calienta demasiado | Medirlo en la Fase 1; modo boca abajo; como último recurso, modo bloqueado |
| El punto naranja del micrófono queda fijo en el OLED | Brillo a 0; el modo boca abajo lo elimina |
| El clasificador de Apple falla con el teléfono bloqueado | Solo afecta al modo de respaldo; opciones B y C |
| Una llamada o alarma corta la sesión de audio | Modo silencio, reintento de reactivación y huecos visibles en el informe |
| La firma de 7 días vence y la app no abre | Renovación semanal en SideStore con recordatorio; exportar los datos con regularidad |
| Un cambio de iOS o de Apple rompe SideStore o iloader | Ya ocurrió con iOS 26.4 y en octubre y noviembre de 2026; plan B |
| Falsos positivos (ventilador, pareja, mascota, calle) | Clip por evento, botón de falso positivo y umbrales calibrados con tus noches |
| Depurar sin Xcode es lento | Lógica probada en Windows, registro propio en la app y syslog por USB |

**Limitaciones que no se resuelven con código**

- Las etapas del sueño no serán fiables sin un sensor de pulso.
- La app no diagnostica apnea. Solo señala patrones para revisar.
- Si duermes acompañado, el micrófono mezcla los sonidos de ambos.

**Decisiones que necesito de ti**

- [ ] Tras las dos noches de prueba: ¿boca arriba (con el punto naranja tenue) o boca abajo como modo habitual?
- [ ] ¿Modo avión dentro de la automatización de Sueño, o solo modo de concentración?
- [ ] ¿Qué contactos pueden sonar de noche, si alguno?
- [ ] ¿Duermes solo o acompañado? Cambia cuánto pesan los falsos positivos
- [ ] ¿Tienes Apple Watch u otro reloj con sensor de pulso?
- [ ] Repositorio público (compilación gratis e ilimitada) o privado (unas 24 compilaciones al mes)
- [ ] ¿Apple ID principal o uno secundario para firmar?
- [ ] Cuántas noches de audio completo conservar en el teléfono

## Fuentes

Páginas consultadas el 30 de noviembre de 2026.

**Captura de audio y clasificación en iOS**

- [Apple: categoría de sesión `record`](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/record)
- [Apple: framework SoundAnalysis](https://developer.apple.com/documentation/soundanalysis)
- [Apple Developer Forums: grabación en segundo plano en iOS 26.5, respuesta de soporte técnico](https://developer.apple.com/forums/thread/826462)
- [Apple Developer Forums: el clasificador integrado falla en segundo plano](https://developer.apple.com/forums/thread/811582)
- [Apple Developer Forums: la sesión no se reactiva tras una llamada](https://developer.apple.com/forums/thread/813278)
- [Lista de las 303 clases del clasificador integrado](https://zenn.dev/shu223/articles/soundanalysis-builtin)
- [YAMNet en TensorFlow Hub](https://www.tensorflow.org/hub/tutorials/yamnet) y [su conversión a Core ML](https://huggingface.co/Yehor/YAMNet-CoreML)

**Apps comerciales**

- [Sleep Cycle: tecnología](https://www.sleepcycle.com/features/the-technology-that-powers-sleep-cycle/), [modelo de sonido](https://sleepcycle.com/sleep-talk/ai-that-listens-understanding-sleep-through-sound) y [consumo de batería](https://support.sleepcycle.com/hc/en-us/articles/206704539-Do-I-have-to-keep-the-charger-connected-all-night)
- [Pillow: cómo registra el sueño](https://intercom.help/pillow_app/en/articles/12135715-how-does-pillow-track-sleep-and-monitor-awakening-times) y [por qué enchufarlo](https://intercom.help/pillow_app/en/articles/3733496-why-do-i-have-to-keep-my-iphone-or-ipad-plugged-during-the-night)
- [SnoreLab: cómo funciona](https://www.snorelab.com/how-snorelab-works)
- [Snore IQ en Product Hunt](https://producthunt.com/products/snore-iq-on-device-ai-snore-detection)

**Estudios**

- [Hong et al., 2022: etapas del sueño a partir de sonidos nocturnos](https://www.pubmed.gov/35783665/)
- [Tran et al., 2023: etapas del sueño con audio de teléfono en casa](https://www.jmir.org/2023/1/e46216)
- [Exactitud de SnoreLab frente a poligrafía, 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8304057)
- [Validación de Snore Clock, 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8857100)
- [Detección de ronquido de SleepWatch, 2025](https://formative.jmir.org/2025/1/e67861)
- [SnoreLab frente a polisomnografía, 2024](https://doaj.org/article/a61f7b62ffe940e6a3c67bd2c68524d9)

**Flujo sin Mac**

- [SideStore: requisitos](https://docs.sidestore.io/docs/installation/prerequisites) y [preguntas frecuentes](https://docs.sidestore.io/docs/faq)
- [iloader en winget](https://wingetly.io/apps/nabdev/iloader) y [resumen de cambios de octubre de 2026](https://builds.io/blog/technologies/ios-technologies/iloader-sidestore-install-guide/)
- [Guía de SideStore, octubre de 2026](https://libshortcut.com/blog/install-ipa-with-sidestore/)
- [Facturación de GitHub Actions, noviembre de 2026](https://dev.to/kalemi/is-github-actions-free-9g0)
- [pymobiledevice3](https://pypi.org/project/pymobiledevice3)
- [xtool](https://github.com/xtool-org/xtool) y [sus limitaciones](https://topzeedev.com/blog/mobile-development/xtool-build-iphone-apps-without-a-mac/)

**Modo noche, silencio y dispositivo**

- [Apple: pantallas Super Retina XDR, OLED y quemado](https://support.apple.com/109039)
- [Apple Developer Forums: el indicador de cámara o micrófono no se puede ocultar](https://developer.apple.com/forums/thread/697281)
- [Apple Developer Forums: sensor de proximidad en iPhone con Dynamic Island](https://developer.apple.com/forums/thread/765420)
- [Apple Developer Forums: hápticos y sonidos del sistema desactivados al grabar](https://developer.apple.com/forums/thread/672371)
- [Apple: guía de sesiones de audio, activación](https://developer.apple.com/Library/ios/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/ConfiguringanAudioSession/ConfiguringanAudioSession.html)
- [Apple: ejecutar atajos con el botón de Acción](https://support.apple.com/guide/shortcuts/apdfea15680b/ios) y [disparadores de automatización](https://support.apple.com/en-gu/guide/shortcuts/apde31e9638b/ios)
- [Apple: límite de carga y carga optimizada](https://support.apple.com/108055)
- [Apple: selección de micrófonos integrados (QA1799)](https://developer.apple.com/library/ios/qa/qa1799/_index.html) y [ubicación de los micrófonos del iPhone 15](https://geekschalk.com/?p=3845)
- [Apple: novedades de iOS 27 para desarrolladores](https://developer.apple.com/ios/whats-new/)
- SideStore en iOS 27: [fallos en la beta](https://builds.io/blog/technologies/ios-technologies/ios-27-beta-sideloading-broken-fix/), [ficha de iloader](https://silzee.com/sideloading-tools/iloader), [arreglo comunitario de noviembre](https://github.com/Owlock/sidestore-grandslam-fix) y [SideInstaller](https://github.com/FrizzleM/SideInstaller)

**Diseño**

- [Apple: Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/liquid-glass) y [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [Apple, WWDC25: Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/)
- [What Designers Need to Know About iOS 27](https://designfornative.com/what-designers-need-to-know-about-ios-27/), basado en observaciones de las betas

De las dos páginas de Apple sobre Liquid Glass y de la sesión de WWDC usé el extracto del buscador; el artículo para diseñadores lo leí completo.

Leí completas las páginas de los dos primeros hilos del foro de Apple, SideStore, el artículo de Pillow sobre el seguimiento, Tran et al. 2023, el resumen de cambios de iloader, la facturación de GitHub, las dos de xtool, la página de novedades de iOS 27 y el hilo sobre el sensor de proximidad. De las demás usé el extracto que devolvió el buscador.
