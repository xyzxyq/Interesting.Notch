//
//  BoringViewModel.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import AVFoundation
import Combine
import Defaults
import SwiftUI

@MainActor
final class BoringViewModel: NSObject, ObservableObject {
    private let coordinator = BoringViewCoordinator.shared
    private var closeTask: Task<Void, Never>?

    let animationLibrary: BoringAnimations = .init()
    let animation: Animation?

    @Published var currentView: NotchViews = .home {
        didSet {
            if currentView != .home { dismissCamera() }
        }
    }
    @Published var contentType: ContentType = .normal
    @Published private(set) var notchState: NotchState = .closed
    @Published private(set) var activationSequence = 0

    @Published var dragDetectorTargeting: Bool = false
    @Published var generalDropTargeting: Bool = false
    @Published var dropZoneTargeting: Bool = false
    @Published var anyDropZoneTargeting: Bool = false
    var cancellables: Set<AnyCancellable> = []
    
    @Published private(set) var hideOnClosed = false

    @Published var edgeAutoOpenActive: Bool = false
    @Published var isHoveringCalendar: Bool = false
    @Published var isBatteryPopoverActive: Bool = false

    @Published private(set) var screenUUID: String?
    @Published private var closedGeometry: (size: CGSize, housing: CGSize)
    var closedNotchSize: CGSize { closedGeometry.size }
    var cameraHousing: CGSize { closedGeometry.housing }
    var notchSize: CGSize { notchState == .open ? openNotchSize : closedNotchSize }
    
    var webcamManager: WebcamManager { .shared }
    @Published var isCameraExpanded: Bool = false
    @Published var isRequestingAuthorization: Bool = false
    
    deinit { closeTask?.cancel() }

    init(screenUUID: String? = nil) {
        animation = animationLibrary.animation
        self.screenUUID = screenUUID
        closedGeometry = getClosedNotchGeometry(screenUUID: screenUUID)
        super.init()

        Publishers.CombineLatest3($dropZoneTargeting, $dragDetectorTargeting, $generalDropTargeting)
            .map { shelf, drag, general in
                shelf || drag || general
            }
            .removeDuplicates()
            .sink { [weak self] in self?.anyDropZoneTargeting = $0 }
            .store(in: &cancellables)
        
        setupDetectorObserver()
    }
    
    func updateScreen(_ uuid: String?) {
        if screenUUID != uuid { screenUUID = uuid }
        let geometry = getClosedNotchGeometry(screenUUID: uuid)
        if closedGeometry != geometry { closedGeometry = geometry }
    }

    private func setupDetectorObserver() {
        Publishers.CombineLatest4(
            $screenUUID.removeDuplicates(),
            FullscreenMediaDetector.shared.$appsByScreen,
            Defaults.publisher(.hideNotchOption).map(\.newValue).removeDuplicates(),
            MusicManager.shared.$bundleIdentifier.removeDuplicates()
        )
        .map { uuid, screens, option, player in
            guard let uuid, let apps = screens[uuid] else { return false }
            return option == .always || (option == .nowPlayingOnly && player.map(apps.contains) == true)
        }
        .removeDuplicates()
        .receive(on: RunLoop.main)
        .sink { [weak self] hidden in
            guard let self, hideOnClosed != hidden else { return }
            withAnimation(NotchMotionEnvironment.transientAnimation) { self.hideOnClosed = hidden }
        }
        .store(in: &cancellables)
    }

    // Computed property for effective notch height
    var effectiveClosedNotchHeight: CGFloat {
        let noNotchAndFullscreen = hideOnClosed && cameraHousing.height <= 0
        return noNotchAndFullscreen ? 0 : closedNotchSize.height
    }

    var chinHeight: CGFloat {
        if !Defaults[.hideTitleBar] {
            return 0
        }

        guard let currentScreen = screenUUID.flatMap({ NSScreen.screen(withUUID: $0) }) else {
            return 0
        }

        if notchState == .open { return 0 }

        let menuBarHeight = currentScreen.frame.maxY - currentScreen.visibleFrame.maxY
        let currentHeight = effectiveClosedNotchHeight

        if currentHeight == 0 { return 0 }

        return max(0, menuBarHeight - currentHeight)
    }

    func dismissCamera() {
        if isRequestingAuthorization { isRequestingAuthorization = false }
        if isCameraExpanded { isCameraExpanded = false }
    }

    func toggleCameraPreview() {
        guard !isRequestingAuthorization else { return }
        if currentView != .home { currentView = .home }
        if isCameraExpanded {
            isCameraExpanded = false
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isCameraExpanded = true
        case .notDetermined:
            isRequestingAuthorization = true
            Task { @MainActor [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, isRequestingAuthorization else { return }
                isRequestingAuthorization = false
                if granted && notchState == .open && currentView == .home && Defaults[.showMirror] {
                    isCameraExpanded = true
                }
            }
        case .denied, .restricted:
            let alert = NSAlert()
            alert.messageText = String(localized: "Camera access required")
            alert.informativeText = String(localized: "Allow camera access in System Settings to use the mirror.")
            alert.addButton(withTitle: String(localized: "Open Settings"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
        @unknown default: break
        }
    }

    func isMouseHovering(position: NSPoint = NSEvent.mouseLocation) -> Bool {
        guard let screen = getScreenFrame(screenUUID) else { return false }
        return position.y <= screen.maxY && position.y >= screen.maxY - notchSize.height
            && abs(position.x - screen.midX) <= notchSize.width / 2
    }

    func cancelClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    func scheduleClose(after delay: Duration = .milliseconds(100)) {
        cancelClose()
        guard notchState == .open else { return }
        closeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, notchState == .open,
                  !isMouseHovering(), !isBatteryPopoverActive, !anyDropZoneTargeting else { return }
            close()
        }
    }

    func animateActivation() {
        activationSequence &+= 1
    }

    func open() {
        cancelClose()
        guard notchState == .closed else { return }
        if Defaults[.boringShelf] && Defaults[.openShelfByDefault] && !ShelfStateViewModel.shared.isEmpty {
            if currentView != .shelf { currentView = .shelf }
        } else if (!Defaults[.boringShelf] || !coordinator.openLastTabByDefault) && currentView != .home {
            currentView = .home
        }
        notchState = .open
        
        // Force music information update when notch is opened
        MusicManager.shared.forceUpdate()
    }

    func close() {
        cancelClose()
        guard notchState == .open, !SharingStateManager.shared.preventNotchClose else { return }
        notchState = .closed
        if isBatteryPopoverActive { isBatteryPopoverActive = false }
        if isHoveringCalendar { isHoveringCalendar = false }
        dismissCamera()
        coordinator.hideMusicPreview()
        if edgeAutoOpenActive { edgeAutoOpenActive = false }
    }

    func closeHello() {
        Task { @MainActor in
            withAnimation(animationLibrary.animation) {
                coordinator.helloAnimationRunning = false
                close()
            }
        }
    }
}
