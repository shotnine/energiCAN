import Foundation
import CoreLocation

struct Ride: Codable, Identifiable, Hashable {
    var id = UUID()
    var start: Date
    var end: Date
    var distanceKm: Double
    var movingSeconds: Double
    var maxSpeedKmh: Double
    var energyKWh: Double?        // from integrated power, if mapped
    var regenKWh: Double?
    var socStart: Double?
    var socEnd: Double?
    // Throttle while moving: % × seconds, and the seconds it was known for (rides since 1.0.42).
    var throttlePctSeconds: Double?
    var throttleSeconds: Double?

    /// Average throttle while moving; nil until there is a minute of readings.
    var avgThrottlePct: Double? {
        guard let sum = throttlePctSeconds, let t = throttleSeconds, t >= 60 else { return nil }
        return sum / t
    }
    var duration: TimeInterval { end.timeIntervalSince(start) }
    var avgMovingSpeedKmh: Double { movingSeconds > 0 ? distanceKm / (movingSeconds / 3600) : 0 }
    /// nil when the saved numbers can't be right (rides recorded before 1.0.30 could count almost
    /// no moving time when GPS gave no speed, which made the average absurd).
    var plausibleAvgMovingSpeedKmh: Double? {
        let v = avgMovingSpeedKmh
        guard movingSeconds >= 30, v > 0, v < 300, maxSpeedKmh <= 0 || v <= maxSpeedKmh * 1.1 else { return nil }
        return v
    }
    var whPerKm: Double? {
        guard let e = energyKWh, distanceKm > 0.1 else { return nil }
        return e * 1000 / distanceKm
    }
    var socUsed: Double? {
        guard let a = socStart, let b = socEnd else { return nil }
        return a - b
    }
}

/// Ride statistics from GPS (distance and speed), plus energy from mapped CAN signals.
@MainActor
final class RideTracker: NSObject, ObservableObject {
    @Published private(set) var active: Ride?
    @Published private(set) var history: [Ride] = []
    /// GPS speed (km/h), for the GPS speed source.
    @Published private(set) var currentSpeedKmh: Double = 0
    /// What the active ride card shows: the bike's speed when known, else GPS.
    @Published private(set) var liveSpeedKmh: Double = 0
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()
    private var lastLocation: CLLocation?
    /// Latest good GPS fix, during a ride or while ABRP live data wants the location.
    private(set) var lastFix: CLLocation?
    private var locationForABRP = false
    private var lastEnergyTick: TimeInterval?
    private var lastSpeedTick: TimeInterval?
    private var lastThrottleTick: TimeInterval?
    /// When the bike last gave a speed. While it does, it alone sets top speed and moving time;
    /// GPS fills in only when the bike's speed isn't coming through.
    private var bikeSpeedTime: TimeInterval = 0
    private var bikeSpeedRecent: Bool { Date().timeIntervalSince1970 - bikeSpeedTime < 5 }

