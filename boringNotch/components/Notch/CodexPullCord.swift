import AppKit
import SwiftUI

private struct CodexCordAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView {
        view.identifier = NSUserInterfaceItemIdentifier("codex-cord-anchor")
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

enum CodexFishStage: CaseIterable {
    case lively, drying, dead, skeleton

    var startsAfter: TimeInterval {
        switch self {
        case .lively: 0
        case .drying: 120
        case .dead: 600
        case .skeleton: 1200
        }
    }
    var title: String {
        switch self {
        case .lively: String(localized: "Lively")
        case .drying: String(localized: "Slowing down")
        case .dead: String(localized: "Waiting too long")
        case .skeleton: String(localized: "Skeleton")
        }
    }
    var isAlive: Bool { self == .lively || self == .drying }
    static func at(elapsed: TimeInterval) -> Self {
        guard elapsed.isFinite else { return .lively }
        return allCases.last { $0.startsAfter <= elapsed } ?? .lively
    }
}

struct CodexFishCatchCue {
    private(set) var consumedSince: Date?

    mutating func consume(_ since: Date?, animated: Bool, now: Date = .now) -> Bool {
        guard let since, since != consumedSince else { return false }
        consumedSince = since
        let age = now.timeIntervalSince(since)
        return animated && age >= 0 && age < CodexFishStage.drying.startsAfter
    }
}

struct CodexPullCordButton: View {
    var waiting: Bool
    var expanded = false
    var count: Int
    var isOpen: Bool
    var waitingSince: Date?
    var prepare: () -> Void = {}
    var action: (CGPoint) -> Void

    @State private var anchorView = NSView(frame: .zero)
    @ObservedObject private var motion = NotchMotionEnvironment.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var onScreen = false
    @State private var hovered = false
    @State private var breath: CGFloat = 0
    @State private var fishStage = CodexFishStage.lively
    @State private var fishFlapping = true
    @State private var tailSwing: CGFloat = 0
    @State private var catchCue = CodexFishCatchCue()
    @State private var catching = false
    @State private var catchLift: CGFloat = 0
    @State private var catchProgress: CGFloat = 1
    @State private var retainingFish = false
    @State private var fishReel: CGFloat = 0
    @State private var fishRise: CGFloat = 0

    private var visible: Bool { waiting && !expanded }
    private var canMove: Bool { onScreen && visible && !reduced && !motion.suspended }
    private var breathing: Bool { canMove && !isOpen && fishStage.isAlive }
    private var fishAgingSince: Date? {
        onScreen && visible && !motion.suspended ? waitingSince : nil
    }
    private var sway: CGFloat { !fishStage.isAlive ? 0 : breath }

