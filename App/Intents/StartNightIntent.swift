import AppIntents

/// "Iniciar noche": the last step of the "Dormir" shortcut, after the focus
/// mode. Brings the app to the front first, because the audio session may
/// only be activated in the foreground. Shows nothing: any dialog would
/// light the screen.
struct StartNightIntent: AppIntent {
    static var title: LocalizedStringResource { "Iniciar noche" }

    static var description: IntentDescription? {
        IntentDescription("Abre Sleep Tracker, empieza a grabar la noche y deja la pantalla en negro.")
    }

    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let text = await RecorderModel.shared.startFromShortcut()
        return .result(value: text)
    }
}
