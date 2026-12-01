import Combine
import SleepCore
import SwiftUI
import UIKit

/// The night screen: pure black, nothing drawn by default, no glass and no
/// animation. Taps are ignored; a long press shows dim controls for a few
/// seconds, each time slightly shifted so they never light the same pixels.
///
/// This view reads only `nightMode`-related values from the model, never
/// `status`, so the recorder's updates every half second do not redraw it.
/// Only the controls read the status, and only while they are shown.
struct NightModeView: View {
    private let model: RecorderModel

    @AppStorage(NightSettings.indicatorKey) private var indicator = "none"
    @State private var controlsVisible = false
    @State private var reveals = 0
    @State private var seed = UInt64.random(in: 0...UInt64.max)

    init(model: RecorderModel) {
        self.model = model
    }

    var body: some View {
        let config = model.nightConfig
        ZStack {
            Color.black
            if controlsVisible {
                let shift = BurnInGuard.controlsShift(reveal: reveals, seed: seed)
                NightControls(model: model, opacity: config.dimOpacity)
                    .offset(x: shift.dx, y: shift.dy)
            } else if indicator == "dot" || indicator == "clock" {
                NightIndicator(
                    kind: indicator, seed: seed, moveSeconds: config.indicatorMoveSeconds, opacity: config.dimOpacity)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: config.holdSeconds, maximumDistance: 40) {
            reveals += 1
            controlsVisible = true
            model.noteControlsShown()
        }
        .task(id: reveals) {
            guard reveals > 0 else { return }
            try? await Task.sleep(for: .seconds(config.controlsSeconds))
            if !Task.isCancelled {
                controlsVisible = false
            }
        }
        // Deprecated from iOS 27.3 in favour of toolbarVisibility(_:for:
        // .statusBar), which the 27.2 SDK does not have yet.
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.proximityStateDidChangeNotification)) { _ in
            model.proximityChanged()
        }
    }
}

/// Clock, state of the night and the two actions, in dim text without
/// material.
private struct NightControls: View {
    let model: RecorderModel
    let opacity: Double

    var body: some View {
        VStack(spacing: 32) {
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 64, weight: .light, design: .rounded).monospacedDigit())
            }
            Text(statusLine)
                .font(.callout.monospacedDigit())
            HStack(spacing: 44) {
                Button("Ver detalles") {
                    model.exitNightMode(reason: "details")
                }
                Button("Detener noche") {
                    model.stop()
                }
            }
            .font(.headline)
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.white.opacity(opacity))
    }

    private var statusLine: String {
        let status = model.status
        switch status.phase {
        case .idle: return "Sin sesión"
        case .starting: return "Iniciando…"
        case .recording: return "Grabando · " + SessionText.duration(status.audioSeconds)
        case .interrupted: return "Interrumpida, reintentando · " + SessionText.duration(status.audioSeconds)
        case .stopping: return "Deteniendo…"
        }
    }
}

/// Optional dot or clock, very dim, at a new place every `moveSeconds`.
private struct NightIndicator: View {
    let kind: String
    let seed: UInt64
    let moveSeconds: Double
    let opacity: Double

    var body: some View {
        TimelineView(.periodic(from: .now, by: moveSeconds)) { context in
            GeometryReader { geometry in
                let slot = BurnInGuard.slot(at: context.date, moveSeconds: moveSeconds)
                let point = BurnInGuard.position(slot: slot, seed: seed)
                mark(context.date)
                    .position(x: point.x * geometry.size.width, y: point.y * geometry.size.height)
            }
        }
    }

    @ViewBuilder
    private func mark(_ date: Date) -> some View {
        let color = Color.white.opacity(opacity * 0.6)
        if kind == "clock" {
            Text(date, format: .dateTime.hour().minute())
                .font(.footnote.monospacedDigit())
                .foregroundStyle(color)
        } else {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
        }
    }
}
