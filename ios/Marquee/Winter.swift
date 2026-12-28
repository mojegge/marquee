import SwiftUI
import UIKit

/// The Christmas look: a layer over whichever look is on. Everything is drawn here, in that look's colours.
struct Winter: Equatable {
    var flake = Color.white, snow = Color(hex: 0xdfeeff), farSnow = Color(hex: 0x8fabc9)
    var tree = Color(hex: 0x12413f), farTree = Color(hex: 0x173650), fir = Color(hex: 0x1c6a4b), trunk = Color(hex: 0x3a2a2c)
    var hill = Color(hex: 0x9dbddf), farHill = Color(hex: 0x4f7499), wire = Color(hex: 0x2f5a47), cabin = Color(hex: 0x6b3a34), hat = Color(hex: 0xe23b46), ink = Color(hex: 0x1a2233)
    var bulbs = [0xff5a5a, 0xffd25e, 0x5fd38a, 0x6ab8ff].map { Color(hex: $0) }

    init(_ look: String) {
        if look == "kuromi" {
            flake = Color(hex: 0xf4eeff); snow = Color(hex: 0xece4ff); farSnow = Color(hex: 0x9a8bc9)
            tree = Color(hex: 0x3a2a66); farTree = Color(hex: 0x2a2350); fir = Color(hex: 0x53369a); trunk = Color(hex: 0x2a1b38)
            hill = Color(hex: 0xa596dc); farHill = Color(hex: 0x5b4c94); wire = Color(hex: 0x5b4a8c); cabin = Color(hex: 0x5a2f63); hat = Color(hex: 0xff5fa8); ink = Color(hex: 0x1a1230)
            bulbs = [0xff7ab8, 0xc9a4ff, 0xffe08a, 0x8fd8ff].map { Color(hex: $0) }
        } else if look == "baby" {
            flake = Color(hex: 0xa4cdeb); snow = .white; farSnow = Color(hex: 0xf2faff)
            tree = Color(hex: 0x8fcfc0); farTree = Color(hex: 0xbfe3ee); fir = Color(hex: 0x7cc9ab); trunk = Color(hex: 0xb98a7a)
            hill = Color(hex: 0xe3f3fd); farHill = Color(hex: 0xcfe9f8); wire = Color(hex: 0x8fc9ae); cabin = Color(hex: 0xf3a6bd); hat = Color(hex: 0xff7fa9); ink = Color(hex: 0x64304a)
            bulbs = [0xff8fb8, 0xffd76b, 0x7fd6b0, 0x8cc8f5].map { Color(hex: $0) }
        }
    }

    /// `setting` is Settings' "auto", "on" or "off". Automatic runs from 1 December to 6 January.
    static func on(_ setting: String, date: Date = .now) -> Bool {
        let d = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: date)
        return setting == "on" || setting == "auto" && (d.month == 12 || d.month == 1 && d.day! < 7)
    }
}

extension Color {
    init(hex: Int) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// The same numbers every time, so drawings don't change between redraws.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
}

/// Falling snow, moved by the graphics chip rather than by redrawing.
struct Snowfall: UIViewRepresentable {
    let colour: UIColor
    func makeUIView(context: Context) -> SnowView { SnowView() }
    func updateUIView(_ v: SnowView, context: Context) { v.colour = colour }

    final class SnowView: UIView {
        override class var layerClass: AnyClass { CAEmitterLayer.self }
        var colour = UIColor.white { didSet { if colour != oldValue || emitter.emitterCells == nil { fill() } } }
        private var emitter: CAEmitterLayer { layer as! CAEmitterLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            emitter.emitterShape = .line
            // Start as if it had been snowing for a while.
            emitter.beginTime = CACurrentMediaTime() - 25
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            emitter.emitterPosition = CGPoint(x: bounds.midX + 40, y: -20)
            emitter.emitterSize = CGSize(width: bounds.width + 160, height: 1)
        }

