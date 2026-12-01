import SleepCore
import SwiftUI

/// Phase 1 test screen: starts and stops a night, sets up the night screen
/// and shows what the recorder is doing. The real "Esta noche" design comes
/// later.
struct TonightView: View {
    private let model: RecorderModel

    @AppStorage(NightSettings.micKey) private var micSource = "auto"
    @AppStorage(NightSettings.nightScreenOnStartKey) private var nightScreenOnStart = true
    @AppStorage(NightSettings.proximityKey) private var faceDown = false
    @AppStorage(NightSettings.indicatorKey) private var indicator = "none"

    init(model: RecorderModel) {
        self.model = model
    }

    private var status: RecorderStatus { model.status }

    var body: some View {
        NavigationStack {
            List {
                sessionSection
                if model.isNightOpen {
                    levelSection
                }
                nightScreenSection
                microphoneSection
                shortcutsSection
                logSection
                Section {
                    Text("Versión \(DeviceInfo.appVersion) (\(DeviceInfo.appBuild)) · SleepCore \(SleepCore.version)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Esta noche")
            .safeAreaInset(edge: .bottom) {
                actionButton
            }
        }
    }

    // MARK: Sections

    private var sessionSection: some View {
        Section("Sesión") {
            LabeledContent("Estado", value: phaseText)
            if let night = status.nightID {
                LabeledContent("Noche", value: night)
                LabeledContent("Audio grabado", value: Self.duration(status.audioSeconds))
                LabeledContent("Ventanas", value: "\(status.windows)")
                LabeledContent("Ventanas sin clases", value: "\(status.unclassifiedWindows)")
                LabeledContent("Archivos de audio", value: "\(status.segments)")
                LabeledContent("Interrupciones", value: "\(status.interruptions)")
                LabeledContent("Reinicios de captura", value: "\(status.captureRestarts)")
                LabeledContent("Entrada", value: status.input)
                LabeledContent("Formato", value: status.format)
            } else if let summary = status.lastNightSummary {
                Text("Última noche: \(summary)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if model.permissionDenied {
                Text("El micrófono no está permitido. Actívalo en Ajustes > Privacidad y seguridad > Micrófono.")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if let error = status.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private var levelSection: some View {
        Section("Sonido") {
            if let rms = status.lastRmsDb {
                ProgressView(value: Self.meter(rms))
                    .tint(.indigo)
                LabeledContent("Nivel", value: String(format: "%.1f dBFS", rms))
            }
            if let peak = status.lastPeakDb {
                LabeledContent("Pico", value: String(format: "%.1f dBFS", peak))
            }
            ForEach(Array(status.lastTop.enumerated()), id: \.offset) { _, score in
                LabeledContent(score.label, value: String(format: "%.0f %%", score.confidence * 100))
                    .font(.callout.monospacedDigit())
            }
        }
    }

    private var microphoneSection: some View {
        Section {
            Picker("Micrófono", selection: $micSource) {
                Text("Automático").tag("auto")
                Text("Inferior").tag("bottom")
                Text("Frontal").tag("front")
                Text("Trasero").tag("back")
            }
            .disabled(model.isNightOpen || model.isBusy)
        } footer: {
            Text("Se aplica al iniciar. El registro indica cuál quedó en uso.")
        }
    }

    private var nightScreenSection: some View {
        Section {
            if model.isNightOpen {
                Button {
                    model.enterNightMode()
                } label: {
                    Label("Pasar a pantalla negra", systemImage: "moon.fill")
                }
            }
            Toggle("Pantalla negra al iniciar", isOn: $nightScreenOnStart)
            Toggle("Boca abajo (sensor de proximidad)", isOn: $faceDown)
            Picker("Indicador", selection: $indicator) {
                Text("Ninguno").tag("none")
                Text("Punto").tag("dot")
                Text("Hora").tag("clock")
            }
        } header: {
            Text("Modo noche")
        } footer: {
            Text(
                "Pantalla en negro, brillo al mínimo y sin bloqueo automático. Toca dos veces o mantén pulsado 1 s "
                    + "para ver la hora y los controles; también aparecen al volver a la app o si suena una alarma. "
                    + "Boca abajo, "
                    + "el sensor apaga la pantalla entera; se aplica al entrar.")
        }
    }

    private var shortcutsSection: some View {
        Section {
            Text(
                "Activa el modo Sueño en el Centro de control. Si inicias la noche con el botón, "
                    + "actívalo también: la app no puede hacerlo por ti.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Silencio")
        } footer: {
            Text(
                "En Atajos > Automatización, crea dos con el modo Sueño y \"Ejecutar inmediatamente\": "
                    + "al activarse, Iniciar noche; al desactivarse, Terminar noche.")
        }
    }

    private var logSection: some View {
        Section("Registro") {
            if status.recentLog.isEmpty {
                Text("Sin entradas todavía.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(status.recentLog.reversed().enumerated()), id: \.offset) { _, line in
                Text(Self.display(line))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actionButton: some View {
        Button {
            if model.isNightOpen {
                model.stop()
            } else {
                model.start(micSource: micSource, nightScreen: nightScreenOnStart)
            }
        } label: {
            Label(
                model.isNightOpen ? "Detener" : "Iniciar",
                systemImage: model.isNightOpen ? "stop.fill" : "moon.zzz.fill"
            )
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.indigo)
        .disabled(model.isBusy)
        .padding()
    }

    // MARK: Text

    private var phaseText: String {
        switch status.phase {
        case .idle: "Sin sesión"
        case .starting: "Iniciando…"
        case .recording: "Grabando"
        case .interrupted: "Interrumpida, reintentando"
        case .stopping: "Deteniendo…"
        }
    }

    private static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    /// Maps -80...0 dBFS to 0...1.
    private static func meter(_ db: Double) -> Double {
        min(max((db + 80) / 80, 0), 1)
    }

    /// `time<TAB>category<TAB>message` as `HH:MM:SS category message`.
    private static func display(_ line: String) -> String {
        let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return line }
        let clock = parts[0].dropFirst(11).prefix(8)
        return "\(clock) \(parts[1]) \(parts[2])"
    }
}
