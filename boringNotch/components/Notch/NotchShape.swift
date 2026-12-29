//
//  NotchShape.swift
//  boringNotch
//
// Created by Kai Azim on 2023-08-24.
// Original source: https://github.com/MrKai77/DynamicNotchKit
// Modified by Alexander on 2025-05-18.

import Combine
import Defaults
import SwiftUI

struct NotchShape: Shape {
    private var topCornerRadius: CGFloat
    private var bottomCornerRadius: CGFloat
    var rocket: CGFloat

    init(
        topCornerRadius: CGFloat? = nil,
        bottomCornerRadius: CGFloat? = nil,
        rocket: CGFloat = 0
    ) {
        self.topCornerRadius = topCornerRadius ?? 6
        self.bottomCornerRadius = bottomCornerRadius ?? 14
        self.rocket = rocket
    }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(topCornerRadius, bottomCornerRadius), rocket) }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            rocket = newValue.second
        }
    }

    static func rocketCoordinate(_ x: CGFloat, width: CGFloat, height: CGFloat) -> CGFloat {
        let head = height * 0.45, tail = height * 0.28
        return (x + head) * width / max(1, width + head + tail)
    }

    // Fold the nose and nozzle early so they don't grow with the expanding player.
    var hullProgress: CGFloat {
        let t = min(1, max(0, rocket))
        return t * t * t
    }

    func path(in rect: CGRect) -> Path {
        path(in: rect, clearing: .zero)
    }

    func path(in rect: CGRect, clearing housing: CGSize) -> Path {
        let w = rect.width, h = rect.height
        let r = topCornerRadius, b = bottomCornerRadius
        let t = hullProgress
        let head = h * 0.45, tail = h * 0.28
        func point(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGPoint {
            let insideX = Self.rocketCoordinate(rx, width: w, height: h)
            return CGPoint(x: rect.minX + x + (insideX - x) * t,
                           y: rect.minY + y + (ry - y) * t)
        }
        var path = Path()
        let shoulder = h * 0.12
        let lip = w + tail - h * 0.16
        // A custom short island still needs a continuous black silhouette around the camera.
        let depth = max(0, housing.height - h)
        let bottom = h + depth
        let left = point(r + b, h, shoulder + depth * 0.45, bottom)
        let right = point(w - r - b, h, lip - depth * 0.7, bottom)
        path.move(to: point(0, 0, shoulder, 0))
        path.addCurve(to: point(r, r, -head, h * 0.5),
                      control1: point(r * 2 / 3, 0, -head * 0.26, 0),
                      control2: point(r, r / 3, -head, h * 0.39))
        path.addLine(to: point(r, h - b, -head, h * 0.5))
        path.addCurve(to: left,
                      control1: point(r, h - b / 3, -head, h * 0.61),
                      control2: point(r + b / 3, h, -head * 0.26, bottom))
        path.addLine(to: right)
        path.addQuadCurve(to: point(w - r, h - b, w + tail, h * 0.88),
                          control: point(w - r, h, w + tail, bottom))
        path.addCurve(to: point(w - r, h - b, w + tail * 0.65, h * 0.7),
                      control1: point(w - r, h - b, w + tail, h * 0.82),
                      control2: point(w - r, h - b, w + tail * 0.65, h * 0.77))
        path.addLine(to: point(w - r, r, w + tail * 0.65, h * 0.3))
        path.addCurve(to: point(w - r, r, w + tail, h * 0.12),
                      control1: point(w - r, r, w + tail * 0.65, h * 0.23),
                      control2: point(w - r, r, w + tail, h * 0.18))
        path.addQuadCurve(to: point(w, 0, lip, 0),
                          control: point(w - r, 0, w + tail, 0))
        path.closeSubpath()
        return path
    }

}

#Preview {
    NotchShape(topCornerRadius: 6, bottomCornerRadius: 14)
        .frame(width: 200, height: 32)
        .padding(10)
}


// One shared observer set for decorative animation across all notch windows.
@MainActor final class NotchMotionEnvironment: NSObject, ObservableObject {
    static let shared = NotchMotionEnvironment()
    static var interactionAnimation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.28, dampingFraction: 0.9)
    }
    static func expansionDuration(opening: Bool, reduced: Bool = false) -> TimeInterval {
        reduced ? 0.18 : (opening ? 0.37 : 0.345)
    }
    static func expansionAnimation(opening: Bool, reduced: Bool) -> Animation {
        let duration = expansionDuration(opening: opening, reduced: reduced)
        return reduced ? .easeInOut(duration: duration)
            : .timingCurve(0.31, 0.10, 0.38, 1, duration: duration)
    }
    static func expansionFrameRate(maximum: Int, variable: Bool, constrained: Bool) -> CAFrameRateRange? {
        // Fixed-rate screens already deliver every refresh without an extra display link.
        guard variable, maximum > 60, !constrained else { return nil }
        return CAFrameRateRange(minimum: 60, maximum: Float(maximum), preferred: Float(maximum))
    }
    static var transientAnimation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.46, dampingFraction: 0.9)
    }
    static func decorativeFrameInterval(lowPower: Bool) -> Double {
        lowPower ? 1.0 / 10 : 1.0 / 20
    }
    static func lyricsFrameInterval(lowPower: Bool) -> Double {
        lowPower ? 1.0 / 15 : 1.0 / 35
    }
    nonisolated static func shouldSaveEnergy(enabled: Bool, onBattery: Bool, lowPower: Bool,
                                             thermalState: ProcessInfo.ThermalState) -> Bool {
        enabled && (onBattery || lowPower || thermalState == .serious || thermalState == .critical)
    }
    @Published private(set) var screenLocked = false
    @Published private(set) var suspended = false
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var energySavingActive = false
    private var onBattery = false
    private var batteryObserver: Int?
    private var preferenceObservation: AnyCancellable?

    private override init() {
        super.init()
        let batteryManager = BatteryActivityManager.shared
        updateBattery(batteryManager.initializeBatteryInfo())
        batteryObserver = batteryManager.addObserver { [weak self] info in self?.updateBattery(info) }
        preferenceObservation = Defaults.publisher(.smartEnergySaving)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateEnergySaving() }
        let center = NSWorkspace.shared.notificationCenter
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenDidLock), name: .init("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenDidUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(waking), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }
    @objc private func screenDidLock() { screenLocked = true }
    @objc private func screenDidUnlock() { screenLocked = false }
    @objc private func sleeping() { suspended = true }
    @objc private func waking() {
        suspended = false
        updateBattery(BatteryActivityManager.shared.initializeBatteryInfo())
        refreshPowerState()
    }
    @objc nonisolated private func powerChanged() {
        Task { @MainActor [weak self] in self?.refreshPowerState() }
    }
    private func refreshPowerState() {
        let value = ProcessInfo.processInfo.isLowPowerModeEnabled
        if lowPower != value { lowPower = value }
        updateEnergySaving()
    }
    private func updateBattery(_ info: BatteryInfo) {
        // Missing battery data on desktops must not be mistaken for battery power.
        onBattery = info.maxCapacity > 0 && !info.isPluggedIn
        updateEnergySaving()
    }
    private func updateEnergySaving() {
        let active = Self.shouldSaveEnergy(enabled: Defaults[.smartEnergySaving], onBattery: onBattery,
                                          lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                          thermalState: ProcessInfo.processInfo.thermalState)
        if energySavingActive != active { energySavingActive = active }
    }
}