        private func fill() {
            func cell(_ image: UIImage, _ rate: Float, _ speed: CGFloat, _ scale: CGFloat, _ alpha: CGFloat) -> CAEmitterCell {
                let c = CAEmitterCell()
                c.contents = image.cgImage
                c.contentsScale = image.scale
                c.birthRate = rate
                c.lifetime = Float(1100 / speed)
                c.velocity = speed
                c.velocityRange = speed * 0.3
                c.emissionLongitude = .pi + 0.18
                c.emissionRange = 0.25
                c.scale = scale
                c.scaleRange = scale * 0.35
                c.spinRange = 0.8
                c.color = colour.withAlphaComponent(alpha).cgColor
                return c
            }
            let dot = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.cgContext.setFillColor(UIColor.white.cgColor); $0.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 8, height: 8)) }
            let flake = UIImage(systemName: "snowflake", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))?.withTintColor(.white, renderingMode: .alwaysOriginal)
            let drawn = flake.map { f in UIGraphicsImageRenderer(size: f.size).image { _ in f.draw(at: .zero) } }
            emitter.emitterCells = [cell(dot, 3, 26, 0.3, 0.7), cell(dot, 1.4, 38, 0.55, 0.8)] + (drawn.map { [cell($0, 0.5, 46, 0.8, 0.65)] } ?? [])
        }
    }
}

/// Bulbs on a swag of wire, taking turns to glow.
struct Lights: View {
    let winter: Winter
    @State private var other = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Canvas { c, size in
                Self.each(size) { x0, w in
                    var p = Path()
                    p.move(to: CGPoint(x: x0, y: 2))
                    p.addQuadCurve(to: CGPoint(x: x0 + w, y: 2), control: CGPoint(x: x0 + w / 2, y: 26))
                    c.stroke(p, with: .color(winter.wire), lineWidth: 1.6)
                }
                draw(c, size, group: nil)
            }
            Canvas { c, size in draw(c, size, group: 0) }.opacity(other ? 0.12 : 1)
            Canvas { c, size in draw(c, size, group: 1) }.opacity(other || still ? 1 : 0.12)
        }
        .frame(height: 40)
        .animation(still ? nil : .easeInOut(duration: 1.5).repeatForever(), value: other)
        .onAppear { other = !still }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private static func each(_ size: CGSize, _ body: (Double, Double) -> Void) {
        let n = max(1, (size.width / 84).rounded()), w = size.width / n
        for i in 0..<Int(n) { body(Double(i) * w, w) }
    }

    private func draw(_ c: GraphicsContext, _ size: CGSize, group: Int?) {
        var n = 0
        Self.each(size) { x0, w in
            for u in [0.18, 0.5, 0.82] {
                let x = x0 + w * u, y = 2 + 4 * 12 * u * (1 - u), colour = winter.bulbs[n % winter.bulbs.count]
                if group == nil || n % 2 == group {
                    if group != nil { for (r, a) in [(11.0, 0.22), (7, 0.35)] { c.fill(Path(ellipseIn: CGRect(x: x - r, y: y + 8 - r, width: r * 2, height: r * 2)), with: .color(colour.opacity(a))) } }
                    else { c.fill(Path(CGRect(x: x - 2, y: y - 1, width: 4, height: 5)), with: .color(winter.wire)) }
                    var bulb = Path()
                    bulb.move(to: CGPoint(x: x, y: y + 15))
                    bulb.addCurve(to: CGPoint(x: x, y: y + 3), control1: CGPoint(x: x - 6, y: y + 11), control2: CGPoint(x: x - 5, y: y + 4))
                    bulb.addCurve(to: CGPoint(x: x, y: y + 15), control1: CGPoint(x: x + 5, y: y + 4), control2: CGPoint(x: x + 6, y: y + 11))
                    c.fill(bulb, with: .color(colour.opacity(group == nil ? 0.6 : 1)))
                }
                n += 1
            }
        }
    }
}

/// Snow that has settled along the top of a poster.
struct SnowCap: Shape {
    let seed: Int
    func path(in r: CGRect) -> Path {
        var dice = Dice(seed), path = Path(), x = r.maxX
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.45))
        while x > r.minX {
            let w = min(x - r.minX, .random(in: 14...34, using: &dice)), drop = r.height * .random(in: 0.7...1.6, using: &dice)
            path.addQuadCurve(to: CGPoint(x: x - w, y: r.minY + r.height * 0.45), control: CGPoint(x: x - w / 2, y: r.minY + drop))
            x -= w
        }
        path.closeSubpath()
        return path
    }
}

