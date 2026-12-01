import AppIntents

/// "Estado de la sesión": whether a night is being recorded and how much.
struct NightStatusIntent: AppIntent {
    static var title: LocalizedStringResource { "Estado de la sesión" }

    static var description: IntentDescription? {
        IntentDescription("Indica si hay una noche en curso, cuánto audio lleva y cuántas ventanas quedaron sin clases.")
    }

    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = RecorderModel.shared.statusFromShortcut()
        return .result(value: text, dialog: "\(text)")
    }
}
