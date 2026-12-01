import AppIntents

/// The actions as App Shortcuts: available in Shortcuts, Siri and the Action
/// button without any setup. Every phrase must name the app once.
struct SleepShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartNightIntent(),
            phrases: ["Iniciar noche en \(.applicationName)", "Empezar a dormir con \(.applicationName)"],
            shortTitle: "Iniciar noche",
            systemImageName: "moon.zzz.fill")
        AppShortcut(
            intent: StopNightIntent(),
            phrases: ["Terminar noche en \(.applicationName)", "Despertar con \(.applicationName)"],
            shortTitle: "Terminar noche",
            systemImageName: "sun.max.fill")
        AppShortcut(
            intent: NightStatusIntent(),
            phrases: ["Estado de la sesión de \(.applicationName)", "Cómo va la noche en \(.applicationName)"],
            shortTitle: "Estado de la sesión",
            systemImageName: "waveform")
    }
}
