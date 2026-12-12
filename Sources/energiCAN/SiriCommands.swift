import AppIntents
import Foundation

// Siri and Shortcuts: charging current, balance goal, ride mode, regen.
// Everything goes through the same controllers as the buttons, so the same switches in Settings,
// limits, stopped-only rule, acknowledgement checks and audit log apply.
//
// Siri finds these through Metadata.appintents, which only Xcode generates: they work in the
// TestFlight / App Store build, not in the xtool (sideload) IPA.

enum SiriCommands {
    /// False in builds made without Xcode, where Siri can't see the commands.
    static var supported: Bool { Bundle.main.url(forResource: "Metadata", withExtension: "appintents") != nil }

    /// Siri may have just launched the app: gives the dongle up to 8 s to connect and `ready` to hold.
    @MainActor static func waitForBike(_ model: AppModel, until ready: () -> Bool = { true }) async throws {
        func linked() -> Bool { model.demo != nil || (model.transport.isReady && model.dashboardStreaming) }
        for _ in 0..<40 where !(linked() && ready()) { try await Task.sleep(nanoseconds: 200_000_000) }
        guard linked() else { throw SiriError("energiCAN isn't live with the bike. Open the app, connect and go live first.") }
    }
}

struct SiriError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

enum SiriRideMode: String, AppEnum {
    case eco, urban, rain, sport

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ride mode"
    static let caseDisplayRepresentations: [SiriRideMode: DisplayRepresentation] = [.eco: "Eco", .urban: "Urban", .rain: "Rain", .sport: "Sport"]

    /// RideModes numbering.
    var map: Int {
        switch self {
        case .urban: 0
        case .sport: 1
        case .eco: 2
        case .rain: 3
        }
    }
}

enum SiriRegenLevel: String, AppEnum {
    case off, low, medium, high

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Regen level"
    static let caseDisplayRepresentations: [SiriRegenLevel: DisplayRepresentation] = [.off: "Off", .low: "Low", .medium: "Medium", .high: "High"]

    var level: Int {
        switch self {
        case .off: 0
        case .low: 1
        case .medium: 2
        case .high: 3
        }
    }
}

struct SetRideModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Ride Mode"
    static let description: IntentDescription = "Switches the bike's ride mode. Needs mode controls turned on in Settings."

    @Parameter(title: "Ride mode", requestValueDialog: "Eco, Urban, Rain or Sport?")
    var mode: SiriRideMode

    static var parameterSummary: some ParameterSummary { Summary("Set ride mode to \(\.$mode)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        guard model.modes.available else { throw SiriError("Turn on ride mode and regen controls in energiCAN's settings first.") }
        try await SiriCommands.waitForBike(model) { model.currentSpeedKmh != nil }
        guard await model.modes.setRide(mode.map) else { throw SiriError(model.modes.status ?? "The ride mode didn't change.") }
        return .result(dialog: "Ride mode is \(RideModes(rideMap: mode.map).rideName ?? "").")
    }
}

struct SetRegenIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Regen Level"
    static let description: IntentDescription = "Switches the bike's regen level. Needs mode controls turned on in Settings."

    @Parameter(title: "Regen level", requestValueDialog: "Off, low, medium or high?")
    var level: SiriRegenLevel

    static var parameterSummary: some ParameterSummary { Summary("Set regen to \(\.$level)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        guard model.modes.available else { throw SiriError("Turn on ride mode and regen controls in energiCAN's settings first.") }
        try await SiriCommands.waitForBike(model) { model.currentSpeedKmh != nil }
        guard await model.modes.setRegen(level.level) else { throw SiriError(model.modes.status ?? "Regen didn't change.") }
        return .result(dialog: "Regen is \(RideModes(regenMap: level.level).regenName ?? "").")
    }
}

