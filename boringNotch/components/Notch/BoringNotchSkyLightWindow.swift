//
//  BoringNotchSkyLightWindow.swift
//  boringNotch
//
//  Created by Alexander on 2025-10-20.
//

import Cocoa
import SkyLightWindow
import Defaults
import Combine

extension SkyLightOperator {
    func undelegateWindow(_ window: NSWindow) {
        typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32
        
        guard let handler = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW) else { return }
        defer { dlclose(handler) }
        guard let SLSRemoveWindowsFromSpaces = unsafeBitCast(
            dlsym(handler, "SLSRemoveWindowsFromSpaces"),
            to: F_SLSRemoveWindowsFromSpaces?.self
        ) else {
            return
        }
        
        // Remove the window from the SkyLight space
        _ = SLSRemoveWindowsFromSpaces(
            connection,
            [window.windowNumber] as CFArray,
            [space] as CFArray
        )
    }
}

class BoringNotchSkyLightWindow: NSPanel {
    private var isSkyLightEnabled: Bool = false
    private var refreshTask: Task<Void, Never>?
    
    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )
        
        configureWindow()
        setupObservers()
    }
    
    private func configureWindow() {
        isFloatingPanel = true
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        level = .mainMenu + 3
        hasShadow = false
        isReleasedWhenClosed = false
        
        // Force dark appearance regardless of system setting
        appearance = NSAppearance(named: .darkAqua)
        
        collectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle,
        ]
        
        // Apply initial sharing type setting
        updateSharingType()
    }
    
    private func setupObservers() {
        Defaults.publisher(.immersiveFocusEnabled, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                self?.requestTransitionFrames(duration: ImmersiveFocus.transitionDuration(
                    enabled: change.newValue, reducedMotion: false))
            }
            .store(in: &observers)

        Defaults.publisher(.hideFromScreenRecording)
            .sink { [weak self] _ in
                self?.updateSharingType()
            }
            .store(in: &observers)
    }

    func followTransitions(of model: BoringViewModel) {
        model.$notchState.dropFirst().sink { [weak self] state in
            self?.requestTransitionFrames(duration: NotchMotionEnvironment.expansionDuration(opening: state == .open))
        }.store(in: &observers)
    }

    private func requestTransitionFrames(duration: TimeInterval) {
        refreshTask?.cancel()
        let motion = NotchMotionEnvironment.shared
        guard isVisible, let screen, !motion.suspended, !motion.screenLocked,
              let rate = NotchMotionEnvironment.expansionFrameRate(
                maximum: screen.maximumFramesPerSecond,
                variable: screen.minimumRefreshInterval < screen.maximumRefreshInterval,
                constrained: motion.lowPower || motion.energySavingActive || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
              ) else { return }
        let link = displayLink(target: self, selector: #selector(displayTransitionFrame(_:)))
        link.preferredFrameRateRange = rate
        link.add(to: .main, forMode: .common)
        // An occluded window can stop receiving ticks. End the request independently of the callback.
        refreshTask = Task { @MainActor in
            defer { link.invalidate() }
            try? await Task.sleep(for: .seconds(duration))
        }
    }

    @objc private func displayTransitionFrame(_ link: CADisplayLink) {
        guard isVisible else { link.invalidate(); return }
        if viewsNeedDisplay { displayIfNeeded() }
    }
    
    private func updateSharingType() {
        if Defaults[.hideFromScreenRecording] {
            sharingType = .none
        } else {
            sharingType = .readWrite
        }
    }
    
    func enableSkyLight() {
        if !isSkyLightEnabled {
            SkyLightOperator.shared.delegateWindow(self)
            isSkyLightEnabled = true
        }
    }
    
    func disableSkyLight() {
        if isSkyLightEnabled {
            SkyLightOperator.shared.undelegateWindow(self)
            isSkyLightEnabled = false
        }
    }
    
    private var observers: Set<AnyCancellable> = []
    
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
