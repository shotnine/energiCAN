import Foundation

/// Ride map and regen level, read from the VCU's 0x109 broadcast.
/// Byte 6: bit 0 = map changing, bits 1–5 = active ride map, bit 6 = eABS event, bit 7 = TC event.
/// Byte 7: same layout for the regen map. Values confirmed on the owner's bike, Dec 2026.
struct RideModes: Equatable {
    var rideMap: Int? = nil
    var regenMap: Int? = nil
    var changing = false
    var tractionEvent = false
    var time: TimeInterval = 0

    mutating func ingest(_ f: CANFrame) {
        guard f.id == 0x109, f.data.count >= 8 else { return }
        let b6 = f.data[6], b7 = f.data[7]
        rideMap = Int((b6 >> 1) & 0x1F)
        regenMap = Int((b7 >> 1) & 0x1F)
        changing = b6 & 0x01 != 0 || b7 & 0x01 != 0
        tractionEvent = b6 & 0x80 != 0
        time = f.time
    }

    var rideName: String? {
        guard let rideMap else { return nil }
        switch rideMap {
        case 0: return "Urban"
        case 1: return "Sport"
        case 2: return "Eco"
        case 3: return "Rain"
        default: return "Map \(rideMap)"
        }
    }

    /// Menu order: gentlest first.
    static let rideOrder = [2, 0, 3, 1]   // Eco, Urban, Rain, Sport

    static func rideIcon(_ map: Int?) -> String {
        switch map {
        case 2: "leaf.fill"
        case 0: "building.2.fill"
        case 3: "drop.fill"
        case 1: "gauge.with.dots.needle.100percent"
        default: "speedometer"
        }
    }

    var regenName: String? {
        guard let regenMap else { return nil }
        switch regenMap {
        case 0: return "Off"
        case 1: return "Low"
        case 2: return "Medium"
        case 3: return "High"
        default: return "Map \(regenMap)"
        }
    }
}