    private static var fileURL: URL { URL.documentsDirectory.appending(path: "rides.json") }

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        // Pausing while stopped never resumes in the background, so a ride would lose the rest of its track.
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        authorization = manager.authorizationStatus
        load()
    }

    func start(soc: Double?) {
        guard active == nil else { return }
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        active = Ride(start: Date(), end: Date(), distanceKm: 0, movingSeconds: 0,
                      maxSpeedKmh: 0, energyKWh: nil, regenKWh: nil, socStart: soc, socEnd: soc)
        lastLocation = nil
        lastEnergyTick = nil
        lastSpeedTick = nil
        lastThrottleTick = nil
        bikeSpeedTime = 0
        updateBackgroundPolicy()
        manager.startUpdatingLocation()
    }

    func stop(soc: Double?) {
        guard var ride = active else { return }
        if !locationForABRP { manager.stopUpdatingLocation() }
        ride.end = Date()
        if let soc { ride.socEnd = soc }
        history.insert(ride, at: 0)
        active = nil
        currentSpeedKmh = 0
        liveSpeedKmh = 0
        updateBackgroundPolicy()
        save()
    }

    /// GPS keeps running with another app on screen only while a ride is recorded (iOS shows the
    /// blue location pill then). ABRP's own location use stays foreground-only: the ABRP app has GPS.
    private func updateBackgroundPolicy() {
        manager.allowsBackgroundLocationUpdates = active != nil
    }

    /// Keeps GPS running outside rides while ABRP live data is being sent.
    func wantLocation(forABRP on: Bool) {
        guard on != locationForABRP else { return }
        locationForABRP = on
        if on {
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
            manager.startUpdatingLocation()
        } else if active == nil {
            manager.stopUpdatingLocation()
            lastFix = nil
        }
    }

    func delete(at offsets: IndexSet) {
        history.remove(atOffsets: offsets)
        save()
    }

    /// Called by the refresh timer with the latest decoded values.
    /// powerKW: positive = drawing from battery, negative = regen.
    /// throttlePct: only while fresh.
    func tick(powerKW: Double?, soc: Double?, bikeSpeedKmh: Double? = nil, throttlePct: Double? = nil) {
        guard var ride = active else { return }
        let now = Date().timeIntervalSince1970
        if let v = bikeSpeedKmh {
            if let last = lastSpeedTick, bikeSpeedRecent {
                let dt = now - last
                if dt > 0, dt < 5, v > 3 { ride.movingSeconds += dt }   // skip gaps (reconnects, background)
            }
            if v < 400 { ride.maxSpeedKmh = max(ride.maxSpeedKmh, v) }
            bikeSpeedTime = now
            lastSpeedTick = now
            liveSpeedKmh = v
        } else {
            lastSpeedTick = nil
            if !bikeSpeedRecent { liveSpeedKmh = currentSpeedKmh }
        }
        if let p = powerKW, let last = lastEnergyTick {
            let dtH = (now - last) / 3600
            if dtH > 0, dtH < 0.01 {   // skip gaps (e.g. dongle reconnect)
                if p >= 0 {
                    ride.energyKWh = (ride.energyKWh ?? 0) + p * dtH
                } else {
                    ride.regenKWh = (ride.regenKWh ?? 0) + (-p) * dtH
                    ride.energyKWh = (ride.energyKWh ?? 0) + p * dtH
                }
            }
        }
        lastEnergyTick = powerKW == nil ? nil : now
        if let th = throttlePct, let last = lastThrottleTick, liveSpeedKmh > 3 {
            let dt = now - last
            if dt > 0, dt < 5 {   // skip gaps, as above
                ride.throttlePctSeconds = (ride.throttlePctSeconds ?? 0) + th * dt
                ride.throttleSeconds = (ride.throttleSeconds ?? 0) + dt
            }
        }
        lastThrottleTick = throttlePct == nil ? nil : now
        if let soc {
            if ride.socStart == nil { ride.socStart = soc }
            ride.socEnd = soc
        }
        ride.end = Date()
        active = ride
    }

    private func handle(_ loc: CLLocation) {
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 30 else { return }
        lastFix = loc
        guard var ride = active else { return }
        // iOS reports speed -1 when it has none (often, it turns out): then use distance ÷ time.
        // A reported speed counts only when its accuracy is known and within 3 m/s.
        let reported = loc.speed >= 0 && loc.speedAccuracy >= 0 && loc.speedAccuracy < 3 ? loc.speed : nil
        var derived: Double?
        if let last = lastLocation {
            let d = loc.distance(from: last)
            let dt = loc.timestamp.timeIntervalSince(last.timestamp)
            if dt > 0, d / dt < 90 {           // reject GPS jumps (> 324 km/h)
                ride.distanceKm += d / 1000
                if dt <= 10 { derived = d / dt }
                // GPS moving time only without the bike's speed. Fixes come every 5 m of travel,
                // so a long gap means the bike was stopped: count at most 10 s of it.
                let ms = (reported ?? derived ?? 0) * 3.6
                if !bikeSpeedRecent, ms > 3 { ride.movingSeconds += min(dt, 10) }
            }
        }
        let speed = (reported ?? derived ?? 0) * 3.6
        currentSpeedKmh = speed
        if !bikeSpeedRecent {
            liveSpeedKmh = speed
            if reported != nil { ride.maxSpeedKmh = max(ride.maxSpeedKmh, speed) }
        }
        lastLocation = loc
        active = ride
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let rides = try? JSONDecoder().decode([Ride].self, from: data) else { return }
        history = rides
    }

    private func save() {
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

extension RideTracker: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            locations.forEach(handle)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            authorization = status
        }
    }
}
