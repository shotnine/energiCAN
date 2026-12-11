import Foundation
import CoreLocation
import UIKit

/// Sends live data to A Better Route Planner (ABRP) through the Iternio Telemetry API
/// (https://api.iternio.com/1/tlm/send), so ABRP can plan with the bike's real state of charge.
///
/// The rider copies their "Generic" token from ABRP (vehicle settings → Live data → Generic)
/// into Settings. Every request also carries the app's telemetry API key from Iternio.
/// Only read-only figures leave the phone; nothing is ever sent to the bike.
@MainActor
final class ABRPUploader: ObservableObject {
    /// The app's Iternio telemetry API key. Free on request from contact@iternio.com;
    /// a key entered in Settings ("abrp.apiKey") takes its place.
    static let builtInAPIKey = ""

    static let endpoint = URL(string: "https://api.iternio.com/1/tlm/send")!
    /// ABRP asks for one point every 5 s and advises against less than one every 30 s.
    static let interval: TimeInterval = 5
    /// Readings older than this are left out (and with no fresh charge level nothing is sent).
    static let maxAge: TimeInterval = 30

    @Published private(set) var lastStatus: String?
    @Published private(set) var lastSent: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var sentCount = 0

    private var lastAttempt: TimeInterval = 0
    private var inFlight = false