struct SantaHat: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 64, y: size.height / 48)
            var p = Path()
            p.move(to: CGPoint(x: 10, y: 36))
            p.addCurve(to: CGPoint(x: 40, y: 6), control1: CGPoint(x: 12, y: 16), control2: CGPoint(x: 26, y: 4))
            p.addCurve(to: CGPoint(x: 57, y: 25), control1: CGPoint(x: 49, y: 7), control2: CGPoint(x: 55, y: 14))
            p.addCurve(to: CGPoint(x: 43, y: 20), control1: CGPoint(x: 52, y: 20), control2: CGPoint(x: 47, y: 19))
            p.addCurve(to: CGPoint(x: 50, y: 36), control1: CGPoint(x: 47, y: 25), control2: CGPoint(x: 49, y: 30))
            p.closeSubpath()
            c.fill(p, with: .color(theme.winter?.hat ?? .red))
            c.fill(Path(roundedRect: CGRect(x: 5, y: 32, width: 49, height: 12), cornerRadius: 6), with: .color(.white))
            c.fill(Path(ellipseIn: CGRect(x: 50.5, y: 20.5, width: 13, height: 13)), with: .color(.white))
        }.accessibilityHidden(true)
    }
}

/// A snowy clearing with a tree, a cabin and a snowman, at the end of Home.
struct Clearing: View {
    let winter: Winter
    var body: some View {
        Canvas { c, size in
            var dice = Dice(7)
            let w = Double(size.width), ground = Double(size.height), middle = w * 0.5
            func hill(_ y: Double, _ rise: Double, _ top: Color) {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addCurve(to: CGPoint(x: w, y: y), control1: CGPoint(x: w * 0.3, y: y - rise), control2: CGPoint(x: w * 0.6, y: y + rise * 0.7))
                p.addLine(to: CGPoint(x: w, y: ground)); p.addLine(to: CGPoint(x: 0, y: ground)); p.closeSubpath()
                c.fill(p, with: .linearGradient(Gradient(colors: [top, top.opacity(0)]), startPoint: CGPoint(x: 0, y: y - rise), endPoint: CGPoint(x: 0, y: ground)))
            }
            func wood(_ y: Double, _ gap: Double, _ low: Double, _ high: Double, _ fill: Color, _ snow: Color) {
                var x = -10.0
                while x < w + 20 {
                    let across = Double.random(in: -8...8, using: &dice), down = Double.random(in: 0...6, using: &dice), tall = Double.random(in: low...high, using: &dice)
                    pine(c, x + across, y + down, tall, fill, snow)
                    x += gap
                }
            }
            wood(150, 44, 56, 98, winter.farTree, winter.farSnow)
            hill(142, 24, winter.farHill)
            wood(182, 78, 66, 104, winter.tree, winter.snow)
            hill(176, 18, winter.hill)
            tree(c, middle - 112, 206)
            snowman(c, middle - 14, 208)
            cabin(c, middle + 104, 212)
        }
        .frame(height: 260)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func pine(_ c: GraphicsContext, _ x: Double, _ y: Double, _ h: Double, _ fill: Color, _ snow: Color) {
        c.fill(Path(CGRect(x: x - h * 0.03, y: y - h * 0.12, width: h * 0.06, height: h * 0.12)), with: .color(winter.trunk))
        for t in [2.0, 1, 0] {
            let top = y - h + t * h * 0.24, b = top + h * 0.42, w = h * (0.17 + t * 0.075)
            func tier(_ k: Double, _ sag: Double) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: x, y: top))
                p.addQuadCurve(to: CGPoint(x: x + w * k, y: top + (b - top) * k), control: CGPoint(x: x + w * 0.45 * k, y: b * k + top * (1 - k) - h * 0.1 * k))
                p.addQuadCurve(to: CGPoint(x: x - w * k, y: top + (b - top) * k), control: CGPoint(x: x, y: top + (b - top) * k + sag))
                p.addQuadCurve(to: CGPoint(x: x, y: top), control: CGPoint(x: x - w * 0.45 * k, y: b * k + top * (1 - k) - h * 0.1 * k))
                return p
            }
            c.fill(tier(1, h * 0.07), with: .color(fill))
            c.fill(tier(0.5, h * 0.09), with: .color(snow))
        }
    }

    private func tree(_ c: GraphicsContext, _ x: Double, _ y: Double) {
        pine(c, x, y, 146, winter.fir, winter.snow)
        c.fill(Star().path(in: CGRect(x: x - 11, y: y - 157, width: 22, height: 22)), with: .color(Color(hex: 0xffd76b)))
        for (i, p) in [(-11.0, -102.0), (8, -90), (-19, -70), (3, -63), (21, -67), (-26, -33), (-4, -28), (16, -35), (31, -28)].enumerated() {
            let colour = winter.bulbs[i % winter.bulbs.count]
            for (r, a) in [(8.0, 0.25), (4, 1)] { c.fill(Path(ellipseIn: CGRect(x: x + p.0 - r, y: y + p.1 - r, width: r * 2, height: r * 2)), with: .color(colour.opacity(a))) }
        }
    }

    private func snowman(_ c: GraphicsContext, _ x: Double, _ y: Double) {
        func circle(_ dx: Double, _ dy: Double, _ r: Double, _ colour: Color) { c.fill(Path(ellipseIn: CGRect(x: x + dx - r, y: y + dy - r, width: r * 2, height: r * 2)), with: .color(colour)) }
        circle(0, -15, 16, winter.snow); circle(0, -39, 11.5, winter.snow)
        var arms = Path()
        arms.move(to: CGPoint(x: x - 14, y: y - 21)); arms.addLine(to: CGPoint(x: x - 24, y: y - 31))
        arms.move(to: CGPoint(x: x + 14, y: y - 21)); arms.addLine(to: CGPoint(x: x + 24, y: y - 31))
        c.stroke(arms, with: .color(winter.trunk), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        c.fill(Path(roundedRect: CGRect(x: x - 10, y: y - 32, width: 20, height: 4.5), cornerRadius: 2), with: .color(winter.hat))
        c.fill(Path(CGRect(x: x + 3, y: y - 30, width: 5, height: 13)), with: .color(winter.hat))
        c.fill(Path(CGRect(x: x - 8, y: y - 58, width: 16, height: 10)), with: .color(winter.ink))
        c.fill(Path(CGRect(x: x - 12, y: y - 50, width: 24, height: 2.5)), with: .color(winter.ink))
        for p in [(-4.0, -41.0), (4, -41), (0, -18), (0, -11)] { circle(p.0, p.1, 1.5, winter.ink) }
        c.fill(Path { $0.move(to: CGPoint(x: x, y: y - 38.5)); $0.addLine(to: CGPoint(x: x + 8, y: y - 36)); $0.addLine(to: CGPoint(x: x, y: y - 34.5)); $0.closeSubpath() }, with: .color(Color(hex: 0xff9a3d)))
    }

    private func cabin(_ c: GraphicsContext, _ x: Double, _ y: Double) {
        func box(_ dx: Double, _ dy: Double, _ w: Double, _ h: Double, _ colour: Color) { c.fill(Path(CGRect(x: x + dx, y: y + dy, width: w, height: h)), with: .color(colour)) }
        func roof(_ half: Double, _ top: Double, _ low: Double, _ colour: Color) {
            c.fill(Path { $0.move(to: CGPoint(x: x, y: y + top)); $0.addLine(to: CGPoint(x: x + half, y: y + low)); $0.addLine(to: CGPoint(x: x - half, y: y + low)); $0.closeSubpath() }, with: .color(colour))
        }
        box(22, -80, 12, 26, winter.trunk); box(20, -84, 16, 7, winter.snow)
        roof(60, -86, -40, winter.snow)
        box(-42, -44, 84, 44, winter.cabin)
        roof(48, -72, -40, winter.cabin)
        for dx in [-32.0, 16] {
            c.fill(Path(ellipseIn: CGRect(x: x + dx - 9, y: y - 40, width: 34, height: 34)), with: .color(Color(hex: 0xffd27a).opacity(0.2)))
            box(dx, -31, 16, 16, Color(hex: 0xffd98a)); box(dx + 7.2, -31, 1.6, 16, winter.trunk); box(dx, -23.8, 16, 1.6, winter.trunk)
        }
        box(-8, -28, 16, 28, winter.trunk)
        c.stroke(Path(ellipseIn: CGRect(x: x - 5, y: y - 25, width: 10, height: 10)), with: .color(Color(hex: 0x3f9d63)), lineWidth: 2.5)
    }
}
