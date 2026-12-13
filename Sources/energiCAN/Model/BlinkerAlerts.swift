import Foundation
import AVFoundation
import CoreMotion

/// Turn-signal relay clicks and the "signal still on?" alarms.
///
/// Three alarms, each optional: left on while riding, turn finished, lane change finished.
/// SignalWatcher has the rules, including staying quiet while stopped or slowing for a turn.
/// The phone can be mounted at any angle: the yaw rate is the rotation around gravity.
/// Sounds mix with music and play through a connected helmet headset.
@MainActor
final class BlinkerAlerts {
    // MARK: Settings (read live, so changes in Settings apply at once)

    private var d: UserDefaults { .standard }
    private func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
    private func num(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }

    var clicksOn: Bool { bool("blinker.click", false) }
    var clickVolume: Float { Float(num("blinker.clickVolume", 0.6)) }
    /// Seconds the signal must be on before clicking starts (0 = right away), so short signals stay quiet.
    var clickDelay: Double { num("blinker.clickDelay", 0) }
    /// "always": click whenever the signal is on (after the delay). "forgotten": click only while
    /// riding with the signal judged forgotten, so the clicks themselves are the reminder.
    var clickWhen: String { d.string(forKey: "blinker.clickWhen") ?? "always" }
    /// Use the bike's lean angle (0x102) for turns.
    var useLean: Bool { bool("blinker.useLean", true) }
    var nagVisual: Bool { bool("blinker.nagVisual", true) }
    var nagAudio: Bool { bool("blinker.nagAudio", false) }
    var nagSeconds: Double { num("blinker.nagSeconds", 20) }
    var turnAlarmOn: Bool { bool("blinker.turnAlarm", false) }
    var laneAlarmOn: Bool { bool("blinker.laneAlarm", false) }
    var turnSeconds: Double { num("blinker.turnSeconds", 3) }

    // MARK: State shown by the ride screen

    /// The signal looks forgotten (any alarm condition), for the orange arrows.
    private(set) var nagging = false

    private var lastAlarm: TimeInterval = 0
    private var side: AppModel.Blinker = .off
    private var watcher = SignalWatcher()

    // MARK: Per-tick update from AppModel

    /// `toggled` is true on each flash edge (the app's own 0.4 s flasher), `lit` its new phase.
    func update(blinker: AppModel.Blinker, onFor: TimeInterval, speedKmh: Double?, leanDeg: Double? = nil,
                toggled: Bool, lit: Bool, dt: Double, demo: Bool) {
        defer {
            if toggled && blinker != .off && clicksOn && onFor >= clickDelay
                && (clickWhen != "forgotten" || nagging) { play(lit ? .tick : .tock) }
        }

        if blinker != side {
            side = blinker
            watcher = SignalWatcher()
            nagging = false
        }
        let turning = blinker == .left || blinker == .right   // hazards are deliberate
        let forgottenClicks = clicksOn && clickWhen == "forgotten"
        updateMotion(active: turning && (turnAlarmOn || laneAlarmOn || forgottenClicks))
        guard turning else { nagging = false; return }

        let now = Date().timeIntervalSince1970
        // With "click only when forgotten", the turn and lane checks run even if their alarms are off.
        let v = watcher.update(left: blinker == .left, now: now, speedKmh: speedKmh, headingDelta: takeHeading(),
                               leanDeg: leanDeg,
                               settings: .init(leftOnSeconds: nagSeconds, turn: turnAlarmOn || forgottenClicks,
                                               lane: laneAlarmOn || forgottenClicks, straightSeconds: turnSeconds,
                                               useLean: useLean))
        nagging = v.leftOn || v.turnDone || v.laneDone
        let wantsSound = (v.leftOn && nagAudio) || (v.turnDone && turnAlarmOn) || (v.laneDone && laneAlarmOn)
        if wantsSound && now - lastAlarm > 6 {
            lastAlarm = now
            play(.alarm)
        }
    }

    // MARK: Gyro

    private let motion = CMMotionManager()

    /// Degrees turned since the last tick (+ = left), summed from every gyro sample.
    private var headingSum = 0.0
    private var lastMotion: TimeInterval?

    private func updateMotion(active: Bool) {
        if active, !motion.isDeviceMotionActive, motion.isDeviceMotionAvailable {
            headingSum = 0
            lastMotion = nil
            motion.deviceMotionUpdateInterval = 0.02
            motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
                guard let m else { return }
                MainActor.assumeIsolated { self?.add(m) }
            }
        } else if !active, motion.isDeviceMotionActive {
            motion.stopDeviceMotionUpdates()
            lastMotion = nil
        }
    }

    private func add(_ m: CMDeviceMotion) {
        if let last = lastMotion { headingSum += Self.yawRateDeg(m) * min(0.2, max(0, m.timestamp - last)) }
        lastMotion = m.timestamp
    }

    private func takeHeading() -> Double? {
        guard lastMotion != nil else { return nil }
        defer { headingSum = 0 }
        return headingSum
    }

    /// Rotation around the vertical, degrees per second (+ = turning left). Gravity comes from
    /// the accelerometer.
    private static func yawRateDeg(_ m: CMDeviceMotion) -> Double {
        let g = m.gravity, r = m.rotationRate
        let len = max(0.1, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
        return -(r.x * g.x + r.y * g.y + r.z * g.z) / len * 180 / .pi
    }

    // MARK: Sound

    enum Sound { case tick, tock, alarm }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [Sound: AVAudioPCMBuffer] = [:]
    private var ready = false

    /// Plays a sample sound from Settings.
    func preview(_ s: Sound) { play(s) }

    private func play(_ s: Sound) {
        setUp()
        guard let b = buffers[s] else { return }
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        player.volume = s == .alarm ? 1 : clickVolume
        player.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    private func setUp() {
        guard !ready else { return }
        ready = true
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: fmt)
        try? engine.start()
        buffers[.tick] = Self.click(fmt, freq: 2_600)
        buffers[.tock] = Self.click(fmt, freq: 1_700)
        buffers[.alarm] = Self.beeps(fmt)
    }

    /// A relay-like click: a short, fast-decaying tone.
    private static func click(_ fmt: AVAudioFormat, freq: Double) -> AVAudioPCMBuffer? {
        render(fmt, seconds: 0.03) { t in sin(2 * .pi * freq * t) * exp(-t * 220) * 0.9 }
    }

    /// Three rising beeps.
    private static func beeps(_ fmt: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(fmt, seconds: 0.62) { t in
            let slot = Int(t / 0.2), local = t - Double(slot) * 0.2
            guard local < 0.13 else { return 0 }
            let f = [988.0, 1_319, 1_760][min(slot, 2)]
            let env = min(1, local / 0.01) * min(1, (0.13 - local) / 0.02)
            return sin(2 * .pi * f * t) * env * 0.8
        }
    }

    private static func render(_ fmt: AVAudioFormat, seconds: Double, _ f: (Double) -> Double) -> AVAudioPCMBuffer? {
        let n = AVAudioFrameCount(fmt.sampleRate * seconds)
        guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n), let p = b.floatChannelData?[0] else { return nil }
        b.frameLength = n
        for i in 0..<Int(n) { p[i] = Float(f(Double(i) / fmt.sampleRate)) }
        return b
    }
}
