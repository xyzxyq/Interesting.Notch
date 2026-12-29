import SwiftUI

enum CodexThrust {
    static let levels = ["low", "medium", "high", "xhigh", "max", "ultra", "persistent"]
    static let labels = ["轻度", "中度", "高", "极高", "最高", "Ultra", "持续模式"]
    static func length(_ level: Int) -> Double { [0.55, 0.7, 0.85, 1.05, 1.4, 2.05, 2.4][min(6, max(0, level))] }
    static func speed(_ level: Int) -> Double { [0.65, 0.8, 1, 1.25, 1.5, 1.7, 1.9][min(6, max(0, level))] }
    @MainActor static func frameInterval(lowPower: Bool) -> Double { NotchMotionEnvironment.decorativeFrameInterval(lowPower: lowPower) }
    // Retract the engine details before they can grow with the open player.
    static func engineScale(height: CGFloat, compactHeight: CGFloat) -> CGFloat {
        guard compactHeight > 0 else { return 0 }
        return min(1, max(0, 2 - height / compactHeight))
    }
    static func tint(_ level: Int) -> Color {
        switch level {
        case 6: return Color(red: 0.57, green: 0.32, blue: 1)
        case 5: return Color(red: 0.10, green: 0.49, blue: 1)
        default: return .orange
        }
    }
    static func highlight(_ level: Int) -> Color {
        switch level {
        case 6: return Color(red: 0.84, green: 0.72, blue: 1)
        case 5: return Color(red: 0.53, green: 0.82, blue: 1)
        default: return Color(red: 1, green: 0.82, blue: 0.43)
        }
    }
    static func wakePoint(_ progress: Double, lane: Int, side: Double, rect: CGRect) -> CGPoint {
        let p = min(1, max(0, progress))
        let x = p * (rect.width + 40)
        let spread = (rect.height / 2 + 5 + Double(lane) * 3) * sqrt(1 - exp(-x / 10))
            + p * Double(lane) * 1.5
        return CGPoint(x: rect.minX + x, y: rect.midY + side * spread)
    }
}

enum CodexCompletionCue {
    static let flameOutDuration = 0.25
    static let ribbonDuration = 1.5
    static let particleCount = 88

    struct Particle {
        let position: CGPoint
        let opacity: Double
        let rotation: Double
        let tumble: Double
    }

    // Stable seeds keep each piece on the same trajectory across frames.
    static func seed(_ index: Int, _ salt: Int) -> Double {
        let mixed: Int = index * 127 + salt * 311
        let value: Int = (mixed + index * salt * 73) % 997
        return Double(value) / 997.0
    }

    static func particle(_ index: Int, at elapsed: Double) -> Particle {
        let delay = seed(index, 1) * 0.24
        let age = max(0, elapsed - delay)
        let lifetime = ribbonDuration - delay - seed(index, 10) * 0.18
        let progress = min(1, age / lifetime)
        let resistance = 1.8 + seed(index, 11) * 2.3
        let drag = (1 - exp(-resistance * age)) / resistance
        let flutter = sin(age * 10 + seed(index, 2) * .pi * 2) * (1 - exp(-5 * age))
        let fade = min(1, age / 0.04) * pow(min(1, (1 - progress) / 0.3), 1.5)
        let ribbon = index < 7
        let vx = ribbon ? 170 + seed(index, 3) * 150 : 70 + seed(index, 3) * 265
        let vy = -18 + seed(index, 4) * 180
        return Particle(
            position: CGPoint(x: vx * drag + flutter * age * 4,
                              y: vy * drag + (15 + seed(index, 12) * 30) * age * age + flutter * age * 5),
            opacity: elapsed >= delay && elapsed < ribbonDuration ? fade : 0,
            rotation: seed(index, 5) * .pi * 2 + age * (ribbon ? 1.8 : 4 + seed(index, 6) * 10),
            tumble: cos(age * (7 + seed(index, 7) * 9) + seed(index, 8) * .pi))
    }

}

