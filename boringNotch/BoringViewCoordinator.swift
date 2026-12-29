//
//  BoringViewCoordinator.swift
//  boringNotch
//
//  Created by Alexander on 2024-11-20.
//

import AppKit
import Combine
import Defaults
import SwiftUI

enum SneakContentType {
    case brightness
    case volume
    case backlight
    case music
    case mic
    case battery
    case download
}

struct sneakPeek {
    var show: Bool = false
    var type: SneakContentType = .music
    var value: CGFloat = 0
    var icon: String = ""
}

enum BrowserType {
    case chromium
    case safari
}

struct ExpandedItem {
    var show: Bool = false
    var type: SneakContentType = .battery
    var value: CGFloat = 0
    var browser: BrowserType = .chromium
}

@MainActor
class BoringViewCoordinator: ObservableObject {
    static let shared = BoringViewCoordinator()

    @Published var helloAnimationRunning: Bool = false
    @Published private(set) var immersiveFocusStartedAt: Date? = nil

    @AppStorage("firstLaunch") var firstLaunch: Bool = true
    @AppStorage("showWhatsNew") var showWhatsNew: Bool = true
    @AppStorage("musicLiveActivityEnabled") var musicLiveActivityEnabled: Bool = true
    @AppStorage("currentMicStatus") var currentMicStatus: Bool = true

    @AppStorage("alwaysShowTabs") var alwaysShowTabs: Bool = true {
        didSet {
            if !alwaysShowTabs {
                openLastTabByDefault = false
            }
        }
    }

    @AppStorage("openLastTabByDefault") var openLastTabByDefault: Bool = false {
        didSet {
            if openLastTabByDefault {
                alwaysShowTabs = true
            }
        }
    }
    
    @Default(.hudReplacement) var hudReplacement: Bool
    
    // Legacy storage for migration
    @AppStorage("preferred_screen_name") private var legacyPreferredScreenName: String?
    
    // New UUID-based storage
    @AppStorage("preferred_screen_uuid") var preferredScreenUUID: String? {
        didSet {
            if let uuid = preferredScreenUUID {
                selectedScreenUUID = uuid
            }
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    @Published var selectedScreenUUID: String = NSScreen.main?.displayUUID ?? ""

    @Published var optionKeyPressed: Bool = true
    private var accessibilityObserver: Any?
    private var hudReplacementCancellable: AnyCancellable?
    private var immersiveFocusCancellable: AnyCancellable?

    private init() {
        _ = FocusHistory.shared
        updateFocusSession(enabled: Defaults[.immersiveFocusEnabled])
        immersiveFocusCancellable = Defaults.publisher(.immersiveFocusEnabled)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                guard let self else { return }
                self.updateFocusSession(enabled: change.newValue)
                guard change.newValue else { return }
                self.hideMusicPreview()
            }
        // Perform migration from name-based to UUID-based storage
        if preferredScreenUUID == nil, let legacyName = legacyPreferredScreenName {
            // Try to find screen by name and migrate to UUID
            if let screen = NSScreen.screens.first(where: { $0.localizedName == legacyName }),
               let uuid = screen.displayUUID {
                preferredScreenUUID = uuid
                NSLog("✅ Migrated display preference from name '\(legacyName)' to UUID '\(uuid)'")
            } else {
                // Fallback to main screen if legacy screen not found
                preferredScreenUUID = NSScreen.main?.displayUUID
                NSLog("⚠️ Could not find display named '\(legacyName)', falling back to main screen")
            }
            // Clear legacy value after migration
            legacyPreferredScreenName = nil
        } else if preferredScreenUUID == nil {
            // No legacy value, use main screen
            preferredScreenUUID = NSScreen.main?.displayUUID
        }
        
        selectedScreenUUID = preferredScreenUUID ?? NSScreen.main?.displayUUID ?? ""
        // Observe changes to accessibility authorization and react accordingly
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.accessibilityAuthorizationChanged,
            object: nil,
            queue: .main
        ) { notification in
            let granted = notification.userInfo?["granted"] as? Bool == true
            Task { @MainActor in
                if granted && Defaults[.hudReplacement] {
                    await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                } else if !granted {
                    MediaKeyInterceptor.shared.stop()
                }
            }
        }
        // Defaults sends the current preference immediately, including at launch.
        hudReplacementCancellable = Defaults.publisher(.hudReplacement)
            .map(\.newValue).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { enabled in
                let client = XPCHelperClient.shared
                guard enabled else {
                    client.stopMonitoringAccessibilityAuthorization()
                    MediaKeyInterceptor.shared.stop()
                    return
                }
                Task { @MainActor in
                    let granted = await client.isAccessibilityAuthorized()
                    guard Defaults[.hudReplacement] else { return }
                    guard granted else { Defaults[.hudReplacement] = false; return }
                    client.startMonitoringAccessibilityAuthorization()
                    await MediaKeyInterceptor.shared.start()
                }
            }

        helloAnimationRunning = firstLaunch
    }

