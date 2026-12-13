import Foundation

/// "Export snapshot": one timestamped file with every signal's value and age, the app's derived
/// charge figures, and the latest raw frame of every CAN ID seen. With a full bus scan the
/// dongle sweeps the whole 11-bit ID range in 32 slices of 64 IDs (the bus is too busy to
/// pass at once over BLE), so frames the app doesn't stream normally are included too.
/// Meant for comparing with the dash and for finding unmapped values.
@MainActor
extension AppModel {
    static var snapshotsDirectory: URL {
        let dir = URL.documentsDirectory.appending(path: "Snapshots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Writes the snapshot and returns its file. `fullScan` sweeps the whole bus first (~30 s).
    func exportSnapshot(fullScan: Bool) async -> URL? {
        let started = Date()
        var scanNote = "no bus scan"
        if fullScan, transport.isReady, demo == nil, !charging.busy {
            let wasStreaming = dashboardStreaming
            snapshotFrames = [:]
            dashboardStreaming = false    // so the stream supervisor doesn't take the dongle back
            charging.holdSession = true
            let slices = (0..<32).map { CANFilter(id: String(format: "%03X", $0 << 6), mask: "7C0") }
            var seen = Set<String>()
            do {
                try await elm.startMonitor(filters: slices, dwell: 0.6)
                let deadline = Date().addingTimeInterval(60)
                while seen.count < slices.count, Date() < deadline {
                    snapshotStatus = "Scanning the bus… \(seen.count * 100 / slices.count) %"
                    seen.insert(elm.currentFilter.id)
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                try? await Task.sleep(nanoseconds: 700_000_000)   // the last slice's dwell
                scanNote = "full bus scan, \(seen.count)/\(slices.count) slices, \(String(format: "%.0f", Date().timeIntervalSince(started))) s, \(elm.overflowCount) adapter overflows"
            } catch {
                scanNote = "bus scan failed: \(error.localizedDescription)"
            }
            await elm.stopMonitor()
            if wasStreaming { try? await startDashboardStream() }
            charging.holdSession = false
        }
        snapshotStatus = "Writing…"
        defer { snapshotStatus = nil }
        let text = snapshotText(scanNote: scanNote)
        snapshotFrames = nil
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let url = Self.snapshotsDirectory.appending(path: "snapshot-\(fmt.string(from: started)).csv")
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }

    private func snapshotText(scanNote: String) -> String {
        let now = Date()
        let t = now.timeIntervalSince1970
        let info = Bundle.main.infoDictionary
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        var out = "# energiCAN snapshot\n"
        out += "# time,\(iso.string(from: now)),unix \(String(format: "%.1f", t))\n"
        out += "# app,\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?")),iOS\n"
        out += "# source,\(demo != nil ? "demo" : transport.isReady ? "bike" : "not connected"),\(scanNote)\n"

        func f(_ v: Double?, _ d: Int = 3) -> String { v.map { String(format: "%.\(d)f", $0) } ?? "" }
        let s = charging.state
        let chargerKW: Double? = {
            guard let v = signals.value(named: "Charger DC voltage"), let a = signals.value(named: "Charger DC current") else { return nil }
            return v * a / 1000
        }()
        out += "\n[derived]\nname,value,unit\n"
        var rows: [(String, String, String)] = [
            ("Charge session", s.session.label, ""),
            ("Battery power (pack V x A)", f(currentPowerKW.map(abs)), "kW"),
            ("Charger power (0x305 V x A)", f(chargerKW), "kW"),
            ("Pack voltage", f(signals.value(for: .packVoltage), 1), "V"),
            ("Pack current (+ = discharge)", f(signals.value(for: .packCurrent), 1), "A"),
            ("Mains voltage", f(signals.value(for: .mainsVoltage), 0), "V"),
            ("SOC", f(signals.value(for: .soc), 1), "%"),
            ("SOC from the BMS (0x200, before offset)", f(signals.rawValue(for: .soc), 0), "%"),
            ("SOC offset setting", String(Int(SignalStore.socOffset)), "%"),
            ("SOC reserve setting", String(Int(SignalStore.socReserve)), "%"),
            ("AC setpoint committed (0x10A)", f(s.acCommittedA, 1), "A"),
            ("AC selected (0x121)", s.acSelectedA.map(String.init) ?? "", "A"),
            ("AC ceiling (0x121)", s.acCeilingA.map(String.init) ?? "", "A"),
            ("AC station supply (0x620)", s.acSupplyA.map(String.init) ?? "", "A"),
            ("DC target (0x615)", s.dcTargetA.map(String.init) ?? "", "A"),
            ("DC station (0x620)", s.dcStationA.map(String.init) ?? "", "A"),
            ("SOC limit (0x121)", s.socLimitPct.map(String.init) ?? "", "%"),
            ("Battery capacity setting", f(BatteryPack.capacityKWh, 1), "kWh"),
            ("Charge energy setting", f(ChargePlanner.chargeKWh, 1), "kWh"),
            ("Mains current (0x305 b1)", f(s.mainsA, 1), "A"),
            ("Wall power (mains V x A)", f(s.mainsA.flatMap { a in signals.value(for: .mainsVoltage).map { $0 * a / 1000 } }), "kW"),
            ("Bike's estimate (uncapped)", charging.bikeEta(signals).map { "\($0.minutes) min to \($0.target) %" } ?? "", ""),
            ("Bike estimate energy", f(charging.bikeEtaInputs(signals)?.whPerPct, 0), "Wh per %"),
            ("Bike estimate power", f(charging.bikeEtaInputs(signals)?.powerKW), "kW"),
        ]
        if let e = charging.eta {
            rows += [("ETA basis", e.usesAverage ? "session average" : "current rate", ""),
                     ("ETA minutes", String(e.minutes), "min"),
                     ("ETA finish", iso.string(from: e.finish), ""),
                     ("ETA kW", f(e.kW, 1), "kW"),
                     ("ETA target", String(e.targetPct), "%")]
        }
        for r in rows { out += "\(csv(r.0)),\(csv(r.1)),\(r.2)\n" }

        out += "\n[signals]\nname,can_id,value,unit,age_s\n"
        for def in signals.signals {
            let r = signals.readings[def.id]
            out += "\(csv(def.name)),\(def.canID),\(r.map { String($0.value) } ?? ""),\(csv(def.unit)),\(r.map { String(format: "%.1f", t - $0.time) } ?? "")\n"
        }

        out += "\n[frames]\nid,data,count,age_s\n"
        // Latest frame per ID: from the scan if there was one, plus everything the stream saw.
        var latest: [UInt32: (CANFrame, Int)] = [:]
        for e in frames.entries {
            latest[e.id] = (CANFrame(id: e.id, extended: e.extended, data: e.data, time: e.lastTime), e.count)
        }
        for (id, v) in snapshotFrames ?? [:] {
            if let old = latest[id], old.0.time >= v.frame.time { continue }
            latest[id] = (v.frame, max(v.count, latest[id]?.1 ?? 0))
        }
        for id in latest.keys.sorted() {
            let (fr, n) = latest[id]!
            out += "\(CANFrame.format(id: fr.id, extended: fr.extended)),\(fr.data.map { String(format: "%02X", $0) }.joined(separator: " ")),\(n),\(String(format: "%.1f", t - fr.time))\n"
        }
        return out
    }

    private func csv(_ s: String) -> String {
        s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }
}
