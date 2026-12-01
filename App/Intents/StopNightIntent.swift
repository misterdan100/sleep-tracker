import AppIntents

/// "Terminar noche": closes the night in progress and says how it went.
/// Works with the app in the background.
struct StopNightIntent: AppIntent {
    static var title: LocalizedStringResource { "Terminar noche" }

    static var description: IntentDescription? {
        IntentDescription("Detiene la grabación de la noche en curso y restablece la pantalla.")
    }

    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await RecorderModel.shared.stopFromShortcut()
        return .result(value: text, dialog: "\(text)")
    }
}