    private func updateFocusSession(enabled: Bool) {
        let stored = Defaults[.immersiveFocusStartedAt]
        let now = Date()
        if !enabled, let active = immersiveFocusStartedAt {
            FocusHistory.shared.record(from: active, to: now)
        }
        let start = ImmersiveFocus.sessionStart(enabled: enabled, stored: stored, now: now)
        if stored != start { Defaults[.immersiveFocusStartedAt] = start }
        if immersiveFocusStartedAt != start { immersiveFocusStartedAt = start }
    }

    func toggleSneakPeek(
        status: Bool, type: SneakContentType, duration: TimeInterval = 1.5, value: CGFloat = 0,
        icon: String = ""
    ) {
        if type == .music {
            guard !status || (!Defaults[.immersiveFocusEnabled] && !systemPreviewVisible) else { return }
            guard status || sneakPeek.type == .music else { return }
        } else {
            guard Defaults[.hudReplacement] else { return }
        }
        if status && expandingView.show && expandingView.type == .music { expandingView.show = false }
        sneakPeekDuration = duration
        withAnimation(NotchMotionEnvironment.transientAnimation) {
            sneakPeek = .init(show: status, type: type, value: value, icon: icon)
        }

        if type == .mic {
            currentMicStatus = value == 1
        }
    }

    private var systemPreviewVisible: Bool {
        (sneakPeek.show && sneakPeek.type != .music) || (expandingView.show && expandingView.type != .music)
    }

    func hideMusicPreview() {
        withAnimation(NotchMotionEnvironment.transientAnimation) {
            if sneakPeek.show && sneakPeek.type == .music { sneakPeek.show = false }
            if expandingView.show && expandingView.type == .music { expandingView.show = false }
        }
    }

    private var sneakPeekDuration: TimeInterval = 1.5
    private var sneakPeekTask: Task<Void, Never>?

    // Helper function to manage sneakPeek timer using Swift Concurrency
    private func scheduleSneakPeekHide(after duration: TimeInterval) {
        sneakPeekTask?.cancel()

        sneakPeekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self = self, !Task.isCancelled else { return }
            withAnimation(NotchMotionEnvironment.transientAnimation) {
                // Keep the outgoing HUD intact throughout its removal transition.
                self.sneakPeek.show = false
            }
            self.sneakPeekDuration = 1.5
        }
    }

    @Published var sneakPeek: sneakPeek = .init() {
        didSet {
            if sneakPeek.show {
                scheduleSneakPeekHide(after: sneakPeekDuration)
            } else {
                sneakPeekTask?.cancel()
            }
        }
    }

    func toggleExpandingView(
        status: Bool,
        type: SneakContentType,
        value: CGFloat = 0,
        browser: BrowserType = .chromium
    ) {
        if type == .music {
            guard !status || (!Defaults[.immersiveFocusEnabled] && !systemPreviewVisible) else { return }
            guard status || expandingView.type == .music else { return }
        }
        if status && sneakPeek.show && sneakPeek.type == .music { sneakPeek.show = false }
        withAnimation(NotchMotionEnvironment.transientAnimation) {
            expandingView = .init(show: status, type: type, value: value, browser: browser)
        }
    }

    private var expandingViewTask: Task<Void, Never>?

    @Published var expandingView: ExpandedItem = .init() {
        didSet {
            if expandingView.show {
                expandingViewTask?.cancel()
                let duration: TimeInterval = (expandingView.type == .download ? 2 : 3)
                let currentType = expandingView.type
                expandingViewTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(duration))
                    guard let self = self, !Task.isCancelled else { return }
                    self.toggleExpandingView(status: false, type: currentType)
                }
            } else {
                expandingViewTask?.cancel()
            }
        }
    }
}