    private var cordButton: some View {
        Button {
            action(Self.topAnchor(view: anchorView))
        } label: {
            CodexPullCordArtwork(stretch: sway + catchLift, isOpen: isOpen,
                                 hovered: hovered, count: count, glow: breathing ? breath / 2 : 0,
                                 fishStage: fishStage, fishFlapping: breathing && fishFlapping,
                                 tailSwing: tailSwing, catching: catching, catchProgress: catchProgress,
                                 retraction: fishReel, rise: fishRise)
                .frame(width: 64, height: isOpen ? 46 : 82, alignment: .top)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(retainingFish ? 1 : 0)
        .background(CodexCordAnchor(view: anchorView))
        .disabled(!visible || motion.suspended)
        .allowsHitTesting(visible && !motion.suspended)
        .accessibilityLabel("上鱼了，Codex 有 \(count) 个请求需要你处理")
        .accessibilityValue(fishStage.title + "，" + (isOpen ? "已展开" : "已收起"))
        .accessibilityHint(isOpen ? "轻拉收起交互卡片" : "轻拉展开交互卡片")
        .accessibilityHidden(!visible)
        .help(isOpen ? "轻拉收起交互卡片" : "轻拉展开交互卡片")
        .onHover {
            hovered = $0
            if $0 && visible && !isOpen { prepare() }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false; hovered = false; retainingFish = false; stopMotion() }
        .onChange(of: canMove) { _, value in if !value { stopMotion() } }
    }

    var body: some View {
        cordButton
        .frame(height: 82, alignment: .top)
        .task(id: [visible, reduced, motion.suspended]) {
            if visible {
                let reversing = retainingFish && !reduced && !motion.suspended
                retainingFish = true
                if reversing {
                    withAnimation(.easeOut(duration: 0.28)) { fishReel = 0; fishRise = 0 }
                } else {
                    var reset = Transaction(); reset.disablesAnimations = true
                    withTransaction(reset) { fishReel = 0; fishRise = 0 }
                }
                return
            }
            guard retainingFish else { return }
            guard !reduced && !motion.suspended else {
                retainingFish = false; fishReel = 1; fishRise = 36
                return
            }
            do {
                withAnimation(.easeInOut(duration: 0.36)) { fishReel = 1 }
                try await Task.sleep(for: .milliseconds(240))
                try Task.checkCancellation()
                withAnimation(.timingCurve(0.32, 0, 0.20, 1, duration: 0.42)) { fishRise = 36 }
                try await Task.sleep(for: .milliseconds(460))
                try Task.checkCancellation()
                retainingFish = false
            } catch { }
        }
        .task(id: fishAgingSince) {
            guard let since = fishAgingSince else { return }
            fishStage = .at(elapsed: Date.now.timeIntervalSince(since))
            do {
                for stage in CodexFishStage.allCases.dropFirst() {
                    let delay = since.addingTimeInterval(stage.startsAfter).timeIntervalSinceNow
                    if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                    try Task.checkCancellation()
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.8)) {
                        fishStage = .at(elapsed: Date.now.timeIntervalSince(since))
                    }
                }
            } catch { }
        }
        .task(id: canMove && !isOpen ? fishAgingSince : nil) {
            guard catchCue.consume(fishAgingSince, animated: canMove && !isOpen) else {
                resetCatch()
                return
            }
            var initial = Transaction(); initial.disablesAnimations = true
            withTransaction(initial) { catching = true; catchProgress = 0; catchLift = 7 }
            do {
                // Give the initial pose a display turn before the line pulls the fish upwards.
                try await Task.sleep(for: .milliseconds(80))
                try Task.checkCancellation()
                withAnimation(.linear(duration: 1.35)) { catchProgress = 1 }
                withAnimation(.spring(response: 0.45, dampingFraction: 0.76)) { catchLift = -4 }
                try await Task.sleep(for: .milliseconds(420))
                try Task.checkCancellation()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { catchLift = 1.5 }
                try await Task.sleep(for: .milliseconds(420))
                try Task.checkCancellation()
                withAnimation(.easeOut(duration: 0.45)) { catchLift = 0 }
                try await Task.sleep(for: .milliseconds(550))
                try Task.checkCancellation()
                catching = false
            } catch { }
        }
        .task(id: breathing) {
            guard breathing else {
                var reset = Transaction(); reset.disablesAnimations = true
                withTransaction(reset) { breath = 0; tailSwing = 0; fishFlapping = false }
                return
            }
            do {
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 1.8)) { breath = 2 }
                    fishFlapping = true
                    for target in [CGFloat(0.9), -1, 1, -0.8, 0.55, 0] {
                        withAnimation(.easeInOut(duration: 0.3)) { tailSwing = target }
                        try await Task.sleep(for: .milliseconds(300))
                        try Task.checkCancellation()
                    }
                    fishFlapping = false
                    withAnimation(.easeInOut(duration: 1.8)) { breath = 0 }
                    try await Task.sleep(for: .seconds(1.8))
                    try Task.checkCancellation()
                }
            } catch { }
        }
    }

    static func topAnchor(view: NSView) -> CGPoint {
        guard let window = view.window else { return NSEvent.mouseLocation }
        let bounds = window.convertToScreen(view.convert(view.bounds, to: nil))
        return CGPoint(x: bounds.midX, y: bounds.maxY)
    }

    private func stopMotion() {
        var reset = Transaction(); reset.disablesAnimations = true
        withTransaction(reset) { breath = 0; tailSwing = 0 }
        resetCatch()
    }

    private func resetCatch() {
        var reset = Transaction(); reset.disablesAnimations = true
        withTransaction(reset) { catching = false; catchLift = 0; catchProgress = 1 }
    }
}

