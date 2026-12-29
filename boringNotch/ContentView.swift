//
//  ContentView.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect

@MainActor
struct ContentView: View {
    @EnvironmentObject var vm: BoringViewModel

    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    // Prime hardware state without invalidating the notch for unused control values.
    private let brightnessManager = BrightnessManager.shared
    private let volumeManager = VolumeManager.shared
    @State private var hoverReturnDeadline: ContinuousClock.Instant?
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering: Bool = false

    @State private var gestureProgress: CGFloat = .zero

    private let codex = CodexActivity.shared
    @ObservedObject private var motion = NotchMotionEnvironment.shared
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var rocketProgress: CGFloat = 0
    @State private var flameActive = false
    @State private var flightEffort = -1
    @State private var confettiActive = false
    @State private var handledCompletion = 0

    @State private var haptics: Bool = false

    @Default(.compactLyricsOffset) var compactLyricsOffset
    @Default(.lyricColorStyle) var lyricColorStyle
    @Default(.lyricColor) var lyricColor
    @Default(.enableCompactLyrics) var enableCompactLyrics
    @Default(.immersiveFocusEnabled) private var immersiveFocusEnabled
    @Default(.hideFromScreenRecording) private var hideProjectionFromRecording
    @Default(.useMusicVisualizer) var useMusicVisualizer

    @Default(.showMirror) private var showMirror
    @Default(.boringShelf) private var shelfEnabled
    @Default(.extendHoverArea) private var extendHoverArea
    @Default(.sneakPeekStyles) private var sneakPeekStyle
    @Default(.inlineHUD) private var inlineHUD
    @Default(.showPowerStatusNotifications) private var showPowerStatusNotifications
    @Default(.showNotHumanFace) private var showNotHumanFace

    // Shared interactive spring for movement/resizing to avoid conflicting animations
    private var animationSpring: Animation { NotchMotionEnvironment.interactionAnimation }

    private let zeroHeightHoverPadding: CGFloat = 10

    private var topCornerRadius: CGFloat {
       ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.top
                : cornerRadiusInsets.closed.top
    }

    private var codexEffectsEnabled: Bool { codex.presentationEnabled && !immersiveFocusEnabled }

    private var rocketSurfaceAvailable: Bool {
        codexEffectsEnabled && transientHeader == .playback && !systemHUD && !vm.hideOnClosed
            && !motion.suspended && !motion.screenLocked && !coordinator.helloAnimationRunning
    }

    private var canProjectLyrics: Bool {
        ImmersiveFocus.eligible(enabled: true, music: musicManager.isMusicSource,
            playing: musicManager.isPlaying, externalPower: batteryModel.isPluggedIn,
            suspended: motion.suspended || motion.screenLocked, savingEnergy: motion.energySavingActive)
    }

    private var immersivePresented: Bool {
        immersiveFocusEnabled && canProjectLyrics && transientHeader == .playback
            && !systemHUD && !vm.hideOnClosed && !coordinator.helloAnimationRunning
    }

    private var rocketRequested: Bool { codex.rocketVisible && rocketSurfaceAvailable }
    private var rocketPresented: Bool { rocketSurfaceAvailable && (codex.rocketVisible || rocketProgress > 0) }