    private var d: UserDefaults { .standard }
    var enabled: Bool { d.bool(forKey: "abrp.enabled") }
    var token: String { (d.string(forKey: "abrp.token") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    var apiKey: String {
        let own = (d.string(forKey: "abrp.apiKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? Self.builtInAPIKey : own
    }
    /// "Send demo data too": off by default, so a demo never overwrites the bike's real charge in ABRP.
    var sendDemo: Bool { d.bool(forKey: "abrp.sendDemo") }
    /// True when this data may go to ABRP: always from the bike, from a demo only if allowed.
    func allowed(_ model: AppModel) -> Bool { model.demo == nil || sendDemo }
    var sendLocation: Bool { d.object(forKey: "abrp.gps") as? Bool ?? true }
    var carModel: String { (d.string(forKey: "abrp.carModel") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Ready to send: switched on, with a token and an API key.
    var configured: Bool { enabled && !token.isEmpty && !apiKey.isEmpty }

    /// Called from the app's refresh timer. Sends at most every 5 s, only from a real bike.
    func tick(model: AppModel) {
        guard configured, allowed(model) else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastAttempt >= Self.interval, !inFlight else { return }
        guard let tlm = Self.telemetry(model: model, includeLocation: sendLocation, carModel: carModel) else { return }
        lastAttempt = now
        send(tlm)
    }

    // MARK: - Opening the ABRP app

    /// Opens the ABRP app, or ABRP's website when the app isn't installed.
    static func openApp() {
        guard let app = URL(string: "abrp://") else { return }
        UIApplication.shared.open(app) { ok in
            guard !ok, let web = URL(string: "https://abetterrouteplanner.com/") else { return }
            UIApplication.shared.open(web)
        }
    }

    /// "Open ABRP when connected": off by default.
    var openOnConnect: Bool { d.bool(forKey: "abrp.openOnConnect") }
    private var autoOpenDone = false
    private var liveSince: TimeInterval?

    /// Called from the refresh timer. Opens ABRP once per connection, after the stream has
    /// gone live and the first point has been sent (or 10 s have passed), with energiCAN on screen.
    /// Not while the bike is plugged in, when you're more likely checking the charge.
    func autoOpenIfDue(model: AppModel) {
        let live = model.dashboardStreaming && model.demo == nil
        guard live else {
            if !model.transport.isReady { autoOpenDone = false }
            liveSince = nil
            return
        }
        let now = Date().timeIntervalSince1970
        if liveSince == nil { liveSince = now; sentAtLive = sentCount }
        guard configured, openOnConnect, !autoOpenDone,
              UIApplication.shared.applicationState == .active else { return }
        let session = model.charging.state.session
        guard session != .ac, session != .dc else { autoOpenDone = true; return }
        guard sentCount > sentAtLive || now - (liveSince ?? now) > 10 else { return }
        autoOpenDone = true
        Self.openApp()
    }
    private var sentAtLive = 0

    /// Sends one point now, from the Settings screen, whatever the timer says.
    func sendNow(model: AppModel) {
        guard !token.isEmpty, !apiKey.isEmpty else {
            lastError = token.isEmpty ? "Add your ABRP token first." : "No API key."
            return
        }
        guard let tlm = Self.telemetry(model: model, includeLocation: sendLocation, carModel: carModel) else {
            lastError = !allowed(model) ? "Demo data isn't sent to ABRP (see Send demo data too)." : "No charge level yet."
            return
        }
        guard allowed(model) else { lastError = "Demo data isn't sent to ABRP (see Send demo data too)."; return }
        lastAttempt = Date().timeIntervalSince1970
        send(tlm)
    }

    /// The telemetry object for one point, in ABRP's units (metric; power and current positive
    /// when drawing from the pack, negative when charging). Nil without a fresh state of charge.
    static func telemetry(model: AppModel, includeLocation: Bool, carModel: String) -> [String: Any]? {
        let s = model.signals
        let now = Date().timeIntervalSince1970
        func fresh(_ role: SignalRole) -> Double? {
            guard let def = s.definition(for: role), let r = s.readings[def.id],
                  now - r.time < maxAge, r.value.isFinite else { return nil }
            if role == .soc, UserDefaults.standard.bool(forKey: "abrp.adjustedSOC") { return SignalStore.adjustedSOC(r.value) }
            return r.value
        }
        guard let soc = fresh(.soc) else { return nil }
        let session = model.charging.state.session
        let charging = session == .ac || session == .dc
        var t: [String: Any] = [
            "utc": Int(now),
            "soc": round1(soc),
            "is_charging": charging ? 1 : 0,
            "is_dcfc": session == .dc ? 1 : 0,
        ]
        let speed = model.currentSpeedKmh
        if let speed { t["speed"] = round1(max(0, speed)) }
        // Parked: not in Go (or the side stand is down) and standing still.
        let still = (speed ?? 0) < 1
        t["is_parked"] = charging || (still && (!model.inGo || model.standDown)) ? 1 : 0

        let volts = fresh(.packVoltage), amps = fresh(.packCurrent)
        if let p = fresh(.power) {
            t["power"] = round2(p)
        } else if let volts, let amps {
            t["power"] = round2(volts * amps / 1000)
        }
        if let volts { t["voltage"] = round1(volts) }
        if let amps { t["current"] = round1(amps) }
        if let temp = fresh(.batteryTemp) { t["batt_temp"] = round1(temp) }
        if let odo = fresh(.odometer) { t["odometer"] = round1(odo) }
        if let range = fresh(.range) { t["est_battery_range"] = round1(range) }
        let capacity = UserDefaults.standard.object(forKey: "planner.capacity") as? Double ?? 21.5
        t["capacity"] = capacity
        if let e = fresh(.residualEnergy), e > 0 {
            t["soe"] = round2(e)
        } else {
            t["soe"] = round2(capacity * soc / 100)
        }
        if includeLocation, let fix = model.rides.lastFix, now - fix.timestamp.timeIntervalSince1970 < maxAge {
            t["lat"] = (fix.coordinate.latitude * 1e6).rounded() / 1e6
            t["lon"] = (fix.coordinate.longitude * 1e6).rounded() / 1e6
            if fix.verticalAccuracy >= 0 { t["elevation"] = Int(fix.altitude.rounded()) }
            if fix.course >= 0, fix.speed > 2 { t["heading"] = Int(fix.course.rounded()) }
        }
        if !carModel.isEmpty { t["car_model"] = carModel }
        return t
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    private func send(_ tlm: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: tlm, options: [.sortedKeys]),
              let jsonText = String(data: json, encoding: .utf8) else { return }
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("APIKEY \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = Self.formBody(["token": token, "tlm": jsonText]).data(using: .utf8)
        inFlight = true
        Task {
            defer { inFlight = false }
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let status = obj?["status"] as? String
                if code == 200, status == "ok" {
                    lastSent = Date()
                    lastStatus = "ok"
                    lastError = nil
                    sentCount += 1
                } else {
                    lastStatus = status ?? "HTTP \(code)"
                    var msg = status.map { "ABRP: \($0)" } ?? "HTTP \(code)"
                    if let errs = obj?["errors"] { msg += " \(errs)" }
                    else if code == 401 || code == 403 { msg += " (API key or token rejected)" }
                    lastError = msg
                }
            } catch {
                lastStatus = "offline"
                lastError = error.localizedDescription
            }
        }
    }

    static func formBody(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}