// Separate artwork lets boundary checks include the fully stretched pull without starting an idle task.
struct CodexPullCordArtwork: View {
    private static let openLine: CGFloat = 9
    static let openFishTail = openLine + 30
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.displayScale) private var displayScale
    var stretch: CGFloat
    var isOpen: Bool
    var hovered = false
    var count: Int
    var glow: CGFloat = 0
    var fishStage: CodexFishStage = .lively
    var fishFlapping = true
    var tailSwing: CGFloat = 0
    var catching = false
    var catchProgress: CGFloat = 1
    var retraction: CGFloat = 0
    var rise: CGFloat = 0

    private let lightColor = Color(red: 0.59, green: 0.84, blue: 1)

    var body: some View {
        surface.offset(y: -rise).frame(width: 64, height: 82, alignment: .top).clipped()
            .animation(.easeOut(duration: 0.16), value: hovered)
            .animation(reduced ? nil : .spring(duration: 0.26, bounce: 0.08), value: isOpen)
    }

    private var surface: some View {
        let extendedLength = isOpen ? Self.openLine : 36 + min(10, max(-5, stretch))
        let length = extendedLength * (1 - min(1, max(0, retraction)))
        return ZStack(alignment: .top) {
            CodexFishLine(length: length)
                .fishStroke(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.82)],
                                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: (length + 3.5) / CodexFishLine.drawingHeight)), width: displayScale > 1 ? 1.2 : 1.5)
                .frame(width: 34, height: CodexFishLine.drawingHeight, alignment: .top)
            Circle().fill(Color(white: 0.95))
                .overlay { Circle().stroke(Color(white: 0.08).opacity(0.9), lineWidth: 0.6) }
                .frame(width: 3.2, height: 3.2).offset(y: 0.3)
            fish
                .brightness(hovered ? 0.07 : 0)
                .offset(y: length)
            if catching {
                CodexFishSplash(progress: catchProgress)
                    .frame(width: 64, height: 82)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if count > 1 {
                Text(count > 99 ? "99+" : "\(count)").font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(lightColor)
                    .padding(.horizontal, 4).frame(minWidth: 14, minHeight: 14)
                    .background(Color(white: 0.12), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5) }
                    .offset(x: 14, y: max(1, length - 16))
            }
        }
        .frame(width: 64, height: 82, alignment: .top)
    }

    private var fish: some View {
        let strength: CGFloat = fishStage == .lively ? 1 : fishStage == .drying ? 0.25 : 0
        let halo: CGFloat = (isOpen ? 0.24 : 0.06 + 0.40 * min(1, max(0, glow)))
            * (1 - min(1, max(0, retraction)))
        let silhouette = CodexLineFishShape(tailShift: fishFlapping ? tailSwing * strength * 2.4 : 0,
                                            skeleton: fishStage == .skeleton)
        let ink = Color(white: 0.96)
        let silver = Color(red: 0.74, green: 0.83, blue: 0.90)
        return ZStack(alignment: .topLeading) {
            silhouette.fishStroke(ink, width: fishStage == .skeleton ? 1.25 : 1, halo: halo)
            silhouette.fill(LinearGradient(colors: [silver, .white, Color(white: 0.87)],
                                           startPoint: .leading, endPoint: .trailing))
            if fishStage.isAlive {
                let blue = fishStage == .lively ? lightColor : silver
                Path { p in
                    p.move(to: CGPoint(x: 18, y: 3))
                    p.addCurve(to: CGPoint(x: 17, y: 22), control1: CGPoint(x: 7, y: 7), control2: CGPoint(x: 21, y: 16))
                    p.addLine(to: CGPoint(x: 10, y: 22))
                    p.addLine(to: CGPoint(x: 10, y: 3))
                    p.closeSubpath()
                    p.move(to: CGPoint(x: 9, y: 22))
                    p.addQuadCurve(to: CGPoint(x: 25, y: 22), control: CGPoint(x: 17, y: 27))
                    p.addLine(to: CGPoint(x: 25, y: 32))
                    p.addLine(to: CGPoint(x: 9, y: 32))
                    p.closeSubpath()
                }.fill(LinearGradient(colors: [blue, Color(red: 0.27, green: 0.61, blue: 0.91)],
                                      startPoint: .top, endPoint: .bottom))
                    .clipShape(silhouette).opacity(fishStage == .lively ? 1 : 0.46)
                Path { p in
                    p.move(to: CGPoint(x: 15.8, y: 12.2))
                    p.addQuadCurve(to: CGPoint(x: 12.8, y: 16.5), control: CGPoint(x: 12, y: 12))
                    p.addQuadCurve(to: CGPoint(x: 15.8, y: 12.2), control: CGPoint(x: 14, y: 16))
                }.fill(ink)
                Path { p in
                    p.move(to: CGPoint(x: 17.5, y: 13))
                    p.addQuadCurve(to: CGPoint(x: 21.4, y: 11.2), control: CGPoint(x: 20, y: 13.6))
                }.stroke(Color(red: 0.15, green: 0.26, blue: 0.36), style: StrokeStyle(lineWidth: 0.82, lineCap: .round))
            }
            if fishStage == .skeleton {
                Path { p in
                    p.move(to: CGPoint(x: 17, y: 9)); p.addLine(to: CGPoint(x: 17, y: 25))
                    for (y, width) in [(13.0, 5.0), (17, 4.3), (21, 3.3)] {
                        p.move(to: CGPoint(x: 17 - width, y: y))
                        p.addLine(to: CGPoint(x: 17 + width, y: y))
                    }
                }.fishStroke(ink, halo: halo)
            }
            fishEye.position(x: 18.5, y: fishStage == .skeleton ? 6.4 : 9)
        }.frame(width: 34, height: 32)
    }
    @ViewBuilder private var fishEye: some View {
        let ink = Color(white: 0.07)
        switch fishStage {
        case .dead:
            Path { p in
                p.move(to: .zero); p.addLine(to: CGPoint(x: 2.6, y: 2.6))
                p.move(to: CGPoint(x: 2.6, y: 0)); p.addLine(to: CGPoint(x: 0, y: 2.6))
            }
            .stroke(ink, style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
            .frame(width: 2.6, height: 2.6)
        case .skeleton:
            Circle().fill(ink).frame(width: 2.2, height: 2.2)
        case .drying:
            Capsule().fill(ink).frame(width: 2.7, height: 1.25).rotationEffect(.degrees(-12))
        case .lively:
            Circle().fill(ink).frame(width: 3.1, height: 3.1)
                .overlay { Circle().fill(.white).frame(width: 0.9, height: 0.9).offset(x: -0.45, y: -0.48) }
                .offset(x: hovered ? 0 : tailSwing * 0.38, y: hovered ? -0.55 : -0.1)
        }
    }

}

