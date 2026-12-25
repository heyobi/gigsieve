import AppIntents
import Foundation

/// Filled in by the app when it launches; the intent below always runs in the app's process.
@MainActor
enum EyeCommand {
    static var sessionRunning: () -> Bool = { false }
    static var isOpen: () -> Bool = { false }
    static var set: (Bool) -> Void = { _ in }
    /// Ends the session and takes the panel away.
    static var stop: () async -> Void = {}
    static var switchPlatform: () -> Void = {}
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
        NSLog("gigsieve-intent eye %d session %d", value ? 1 : 0, EyeCommand.sessionRunning() ? 1 : 0)
        if value, !EyeCommand.sessionRunning() { try await continueInForeground(alwaysConfirm: false) }
        EyeCommand.set(value)
        return .result()
    }
}

/// Only ever opens the eye, so an automation such as "when my delivery app opens" can run it again and again.
struct StartWatchingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start watching"
    static let description = IntentDescription("Opens Gigsieve's eye. Does nothing if it is open already.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        guard !EyeCommand.isOpen() else { return .result() }
        if !EyeCommand.sessionRunning() { try await continueInForeground(alwaysConfirm: false) }
        EyeCommand.set(true)
        return .result()
    }
}

/// The X on the panel: stop watching and remove the panel, without opening the app.
struct StopWatchingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop watching"
    static let supportedModes: IntentModes = [.background]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        NSLog("gigsieve-intent stop")
        await EyeCommand.stop()
        return .result()
    }
}

/// Changes between Amazon Flex and the driver's other delivery app, from the panel.
struct SwitchPlatformIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Switch delivery app"
    static let supportedModes: IntentModes = [.background]

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        EyeCommand.switchPlatform()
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
