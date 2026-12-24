import AppIntents
import Foundation

/// Filled in by the app when it launches; the intent below always runs in the app's process.
@MainActor
enum EyeCommand {
    static var sessionRunning: () -> Bool = { false }
    static var isOpen: () -> Bool = { false }
    static var set: (Bool) -> Void = { _ in }
}

/// Opens or closes the eye from the Lock Screen card and the Dynamic Island.
/// With a session running nothing opens. Without one, iOS insists on its own permission sheet, so the app comes forward.
struct SetEyeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open or close the eye"
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "Watching") var value: Bool

    init() {}
    init(value: Bool) { self.value = value }

    @MainActor
    func perform() async throws -> some IntentResult {
        if value, !EyeCommand.sessionRunning() { try await continueInForeground(alwaysConfirm: false) }
        EyeCommand.set(value)
        return .result()
    }
}

/// The Control Center button: whatever the eye is now, turn it over. (The button cannot show the state itself:
/// that would need the widget extension in the App Group. The Dynamic Island shows it.)
struct FlipEyeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Watch for offers on or off"
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        if !EyeCommand.sessionRunning() { try await continueInForeground(alwaysConfirm: false) }
        EyeCommand.set(!EyeCommand.isOpen())
        return .result()
    }
}
