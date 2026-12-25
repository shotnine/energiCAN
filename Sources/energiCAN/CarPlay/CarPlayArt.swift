#if canImport(CarPlay)
import UIKit

/// A gauge drawn into an image for a CarPlay card. CarPlay only shows Apple's templates, but list
/// cards take any image, so the gauges are drawn here with UIKit, white on dark like the phone dash.
enum CarPlayArt: Equatable {
    enum Tint: Equatable {
        case white, drive, regen, high, hot, dim
        var color: UIColor {
            switch self {
            case .white: .white
            case .drive: .systemGreen
            case .regen: .systemCyan
            case .high: .systemOrange
            case .hot: .systemRed
            case .dim: UIColor(white: 1, alpha: 0.45)
            }
        }
    }

    /// A big number with its unit underneath.
    case number(String, unit: String, tint: Tint)
    /// A horizontal bar (0…1) with the number above it.
    case bar(Double?, value: String, unit: String, tint: Tint)
    /// An arc from regen (left) through 0 to full power (right). kW, + = drive.
    case power(Double?, driveMax: Double, regenMax: Double, unit: String)
    /// The bike seen from behind, leaning by `roll` degrees (+ right), with the angle.
    case lean(Double?)
    /// Left and right arrows, lit when that side is on.
    case signals(left: Bool, right: Bool)
    /// A small consumption graph, newest on the right.
    case graph([Double], label: String)

