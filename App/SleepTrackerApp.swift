import SwiftUI
import SleepCore

// Phase 0 placeholder: proves the toolchain (XcodeGen, unsigned IPA,
// SideStore install) and that the SleepCore package links into the app.
@main
struct SleepTrackerApp: App {
    var body: some Scene {
        WindowGroup {
            ToolchainCheckView()
                .preferredColorScheme(.dark)
        }
    }
}

struct ToolchainCheckView: View {
    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.indigo)
                Text("Sleep Tracker")
                    .font(.largeTitle.bold())
                Text("Versión \(appVersion)")
                    .foregroundStyle(.secondary)
                Text("SleepCore \(SleepCore.version)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
        }
    }
}
