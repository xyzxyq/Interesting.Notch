#!/usr/bin/env python3
"""Sample an isolated SwiftUI notch surface. A centered end frame alone misses the jump."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1] / 'boringNotch'
content = (root / 'ContentView.swift').read_text()
shape = (root / 'components/Notch/NotchShape.swift').read_text()
edge = (root / 'components/Notch/MusicEdgeEffect.swift').read_text()
padding = next(line for line in edge.splitlines() if 'static let drawingPadding:' in line)
start = content.index('.drawingGroup()', content.index('.padding(MusicEdgeFrame.drawingPadding)'))
surface = content[start:content.index('.overlay {', start)]
panel = (root / 'components/Notch/BoringNotchSkyLightWindow.swift').read_text()
home = (root / 'components/Notch/NotchHomeView.swift').read_text()
cover = home[home.index('struct AlbumArtSlot:'):home.index('struct AlbumArtView:')]
timing = panel[panel.index('    func followTransitions'):panel.index('    private func updateSharingType')]
# Exercise real display-link lifetime even on a fixed-rate test display.
timing = timing.replace('screen.maximumFramesPerSecond', 'max(120, screen.maximumFramesPerSecond)').replace(
    'screen.minimumRefreshInterval < screen.maximumRefreshInterval', 'true')
timing = timing.replace('NSWorkspace.shared.accessibilityDisplayShouldReduceMotion', 'false')
timing = timing.replace('link.add(to:', 'started += 1; link.add(to:').replace(
    'defer { link.invalidate() }', 'defer { link.invalidate(); ended += 1 }')
layout = content[content.index('private struct TransientHeaderID:'):]
fold = content[content.index('    private var foldedScale:'):content.index('    private var expandedContent:')]
assert '.geometryGroup()' in content and '.transition(expandedTransition)' in content
animation = content[content.index('        .frame(width: windowSize.width'):content.index('        .compositingGroup()')]
assert '.expansionAnimation(' in animation
hover = content[content.index('    private func handleHover'):content.index('    // MARK: - Gesture Handling')]
hover = hover.replace('private func', 'func').replace('Defaults[.openNotchOnHover]', 'enabled')
hover = hover.replace('Defaults[.enableHaptics]', 'true').replace('Defaults[.minimumHoverDuration]', '0.10')
shape = shape[:shape.index('#Preview')].replace('import Defaults\n', '') + shape[shape.index('@MainActor final class NotchMotionEnvironment'):shape.index('    @Published private(set) var screenLocked')] + '}\n'
source = r'''
enum State { case open, closed }
enum MusicEdgeFrame { PADDING }
typealias NotchState = State
@MainActor final class Model: ObservableObject {
    @Published var notchState = State.closed
    @Published var playing = false
    @Published var preparing = false
    let effectiveClosedNotchHeight: CGFloat = 30
    func open() { notchState = .open }
    func scheduleClose() {}
    func cancelClose() {}
}
@MainActor final class Hover {
    struct Owner { var firstLaunch = false }
    let coordinator = Owner(), vm = Model()
    var hoverReturnDeadline: ContinuousClock.Instant?
    var isHovering = false, systemHUD = false, enabled = true, haptics = false
    var hoverTask: Task<Void, Never>?
HOVER
}
typealias BoringViewModel = Model
extension NotchMotionEnvironment {
    var suspended: Bool { false }
    var screenLocked: Bool { false }
    var lowPower: Bool { false }
    var energySavingActive: Bool { false }
}
final class TestPanel: NSPanel {
    var observers: Set<AnyCancellable> = []
    var refreshTask: Task<Void, Never>?
    var started = 0, ended = 0
TIMING
}
struct Fixture: View {
    @ObservedObject var vm: Model
    let openNotchSize = CGSize(width: 580, height: 190)
    let cornerRadiusInsets = (closed: EdgeInsets(top: 6, leading: 0, bottom: 14, trailing: 0), opened: EdgeInsets())
    var playbackWidth: CGFloat { vm.playing ? 234 : 165 }
FOLD
    var windowSize = CGSize(width: 788, height: 292)
    var transientHeader: Int { vm.notchState == .open ? 3 : 0 }
    var playback: Bool { vm.playing }
    var reducedMotion = false
    var immersiveFocusEnabled = false
    var focusModeAnimation: Animation { .linear(duration: 0.12) }
    struct Coordinator { var sneakPeek = Preview() }
    struct Preview { var show = false }
    let coordinator = Coordinator()
    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                TransientHeaderLayout(active: transientHeader) {
                    if vm.notchState == .open || vm.preparing {
                        HStack(spacing: 0) {
                            Color.white.frame(width: 20)
                            Spacer()
                            Color.white.frame(width: 20)
                        }
                        .padding(.horizontal, 40)
                        .frame(width: openNotchSize.width, height: openNotchSize.height)
                        .scaleEffect(vm.notchState == .open ? 1 : foldedScale, anchor: .top)
                        .opacity(vm.notchState == .open ? 1 : 0)
                        .layoutValue(key: TransientHeaderID.self, value: 3)
                        .transition(expandedTransition)
                    }
                    if vm.notchState == .closed {
                        Color.clear.frame(width: playbackWidth, height: vm.effectiveClosedNotchHeight)
                            .layoutValue(key: TransientHeaderID.self, value: 0)
                    }
                }
                .padding(.horizontal, vm.notchState == .open ? 0 : cornerRadiusInsets.closed.bottom)
                .geometryGroup()
                .clipShape(NotchShape())
                .background {
                    let currentNotchShape = NotchShape()
                    currentNotchShape.fill(.black)
                        .padding(MusicEdgeFrame.drawingPadding)
                        SURFACE
                }
                .onTapGesture {}
            }
        }
        .padding(.bottom, 8)
FRAME
    }
}
@main @MainActor struct Check {
    static func checkMouseTarget(_ window: NSWindow) {
        // Ask WindowServer for the actual click target, without clicking a user's window.
        let marker = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        marker.isOpaque = false
        marker.backgroundColor = .clear
        marker.level = .init(rawValue: window.level.rawValue + 1)
        marker.orderFrontRegardless()
        defer { marker.orderOut(nil) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        func hitsIsland(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let point = CGPoint(x: window.frame.midX + x, y: window.frame.maxY - y)
            return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: marker.windowNumber) == window.windowNumber
        }
        precondition(hitsIsland(0, 15) && hitsIsland(75, 15), "An empty island must stay clickable")
        precondition(!hitsIsland(105, 15), "The side padding blocked the menu bar")
        for x in stride(from: -112, through: 112, by: 8) {
            for y in [31, 40, 53] {
                precondition(!hitsIsland(CGFloat(x), CGFloat(y)), "The wave padding blocked a tab")
            }
        }
    }

    static func checkAlbumArtSlot() {
        // Read each slot before the home player's transition shrinks it.
        for state in [State.open, .closed] {
            let view = AlbumArtSlot.frame(in: state)
                .frame(width: 20, height: 20)
                .frame(width: 80, height: 50, alignment: .bottomTrailing)
                .coordinateSpace(name: state)
                .scaleEffect(0.4, anchor: .topLeading)
                .overlayPreferenceValue(AlbumArtSlot.self) { slots in
                    if let rect = slots[state] {
                        Color.white.frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
            let image = NSBitmapImageRep(cgImage: ImageRenderer(content: view).cgImage!)
            precondition(image.colorAt(x: 70, y: 40)!.alphaComponent > 0.95, "Artwork inherited the player scale")
            precondition(image.colorAt(x: 28, y: 16)!.alphaComponent == 0, "Artwork painted twice")
        }
    }

    static func main() throws {
        _ = NSApplication.shared
        checkAlbumArtSlot()
        NSApp.setActivationPolicy(.accessory)
        let pointer = Hover()
        pointer.handleHover(true)
        precondition(pointer.vm.notchState == .closed)
        pointer.handleHover(false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
        precondition(pointer.vm.notchState == .closed, "Cancelled hover reopened the notch")
        pointer.hoverReturnDeadline = .now.advanced(by: .seconds(1))
        pointer.enabled = false
        pointer.handleHover(true)
        precondition(pointer.vm.notchState == .closed)
        pointer.enabled = true
        pointer.systemHUD = true
        pointer.handleHover(true)
        precondition(pointer.vm.notchState == .closed)
        pointer.systemHUD = false
        pointer.handleHover(true)
        precondition(pointer.vm.notchState == .open, "Returning mid-close must bypass the initial dwell")
        let vm = Model()
        let view = NSHostingView(rootView: Fixture(vm: vm))
        let rate = NotchMotionEnvironment.expansionFrameRate
        precondition(rate(75, false, false) == nil && rate(60, true, false) == nil)
        precondition(rate(120, true, true) == nil)
        precondition(rate(120, true, false)?.preferred == 120 && rate(144, true, false)?.maximum == 144)
        let window = TestPanel(contentRect: NSRect(x: 0, y: 0, width: 788, height: 292),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        window.level = .init(rawValue: -20)
        window.orderFrontRegardless()
        checkMouseTarget(window)
        window.ignoresMouseEvents = true
        window.alphaValue = 0.01
        window.followTransitions(of: vm)
        defer { window.orderOut(nil) }
        func measure() -> Int {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No surface") }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = rep.pixelsWide / 788
            let row = (0..<rep.pixelsWide).filter { rep.colorAt(x: $0, y: 8 * scale)!.alphaComponent > 0.9 }
            guard let first = row.first, let last = row.last else { fatalError("Empty frame") }
            precondition(abs(first + last + 1 - rep.pixelsWide) <= 2 * scale, "Notch jumped horizontally: \(first)...\(last)")
            precondition(first > 0 && last < rep.pixelsWide - 1)
            let markers = row.filter {
                rep.colorAt(x: $0, y: 12 * scale)!.usingColorSpace(.deviceRGB)!.greenComponent > 0.06
            }
            if row.count > 300 * scale {
                guard let left = markers.first, let right = markers.last else { fatalError("Missing controls") }
                precondition(abs(left + right + 1 - rep.pixelsWide) <= 3 * scale, "Controls drifted or clipped")
            }
            return row.count / scale
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        vm.preparing = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        precondition(abs(measure() - 181) <= 2 && window.started == 0, "Preloading changed the closed frame")
        vm.preparing = false
        for width in [181, 250] {
            vm.playing = width == 250
            for (i, item) in [(State.closed, width), (.open, 568), (.closed, width)].enumerated() {
                let (state, expected) = item
                vm.preparing = (width == 181 && i == 0)
                vm.notchState = state
                let stop = Date(timeIntervalSinceNow: 0.64)
                var moving = 0
                repeat {
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.012))
                    let w = measure()
                    if w > width+2 && w < 566 { moving += 1 }
                } while Date() < stop
                precondition(abs(measure() - expected) <= 2)
                if i != 0 {
                    precondition(moving >= 2, "No intermediate animation samples")
                }
            }
        }
        precondition(window.started > 0 && window.ended == window.started)
        vm.notchState = .open
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        vm.notchState = .closed
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(window.started == window.ended + 1, "Reversal left overlapping refresh requests")
        window.orderOut(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
        precondition(window.ended == window.started, "Hidden panel leaked a refresh request")
        print("PASS: click-through, centered transitions, adaptive refresh limits, reversal and cleanup")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    swift = Path(tmp) / 'Motion.swift'
    source = source.replace('SURFACE', surface).replace('PADDING', padding)
    swift.write_text(shape + layout + cover + source.replace('FRAME', animation).replace('FOLD', fold).replace('TIMING', timing).replace('HOVER', hover))
    binary = Path(tmp) / 'check'
    env = dict(os.environ)
    env.setdefault('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer')
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5', swift, '-o', binary], env=env, check=True)
    subprocess.run([binary], check=True)