struct CodexFishLine: Shape {
    // Fix layout at maximum extension; the path and gradient still follow the animated length.
    static let drawingHeight: CGFloat = 36 + 10 + 3.5
    var length: CGFloat
    var animatableData: CGFloat {
        get { length }
        set { length = newValue }
    }
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: 1.5))
            p.addLine(to: CGPoint(x: rect.midX, y: length + 3.5))
        }
    }
}

// Six short ballistic droplets; this view exists only during the one-shot catch cue.
struct CodexFishSplash: View, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let t = min(1, max(0, progress))
        let fade = sin(.pi * t)
        Path { p in
            for side in [CGFloat(-1), 1] {
                for index in 0..<3 {
                    let n = CGFloat(index)
                    let x = 32 + side * (5 + (9 + n * 4) * t)
                    let y = 68 - (26 + n * 4) * t + 23 * t * t
                    p.move(to: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: x + side * (0.6 + n * 0.15), y: y + 2.5 - t))
                }
                p.move(to: CGPoint(x: 32 + side * (6 + 8 * t), y: 70))
                p.addQuadCurve(to: CGPoint(x: 32 + side * (11 + 10 * t), y: 70),
                               control: CGPoint(x: 32 + side * (9 + 9 * t), y: 71.5))
            }
        }
        .fishStroke(Color(red: 0.80, green: 0.92, blue: 1), width: 0.95)
        .opacity(fade * 0.95)
    }
}