    func image(size: CGSize, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, scale)
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let r = CGRect(origin: .zero, size: size)
            UIColor(white: 0.07, alpha: 1).setFill()
            ctx.fill(r)
            draw(in: r.insetBy(dx: size.width * 0.08, dy: size.height * 0.08), ctx.cgContext)
        }
    }

    private func draw(in r: CGRect, _ cg: CGContext) {
        switch self {
        case let .number(value, unit, tint):
            Self.text(value, size: r.height * 0.5, weight: .bold, color: tint.color,
                      in: CGRect(x: r.minX, y: r.minY + r.height * 0.05, width: r.width, height: r.height * 0.6))
            Self.text(unit, size: r.height * 0.16, weight: .semibold, color: Tint.dim.color,
                      in: CGRect(x: r.minX, y: r.minY + r.height * 0.66, width: r.width, height: r.height * 0.24))

        case let .bar(fraction, value, unit, tint):
            Self.text(value + (unit.isEmpty ? "" : " " + unit), size: r.height * 0.3, weight: .bold, color: .white,
                      in: CGRect(x: r.minX, y: r.minY + r.height * 0.08, width: r.width, height: r.height * 0.4))
            let track = CGRect(x: r.minX, y: r.minY + r.height * 0.6, width: r.width, height: r.height * 0.22)
            UIColor(white: 1, alpha: 0.12).setFill()
            UIBezierPath(roundedRect: track, cornerRadius: track.height / 2).fill()
            if let f = fraction {
                var fill = track
                fill.size.width = max(track.height, track.width * min(1, max(0, f)))
                tint.color.setFill()
                UIBezierPath(roundedRect: fill, cornerRadius: track.height / 2).fill()
            }

        case let .power(kW, driveMax, regenMax, unit):
            // Arc from 200° (full regen) to -20° (full power); 0 kW sits where regen ends.
            let c = CGPoint(x: r.midX, y: r.minY + r.height * 0.62)
            let rad = min(r.width / 2, r.height * 0.6) * 0.95
            let total = driveMax + regenMax
            let start = CGFloat.pi * (200.0 / 180), end = CGFloat.pi * (-20.0 / 180)
            let sweep = start - end
            func angle(_ v: Double) -> CGFloat { start - sweep * CGFloat((v + regenMax) / total) }
            let width = rad * 0.2
            func arc(_ a: CGFloat, _ b: CGFloat, _ color: UIColor) {
                let p = UIBezierPath(arcCenter: c, radius: rad - width / 2, startAngle: -a, endAngle: -b, clockwise: true)
                p.lineWidth = width
                p.lineCapStyle = .round
                color.setStroke()
                p.stroke()
            }
            arc(start, end, UIColor(white: 1, alpha: 0.12))
            let zero = angle(0)
            if let kW {
                let v = min(driveMax, max(-regenMax, kW))
                if v >= 0 { arc(zero, angle(v), v > driveMax * 0.7 ? Tint.high.color : Tint.drive.color) }
                else { arc(angle(v), zero, Tint.regen.color) }
            }
            // Tick at zero.
            let t = UIBezierPath()
            t.move(to: CGPoint(x: c.x + cos(-zero) * (rad - width * 1.3), y: c.y + sin(-zero) * (rad - width * 1.3)))
            t.addLine(to: CGPoint(x: c.x + cos(-zero) * (rad + width * 0.1), y: c.y + sin(-zero) * (rad + width * 0.1)))
            t.lineWidth = max(1, width * 0.18)
            UIColor.white.setStroke()
            t.stroke()
            let value = kW.map { String(format: "%.0f", abs($0)) } ?? "–"
            Self.text(value, size: r.height * 0.3, weight: .bold,
                      color: (kW ?? 0) < 0 ? Tint.regen.color : .white,
                      in: CGRect(x: r.minX, y: c.y - r.height * 0.24, width: r.width, height: r.height * 0.36))
            Self.text((kW ?? 0) < 0 ? "kW regen" : unit, size: r.height * 0.13, weight: .semibold, color: Tint.dim.color,
                      in: CGRect(x: r.minX, y: c.y + r.height * 0.12, width: r.width, height: r.height * 0.2))

        case let .lean(roll):
            let c = CGPoint(x: r.midX, y: r.minY + r.height * 0.72)
            // Ground line and the upright reference.
            let ground = UIBezierPath()
            ground.move(to: CGPoint(x: r.minX, y: c.y))
            ground.addLine(to: CGPoint(x: r.maxX, y: c.y))
            ground.lineWidth = 2
            UIColor(white: 1, alpha: 0.2).setStroke()
            ground.stroke()
            let len = r.height * 0.6
            let a = CGFloat((roll ?? 0) * .pi / 180)
            // Bike from behind: a thick line for the bike, a dot for the rider's helmet.
            let tip = CGPoint(x: c.x + sin(a) * len, y: c.y - cos(a) * len)
            let bike = UIBezierPath()
            bike.move(to: c)
            bike.addLine(to: tip)
            bike.lineWidth = r.width * 0.07
            bike.lineCapStyle = .round
            let deg = abs(roll ?? 0)
            (roll == nil ? Tint.dim : deg >= 35 ? Tint.hot : deg >= 20 ? Tint.high : Tint.drive).color.setStroke()
            bike.stroke()
            let head = r.width * 0.06
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: tip.x - head, y: tip.y - head, width: head * 2, height: head * 2)).fill()
            let label: String = roll.map { v in
                let n = Int(abs(v).rounded())
                return n == 0 ? "0°" : "\(n)° " + (v > 0 ? "R" : "L")
            } ?? "–"
            Self.text(label, size: r.height * 0.22, weight: .bold, color: .white,
                      in: CGRect(x: r.minX, y: c.y + r.height * 0.02, width: r.width, height: r.height * 0.28))

        case let .signals(left, right):
            func arrow(pointingLeft: Bool, lit: Bool) {
                let w = r.width * 0.4, h = r.height * 0.55
                let x0 = pointingLeft ? r.minX : r.maxX - w
                let y0 = r.midY - h / 2
                let p = UIBezierPath()
                if pointingLeft {
                    p.move(to: CGPoint(x: x0, y: r.midY))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0 + h * 0.28))
                    p.addLine(to: CGPoint(x: x0 + w, y: y0 + h * 0.28))
                    p.addLine(to: CGPoint(x: x0 + w, y: y0 + h * 0.72))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0 + h * 0.72))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0 + h))
                } else {
                    p.move(to: CGPoint(x: x0 + w, y: r.midY))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0 + h * 0.28))
                    p.addLine(to: CGPoint(x: x0, y: y0 + h * 0.28))
                    p.addLine(to: CGPoint(x: x0, y: y0 + h * 0.72))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0 + h * 0.72))
                    p.addLine(to: CGPoint(x: x0 + w * 0.5, y: y0 + h))
                }
                p.close()
                (lit ? Tint.drive.color : UIColor(white: 1, alpha: 0.12)).setFill()
                p.fill()
            }
            arrow(pointingLeft: true, lit: left)
            arrow(pointingLeft: false, lit: right)

        case let .graph(points, label):
            Self.text(label, size: r.height * 0.14, weight: .semibold, color: Tint.dim.color,
                      in: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.2))
            let area = CGRect(x: r.minX, y: r.minY + r.height * 0.25, width: r.width, height: r.height * 0.72)
            let shown = Array(points.suffix(40))
            guard shown.count > 1 else {
                Self.text("Ride to fill", size: r.height * 0.13, weight: .regular, color: Tint.dim.color, in: area)
                return
            }
            let hi = max(1, shown.max() ?? 1), lo = min(0, shown.min() ?? 0)
            let step = area.width / CGFloat(shown.count)
            for (i, v) in shown.enumerated() {
                let zeroY = area.maxY - area.height * CGFloat((0 - lo) / (hi - lo))
                let y = area.maxY - area.height * CGFloat((v - lo) / (hi - lo))
                let bar = CGRect(x: area.minX + CGFloat(i) * step + step * 0.15, y: min(y, zeroY),
                                 width: step * 0.7, height: max(1, abs(zeroY - y)))
                (v < 0 ? Tint.regen : Tint.drive).color.setFill()
                UIBezierPath(rect: bar).fill()
            }
        }
    }

    private static func text(_ s: String, size: CGFloat, weight: UIFont.Weight, color: UIColor, in r: CGRect) {
        let base = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byClipping
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p]
        // Shrink to fit the width.
        let w = (s as NSString).size(withAttributes: attrs).width
        if w > r.width, w > 0 {
            let f = font.withSize(size * r.width / w)
            attrs[.font] = f
        }
        let h = (s as NSString).size(withAttributes: attrs).height
        (s as NSString).draw(in: CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h), withAttributes: attrs)
    }
}
#endif