struct CodexFlame: View {
    var active: Bool
    var effort: Int = -1
    let compactHeight: CGFloat
    @ObservedObject private var motion = NotchMotionEnvironment.shared
    @State private var onScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var phase = MusicEdgePhase()
    private var speed: Double { effort < 0 ? 1 : CodexThrust.speed(effort) }
    private var paused: Bool { !onScreen || motion.suspended || !active || reduced }
    var body: some View {
        TimelineView(.animation(minimumInterval: CodexThrust.frameInterval(lowPower: motion.lowPower), paused: paused)) { timeline in
            Self.exhaust(effort: effort, compactHeight: compactHeight, time: reduced ? 0 : phase.value(at: timeline.date),
                         sparks: !reduced && !motion.lowPower)
        }
        .opacity(active ? 1 : 0)
        .animation(.easeOut(duration: reduced ? 0.15 : CodexCompletionCue.flameOutDuration), value: active)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false; phase.update(target: speed, paused: true, at: .now) }
        .onChange(of: paused, initial: true) { _, value in phase.update(target: speed, paused: value, at: .now) }
        .onChange(of: speed) { _, value in phase.update(target: value, paused: paused, at: .now) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func exhaust(effort: Int, compactHeight: CGFloat, time: Double, sparks: Bool) -> some View {
        // Only the nozzle and its wake need a drawing surface, not the entire notch.
        GeometryReader { geometry in
            Canvas { context, size in
                // Retract into the nozzle as the panel grows, even during a hover reversal.
                let h = min(size.height, compactHeight)
                guard h > 0 else { return }
                let thrust = CodexThrust.engineScale(height: size.height, compactHeight: compactHeight)
                guard thrust > 0 else { return }
                let pulse = sin(time * 4) * 0.057 + sin(time * 7) * 0.023
                let bodyWidth = geometry.size.width
                let nozzle = NotchShape.rocketCoordinate(bodyWidth + h * 0.182, width: bodyWidth, height: h) - bodyWidth + 48
                if thrust < 1 {
                    context.opacity *= thrust
                    context.translateBy(x: nozzle * (1 - thrust), y: (size.height - h * thrust) / 2)
                    context.scaleBy(x: thrust, y: thrust)
                }
                let reach = min(102, h * (effort < 0 ? 0.85 : CodexThrust.length(effort))) * (1 + pulse)
                let power = Double(max(0, effort)) / 6
                let radius = h * (0.21 + 0.065 * power)
                let rim = CodexThrust.tint(effort)
                let hot = CodexThrust.highlight(effort)
                context.translateBy(x: nozzle, y: h / 2)
                func plume(_ length: CGFloat, _ width: CGFloat, _ bend: CGFloat, _ colors: [Color]) {
                    let x = length * reach, y = width * radius
                    var flame = Path()
                    flame.move(to: CGPoint(x: 0, y: -y * 0.72))
                    flame.addCurve(to: CGPoint(x: x, y: bend),
                                   control1: CGPoint(x: x * 0.25, y: -y * 1.32),
                                   control2: CGPoint(x: x * 0.63, y: bend - y * 0.28))
                    flame.addCurve(to: CGPoint(x: 0, y: y * 0.72),
                                   control1: CGPoint(x: x * 0.63, y: bend + y * 0.28),
                                   control2: CGPoint(x: x * 0.25, y: y * 1.32))
                    flame.closeSubpath()
                    context.fill(flame, with: .linearGradient(Gradient(colors: colors),
                                 startPoint: .zero, endPoint: CGPoint(x: x, y: 0)))
                }
                // Reflect the same pulse in the metal lip without tinting the hull.
                let heat = 0.5 + pulse * 6
                let lip = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
                context.fill(lip, with: .radialGradient(Gradient(colors: [
                    .white.opacity(0.24 + power * (0.24 + 0.32 * heat)), .white.opacity(0)
                ]), center: .zero, startRadius: 0, endRadius: radius))
                let sway = sin(time * 3.2) * radius * 0.17
                plume(1, 1, sway, [hot, rim, rim.opacity(0.33)])
                plume(0.83, 0.74, -sway * 0.6, [.white, hot, rim.opacity(0.24)])
                plume(0.53 + heat * 0.13, 0.46, sway * 0.3, [.white, .white.opacity(0.92), hot.opacity(0.16)])
                guard effort >= 5, sparks else { return }
                // A travelling glint in the core and two short, alternating embers.
                for i in 0...2 {
                    let t = (time * 0.78 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    let x = (0.12 + 0.76 * t) * reach
                    let y = i == 0 ? 0 : (i == 1 ? -1.0 : 1.0) * radius * (0.87 + 0.18 * t)
                    let length = reach * (i == 0 ? 0.24 : 0.075)
                    let start = CGPoint(x: x - length * 0.5, y: y)
                    let end = CGPoint(x: x + length * 0.5, y: y * 1.04)
                    var streak = Path()
                    streak.move(to: start)
                    streak.addLine(to: end)
                    let ink = (i == 0 ? Color.white : hot).opacity(sin(.pi * t) * 0.85)
                    context.stroke(streak, with: .linearGradient(Gradient(colors: [ink.opacity(0), ink, ink.opacity(0)]),
                        startPoint: start, endPoint: end), style: StrokeStyle(lineWidth: i == 0 ? 1.75 : 1, lineCap: .round))
                }
            }
            .frame(width: 160)
            .offset(x: geometry.size.width - 48)
        }
    }
}

/// A one-shot completion cue emitted from the rocket nozzle after the flame fades.
struct CodexConfetti: View {
    var active: Bool
    @ObservedObject private var motion = NotchMotionEnvironment.shared
    @State private var onScreen = false
    @State private var startedAt = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TimelineView(.animation(minimumInterval: motion.lowPower ? 1.0 / 30 : 1.0 / 60,
                               paused: !onScreen || motion.suspended || !active || reduced)) { clock in
            Canvas { context, size in
                guard active, !reduced else { return }
                let elapsed = clock.date.timeIntervalSince(startedAt)
                CodexConfettiFrame.draw(in: &context, size: size, elapsed: elapsed)
            }
            .padding(.trailing, -192)
            .padding(.bottom, -200)
        }

        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .onChange(of: active, initial: true) { _, value in
            if value { startedAt = .now }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Shared drawing allows the production effect to be checked at exact timestamps.
enum CodexConfettiFrame {
    static let colors: [Color] = [
        Color(red: 1, green: 0.76, blue: 0.27),
        Color(red: 1, green: 0.38, blue: 0.53),
        Color(red: 0.65, green: 0.48, blue: 1),
        Color(red: 0.25, green: 0.78, blue: 1),
        Color(red: 0.35, green: 0.91, blue: 0.72),
        Color(red: 1, green: 0.9, blue: 0.65)
    ]

    static func draw(in context: inout GraphicsContext, size: CGSize, elapsed: Double) {
        let height = max(0, size.height - 200)
        let width = max(0, size.width - 192)
        let nozzle = NotchShape.rocketCoordinate(width + height * 0.182, width: width, height: height)
        // A warm, brief muzzle flash precedes the paper; no persistent glow.
        if elapsed > 0 && elapsed < 0.16 {
            let flash = sin(.pi * elapsed / 0.16)
            var light = context
            light.addFilter(.blur(radius: 4))
            light.fill(Path(ellipseIn: CGRect(x: nozzle - 3, y: height / 2 - 5, width: 16, height: 10)),
                       with: .color(colors[0].opacity(flash * 0.65)))
        }
        // Fine distant pieces first, long satin ribbons last.
        for index in (0..<CodexCompletionCue.particleCount).reversed() {
            let particle = CodexCompletionCue.particle(index, at: elapsed)
            guard particle.opacity > 0 else { continue }
            let seed = CodexCompletionCue.seed(index, 9)
            let color = colors[index % colors.count]
            let depth = 0.5 + CodexCompletionCue.seed(index, 13) * 0.7
            var piece = context
            piece.opacity = particle.opacity * (0.65 + depth * 0.28)
            piece.translateBy(x: nozzle + particle.position.x, y: height / 2 + particle.position.y)
            if index < 7 {
                // A narrow filled band has folds and a lit edge, rather than a noodle-like stroke.
                piece.rotate(by: .radians(sin(particle.rotation) * 0.65))
                let length = (28 + seed * 22) * min(1, max(0, elapsed) / 0.2)
                let thickness = 1.6 + seed * 1.2
                var band = Path()
                var edge = Path()
                func point(_ step: Int, _ side: Double) -> CGPoint {
                    let u = Double(step) / 24
                    let curl = sin(u * .pi * 2.6 - elapsed * 8 + seed * 6)
                    return CGPoint(x: (u - 0.5) * length,
                                   y: curl * (3 + u * 3) + side * thickness * (0.4 + 0.6 * abs(cos(u * .pi * 2 - elapsed * 6))))
                }
                for step in 0...24 {
                    let p = point(step, -1)
                    if step == 0 { band.move(to: p); edge.move(to: p) }
                    else { band.addLine(to: p); edge.addLine(to: p) }
                }
                for step in (0...24).reversed() { band.addLine(to: point(step, 1)) }
                band.closeSubpath()
                piece.fill(band, with: .linearGradient(
                    Gradient(stops: [.init(color: color.opacity(0.6), location: 0),
                                     .init(color: color, location: 0.35),
                                     .init(color: .white.opacity(0.9), location: 0.52),
                                     .init(color: color, location: 0.7),
                                     .init(color: color.opacity(0.7), location: 1)]),
                    startPoint: CGPoint(x: -length / 2, y: -4), endPoint: CGPoint(x: length / 2, y: 4)))
                piece.stroke(edge, with: .color(.white.opacity(0.45)), lineWidth: 0.45)
            } else if index.isMultiple(of: 6) {
                // Tiny foil glints provide contrast between larger pieces.
                let radius = (1.4 + seed * 1.4) * depth
                piece.opacity *= 0.55 + 0.45 * abs(particle.tumble)
                var star = Path()
                star.move(to: CGPoint(x: 0, y: -radius * 1.6))
                star.addQuadCurve(to: CGPoint(x: radius, y: 0), control: .zero)
                star.addQuadCurve(to: CGPoint(x: 0, y: radius * 1.6), control: .zero)
                star.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: .zero)
                star.addQuadCurve(to: CGPoint(x: 0, y: -radius * 1.6), control: .zero)
                piece.fill(star, with: .color(index.isMultiple(of: 12) ? colors[0] : .white))
            } else {
                piece.rotate(by: .radians(particle.rotation))
                piece.scaleBy(x: (0.16 + abs(particle.tumble) * 0.84) * depth, y: depth)
                let rect = CGRect(x: -2, y: -3, width: 3 + seed * 2.5, height: 4 + seed * 4)
                let paper = Path(roundedRect: rect, cornerRadius: 0.45)
                piece.fill(paper, with: .linearGradient(Gradient(colors: [color, color.opacity(0.65)]),
                    startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                piece.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.3)),
                           with: .color(.white.opacity(max(0, particle.tumble) * 0.45)))
            }
        }
    }
}

struct CodexRocketSurface: View, Animatable {
    var shape: NotchShape
    let effort: Int
    let housing: CGSize
    let compactHeight: CGFloat
    var animatableData: NotchShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let h = size.height - housing.height, w = size.width
            guard shape.hullProgress > 0, h > 0, w > 0 else { return }
            let outline = shape.path(in: CGRect(x: 0, y: 0, width: w, height: h), clearing: housing)
            if h < housing.height { context.fill(outline, with: .color(.black)) }
            let scale = CodexThrust.engineScale(height: h, compactHeight: compactHeight)
            guard scale > 0 else { return }
            context.opacity *= scale
            let span = min(compactHeight * 0.9, (w - housing.width) / 2 - 2)
            guard span > 0 else { return }
            // Taper both highlights before the physical camera interrupts the surface.
            let strength = min(1, max(0, Double(effort + 1) / 7))
            context.clip(to: outline)
            for x in [CGFloat.zero, w] {
                let center = CGPoint(x: x, y: h * (x == 0 ? 0.28 : 0.5))
                let metal = Gradient(colors: [.white.opacity(0.14 + 0.18 * strength), .white.opacity(0.08), .white.opacity(0)])
                context.fill(outline, with: .radialGradient(metal, center: center, startRadius: 0, endRadius: span))
                let edge = Gradient(colors: [.white.opacity(0.28 + 0.33 * strength), .white.opacity(0)])
                context.stroke(outline, with: .radialGradient(edge, center: center, startRadius: 1, endRadius: span),
                               lineWidth: 1.75)
            }
            guard effort >= 3, span > compactHeight * 0.5 else { return }
            for i in 0..<(effort >= 5 ? 2 : 1) {
                let x = w - compactHeight * (0.24 + 0.105 * Double(i))
                var seam = Path()
                for side in [-1.0, 1.0] {
                    seam.move(to: CGPoint(x: x, y: h / 2 + side * compactHeight * 0.38))
                    seam.addLine(to: CGPoint(x: x - compactHeight * 0.075, y: h / 2 + side * compactHeight * 0.23))
                }
                context.stroke(seam, with: .color(.white.opacity(strength * (i == 0 ? 0.48 : 0.25))),
                               style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            }
        }
        .padding(.bottom, -housing.height)
        .opacity(shape.hullProgress)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CodexSpeedLines: View, Animatable {
    var shape: NotchShape
    let effort: Int
    let active: Bool
    var animatableData: NotchShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }
    @ObservedObject private var motion = NotchMotionEnvironment.shared
    @State private var onScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var phase = MusicEdgePhase()
    private var speed: Double { CodexThrust.speed(effort) }
    private var paused: Bool {
        !onScreen || motion.suspended || !active || effort < 2 || reduced
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: CodexThrust.frameInterval(lowPower: motion.lowPower), paused: paused)) { clock in
            Canvas { context, size in
                let rect = CGRect(x: 0, y: 24, width: size.width - 48, height: size.height - 48)
                let time = phase.value(at: clock.date)
                guard active, effort >= 2, !reduced else { return }
                let outline = shape.path(in: rect)
                let boost = min(1, Double(effort - 2) / 3)
                context.opacity *= shape.hullProgress
                var mask = Path(CGRect(origin: .zero, size: size))
                mask.addPath(outline)
                context.clip(to: mask, style: FillStyle(eoFill: true))
                // No stroke or glow can appear in front of the physical nose.
                context.clip(to: Path(CGRect(x: rect.minX, y: 0, width: size.width - rect.minX, height: size.height)))
                let lanes = effort >= 5 ? 3 : 2
                for i in 0..<(lanes * 2) {
                    let lane = i % lanes
                    let side = (i / lanes) % 2 == 0 ? -1.0 : 1.0
                    let end = (time * 0.30 + Double(i) * 0.61803398875).truncatingRemainder(dividingBy: 1)
                    let start = max(0, end - (16 + boost * 12) / (rect.width + 40))
                    let fade = pow(sin(.pi * end), 2)
                    var line = Path()
                    for step in 0...12 {
                        let point = CodexThrust.wakePoint(start + (end - start) * Double(step) / 12, lane: lane, side: side, rect: rect)
                        if step == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    }
                    let tail = CodexThrust.wakePoint(start, lane: lane, side: side, rect: rect)
                    let head = CodexThrust.wakePoint(end, lane: lane, side: side, rect: rect)
                    let ink = GraphicsContext.Shading.linearGradient(Gradient(colors: [Color.black.opacity(0), Color.black.opacity(fade * (0.24 + boost * 0.18))]), startPoint: tail, endPoint: head)
                    context.stroke(line, with: ink, style: StrokeStyle(lineWidth: 0.75 + boost * 0.25, lineCap: .round))
                }
            }
        }
        .padding(EdgeInsets(top: -24, leading: 0, bottom: -24, trailing: -48))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false; phase.update(target: speed, paused: true, at: .now) }
        .onChange(of: paused, initial: true) { _, value in phase.update(target: speed, paused: value, at: .now) }
        .onChange(of: speed) { _, value in phase.update(target: value, paused: paused, at: .now) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Animate changes in quota without running a clock between updates.
struct CodexFuelGauge: View {
    let fuel: CodexFuel?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var tint: Color {
        guard let fuel else { return .gray }
        return fuel.remainingPercent < 10 ? Color(red: 1, green: 0.48, blue: 0.43)
            : fuel.remainingPercent < 20 ? Color(red: 1, green: 0.76, blue: 0.35)
            : Color(white: 0.85)
    }
    var body: some View {
        CodexFuelFrame(level: (fuel?.remainingPercent ?? 0) / 100, tint: tint, available: fuel != nil)
            .animation(reduced ? nil : .easeInOut(duration: 0.8), value: fuel?.remainingPercent)
            .help(fuel?.description ?? "Codex · 额度暂不可用")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(fuel?.description ?? "Codex · 额度暂不可用")
    }
}

private struct CodexFuelFrame: View, Animatable {
    var level: Double
    let tint: Color
    let available: Bool
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }
    var body: some View {
        Canvas { context, size in
            let box = CGRect(x: size.width * 0.16, y: 1,
                             width: size.width * 0.68, height: max(0, size.height - 2))
            let shell = Path(roundedRect: box, cornerRadius: 4)
            context.fill(shell, with: .color(Color(white: 0.12)))
            if available && level > 0 {
                let inset = box.insetBy(dx: 1.5, dy: 1.5)
                let surface = inset.maxY - inset.height * min(1, max(0, level))
                let liquid = Path(CGRect(x: inset.minX, y: surface, width: inset.width, height: inset.maxY - surface))
                var fill = context
                fill.clip(to: Path(roundedRect: inset, cornerRadius: 2.5))
                fill.fill(liquid, with: .color(tint.opacity(0.8)))
            }
            context.stroke(shell, with: .color(tint.opacity(available ? 0.85 : 0.5)), lineWidth: 1)
        }
        .overlay {
            Image(systemName: available ? "fuelpump.fill" : "fuelpump")
                .resizable().scaledToFit()
                .foregroundStyle(.white.opacity(0.95))
                .frame(width: 9, height: 9)
        }
    }
}
