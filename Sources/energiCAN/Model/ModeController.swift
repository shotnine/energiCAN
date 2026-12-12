import Foundation

/// Experimental: sets the ride map and regen level over the VCU command channel.
/// The read side of these ids (0x01 ride map, 0x02 regen map) was seen answering on
/// another owner's bike; the write (id | 0x80, like the charge commands) is untested,
/// so every change is checked against the bike's own 0x109 broadcast afterwards.
@MainActor
final class ModeController: ObservableObject {
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "modeControlsEnabled") {
        didSet { UserDefaults.standard.set(enabled, forKey: "modeControlsEnabled") }
    }
    /// Off by default: changing power delivery or regen mid-ride is the rider's call.
    @Published var allowWhileMoving: Bool = UserDefaults.standard.bool(forKey: "modeChangeWhileMoving") {
        didSet { UserDefaults.standard.set(allowWhileMoving, forKey: "modeChangeWhileMoving") }
    }
    @Published private(set) var status: String?
    @Published private(set) var working = false

    private unowned let model: AppModel
    init(model: AppModel) { self.model = model }

    var available: Bool { enabled || model.charging.demoMode }

    /// Only while stopped: a different power map mid-corner is not something an app should do.
    var parked: Bool { (model.currentSpeedKmh ?? .infinity) < 1 }

    /// True once the bike is in the mode (or already was); `status` says why not otherwise.
    @discardableResult
    func setRide(_ map: Int) async -> Bool {
        await set(kind: "Ride mode", commandID: 0x81, value: map,
                  name: RideModes(rideMap: map).rideName ?? "\(map)") { $0.rideMap }
    }

    @discardableResult
    func setRegen(_ level: Int) async -> Bool {
        await set(kind: "Regen", commandID: 0x82, value: level,
                  name: RideModes(regenMap: level).regenName ?? "\(level)") { $0.regenMap }
    }

    private func set(kind: String, commandID: UInt8, value: Int, name: String,
                     read: (RideModes) -> Int?) async -> Bool {
        guard available else { status = "Turn on mode controls in Settings first."; return false }
        guard model.dashboardStreaming || model.demo != nil else { status = "Tap Go live first, so the app can see the bike switch."; return false }
        if !allowWhileMoving {
            guard model.currentSpeedKmh != nil else { status = "No speed reading yet, so I can't tell the bike is stopped."; return false }
            guard parked else { status = "Stop the bike to change modes, or allow it in Settings."; return false }
        }
        guard (0...3).contains(value), !working else { status = "Busy with another command; try again."; return false }
        if read(model.rideModes) == value { status = nil; return true }
        working = true
        defer { working = false }
        status = "Switching to \(name)…"
        let frame = ELM327.TXFrame(id: 0x120, data: [commandID, 0xFF, UInt8(value), 0, 0, 0, 0, 0])
        do {
            guard try await model.charging.sendCommand("\(kind) → \(name)", [frame]) != nil else {
                status = "Busy with another command; try again."
                return false
            }
        } catch {
            status = "\(kind) change failed: \(error.localizedDescription)"
            return false
        }
        // Wait up to 6 s for the bike's own broadcast to show the new value.
        for _ in 0..<30 {
            if read(model.rideModes) == value {
                status = "\(kind): \(name) ✓"
                Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if self.status == "\(kind): \(name) ✓" { self.status = nil } }
                return true
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        status = "The bike didn't switch to \(name). It may not accept this from the OBD port; use the bike's buttons."
        return false
    }
}