    private var currentNotchShape: NotchShape {
        NotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.bottom
                : immersivePresented ? 20 : cornerRadiusInsets.closed.bottom,
            rocket: rocketSurfaceAvailable ? rocketProgress : 0
        )
    }

    private var compactLyricsMode: Bool {
        musicManager.isMusicSource && enableCompactLyrics && !motion.energySavingActive && !immersiveFocusEnabled
    }

    private var rocketSideWidth: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    private var musicSideWidth: CGFloat {
        let original = rocketSideWidth
        return compactLyricsMode ? max(original, CompactLyricsLayout.slotWidth) : original
    }

    private var focusIconBreathing: Bool {
        !reducedMotion && !motion.suspended && !motion.screenLocked && !motion.energySavingActive
            && vm.notchState == .closed && !vm.hideOnClosed
    }

    private var playback: NotchPlayback {
        .resolve(hidden: vm.hideOnClosed, focus: immersiveFocusEnabled, media: musicPresented,
                 lyrics: compactLyricsMode,
                 inlineMusic: coordinator.expandingView.show && coordinator.expandingView.type == .music
                     && sneakPeekStyle == .inline && musicManager.isPlaying && musicManager.isMusicSource,
                 rocket: rocketPresented, face: showNotHumanFace && musicManager.isPlayerIdle && !musicManager.isPlaying)
    }

    private var playbackWidth: CGFloat {
        playback.width(notch: vm.closedNotchSize.width, gap: fuelGap, side: rocketSideWidth,
                       lyricsSlot: CompactLyricsLayout.slotWidth)
    }

    var body: some View {
        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            let scaleFactor = 1.0 + gestureProgress * 0.01
            return max(0.6, scaleFactor)
        }()
        
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                let hidden = vm.notchState == .closed && vm.effectiveClosedNotchHeight == 0
                let mainLayout = NotchLayout()
                    .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data],
                            delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
                    .overlayPreferenceValue(AlbumArtSlot.self) { slots in
                        // Interpolate one image between the two unscaled layout positions.
                        if let rect = slots[vm.notchState] {
                            AlbumArtView(expanded: vm.notchState == .open)
                                .geometryGroup()
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, vm.notchState == .open ? 0 : cornerRadiusInsets.closed.bottom)
                    .geometryGroup()
                    .clipShape(currentNotchShape)
                    .background {
                        currentNotchShape.fill(.black)
                            .shadow(color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                                ? .black.opacity(0.7) : .clear, radius: Defaults[.cornerRadiusScaling] ? 6 : 4)
                            .padding(MusicEdgeFrame.drawingPadding)
                            .background(alignment: .top) {
                                if !motion.energySavingActive && !immersiveFocusEnabled {
                                    // Removing the layer mid-morph leaves a wave at the expanded bounds.
                                    MusicEdgeEffect(shape: currentNotchShape, isVisible: vm.notchState == .open || !vm.hideOnClosed,
                                                    yieldsToRocket: vm.cameraHousing.width > 0)
                                }
                            }
                            // Composite the shell and wave together without rasterizing controls or text.
                            .drawingGroup()
                            .padding(-MusicEdgeFrame.drawingPadding)
                            // The wave texture intercepts clicks even in its transparent padding.
                            .allowsHitTesting(false)
                            .background(.black.opacity(0.01), in: currentNotchShape)
                            .overlay {
                                if codexEffectsEnabled {
                                    CodexRocketSurface(shape: currentNotchShape, effort: flightEffort,
                                                       housing: vm.cameraHousing, compactHeight: vm.effectiveClosedNotchHeight)
                                    CodexFlame(active: flameActive, effort: flightEffort, compactHeight: vm.effectiveClosedNotchHeight)
                                }
                            }
                    }
                    .overlay {
                        if codexEffectsEnabled && vm.cameraHousing.width == 0 {
                            CodexSpeedLines(shape: currentNotchShape, effort: flightEffort, active: flameActive)
                        }
                    }
                    .overlay {
                        if codexEffectsEnabled {
                            CodexConfetti(active: confettiActive)
                        }
                    }
                    .padding(.bottom, hidden ? zeroHeightHoverPadding : 0)
                    .background(alignment: .top) {
                        // A taller media preview must not push the menu-bar guard down over other apps.
                        let height = hidden ? zeroHeightHoverPadding : vm.chinHeight
                        if height > 0 {
                            Color.black.opacity(0.01).frame(height: height).offset(y: vm.effectiveClosedNotchHeight)
                        }
                    }
                
                mainLayout
                    .modifier(NotchActivationMotion(sequence: vm.activationSequence,
                        expanded: vm.notchState == .open, reduced: reducedMotion))
                    .contentShape(Rectangle().inset(by: extendHoverArea && vm.notchState == .closed ? -30 : 0))
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onChange(of: systemHUD) { _, visible in
                        if !visible && isHovering { scheduleHoverOpen() }
                    }
                    .onTapGesture {
                        doOpen()
                    }
                    .conditionalModifier(Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .down) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.closeGestureEnabled] && Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .up) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        if !isHovering { vm.scheduleClose() }
                    }
                    .onChange(of: vm.notchState) { _, state in
                        hoverTask?.cancel()
                        gestureProgress = .zero
                        if state == .closed {
                            // Only reverse a pointer exit. An explicit close under the pointer should stay closed.
                            let duration = NotchMotionEnvironment.expansionDuration(opening: false, reduced: reducedMotion)
                            hoverReturnDeadline = .now.advanced(by: .seconds(isHovering ? 0 : duration))
                            isHovering = false
                        }
                    }
                    .onChange(of: vm.isBatteryPopoverActive) { _, active in
                        if active { vm.cancelClose() }
                        else if !isHovering { vm.scheduleClose() }
                    }
                    .onChange(of: showMirror) { _, enabled in
                        if !enabled { vm.dismissCamera() }
                    }
                    .onChange(of: shelfEnabled) { _, enabled in
                        if !enabled && vm.currentView == .shelf { vm.currentView = .home }
                    }
                    .onDisappear {
                        hoverTask?.cancel()
                        vm.cancelClose()
                        vm.dismissCamera()
                    }
                    .sensoryFeedback(.alignment, trigger: haptics)
                    .contextMenu {
                        Button("Settings") {
                            DispatchQueue.main.async {
                                SettingsWindowController.shared.showWindow()
                            }
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        //                    Button("Edit") { // Doesnt work....
                        //                        let dn = DynamicNotch(content: EditPanelView())
                        //                        dn.toggle()
                        //                    }
                        //                    .keyboardShortcut("E", modifiers: .command)
                    }
                    .overlay(alignment: .bottom) {
                        if codexEffectsEnabled {
                            CodexPullCordButton(waiting: codex.waiting && !vm.hideOnClosed,
                                                expanded: vm.notchState == .open,
                                                count: codex.preview == nil ? codex.pending.count : codex.previewCount,
                                                isOpen: codex.cardPresented || codex.cardAnimating,
                                                waitingSince: codex.fishWaitingSince,
                                                prepare: codex.prepareRequests, action: codex.showRequests)
                                .offset(y: 82)
                        }
                    }
            }
        }
        .padding(.bottom, 8)
        .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
        // Animate the centering frame too. Otherwise the origin jumps to its final x before the width moves.
        .animation(NotchMotionEnvironment.expansionAnimation(opening: vm.notchState == .open,
                                                            reduced: reducedMotion), value: vm.notchState)
        .animation(focusModeAnimation, value: immersiveFocusEnabled)
        .animation(NotchMotionEnvironment.transientAnimation, value: transientHeader)
        .animation(NotchMotionEnvironment.transientAnimation, value: playback)
        .animation(NotchMotionEnvironment.transientAnimation, value: coordinator.sneakPeek.show)
        .compositingGroup()
        .scaleEffect(
            x: gestureScale,
            y: gestureScale,
            anchor: .top
        )
        .background {
            ImmersiveLyricsPanel(visible: immersivePresented,
                topInset: max(0, vm.effectiveClosedNotchHeight - 2),
                hideFromRecording: hideProjectionFromRecording,
                focusEnabled: immersiveFocusEnabled,
                allowsFocusTransition: !motion.suspended && !motion.screenLocked,
                content: ImmersiveLyricsView(segments: musicManager.compactSegments,
                    position: musicManager.elapsedTime, sampleDate: musicManager.timestampDate,
                    rate: musicManager.playbackRate, duration: musicManager.songDuration,
                    offset: compactLyricsOffset,
                    sourceWidth: max(1, playbackWidth + 2 * (cornerRadiusInsets.closed.bottom - cornerRadiusInsets.closed.top))))
        }
        .background(dragDetector)
        .preferredColorScheme(.dark)
        .environmentObject(vm)
        .onChange(of: canProjectLyrics, initial: true) { _, eligible in
            if eligible { _ = ImmersiveLyricsView.prepareShaders }
        }
        .onAppear { handledCompletion = codex.completionSequence }
        .onChange(of: codex.effort, initial: true) { _, level in
            // Keep the previous plume during shutdown instead of flashing the fallback size.
            if codex.running { flightEffort = level }
        }
        .task(id: "\(rocketRequested)-\(rocketSurfaceAvailable)-\(codex.completionSequence)-\(reducedMotion)-\(codexEffectsEnabled)-\(motion.energySavingActive)-\(codex.preview ?? "live")") {
            let completed = codex.completionSequence > handledCompletion
            flameActive = false
            confettiActive = false
            if motion.energySavingActive || !codexEffectsEnabled {
                handledCompletion = codex.completionSequence
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) { rocketProgress = 0 }
                return
            }
            // Disabled/preview/reduced-motion cues are deliberately skipped. A busy
            // surface merely defers the cue until it can emit, including task cancellation.
            if !codex.presentationEnabled || codex.preview != nil || reducedMotion {
                handledCompletion = codex.completionSequence
            }
            if rocketRequested {
                flightEffort = codex.effort
                withAnimation(.easeInOut(duration: reducedMotion ? 0.12 : 0.28)) { rocketProgress = 1 }
                // Ignite as the nozzle opens, while the compact layout finishes resizing.
                try? await Task.sleep(for: .milliseconds(reducedMotion ? 0 : 170))
                guard !Task.isCancelled else { return }
                flameActive = true
                return
            }

            guard completed && codex.preview == nil && rocketSurfaceAvailable && !reducedMotion else {
                withAnimation(.easeInOut(duration: 0.15)) { rocketProgress = 0 }
                return
            }
            if rocketProgress < 0.98 {
                withAnimation(.easeInOut(duration: 0.15)) { rocketProgress = 1 }
                try? await Task.sleep(for: .milliseconds(170))
                guard !Task.isCancelled else { return }
            }
            try? await Task.sleep(for: .milliseconds(Int(CodexCompletionCue.flameOutDuration * 1_000)))
            guard !Task.isCancelled else { return }
            handledCompletion = codex.completionSequence
            confettiActive = true
            CodexActivity.log.info("Completion ribbons started: sequence=\(self.handledCompletion, privacy: .public)")
            try? await Task.sleep(for: .milliseconds(Int(CodexCompletionCue.ribbonDuration * 1_000)))
            guard !Task.isCancelled else { return }
            confettiActive = false
            withAnimation(.easeInOut(duration: 0.5)) { rocketProgress = 0 }
        }
        .onChange(of: vm.anyDropZoneTargeting) { _, isTargeted in
            guard shelfEnabled else { return }
            if isTargeted {
                vm.cancelClose()
                if vm.notchState == .closed {
                    doOpen()
                    vm.currentView = .shelf
                }
            } else {
                vm.scheduleClose(after: .milliseconds(500))
            }
        }
    }

    private var systemHUD: Bool {
        coordinator.sneakPeek.show && coordinator.sneakPeek.type != .music && coordinator.sneakPeek.type != .battery
    }

    private var transientHeader: NotchHeader {
        .resolve(expanded: vm.notchState == .open, systemHUD: systemHUD, inlineHUD: inlineHUD,
                 battery: coordinator.expandingView.show && coordinator.expandingView.type == .battery
                     && showPowerStatusNotifications && !vm.hideOnClosed)
    }

    @ViewBuilder
    private func NotchLayout() -> some View {
        if coordinator.helloAnimationRunning {
            HelloAnimation(onFinish: vm.closeHello)
                .frame(width: vm.closedNotchSize.width, height: 80)
                .padding(.top, 40)
        } else {
            // Size the whole surface to the incoming state, including the expanded player.
            TransientHeaderLayout(active: transientHeader.rawValue) {
                if vm.notchState == .open || preparingHome {
                    expandedContent
                        .coordinateSpace(name: NotchState.open)
                        .scaleEffect(vm.notchState == .open ? 1 : foldedScale, anchor: .top)
                        .opacity(vm.notchState == .open ? 1 : 0)
                        .accessibilityHidden(vm.notchState != .open)
                        .layoutValue(key: TransientHeaderID.self, value: NotchHeader.expanded.rawValue)
                        .transition(expandedTransition)
                }
                switch transientHeader {
                case .expanded: EmptyView()
                case .battery:
                    batteryContent
                        .layoutValue(key: TransientHeaderID.self, value: NotchHeader.battery.rawValue)
                        .transition(playbackTransition)
                case .hud:
                    InlineHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value,
                              icon: $coordinator.sneakPeek.icon)
                        .fixedSize()
                        .layoutValue(key: TransientHeaderID.self, value: NotchHeader.hud.rawValue)
                        .transition(playbackTransition)
                case .playback:
                    VStack {
                        closedPlaybackContent
                        previewContent
                    }
                    .fixedSize()
                    .coordinateSpace(name: NotchState.closed)
                    .layoutValue(key: TransientHeaderID.self, value: NotchHeader.playback.rawValue)
                    .transition(playbackTransition)
                }
            }
        }
    }

    // Lay out the first empty player during the hover delay. Keep calendars, artwork and shelf work lazy.
    private var preparingHome: Bool {
        hoverReturnDeadline == nil && isHovering && !systemHUD && vm.currentView == .home && !musicManager.hasPlayerContent
            && Defaults[.openNotchOnHover] && Defaults[.minimumHoverDuration] >= 0.1 && !Defaults[.showCalendar]
    }

    private var foldedScale: CGFloat {
        reducedMotion ? 1 : min(1, vm.effectiveClosedNotchHeight / openNotchSize.height)
    }

    private var expandedTransition: AnyTransition {
        // A removed child keeps its leading edge inside the moving group. Center it at the final width.
        let width = playbackWidth + 2 * cornerRadiusInsets.closed.bottom
        let inset = (width - openNotchSize.width * foldedScale) / 2
        return .opacity
            .combined(with: .scale(scale: foldedScale, anchor: .topLeading))
            .combined(with: .offset(x: inset))
    }

    private var expandedContent: some View {
        VStack {
            BoringHeader()
                .frame(height: max(24, vm.effectiveClosedNotchHeight))
            ZStack(alignment: .top) {
                switch vm.currentView {
                case .home:
                    NotchHomeView().transition(.opacity)
                case .shelf:
                    ShelfView().transition(.opacity)
                }
            }
            .animation(.easeOut(duration: reducedMotion ? 0.12 : 0.2), value: vm.currentView)
            .frame(minWidth: 0, maxWidth: .infinity)
        }
        .padding(.horizontal, Defaults[.cornerRadiusScaling] ? cornerRadiusInsets.opened.top : cornerRadiusInsets.opened.bottom)
        .padding([.horizontal, .bottom], 12)
        .frame(width: openNotchSize.width, height: openNotchSize.height, alignment: .top)
        .opacity(1 - min(abs(gestureProgress) * 0.1, 0.3))
        .allowsHitTesting(vm.notchState == .open)
    }

    private var batteryContent: some View {
        HStack(spacing: 0) {
            Text(batteryModel.statusText)
                .font(.subheadline)
                .foregroundStyle(.white)
            Color.black.frame(width: vm.closedNotchSize.width + 10)
            BoringBatteryView(batteryWidth: 30, isCharging: batteryModel.isCharging,
                              isInLowPowerMode: batteryModel.isInLowPowerMode, isPluggedIn: batteryModel.isPluggedIn,
                              levelBattery: batteryModel.levelBattery, isForNotification: true)
                .frame(width: 76, alignment: .trailing)
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: vm.effectiveClosedNotchHeight)
    }

    @ViewBuilder
    private var previewContent: some View {
        if systemHUD && !inlineHUD {
            SystemEventIndicatorModifier(eventType: $coordinator.sneakPeek.type,
                                         value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon) { value in
                switch coordinator.sneakPeek.type {
                case .volume: VolumeManager.shared.setAbsolute(Float32(value))
                case .brightness: BrightnessManager.shared.setAbsolute(value: Float32(value))
                default: break
                }
            }
            .padding(.bottom, 10)
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .transition(playbackTransition)
        } else if coordinator.sneakPeek.show && coordinator.sneakPeek.type == .music && !immersiveFocusEnabled
                    && !vm.hideOnClosed && sneakPeekStyle == .standard && musicManager.isMusicSource && musicManager.isPlaying {
            HStack {
                Image(systemName: "music.note")
                GeometryReader { geo in
                    MarqueeText(.constant(musicManager.songTitle + " - " + musicManager.artistName),
                                textColor: Defaults[.playerColorTinting]
                                    ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6) : .gray,
                                minDuration: 1, frameWidth: geo.size.width)
                }
            }
            .foregroundStyle(.gray)
            .frame(width: playbackWidth, height: 16)
            .padding(.bottom, 10)
        }
    }

    private var musicPresented: Bool {
        ImmersiveFocus.presentsMedia(enabled: immersiveFocusEnabled, music: musicManager.isMusicSource,
                                     playing: musicManager.isPlaying, idle: musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
    }

    private var playbackTransition: AnyTransition {
        reducedMotion ? .opacity : .opacity
            .combined(with: .scale(scale: 0.94, anchor: .top))
            .combined(with: .offset(y: -6))
    }

    private var focusModeAnimation: Animation {
        .easeInOut(duration: ImmersiveFocus.transitionDuration(
            enabled: immersiveFocusEnabled, reducedMotion: reducedMotion))
    }

    private var closedPlaybackContent: some View {
        let mode = playback
        return ZStack {
            switch mode {
            case .focus:
                FocusIdleView(startedAt: coordinator.immersiveFocusStartedAt ?? Date(), sideWidth: rocketSideWidth,
                              gap: fuelGap, iconSize: rocketSideWidth, breathing: focusIconBreathing)
                    .transition(.opacity)
            case .lyrics, .music, .inlineMusic:
                MusicLiveActivity().transition(.opacity)
            case .face:
                BoringFaceAnimation().transition(.opacity)
            case .fuel:
                fuelSlot.frame(width: playbackWidth, alignment: .leading).transition(.opacity)
            case .empty:
                Color.clear
            }
        }
        .frame(width: playbackWidth, height: vm.effectiveClosedNotchHeight)
    }

    @ViewBuilder
    func BoringFaceAnimation() -> some View {
        HStack {
            HStack {
                Rectangle()
                    .fill(.clear)
                    .frame(
                        width: max(0, vm.effectiveClosedNotchHeight - 12),
                        height: max(0, vm.effectiveClosedNotchHeight - 12)
                    )
                Rectangle()
                    .fill(.black)
                    .frame(width: max(0, vm.closedNotchSize.width - 20))
                MinimalFaceFeatures()
            }
        }.frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    func MusicLiveActivity() -> some View {
        if compactLyricsMode {
            CompactLyricsView(
                segments: musicManager.compactSegments, revision: musicManager.lyricsRevision,
                position: musicManager.elapsedTime, sampleDate: musicManager.timestampDate,
                rate: musicManager.playbackRate, duration: musicManager.songDuration,
                isPlaying: musicManager.isPlaying,
                tint: Defaults[.coloredSpectrogram]
                    ? Color(nsColor: (musicManager.avgColor.blended(withFraction: 0.65, of: .white) ?? .white).withAlphaComponent(1)) : .white,
                albumArt: musicManager.albumArt, sideWidth: musicSideWidth,
                gap: fuelGap,
                height: max(0, vm.effectiveClosedNotchHeight - 12),
                lyricOffset: compactLyricsOffset,
                artwork: AlbumArtSlot.frame(in: .closed),
                lyricColorStyle: LyricColorStyle(rawValue: lyricColorStyle) ?? .automatic,
                lyricColor: lyricColor
            )
            .frame(height: vm.effectiveClosedNotchHeight)
        } else {
        HStack(spacing: NotchPlayback.musicSpacing) {
            AlbumArtSlot.frame(in: .closed)
                .frame(width: rocketSideWidth, height: rocketSideWidth)
                .frame(width: musicSideWidth, alignment: .trailing)

            Rectangle()
                .fill(.black)
                .overlay(
                    HStack(alignment: .top) {
                        if playback == .inlineMusic {
                            MarqueeText(.constant(musicManager.songTitle),
                                        textColor: Defaults[.coloredSpectrogram] ? Color(nsColor: musicManager.avgColor) : .gray,
                                        minDuration: 0.4, frameWidth: 100)
                            Spacer(minLength: vm.closedNotchSize.width)
                            Text(musicManager.artistName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(Defaults[.coloredSpectrogram] ? Color(nsColor: musicManager.avgColor) : .gray)
                        }
                    }
                )
                .frame(width: playback == .inlineMusic ? NotchPlayback.inlineTitleWidth
                    : max(0, vm.closedNotchSize.width - cornerRadiusInsets.closed.top))

            musicVisualizer
            .frame(
                width: max(
                    0,
                    musicSideWidth + gestureProgress / 2
                ),
                height: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                ),
                alignment: .center
            )
        }
        .frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
        }
    }

    private var fuelGap: CGFloat {
        max(0, vm.closedNotchSize.width - cornerRadiusInsets.closed.top) + 2 * NotchPlayback.musicSpacing
    }

    private var fuelSlot: some View {
        CodexFuelGauge(fuel: codex.fuel)
            .frame(width: rocketSideWidth, height: rocketSideWidth)
            .frame(width: rocketSideWidth, alignment: .trailing)
    }

    @ViewBuilder
    private var musicVisualizer: some View {
        if useMusicVisualizer {
            Rectangle()
                .fill(
                    Defaults[.coloredSpectrogram]
                        ? Color(nsColor: musicManager.avgColor).gradient
                        : Color.gray.gradient
                )
                .frame(width: 50, alignment: .center)
                .mask {
                    AudioSpectrumView(isPlaying: $musicManager.isPlaying)
                        .frame(width: 16, height: 12)
                }
        } else {
            LottieAnimationContainer()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    var dragDetector: some View {
        if shelfEnabled && vm.notchState == .closed {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
                    ShelfStateViewModel.shared.load(providers)
                    return true
                }
                .onDisappear { vm.dragDetectorTargeting = false }
        } else {
            EmptyView()
        }
    }

    private func doOpen() {
        hoverTask?.cancel()
        vm.open()
    }

    private func handleHover(_ hovering: Bool) {
        guard !coordinator.firstLaunch else { return }
        hoverTask?.cancel()
        isHovering = hovering
        guard hovering else {
            vm.scheduleClose()
            return
        }

        vm.cancelClose()
        guard vm.notchState == .closed else { return }
        if let hoverReturnDeadline, .now < hoverReturnDeadline, !systemHUD, Defaults[.openNotchOnHover] {
            vm.open()
            return
        }
        if Defaults[.enableHaptics] { haptics.toggle() }
        scheduleHoverOpen()
    }

    private func scheduleHoverOpen() {
        hoverTask?.cancel()
        guard vm.notchState == .closed, !systemHUD, Defaults[.openNotchOnHover] else { return }
        // Count layout time toward the dwell delay, even if the main actor is busy.
        let deadline = ContinuousClock.now.advanced(by: .seconds(Defaults[.minimumHoverDuration]))
        hoverTask = Task { @MainActor in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled, isHovering, vm.notchState == .closed,
                  !systemHUD, Defaults[.openNotchOnHover] else { return }
            vm.open()
        }
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .closed else { return }

        if phase == .ended || phase == .cancelled {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        // Track the finger directly; only settling uses a spring.
        gestureProgress = reducedMotion ? 0 : (translation / max(1, Defaults[.gestureSensitivity])) * 20

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .open && !vm.isHoveringCalendar else { return }

        if phase == .ended || phase == .cancelled {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }
        gestureProgress = reducedMotion ? 0 : (translation / max(1, Defaults[.gestureSensitivity])) * -20

        if translation > Defaults[.gestureSensitivity] {
            gestureProgress = .zero
            guard !SharingStateManager.shared.preventNotchClose else { return }
            vm.close()

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }
}

struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        return false
    }
}

#Preview {
    let vm = BoringViewModel()
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: windowSize.width, height: windowSize.height)
}

// Size to the incoming header while the outgoing one is still fading out.
// ZStack's union size would otherwise hold the old width until removal completes.
private struct TransientHeaderID: LayoutValueKey {
    static let defaultValue = 0
}

struct TransientHeaderLayout: Layout {
    var active: Int
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first { $0[TransientHeaderID.self] == active }?.sizeThatFits(proposal) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                          proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}
