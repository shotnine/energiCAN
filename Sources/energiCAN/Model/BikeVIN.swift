import Foundation

/// What an Energica VIN says about the bike, from the maker's own filing with NHTSA (October 2022):
/// characters 1–3 are ZNN, 4 is the model and 10 the model year.
struct BikeVIN: Equatable {
    enum Problem: Error, Equatable {
        case length(Int), characters, notEnergica

        var text: String {
            switch self {
            case .length(let n): "A VIN has 17 characters; this has \(n)."
            case .characters: "A VIN has only letters and numbers, and never I, O or Q."
            case .notEnergica: "Energica VINs start with ZNN."
            }
        }
    }

    /// The VIN as read, upper case.
    let vin: String
    /// nil when the model letter isn't in the filing.
    let model: String?
    let year: Int?
    /// Pack size from the spec sheet; nil when the model's isn't confirmed.
    let kWh: Double?

    init(_ text: String) throws {
        let vin = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard vin.count == 17 else { throw Problem.length(vin.count) }
        guard vin.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) && !"IOQ".contains($0) }) else { throw Problem.characters }
        guard vin.hasPrefix("ZNN") else { throw Problem.notEnergica }
        self.vin = vin
        let c = Array(vin)
        let m = Self.models[c[3]]
        model = m?.name
        kWh = m?.kWh
        year = Self.yearCodes.firstIndex(of: c[9]).map { 2015 + $0 }
    }

    private static let models: [Character: (name: String, kWh: Double?)] = [
        "G": ("Ego", 13.4), "V": ("Eva", 13.4), "S": ("Eva EsseEsse9", 13.4),
        "P": ("Ego+", 21.5), "L": ("Ego+", 21.5),
        "R": ("Eva Ribelle", 21.5), "D": ("Eva Ribelle", 21.5),
        "T": ("EsseEsse9+", 21.5), "Z": ("EsseEsse9+", 21.5),
        "F": ("Experia", 22.5),
        "K": ("Experia 2", nil),
    ]
    /// F = 2015 to T = 2026, V = 2027 to Z = 2031 (no I, O, Q or U).
    private static let yearCodes = Array("FGHJKLMNPRSTVWXYZ")
}