private extension Shape {
    // A fixed dark keyline stays readable over light windows without sampling the desktop.
    func fishStroke<S: ShapeStyle>(_ ink: S, width: CGFloat = 1.5, halo: CGFloat? = nil) -> some View {
        stroke(Color(white: 0.08).opacity(0.9),
               style: StrokeStyle(lineWidth: width + 1.8, lineCap: .round, lineJoin: .round))
            .overlay {
                stroke(ink, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            .background {
                if let halo {
                    stroke(Color(red: 0.67, green: 0.86, blue: 1),
                           style: StrokeStyle(lineWidth: width + 3.4, lineCap: .round, lineJoin: .round))
                    .blur(radius: 1)
                    .opacity(halo)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}

// Animate only the lower contour so the line stays seated in the mouth throughout a tug.
struct CodexLineFishShape: Shape {
    var tailShift: CGFloat
    var skeleton: Bool
    var animatableData: CGFloat {
        get { tailShift }
        set { tailShift = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 15.8, y: 2.7))
        p.addQuadCurve(to: CGPoint(x: 18.2, y: 2.7), control: CGPoint(x: 17, y: 4.3))
        if skeleton {
            p.addQuadCurve(to: CGPoint(x: 21.7, y: 9), control: CGPoint(x: 22, y: 5))
            p.addLine(to: CGPoint(x: 12.3, y: 9))
            p.addQuadCurve(to: CGPoint(x: 15.8, y: 2.7), control: CGPoint(x: 12, y: 5))
            p.closeSubpath()
            p.move(to: CGPoint(x: 17, y: 25))
            p.addCurve(to: CGPoint(x: 13.4, y: 30), control1: CGPoint(x: 13, y: 25.5), control2: CGPoint(x: 12, y: 29.3))
            p.addQuadCurve(to: CGPoint(x: 17, y: 28), control: CGPoint(x: 15, y: 30.7))
            p.addQuadCurve(to: CGPoint(x: 20.6, y: 30), control: CGPoint(x: 19, y: 30.7))
            p.addCurve(to: CGPoint(x: 17, y: 25), control1: CGPoint(x: 22, y: 29.3), control2: CGPoint(x: 21, y: 25.5))
        } else {
            let dx = tailShift
            p.addCurve(to: CGPoint(x: 22.5, y: 12), control1: CGPoint(x: 21.4, y: 3.8), control2: CGPoint(x: 23, y: 8.5))
            p.addCurve(to: CGPoint(x: 18.4 + dx * 0.35, y: 23), control1: CGPoint(x: 22.2, y: 17), control2: CGPoint(x: 19 + dx * 0.45, y: 20))
            p.addCurve(to: CGPoint(x: 21 + dx, y: 30), control1: CGPoint(x: 19 + dx, y: 25), control2: CGPoint(x: 22 + dx, y: 26))
            p.addQuadCurve(to: CGPoint(x: 17 + dx, y: 27.6), control: CGPoint(x: 19 + dx, y: 29.5))
            p.addQuadCurve(to: CGPoint(x: 13 + dx, y: 30), control: CGPoint(x: 15 + dx, y: 29.5))
            p.addCurve(to: CGPoint(x: 15.6 + dx * 0.35, y: 23), control1: CGPoint(x: 12 + dx, y: 26), control2: CGPoint(x: 15 + dx, y: 25))
            p.addCurve(to: CGPoint(x: 11.5, y: 12), control1: CGPoint(x: 15 + dx * 0.45, y: 20), control2: CGPoint(x: 11.6, y: 17))
            p.addCurve(to: CGPoint(x: 15.8, y: 2.7), control1: CGPoint(x: 11.2, y: 8.5), control2: CGPoint(x: 12.6, y: 4))
        }
        p.closeSubpath()
        return p.applying(CGAffineTransform(scaleX: rect.width / 34, y: rect.height / 32)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}
