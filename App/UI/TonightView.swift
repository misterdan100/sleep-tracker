import SleepCore
import SwiftUI

/// Phase 1 test screen: starts and stops a night and shows what the recorder
/// is doing. The real "Esta noche" design and the night mode come later.
struct TonightView: View {
    private let model: RecorderModel

    @AppStorage("micDataSource") private var micSource = "auto"
    @Environment(\.scenePhase) private var scenePhase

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
                microphoneSection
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
        .task {
            model.activate()
        }
        .onChange(of: scenePhase) { _, newPhase in
            model.scenePhaseChanged(newPhase)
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
                model.start(micSource: micSource)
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
