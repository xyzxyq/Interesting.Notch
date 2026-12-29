#!/usr/bin/env python3
"""Exercise production sizing, visibility, and open/close transitions on two virtual displays."""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1] / 'boringNotch'
sizing = (root/'sizing/matters.swift').read_text().replace('import Defaults\n', '')
model = (root/'models/BoringViewModel.swift').read_text().replace('import Defaults\n', '')
model = model[:model.index('    func toggleCameraPreview()')] + model[model.index('    func isMouseHovering('):]
enums = (root/'enums/generic.swift').read_text()
fixture = r'''
import SwiftUI
import Combine
enum NSEvent { static var mouseLocation = NSPoint.zero }
enum NSStatusBar { static let system = SelfValue(); struct SelfValue { let thickness: CGFloat = 24 } }
struct NSScreen {
    let id: String
    var frame: CGRect
    var visibleFrame: CGRect
    var safeAreaInsets: NSEdgeInsets
    var auxiliaryTopLeftArea: CGRect?
    var auxiliaryTopRightArea: CGRect?
    static var screens: [Self] = []
    static var main: Self? { screens.first }
    static func screen(withUUID uuid: String) -> Self? { screens.first { $0.id == uuid } }
}
struct Key<T> { var value: T }
extension Key where T == Bool {
    static var boringShelf = Self(value: true)
    static var openShelfByDefault = Self(value: false)
    static var hideTitleBar = Self(value: false)
}
extension Key where T == WindowHeightMode {
    static var notchHeightMode = Self(value: .matchRealNotchSize)
    static var nonNotchHeightMode = Self(value: .matchMenuBar)
}
extension Key where T == CGFloat {
    static var notchHeight = Self(value: 36)
    static var nonNotchHeight = Self(value: 29)
}
enum HideMode { case never, always, nowPlayingOnly }
enum Defaults {
    enum Setting { case hideNotchOption }
    struct Change { let newValue: HideMode }
    static let hide = CurrentValueSubject<Change, Never>(Change(newValue: .nowPlayingOnly))
    static func publisher(_ key: Setting) -> CurrentValueSubject<Change, Never> { hide }
    static subscript<T>(_ key: Key<T>) -> T { key.value }
}
final class BoringViewCoordinator {
    static let shared = BoringViewCoordinator()
    var helloAnimationRunning = false, openLastTabByDefault = false
    func hideMusicPreview() {}
}
struct BoringAnimations { var animation: Animation? = nil }
enum NotchMotionEnvironment { static var transientAnimation: Animation? { nil } }
struct WebcamManager { static let shared = WebcamManager() }
final class FullscreenMediaDetector {
    static let shared = FullscreenMediaDetector()
    @Published var appsByScreen: [String:Set<String>] = [:]
}
final class MusicManager {
    static let shared = MusicManager()
    @Published var bundleIdentifier: String?
    var refreshes = 0
    func forceUpdate() { refreshes += 1 }
}
final class SharingStateManager { static let shared = SharingStateManager(); var preventNotchClose = false }
final class ShelfStateViewModel { static let shared = ShelfStateViewModel(); var isEmpty = true }
''' + enums[enums.index('public enum ContentType'):enums.index('enum SettingsEnum')] + enums[enums.index('enum WindowHeightMode'):enums.index('enum SliderColorEnum')].replace(', Defaults.Serializable', '')
test = r'''
@main @MainActor struct NotchStateChecks {
    static func main() async throws {
        let laptop = CGRect(x: 0, y: 0, width: 1500, height: 950)
        let external = CGRect(x: 1500, y: 60, width: 1800, height: 1200)
        NSScreen.screens = [
            .init(id: "built-in", frame: laptop, visibleFrame: laptop.insetBy(dx: 0, dy: 38),
                safeAreaInsets: .init(top: 32, left: 0, bottom: 0, right: 0),
                auxiliaryTopLeftArea: CGRect(x: 0, y: 0, width: 650, height: 32),
                auxiliaryTopRightArea: CGRect(x: 850, y: 0, width: 650, height: 32)),
            .init(id: "external", frame: external, visibleFrame: external, safeAreaInsets: .init())]
        let a = BoringViewModel(screenUUID: "built-in"), b = BoringViewModel(screenUUID: "external")
        assert(a.notchSize == CGSize(width: 204, height: 32))
        assert(a.cameraHousing == CGSize(width: 200, height: 32) && b.cameraHousing == .zero)
        let switching = BoringViewModel(screenUUID: "built-in")
        switching.updateScreen("external")
        assert(switching.cameraHousing == .zero)
        switching.updateScreen("built-in")
        assert(switching.cameraHousing == a.cameraHousing)
        assert(b.notchSize == CGSize(width: 185, height: 24))
        a.open(); a.open(); a.updateScreen("built-in")
        assert(a.notchSize == openNotchSize && a.notchState == .open && MusicManager.shared.refreshes == 1)
        Key.notchHeightMode.value = .custom
        a.updateScreen("built-in")
        assert(a.notchSize == openNotchSize && a.closedNotchSize.height == 36)
        assert(a.cameraHousing == CGSize(width: 200, height: 32))
        Key.nonNotchHeightMode.value = .matchRealNotchSize
        b.updateScreen("external")
        assert(b.notchSize.height == 32)
        Key.nonNotchHeightMode.value = .custom
        b.updateScreen("external")
        assert(b.notchSize.height == 29)
        Key.nonNotchHeight.value = 0
        b.updateScreen("external")
        assert(b.notchSize.height == 0)
        a.isCameraExpanded = true
        a.isRequestingAuthorization = true
        a.currentView = .shelf
        assert(!a.isCameraExpanded && !a.isRequestingAuthorization)
        assert(b.currentView == .home)
        assert(a.isMouseHovering(position: NSPoint(x: laptop.midX, y: laptop.maxY)))
        assert(!a.isMouseHovering(position: NSPoint(x: laptop.midX, y: laptop.maxY + 1)))
        func settle() async throws { try await Task.sleep(for: .milliseconds(65)) }
        for _ in 0..<6 {
            a.scheduleClose(after: .milliseconds(10)); a.cancelClose()
        }
        try await settle()
        assert(a.notchState == .open)
        for i in 0..<4 {
            switch i {
            case 0: NSEvent.mouseLocation = NSPoint(x: 752, y: 943)
            case 1: a.isBatteryPopoverActive = true
            case 2: a.generalDropTargeting = true
            default: SharingStateManager.shared.preventNotchClose = true
            }
            a.scheduleClose(after: .milliseconds(10))
            try await settle()
            assert(a.notchState == .open)
            NSEvent.mouseLocation = .zero
            a.isBatteryPopoverActive = false
            a.generalDropTargeting = false
            SharingStateManager.shared.preventNotchClose = false
        }
        a.scheduleClose(after: .milliseconds(10))
        try await settle()
        assert(a.notchState == .closed && a.notchSize.height == 36)
        a.open(); a.scheduleClose(after: .milliseconds(10)); a.close(); a.open()
        try await settle()
        assert(a.notchState == .open && a.currentView == .home)
        FullscreenMediaDetector.shared.appsByScreen = ["built-in": ["music"], "external": ["video"]]
        MusicManager.shared.bundleIdentifier = "music"
        try await settle()
        assert(a.hideOnClosed && !b.hideOnClosed && a.notchSize == openNotchSize)
        MusicManager.shared.bundleIdentifier = "video"
        try await settle()
        assert(!a.hideOnClosed && b.hideOnClosed)
        MusicManager.shared.bundleIdentifier = nil
        try await settle()
        assert(!a.hideOnClosed && !b.hideOnClosed)
        Defaults.hide.send(.init(newValue: .always))
        try await settle()
        assert(a.hideOnClosed && b.hideOnClosed)
        a.updateScreen("external")
        FullscreenMediaDetector.shared.appsByScreen = ["built-in":["music"]]
        try await settle()
        assert(!a.hideOnClosed && !b.hideOnClosed && a.notchSize == openNotchSize)
        for mask in 0..<128 {
            func flag(_ bit: Int) -> Bool { mask & (1 << bit) != 0 }
            let header = NotchHeader.resolve(expanded: flag(0), systemHUD: flag(1), inlineHUD: flag(2), battery: flag(3))
            let expected: NotchHeader = flag(0) ? .expanded : flag(1) ? (flag(2) ? .hud : .playback) : flag(3) ? .battery : .playback
            assert(header == expected)
            let mode = NotchPlayback.resolve(hidden: flag(0), focus: flag(1), media: flag(2), lyrics: flag(3),
                                             inlineMusic: flag(4), rocket: flag(5), face: flag(6))
            let width = mode.width(notch: 200, gap: 210, side: 20, lyricsSlot: 80)
            if flag(0) { assert(mode == .empty && width == 180) }
            else if flag(1) { assert(mode == .focus && width == 250) }
            else if flag(2) && flag(3) { assert(mode == .lyrics && width == 370) }
            else if flag(2) && flag(4) { assert(mode == .inlineMusic && width == 436) }
            else if flag(2) { assert(mode == .music && width == 250) }
            else if flag(5) { assert(mode == .fuel && width == 250) }
            else if flag(6) { assert(mode == .face && width == 246) }
            else { assert(mode == .empty && width == 180) }
        }
        print("PASS: 128 mode combinations, real and virtual cutouts, display changes, fullscreen, deferred close, drag, share and reentry")
    }
}
'''
with tempfile.TemporaryDirectory() as folder:
    probe = Path(folder) / 'State.swift'
    probe.write_text(fixture + sizing + model + test)
    binary = Path(folder) / 'state'
    env = dict(os.environ)
    env.setdefault('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer')
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', root/'sizing/NotchPresentation.swift',
                    probe, '-o', binary], check=True, env=env)
    subprocess.run([binary], check=True)