struct SetChargeCurrentIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Charging Rate"
    static let description: IntentDescription = "Sets the charging current in amps, AC or DC, whichever the bike is using. Needs charging controls turned on in Settings."

    @Parameter(title: "Amps", requestValueDialog: "How many amps?")
    var amps: Int

    static var parameterSummary: some ParameterSummary { Summary("Set charging rate to \(\.$amps) amps") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared, charging = model.charging
        func plugged() -> Bool { charging.state.session == .ac || charging.state.session == .dc }
        guard charging.controlsAvailable else { throw SiriError("Turn on charging controls in energiCAN's settings first.") }
        try await SiriCommands.waitForBike(model, until: plugged)
        guard plugged() else { throw SiriError("The bike isn't charging.") }

        let dc = charging.state.session == .dc
        guard let most = dc ? charging.dcCeiling : charging.acCeiling else {
            throw SiriError("The bike hasn't reported its DC limit yet. Try again in a few seconds.")
        }
        guard most >= 1, (1...most).contains(amps) else { throw SiriError("Pick 1 to \(most) amps.") }

        // Like the app's own button, and a check that Siri heard the number right.
        try await requestConfirmation(result: .result(dialog: "Set \(dc ? "DC" : "AC") charging to \(amps) amps?"))
        guard !charging.busy else { throw SiriError("Busy with another command. Try again.") }
        guard await charging.setCurrent(dc: dc, amps: amps) else {
            throw SiriError(charging.status ?? "The charging rate wasn't confirmed. Check the dash.")
        }
        return .result(dialog: "Charging at \(amps) amps.")
    }
}

struct SetBalanceGoalIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Balance Goal"
    static let description: IntentDescription = "Sets the cell spread goal in millivolts. energiCAN tells you when the cells are balanced to it."

    @Parameter(title: "Millivolts", requestValueDialog: "Balance to how many millivolts?")
    var millivolts: Int

    static var parameterSummary: some ParameterSummary { Summary("Balance to \(\.$millivolts) millivolts") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let range = ChargeController.BalancePlan.goalRange
        guard range.contains(millivolts) else {
            throw SiriError("Pick \(range.lowerBound) to \(range.upperBound) millivolts.")
        }
        let charging = AppModel.shared.charging
        charging.setGoal(mv: millivolts)
        CounterStore.askNotificationPermission()
        let stops = charging.plan.stopAtGoal && charging.controlsAvailable
        return .result(dialog: "\(stops ? "I'll stop charging" : "I'll tell you") when the cells are within \(millivolts) millivolts.")
    }
}

struct EnergiCANShortcuts: AppShortcutsProvider {
    // Siri only accepts listed choices inside a phrase, so for numbers it asks a follow-up question.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SetRideModeIntent(), phrases: [
            "Set \(.applicationName) to \(\.$mode) mode",
            "Set ride mode to \(\.$mode) in \(.applicationName)",
            "\(.applicationName) ride mode \(\.$mode)",
            "Change ride mode in \(.applicationName)",
        ], shortTitle: "Ride Mode", systemImageName: "gauge.with.dots.needle.67percent")
        AppShortcut(intent: SetRegenIntent(), phrases: [
            "Set \(.applicationName) regen to \(\.$level)",
            "Set regen to \(\.$level) in \(.applicationName)",
            "\(.applicationName) regen \(\.$level)",
            "Change regen in \(.applicationName)",
        ], shortTitle: "Regen", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: SetChargeCurrentIntent(), phrases: [
            "Set \(.applicationName) charging rate",
            "Set charging rate in \(.applicationName)",
            "Change charging rate in \(.applicationName)",
        ], shortTitle: "Charging Rate", systemImageName: "bolt.fill")
        AppShortcut(intent: SetBalanceGoalIntent(), phrases: [
            "Set \(.applicationName) balance goal",
            "Set balance goal in \(.applicationName)",
            "Balance cells in \(.applicationName)",
        ], shortTitle: "Balance Goal", systemImageName: "scope")
    }
}
