import Foundation

/// Sets the bike's clock. Energica's own tool puts one frame on 0x120: `94 FF` and five
/// bit-packed bytes of UTC time. The bike can't report its time back, so the rider checks the dash.
enum BikeClock {
    /// Layout: b2 hour(0-4) + minute low 3 bits(5-7); b3 minute high 3 bits(0-2) + second low 5 bits(3-7);
    /// b4 second bit 5(0) + day(1-5) + weekday low 2 bits(6-7); b5 weekday bit 2(0) + month(1-4); b6 year - 2000.
    /// Weekday: Sunday = 0.
    static func frame(for date: Date, timeZone: TimeZone = TimeZone(identifier: "UTC")!) -> ELM327.TXFrame? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        guard let y = c.year, let mo = c.month, let d = c.day, let h = c.hour, let mi = c.minute,
              let s = c.second, let wdCal = c.weekday, (2000...2255).contains(y) else { return nil }
        let wd = wdCal - 1   // Calendar: Sunday = 1
        var b = [UInt8](repeating: 0, count: 8)
        b[0] = 0x94; b[1] = 0xFF
        b[2] = UInt8((h & 0x1F) | ((mi & 0x07) << 5))
        b[3] = UInt8(((mi & 0x38) >> 3) | ((s & 0x1F) << 3))
        b[4] = UInt8(((s & 0x20) >> 5) | (d << 1) | ((wd & 0x03) << 6))
        b[5] = UInt8(((wd & 0x04) >> 2) | ((mo & 0x0F) << 1))
        b[6] = UInt8(y - 2000)
        return ELM327.TXFrame(id: 0x120, data: b)
    }
}
