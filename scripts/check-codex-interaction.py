#!/usr/bin/env python3
"""Check the isolated production card lifecycle. Use --preview to show a local fish fixture."""
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
folder = root / 'build/components-20261029'
folder.mkdir(parents=True, exist_ok=True)
activity = (Path(sys.argv[sys.argv.index('--activity-source') + 1]) if '--activity-source' in sys.argv else root / 'boringNotch/managers/CodexActivity.swift').read_text()
activity = activity.replace('private(set) ', '').replace('private ', '').replace('UserDefaults.standard', 'testDefaults')
# The production lifecycle and views are retained; the fixture never polls or sends answers.
assert activity.count('guard enabled && !suspended else {') == 1
assert activity.count('let (data, response) = try await URLSession.shared.data(for: request)') == 1
activity = activity.replace('http://127.0.0.1:19427/', 'unsupported://fixture/')
activity = activity.replace('guard enabled && !suspended else {', 'guard false else {')
activity = activity.replace('URLSession.shared.data(for: request)', 'rejectedTestReply(request)')
slot = (root / 'boringNotch/components/Music/CompactLyricsView.swift').read_text().split('    static let slotWidth:', 1)[1].split('\n', 1)[0]
fixture = r'''
import Observation
import QuartzCore

let suite = "notch-interaction-check-" + UUID().uuidString
let testDefaults = UserDefaults(suiteName: suite)!
struct LayoutFixture {
    var compactLyricsMode = false
    var musicPresented = false
    var focusIdlePresented = false

    func width() -> CGFloat {
        NotchPlayback.resolve(hidden: false, focus: focusIdlePresented, media: musicPresented,
                              lyrics: compactLyricsMode, inlineMusic: false, rocket: true, face: false)
            .width(notch: 200, gap: 210, side: 20, lyricsSlot: CompactLyricsLayout.slotWidth)
    }
}
enum CompactLyricsLayout { static let slotWidth:SLOT }
final class KeyboardEditorProbe: NSTextView {
    var marked = false
    var received: [UInt16] = []
    override func hasMarkedText() -> Bool { marked }
    override func keyDown(with event: NSEvent) { received.append(event.keyCode) }
}
func rejectedTestReply(_ request: URLRequest) async throws -> (Data, URLResponse) {
    if request.value(forHTTPHeaderField: "X-Notch-Token") == "fixture-queue" {
        let data = Data(#"{"accepted":true,"queued":true}"#.utf8)
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    throw URLError(.unsupportedURL)
}
final class FlippedAnchorView: NSView { override var isFlipped: Bool { true } }
struct FishFixture: View {
    let activity: CodexActivity
    var body: some View {
        NotchShape().fill(.black).frame(width: 260, height: 32)
            .overlay(alignment: .bottom) {
                CodexPullCordButton(waiting: activity.waiting, count: activity.previewCount,
                    isOpen: activity.cardPresented || activity.cardAnimating,
                    waitingSince: activity.fishWaitingSince, prepare: activity.prepareRequests, action: activity.showRequests).offset(y: 82)
            }.frame(width: 420, height: 160, alignment: .top)
    }
}
@main @MainActor struct InteractionCheck {
    static func main() throws {
        _ = NSApplication.shared
        // Synthetic reopen events lack the user activation of a real reminder click.
        let visualPreview = CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--profile")
        NSApp.setActivationPolicy(visualPreview ? .accessory : .regular)
        NSApp.finishLaunching()
        assert(CodexQuestion.validAnswer(String(repeating: "答", count: 4000)))
        assert(!CodexQuestion.validAnswer("   "))
        assert(!CodexQuestion.validAnswer(String(repeating: "👨‍👩‍👧‍👦", count: 1000)), "Client must use the bridge's Unicode-scalar limit")
        testDefaults.set("NO", forKey: "codexRocketEnabled")
        assert(!CodexActivity().enabled, "Launch-only idle control must override defaults")
        testDefaults.removeObject(forKey: "codexRocketEnabled")
        let activity = CodexActivity()
        assert(activity.enabled, "Missing preference must preserve the enabled default")
        activity.motionObservation?.cancel(); activity.motionObservation = nil
        let sample = CodexTask(id: "11111111-1111-4111-8111-111111111111", title: "Fixture", state: "waiting", detail: nil)
        activity.tasks = [sample]
        activity.removeRequest(sample)
        assert(!activity.waiting)
        activity.reconcileRequests([])
        activity.tasks = []
        activity.tasks = [sample]
        assert(activity.waiting, "A second approval in the same task stayed hidden")
        activity.submitting.insert(sample.identity)
        activity.replyErrors[sample.identity] = "fixture"
        activity.reconcileRequests([])
        assert(activity.submitting.isEmpty && activity.replyErrors.isEmpty)
        var layout = LayoutFixture()
        let compact = layout.width()
        layout.compactLyricsMode = true
        assert(layout.width() == compact, "Old music metadata widened the Codex-only rocket")
        layout.musicPresented = true
        assert(layout.width() > compact, "Music needs its original lyric slots")
        layout.compactLyricsMode = false
        let musicWidth = layout.width()
        layout.musicPresented = false
        layout.focusIdlePresented = true
        assert(layout.width() == musicWidth, "Focus idle must use the same width as music playback")
        activity.preview = "waiting"
        activity.tasks = []
        let screen = NSScreen.main!.frame
        let anchor = CGPoint(x: screen.midX, y: screen.maxY - 42)
        func advance(_ seconds: Double) {
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end {
                if let event = NSApp.nextEvent(matching: .any, until: min(end, Date(timeIntervalSinceNow: 0.01)), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
                RunLoop.main.run(until: min(end, Date(timeIntervalSinceNow: 0.001)))
            }
        }
        func snapshot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["NOTCH_FIXTURE_SNAPSHOTS"],
                  let host = activity.window?.contentView,
                  let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
        }
        func reminderAnchor(_ panel: NSPanel) -> CGPoint {
            let identifier = "codex-cord-anchor"
            func find(_ view: NSView) -> NSView? {
                if view.identifier?.rawValue == identifier { return view }
                return view.subviews.lazy.compactMap { find($0) }.first
            }
            panel.contentView!.layoutSubtreeIfNeeded()
            guard let view = find(panel.contentView!) else { fatalError("Missing mounted reminder anchor") }
            return CodexPullCordButton.topAnchor(view: view)
        }
        if CommandLine.arguments.contains("--preview") {
            let fish = NSPanel(contentRect: CGRect(x: screen.midX - 210, y: screen.maxY - 170, width: 420, height: 160),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            fish.title = "Notch · 上鱼了"
            fish.isOpaque = false; fish.backgroundColor = .clear; fish.hasShadow = false
            fish.level = .mainMenu + 3; fish.isReleasedWhenClosed = false
            fish.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            fish.contentView = NSHostingView(rootView: FishFixture(activity: activity))
            fish.orderFront(nil)
            let attachedAnchor = reminderAnchor(fish)
            activity.showRequests(anchor: attachedAnchor)
            // Keep visual inspection stable across tool focus changes; normal tests retain production dismissal.
            (activity.window as? CodexRequestPanel)?.onCancel = nil
            let geometry: [String: Double] = ["reminderAnchor": attachedAnchor.y,
                "cardTop": activity.window!.frame.maxY - CodexRequests.panelInset]
            try! JSONSerialization.data(withJSONObject: geometry).write(to: URL(fileURLWithPath: "/tmp/notch-attachment-geometry.json"))
            if CommandLine.arguments.contains("--handoff-preview") {
                advance(0.04)
                let genie = activity.genie
                if genie.isAnimating {
                    let delay = max(0, genie.startedAt + genie.runningDuration * Double((1 + CodexGenieGeometry.handoffPhase) / 2) - CACurrentMediaTime())
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        guard let layer = genie.overlay?.layer else { return }
                        let pausedTime = layer.convertTime(CACurrentMediaTime(), from: nil)
                        CATransaction.begin(); CATransaction.setDisableActions(true)
                        layer.speed = 0; layer.timeOffset = pausedTime
                        CATransaction.commit()
                        genie.completionWork?.cancel(); genie.completionWork = nil
                        let record: [String: Any] = ["phase": "frozen-handoff-preview",
                            "progress": Double(genie.progress(at: CACurrentMediaTime())),
                            "hostAlpha": activity.window?.contentView?.alphaValue ?? -1,
                            "overlayOpacity": layer.presentation().map { Double($0.opacity) } as Any? ?? NSNull()]
                        let data = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                        FileHandle.standardOutput.write(Data("DIAG ".utf8) + data + Data("\n".utf8))
                        try! data.write(to: URL(fileURLWithPath: "/tmp/notch-handoff-preview.json"))
                    }
                }
            }
            withExtendedLifetime(fish) { NSApp.run() }
            testDefaults.removePersistentDomain(forName: suite)
            return
        }
        let anchorPanel = NSPanel(contentRect: CGRect(x: 200, y: 200, width: 200, height: 200),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        anchorPanel.isReleasedWhenClosed = false
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        anchorPanel.contentView = container
        activity.prepareRequests()
        guard let prepared = activity.window else { fatalError("Missing warm panel") }
        assert(!prepared.isVisible && !activity.cardPresented && !activity.cardAnimating)
        activity.prepareRequests()
        assert(activity.window === prepared && !prepared.isVisible, "Hovering must not duplicate, activate or reveal the card")
        for opening in ["initial", "cached"] {
            activity.showRequests(anchor: anchor)
            advance(CodexGenieTransition.duration + 0.15)
            snapshot(opening)
            assert(activity.cardPresented && !activity.cardAnimating && activity.genie.overlay == nil)
            assert(activity.window?.contentView?.alphaValue == 1)
            activity.closeRequests()
            advance(0.5)
        }
        activity.showRequests(anchor: anchor)
        advance(0.06)
        assert(activity.window!.animationBehavior == .none,
               "AppKit window ordering must not obscure the custom card reveal")
        assert(abs(activity.window!.frame.maxY - CodexRequests.panelInset - (anchor.y - 48)) < 0.5,
               "The card must attach to the top of the fish line")
        activity.closeRequests() // Escape/close during the reveal must work.
        advance(0.5)
        assert(activity.window?.isVisible == false && !activity.cardPresented)
        activity.showRequests(anchor: anchor)
        advance(0.07)
        activity.closeRequests()
        advance(0.03)
        activity.showRequests(anchor: anchor) // Reopen while the previous close is in flight.
        advance(0.6)
        assert(activity.window?.isVisible == true && activity.cardPresented)
        activity.closeRequests()
        advance(0.5)
        activity.showRequests(anchor: anchor)
        activity.closeRequests() // Close before the delayed reveal begins.
        activity.showRequests(anchor: anchor)
        advance(0.5)
        assert(activity.cardPresented && !activity.cardAnimating && activity.window?.alphaValue == 1,
               "Immediate reopen retained a hidden snapshot")
        activity.clearRequests()
        advance(0.5)
        assert(activity.window == nil && !activity.waiting, "Ignore must release the card and hide its fish")
        func key(_ code: UInt16, _ chars: String = "", modifiers: NSEvent.ModifierFlags = [], repeatKey: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: activity.window?.windowNumber ?? 0,
                context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeatKey, keyCode: code)!
        }
        let bindings = CodexShortcuts.shared
        bindings.reset()
        for action in CodexShortcutAction.allCases {
            let binding = action.defaultBinding
            assert(bindings.action(for: key(binding.keyCode, binding.characters, modifiers: binding.modifiers)) == action)
        }
        assert(bindings.action(for: key(76, "\r", modifiers: [.numericPad])) == .confirm, "Keypad Enter must confirm")
        assert(bindings.action(for: key(18, "1", modifiers: [.capsLock])) == .option1, "Caps Lock must not break digit selection")
        assert(!bindings.set(.init(keyCode: 36, characters: "\r"), for: .close), "Local duplicate must be rejected")
        assert(bindings.set(.init(keyCode: 40, modifiers: [.command, .option], characters: "k"), for: .close))
        assert(CodexShortcuts(defaults: testDefaults).binding(for: .close)?.keyCode == 40, "Custom binding must persist")
        assert(bindings.set(nil, for: .close))
        assert(CodexShortcuts(defaults: testDefaults).binding(for: .close) == nil, "Cleared binding must stay cleared")
        bindings.reset()
        let modelRows = try JSONDecoder().decode([CodexTask].self, from: Data(#"[{"id":"33333333-3333-4333-8333-333333333333","title":"A","state":"waiting","hostId":"local","model":"gpt-6-astra","reasoningEffort":"ultra","serviceTier":"priority","pendingQuestionIds":["a"]},{"id":"33333333-3333-4333-8333-333333333333","title":"B","state":"waiting","hostId":"remote","model":"gpt-6-sol","reasoningEffort":"low","serviceTier":"default","pendingQuestionIds":["b"]}]"#.utf8))
        let modelReminders = CodexActivity.reminders(in: modelRows)
        assert(modelReminders[0].model == "gpt-6-astra" && modelReminders[0].reasoningEffort == "ultra" && modelReminders[0].isFastMode)
        assert(modelReminders[1].model == "gpt-6-sol" && modelReminders[1].reasoningEffort == "low" && !modelReminders[1].isFastMode)
        assert(modelReminders[0].identity != modelReminders[1].identity, "Model metadata must stay with its host and conversation")
        var unknownSpeed = modelRows[0]; unknownSpeed.serviceTier = nil
        assert(!unknownSpeed.isFastMode, "Missing speed metadata must not imply fast mode")
        var draft = CodexAnswerDraft()
        assert(draft.confirmation(editing: false) == .edit)
        assert(draft.confirmation(editing: true) == .cancelEditing)
        draft.text = "自由回答 123"
        assert(draft.confirmation(editing: false) == .edit, "Unfocused free text must first enter editing")
        assert(draft.confirmation(editing: true) == .submit)
        assert(!draft.select(1, options: ["第一项", "第二项", "其他"]))
        assert(draft.selection == 1 && draft.text == "第二项" && draft.confirmation(editing: false) == .submit)
        assert(!draft.select(9, options: ["第一项"]) && draft.selection == 1, "Out-of-range option must not change the answer")
        assert(!draft.select(1, options: ["第一项", "第二项", "其他"]))
        assert(draft.selection == nil && draft.text == "自由回答 123" && draft.confirmation(editing: false) == .edit,
               "Selecting the same option again must restore custom text and allow Enter to begin custom input")
        assert(!draft.select(1, options: ["第一项", "第二项"], toggle: false))
        assert(!draft.select(1, options: ["第一项", "第二项"], toggle: false) && draft.selection == 1,
               "Arrow navigation must retain its selected option")
        assert(draft.select(2, options: ["第一项", "第二项", "其他"]))
        assert(draft.text == "自由回答 123" && draft.selection == nil)
        draft.text = " \n "
        assert(draft.confirmation(editing: true) == .cancelEditing)

        draft.text = String(repeating: "答", count: 4001)
        assert(draft.confirmation(editing: true) == .none, "An overlong draft must remain editable, not cancel editing")

        // Use the actual mounted production row, not a second implementation of dispatch.
        activity.preview = "waiting"; activity.previewCount = 1
        activity.showRequests(anchor: anchor)
        advance(0.65)
        var panel = activity.window as! CodexRequestPanel
        assert(panel.isKeyWindow && activity.cardPresented && !activity.cardAnimating,
               "Key=\(panel.isKeyWindow) active=\(NSApp.isActive) visible=\(panel.isVisible)")
        assert(activity.editingRequestID == nil, "Opening must start in option-browsing mode")
        assert(!(panel.firstResponder is NSTextView), "Normal opening must focus the card, not an automatic field editor")
        let firstPreview = activity.keyboardRequest!
        panel.sendEvent(key(19, "2"))
        advance(0.2); snapshot("selected")
        assert(activity.answerDrafts[firstPreview.identity]?.selection == 1, "Normal opening must accept digits without test-only focus resets")
        activity.closeRequests(); advance(0.5)
        activity.showRequests(anchor: anchor); advance(0.65)
        assert(activity.editingRequestID == nil && panel.isKeyWindow, "Reopening must restore browsing mode and key status")
        assert(!(panel.firstResponder is NSTextView), "Reopening must not restore the answer field editor")
        panel.sendEvent(key(18, "1"))
        assert(activity.answerDrafts[activity.keyboardRequest!.identity]?.selection == 0)
        panel.sendEvent(key(18, "1"))
        assert(activity.answerDrafts[activity.keyboardRequest!.identity]?.selection == nil)
        assert(activity.answerDrafts[activity.keyboardRequest!.identity]?.text == "")
        panel.sendEvent(key(18, "1"))
        panel.sendEvent(key(36, "\r")) // No runloop/render between these two events.
        assert(activity.previewCount == 0, "Rapid digit then Enter lost the selection or confirmation")
        panel.sendEvent(key(36, "\r", repeatKey: true))
        assert(activity.previewCount == 0, "A held confirmation key must not consume another reminder")
        advance(0.5)
        assert(activity.window == nil && panel.contentView == nil,
               "Answering the last preview request must release the completed panel")

        activity.preview = "waiting"; activity.previewCount = 2
        activity.showRequests(anchor: anchor)
        advance(0.65)
        panel = activity.window as! CodexRequestPanel
        snapshot("multi")
        panel.sendEvent(key(51, "", modifiers: [.command]))
        assert(activity.previewCount == 1 && activity.waiting, "Ignore-current must retain remaining reminders")
        panel.sendEvent(key(53))
        advance(0.5)
        assert(activity.waiting && !panel.isVisible, "Close must retain the fish")
        activity.showRequests(anchor: anchor)
        advance(0.65)

        let editor = KeyboardEditorProbe(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        panel.contentView!.addSubview(editor)
        assert(panel.makeFirstResponder(editor))
        let currentPreview = activity.keyboardRequest!
        assert(activity.editingRequestID == nil)
        panel.sendEvent(key(20, "3"))
        assert(editor.received.isEmpty && activity.answerDrafts[currentPreview.identity]?.selection == 2,
               "An automatically restored NSTextView must not steal option digits before deliberate editing")
        activity.beginAnswerEditing(currentPreview)
        advance(0.05)
        assert(panel.makeFirstResponder(editor))
        var intercepted: [CodexShortcutAction] = []
        let originalHandler = panel.onShortcut
        panel.onShortcut = { intercepted.append($0); return true }
        panel.sendEvent(key(18, "1"))
        assert(editor.received == [18] && intercepted.isEmpty, "Typing digits must not select options")
        editor.marked = true
        panel.sendEvent(key(36, "\r"))
        panel.sendEvent(key(53))
        panel.sendEvent(key(36, "\r", modifiers: [.shift]))
        assert(editor.received == [18, 36, 53, 36] && intercepted.isEmpty, "IME composition keys must reach the editor")
        editor.marked = false
        panel.sendEvent(key(36, "\r"))
        assert(intercepted == [.confirm], "Unmarked Enter must use configured confirmation")
        panel.sendEvent(key(36, "\r", repeatKey: true))
        assert(intercepted == [.confirm], "Key repeat must not resubmit")
        panel.onShortcut = originalHandler
        activity.endAnswerEditing(); editor.removeFromSuperview()
        panel.sendEvent(key(51, "", modifiers: [.command, .shift]))
        advance(0.5)
        assert(!activity.waiting && !panel.isVisible, "Ignore-all must hide both card and fish")
        // New offscreen rows have not mounted: commands must not depend on a LazyVStack subscriber.
        activity.preview = "waiting"; activity.previewCount = 30
        activity.showRequests(anchor: anchor); advance(0.65)
        panel = activity.window as! CodexRequestPanel
        let offscreen = activity.displayedRequests.last!
        activity.keyboardRequestID = offscreen.identity
        assert(activity.handleShortcut(.option2))
        assert(activity.answerDrafts[offscreen.identity]?.selection == 1, "Offscreen request lost its keyboard selection")
        activity.beginAnswerEditing(offscreen)
        activity.closeRequests(); advance(0.5)
        activity.showRequests(anchor: anchor); advance(0.65)
        assert(activity.editingRequestID == nil && activity.keyboardRequest?.identity == activity.displayedRequests.first?.identity,
               "Reopen must not restore editing on a stale offscreen target")
        panel.sendEvent(key(18, "1"))
        assert(activity.answerDrafts[activity.keyboardRequest!.identity]?.selection == 0)
        activity.clearRequests(); advance(0.5)

        let optionTask = CodexTask(id: "33333333-3333-4333-8333-333333333333", title: "Option fixture", state: "waiting", detail: nil,
            pendingQuestionIds: ["options"], questions: [CodexQuestion(id: "options", title: "可选择或自行输入", options: ["第一项", "第二项", "第三项"])], requestId: "options")
        activity.preview = nil; activity.connected = true; activity.tasks = [optionTask]; activity.replyToken = "fixture-no-network"
        activity.showRequests(anchor: anchor); advance(0.65)
        panel = activity.window as! CodexRequestPanel
        panel.sendEvent(key(36, "\r")); advance(0.05)
        assert(activity.editingRequestID == optionTask.identity)
        panel.sendEvent(key(36, "\r", repeatKey: true)); advance(0.05)
        assert(activity.editingRequestID == optionTask.identity, "Held Enter must not immediately cancel input")
        panel.sendEvent(key(36, "\r")); advance(0.05)
        assert(activity.editingRequestID == nil && !(panel.firstResponder is NSTextView) && activity.waiting,
               "Enter on empty input must return focus to browsing without hiding the reminder")
        panel.sendEvent(key(18, "1"))
        assert(activity.answerDrafts[optionTask.identity]?.selection == 0, "Digits must select after cancelling empty input")
        panel.sendEvent(key(18, "1"))
        panel.sendEvent(key(36, "\r")); advance(0.05)
        guard let optionEditor = panel.firstResponder as? NSTextView else { fatalError("Unselected option question must enter custom input on Enter") }
        assert(activity.editingRequestID == optionTask.identity && activity.submitting.isEmpty)
        optionEditor.insertText("自定义 123", replacementRange: NSRange(location: NSNotFound, length: 0)); advance(0.05)
        snapshot("typing")
        final class Invalidation: @unchecked Sendable { var occurred = false }
        let invalidation = Invalidation()
        withObservationTracking {
            _ = (activity.running, activity.waiting, activity.rocketVisible)
        } onChange: { invalidation.occurred = true }
        assert(activity.answerDrafts[optionTask.identity]?.text == "自定义 123" && activity.answerDrafts[optionTask.identity]?.selection == nil)
        activity.selectOption(1, for: optionTask); advance(0.05)
        assert(activity.editingRequestID == nil && activity.answerDrafts[optionTask.identity]?.selection == 1,
               "Editing event overwrote the option: \(String(describing: activity.editingRequestID)) / \(String(describing: activity.answerDrafts[optionTask.identity]))")
        activity.beginAnswerEditing(optionTask); advance(0.05)
        guard let changedEditor = panel.firstResponder as? NSTextView else { fatalError("Selecting an option must not prevent returning to the input field") }
        changedEditor.insertText("修改后的自定义 456", replacementRange: NSRange(location: 0, length: changedEditor.string.utf16.count)); advance(0.05)
        assert(activity.answerDrafts[optionTask.identity]?.text == "修改后的自定义 456" && activity.answerDrafts[optionTask.identity]?.selection == nil,
               "Native editing after an option choice must update the shared draft and clear selection")
        panel.sendEvent(key(36, "\r"))
        assert(!invalidation.occurred, "Draft edits must not invalidate the notch observers")
        assert(activity.submitting.contains(optionTask.identity), "Enter must submit the edited custom option answer")
        advance(0.12)
        assert(activity.submitting.isEmpty && activity.replyErrors[optionTask.identity] != nil)
        assert(activity.answerDrafts[optionTask.identity]?.text == "修改后的自定义 456", "Failure must preserve the answer")
        snapshot("failed")
        activity.sendAnswer(for: optionTask)
        assert(activity.replyErrors[optionTask.identity] == nil && activity.submitting.contains(optionTask.identity))
        advance(0.08)
        activity.clearRequests(); advance(0.5)
        activity.reconcileRequests([]); activity.tasks = []

        let freeText = CodexTask(id: "22222222-2222-4222-8222-222222222222", title: "Text fixture", state: "waiting", detail: nil,
            pendingQuestionIds: ["free-text"], questions: [CodexQuestion(id: "free-text", title: "请输入测试答案", options: [])], requestId: "free-text")
        activity.preview = nil; activity.connected = true; activity.tasks = [freeText]; activity.replyToken = "fixture-no-network"
        activity.showRequests(anchor: anchor)
        advance(0.65)
        panel = activity.window as! CodexRequestPanel
        panel.sendEvent(key(36, "\r"))
        advance(0.05)
        snapshot("empty-text")
        guard let textEditor = panel.firstResponder as? NSTextView else { fatalError("First Enter did not focus the free-text answer") }
        assert(activity.submitting.isEmpty, "First Enter must not submit an empty answer")
        textEditor.insertText(" \n ", replacementRange: NSRange(location: NSNotFound, length: 0)); advance(0.05)
        panel.sendEvent(key(36, "\r")); advance(0.05)
        assert(activity.editingRequestID == nil && activity.submitting.isEmpty, "Whitespace-only input must exit editing")
        panel.sendEvent(key(36, "\r")); advance(0.05)
        guard let multilineEditor = panel.firstResponder as? NSTextView else { fatalError("Could not re-enter input") }
        multilineEditor.insertText("键盘测试答案 123", replacementRange: NSRange(location: 0, length: multilineEditor.string.utf16.count))
        advance(0.05)
        panel.sendEvent(key(36, "\r", modifiers: [.shift])); advance(0.05)
        assert(activity.answerDrafts[freeText.identity]?.text == "键盘测试答案 123\n",
               "Shift+Enter must insert a real newline into the production text binding")
        assert(activity.editingRequestID == freeText.identity && activity.submitting.isEmpty)
        multilineEditor.insertText("第二行", replacementRange: NSRange(location: NSNotFound, length: 0)); advance(0.05)
        panel.sendEvent(key(76, "\r", modifiers: [.shift, .numericPad])); advance(0.05)
        assert(activity.answerDrafts[freeText.identity]?.text == "键盘测试答案 123\n第二行\n", "Shift+keypad Enter must also insert newline")
        multilineEditor.insertText("第三行", replacementRange: NSRange(location: NSNotFound, length: 0)); advance(0.05)
        assert(activity.submitting.isEmpty)
        panel.sendEvent(key(36, "\r"))
        assert(activity.submitting.contains(freeText.identity), "Second Enter must submit the typed answer")
        panel.sendEvent(key(36, "\r", repeatKey: true))
        assert(activity.submitting == [freeText.identity], "Repeat must not add another submission")
        activity.clearRequests(); advance(0.5)
        activity.reconcileRequests([]); activity.tasks = []
        let longTask = CodexTask(id: "44444444-4444-4444-8444-444444444444", title: "Long fixture", state: "waiting", detail: nil,
            model: "gpt-5.5", serviceTier: "priority", pendingQuestionIds: ["long"],
            questions: [CodexQuestion(id: "long", title: "项目里有多条需要确认的记录。你希望先查看哪一组？",
                options: (1...20).map { "第 \($0) 组，包含跨日记录和较长的说明，试试看是否可以完整显示并保留底部输入框。" })], requestId: "long")
        let approval = CodexTask(id: "55555555-5555-4555-8555-555555555555", title: "Approval fixture", state: "waiting", detail: nil,
            pendingQuestionIds: ["open"], questions: [CodexQuestion(id: "open", title: "允许打开项目文件夹吗？", options: [], replyable: false)], requestId: "open")
        activity.tasks = [longTask, approval]
        activity.showRequests(anchor: anchor); advance(0.55)
        panel = activity.window as! CodexRequestPanel
        panel.sendEvent(key(126, "")); advance(0.2)
        assert(activity.answerDrafts[longTask.identity]?.selection == 19)
        func scrollView(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.documentView?.bounds.height ?? 0 > 600 { return scroll }
            return view.subviews.lazy.compactMap(scrollView).first
        }
        assert((scrollView(panel.contentView!)?.documentVisibleRect.origin.y ?? 0) > 0, "Selected row stayed offscreen")
        snapshot("long")
        panel.sendEvent(key(30, "]", modifiers: .control)); advance(0.15)
        assert(activity.keyboardRequest?.identity == approval.identity && activity.editingRequestID == nil)
        panel.sendEvent(key(36, "\r"))
        assert(activity.submitting.isEmpty && activity.editingRequestID == nil)
        snapshot("approval")
        activity.localReadOnly = true
        assert(!activity.canSend && activity.handleShortcut(.confirm))
        assert(activity.submitting.isEmpty && activity.editingRequestID == nil)
        advance(0.08)
        snapshot("local")
        activity.localReadOnly = false
        panel.sendEvent(key(33, "[", modifiers: .control)); advance(0.15)
        assert(activity.keyboardRequest?.identity == longTask.identity && activity.answerDrafts[longTask.identity]?.selection == 19)
        activity.reconcileRequests([freeText]); activity.tasks = [freeText]; advance(0.1)
        activity.tasks = [approval, freeText]; advance(0.1)
        assert(activity.keyboardRequestID == freeText.identity, "An inserted request stole the current target")
        activity.beginAnswerEditing(freeText); advance(0.1)
        activity.setAnswerText("保留这段话", for: freeText)
        activity.connected = false; activity.tasks = []; advance(0.15)
        snapshot("offline")
        activity.sendAnswer(for: freeText)
        assert(activity.submitting.isEmpty && activity.answerDrafts[freeText.identity]?.text == "保留这段话")
        activity.replyToken = nil
        activity.reconcileRequests([freeText]); activity.tasks = [freeText]; activity.connected = true
        activity.sendAnswer(for: freeText)
        assert(!activity.canSend && activity.submitting.isEmpty, "A missing token must not allow a reply")
        activity.replyToken = "fixture-queue"
        activity.localQueue = true
        activity.sendAnswer(for: freeText)
        advance(0.12)
        assert(activity.queued == [freeText.identity] && activity.submitting == [freeText.identity])
        snapshot("queued")
        activity.sendAnswer(for: freeText)
        advance(1.3)
        assert(activity.pending.isEmpty && activity.queued.isEmpty && activity.submitting.isEmpty)
        assert(!activity.cardPresented && activity.answerDrafts[freeText.identity] == nil)
        activity.localQueue = false
        activity.replyToken = "fixture-no-network"
        activity.reconcileRequests([]); activity.tasks = []; advance(0.5)
        print("PASS: queue receipt, duplicate suppression and card dismissal")
        print("PASS: long lists, per-request drafts, stable selection, review-only requests, disconnect and token gating")
        print("PASS: normal/reopened/restored focus, offscreen commands, option-to-custom editing, Enter focus/submit, IME protection, repeats and scoped ignore")

        // Preferences from previous releases must not affect the fish anchor or Genie transition.
        testDefaults.set("droplet", forKey: "codexReminderStyle")
        testDefaults.set("donut", forKey: "codexPullCordStyle")
        for view in [NSView(frame: CGRect(x: 30, y: 40, width: 64, height: 82)),
                     FlippedAnchorView(frame: CGRect(x: 30, y: 40, width: 64, height: 82))] {
            container.addSubview(view)
            let top = CodexPullCordButton.topAnchor(view: view)
            assert(abs(top.y - 322) < 0.5 && abs(top.x - 262) < 0.5,
                   "Flipped and unflipped cord anchors must share the notch-side screen top")
            view.removeFromSuperview()
        }
        activity.answerDrafts.removeAll(); activity.submitting.removeAll(); activity.replyErrors.removeAll()
        activity.preview = "waiting"; activity.previewCount = 1; activity.tasks = []
        let cordAnchor = CGPoint(x: screen.midX, y: screen.maxY - 42)
        let cordQueueSince = activity.fishWaitingSince
        assert(cordQueueSince != nil, "Waiting preview must expose a fish queue start time")
        let cordSettle = CodexGenieTransition.duration + 0.25
        let materialMidpoint = Double((1 + CodexGenieGeometry.handoffPhase) / 2)
        let closingMorphPhase = Double(CodexGenieGeometry.handoffPhase) * (0.60 / 0.67)
        let supportsGenie = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func hostOpacityAnimations() -> [String] {
            func changesOpacity(_ animation: CAAnimation) -> Bool {
                if let property = animation as? CAPropertyAnimation, property.keyPath == "opacity" { return true }
                return (animation as? CAAnimationGroup)?.animations?.contains { changesOpacity($0) } ?? false
            }
            guard let layer = activity.window?.contentView?.layer else { return [] }
            return (layer.animationKeys() ?? []).filter { key in
                layer.animation(forKey: key).map { changesOpacity($0) } ?? false
            }
        }
        func assertLiveHandoff(_ phase: String) {
            assert(activity.window?.contentView?.alphaValue == 1,
                   "\(phase): the live glass must stay at full view opacity throughout snapshot handoff")
            assert(hostOpacityAnimations().isEmpty, "\(phase): the live glass must not run an opacity animation")
            guard let opacity = activity.genie.overlay?.layer?.presentation()?.opacity else {
                fatalError("\(phase): missing snapshot presentation layer during handoff")
            }
            assert((0.1...0.9).contains(opacity), "\(phase): expected partially fading snapshot, got \(opacity)")
        }
        func diagnoseCordHandoff(_ phase: String) {
            func layerState(_ layer: CALayer?) -> [String: Any] {
                guard let layer else { return ["exists": false] }
                var state: [String: Any] = ["exists": true, "class": String(describing: type(of: layer)),
                    "modelOpacity": Double(layer.opacity), "animationKeys": layer.animationKeys() ?? []]
                state["presentationOpacity"] = layer.presentation().map { Double($0.opacity) } as Any? ?? NSNull()
                return state
            }
            let genie = activity.genie
            let host = activity.window?.contentView
            let record: [String: Any] = ["phase": phase, "elapsed": CACurrentMediaTime() - genie.startedAt,
                "progress": Double(genie.progress(at: CACurrentMediaTime())), "duration": genie.runningDuration,
                "isAnimating": genie.isAnimating, "windowAlpha": activity.window?.alphaValue ?? -1,
                "hostWantsLayer": host?.wantsLayer ?? false, "hostAlpha": host?.alphaValue ?? -1,
                "hostLayer": layerState(host?.layer), "overlayRoot": layerState(genie.overlay?.layer),
                "hostOpacityAnimations": hostOpacityAnimations()]
            let json = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            FileHandle.standardOutput.write(Data("DIAG ".utf8) + json + Data("\n".utf8))
        }
        func assertCordSettled(_ visible: Bool, _ message: String) {
            assert((activity.window?.isVisible ?? false) == visible && activity.cardPresented == visible,
                   "\(message): window=\(activity.window?.isVisible ?? false), presented=\(activity.cardPresented), appActive=\(NSApp.isActive)")
            assert(!activity.genie.isAnimating && !activity.cardAnimating, "\(message): transition overlay survived completion")
            assert(activity.genie.overlay == nil && activity.genie.completionWork == nil && activity.genie.handoffWork == nil,
                   "\(message): transient overlay, handoff boundary or completion callback survived cleanup")
            assert(hostOpacityAnimations().isEmpty, "\(message): host opacity animation survived cleanup")
            if let window = activity.window {
                assert(window.alphaValue == 1 && window.contentView?.alphaValue == 1,
                       "\(message): snapshot transition did not restore the live window/host")
            }
            if visible { assert(activity.cardPresented && !activity.cardAnimating) }
        }
        activity.showRequests(anchor: cordAnchor)
        advance(0.04)
        diagnoseCordHandoff("open-40ms")
        var cordPanel = activity.window as! CodexRequestPanel
        assert(CodexRequests.panelInset == 48 && CodexPullCordArtwork.openFishTail <= CodexRequests.panelInset - 8)
        assert(abs(cordPanel.frame.height - 536) < 0.5)
        assert(abs(cordPanel.frame.maxY - CodexRequests.panelInset - (cordAnchor.y - 48)) < 0.5,
               "The card must attach 48 points below the fish anchor: \(cordPanel.frame), \(cordAnchor)")
        if supportsGenie {
            assert(activity.genie.isAnimating && activity.cardAnimating, "Cord opening skipped its snapshot deformation")
        }
        let cordRequest = activity.keyboardRequest!
        cordPanel.sendEvent(key(18, "1"))
        assert(activity.answerDrafts[cordRequest.identity]?.selection == 0,
               "A digit within the first 40 ms of cord opening was swallowed while the snapshot animates")
        if supportsGenie {
            let firstCordStartedAt = activity.genie.startedAt
            let firstCordDuration = activity.genie.runningDuration
            advance(max(0, firstCordStartedAt + firstCordDuration * materialMidpoint - CACurrentMediaTime()))
            diagnoseCordHandoff("open-handoff-midpoint")
            assertLiveHandoff("open-handoff-midpoint")
            advance(max(0, firstCordStartedAt + firstCordDuration + 0.25 - CACurrentMediaTime()))
        } else {
            advance(cordSettle)
        }
        diagnoseCordHandoff("open-settled")
        assertCordSettled(true, "Cord opening did not settle")
        activity.closeRequests()
        if supportsGenie {
            let closeStartedAt = activity.genie.startedAt
            let closeDuration = activity.genie.runningDuration
            advance(max(0, closeStartedAt + (closeDuration - CodexGenieGeometry.timelineTime(at: CGFloat(materialMidpoint), showing: false)) - CACurrentMediaTime()))
            diagnoseCordHandoff("close-handoff-midpoint")
            assertLiveHandoff("close-handoff-midpoint")
            advance(max(0, closeStartedAt + (closeDuration - CodexGenieGeometry.timelineTime(at: CGFloat(closingMorphPhase), showing: false)) - CACurrentMediaTime()))
            diagnoseCordHandoff("close-morph-after-handoff")
            assert(activity.window?.contentView?.alphaValue == 0 && activity.genie.isAnimating,
                   "The live host must hide once the opaque snapshot begins collapsing")
            advance(max(0, closeStartedAt + closeDuration + 0.25 - CACurrentMediaTime()))
        } else {
            advance(cordSettle)
        }
        assertCordSettled(false, "Cord closing did not settle")
        assert(activity.window === cordPanel && cordPanel.contentView != nil,
               "Manual closing while a request remains must preserve the warm panel")

        activity.showRequests(anchor: cordAnchor)
        activity.closeRequests() // Before the delayed mount/snapshot starts.
        advance(cordSettle)
        assertCordSettled(false, "Closing before the first animation frame left an invisible or stale panel")
        activity.showRequests(anchor: cordAnchor)
        advance(0.14)
        let originalOverlay = activity.genie.overlay
        activity.closeRequests()
        if supportsGenie {
            let frames = activity.genie.phases
            assert(originalOverlay === activity.genie.overlay && frames.count > 3 && frames.first! > 0,
                   "Reverse the current card without taking a second snapshot")
            assert(frames[1] >= frames[0] && frames.last! < 0.00001, "Brake the opening velocity before shrinking")
        }
        advance(0.065)
        activity.showRequests(anchor: cordAnchor)
        if supportsGenie {
            let frames = activity.genie.phases
            assert(originalOverlay === activity.genie.overlay && frames.count > 3)
            assert(frames[1] <= frames[0] && frames.last! > 0.99999, "Brake the closing velocity before reopening")
        }
        advance(cordSettle)
        assertCordSettled(true, "Rapid open/close/open allowed an old completion to hide the new card")
        activity.closeRequests(); advance(cordSettle)
        activity.showRequests(anchor: cordAnchor)
        activity.closeRequests()
        activity.showRequests(anchor: cordAnchor)
        advance(cordSettle)
        assertCordSettled(true, "Immediate close/reopen retained a hidden snapshot or reveal mask")
        assert(activity.fishWaitingSince == cordQueueSince,
               "Opening, closing, selecting an option or switching appearances must not rejuvenate the fish")

        // Confirmed resolution of the last real queue item must start closing promptly.
        activity.tasks = [optionTask]; activity.connected = true; activity.preview = nil
        advance(0.05)
        let resolvedAt = CACurrentMediaTime()
        activity.reconcileRequests([]); activity.tasks = []
        if supportsGenie {
            assert(activity.genie.isAnimating && activity.automaticCordDismiss)
            let closeStartedAt = activity.genie.startedAt
            let closeDuration = activity.genie.runningDuration
            assert(abs(closeDuration - 0.25) < 0.0001)
            advance(max(0, closeStartedAt + 0.20 - CACurrentMediaTime()))
            let phase = activity.genie.progress(at: CACurrentMediaTime())
            assert(phase < CodexGenieGeometry.handoffPhase && activity.window?.contentView?.alphaValue == 0,
                   "Last-item resolution must deform the card promptly, without the long opening fade")
            print("LAST_REQUEST_CLOSE setup_ms=\((closeStartedAt - resolvedAt) * 1000) material_ms=\(CodexGenieGeometry.closingMaterialDuration * 1000) total_ms=\(closeDuration * 1000)")
        }
        advance(cordSettle)
        assertCordSettled(false, "Resolving the last request left the panel visible")
        assert(activity.window == nil && cordPanel.contentView == nil,
               "The resolved queue must release its hidden hosted views and backing layers")
        activity.preview = "waiting"
        activity.showRequests(anchor: cordAnchor); advance(cordSettle)
        cordPanel = activity.window as! CodexRequestPanel

        activity.preview = "running"
        advance(0.05)
        activity.preview = "waiting"
        advance(cordSettle)
        assertCordSettled(true, "A new request during automatic dismissal did not recover the cord card")
        assert(!activity.automaticCordDismiss, "The recovered card retained automatic-dismiss ownership")

        activity.preview = "running"; advance(0.05)
        activity.suspended = true
        activity.updatePolling() // Production pause clears requests, preview and finally connected.
        assert(!activity.waiting && !activity.connected && !activity.cardPresented,
               "Pause/disconnect reversed automatic dismissal despite having no pending request")
        advance(cordSettle)
        assertCordSettled(false, "Pause/disconnect reopened an empty card during automatic dismissal")
        activity.suspended = false
        activity.preview = "waiting"
        activity.showRequests(anchor: cordAnchor); advance(cordSettle)
        cordPanel = activity.window as! CodexRequestPanel

        // Model the resign-key event that arrives before the reminder's button action.
        let normalResignPredicate = cordPanel.keepOpenOnResign
        cordPanel.keepOpenOnResign = { true }
        cordPanel.resignKey()
        assert(activity.cardPresented,
               "Resigning to the reminder closed the card before its toggle action")
        activity.showRequests(anchor: cordAnchor)
        advance(cordSettle)
        assertCordSettled(false, "One reminder click closed and then reopened the card")
        activity.showRequests(anchor: cordAnchor); advance(cordSettle)
        cordPanel.keepOpenOnResign = { false }
        cordPanel.resignKey(); advance(cordSettle)
        assertCordSettled(false, "An ordinary outside click no longer dismisses the card")
        cordPanel.keepOpenOnResign = normalResignPredicate
        activity.showRequests(anchor: cordAnchor); advance(0.04)
        cordPanel.sendEvent(key(53, "\u{1b}")); advance(cordSettle)
        assertCordSettled(false, "Escape during cord expansion failed to close")

        activity.clearRequests(); advance(0.5)
        weak var releasedPanel: NSPanel?
        weak var releasedTree: NSView?
        // This fixture pumps events manually instead of NSApplication.run(). Drain its
        // AppKit autoreleases and release the test's own panel before asserting deinit.
        autoreleasepool {
            activity.preview = nil; activity.connected = true; activity.tasks = [optionTask]
            activity.reconcileRequests([optionTask])
            activity.showRequests(anchor: anchor); advance(cordSettle)
            activity.selectOption(0, for: optionTask)
            let cachedPanel = activity.window!
            releasedPanel = cachedPanel
            releasedTree = cachedPanel.contentView
            activity.closeRequests(); advance(cordSettle)
            assert(activity.window === cachedPanel && releasedTree != nil,
                   "Unresolved hidden requests must keep their reusable panel")
            assert(activity.answerDrafts[optionTask.identity]?.selection == 0,
                   "Hiding must retain the selected answer")
            activity.connected = false; activity.tasks = []
            assert(activity.window === cachedPanel && releasedTree != nil,
                   "Disconnect cannot confirm resolution or discard the cached panel")
            activity.connected = true
            assert(activity.window == nil,
                   "hidden confirmed resolution must clear activity's panel ownership")
            assert(cachedPanel.contentView == nil,
                   "the released panel must detach its hosting tree")
            assert(activity.answerDrafts[optionTask.identity]?.selection == 0,
                   "View release must not itself clear answer data")
            activity.reconcileRequests([])
        }
        advance(0.05)
        assert(releasedPanel == nil,
               "resolved panel must deallocate after AppKit autoreleases drain")
        assert(releasedTree == nil,
               "resolved hosting tree must deallocate after AppKit autoreleases drain")

        for phase in ["opening", "open", "closing"] {
            activity.energySavingActive = false
            activity.preview = nil; activity.connected = true; activity.tasks = [optionTask]
            activity.reconcileRequests([optionTask])
            activity.showRequests(anchor: anchor)
            advance(phase == "opening" ? 0.04 : cordSettle)
            activity.selectOption(0, for: optionTask)
            if phase == "closing" { activity.closeRequests(); advance(0.04) }
            let drafts = activity.answerDrafts, ignored = activity.readReminders
            let completion = activity.completionSequence
            let preference = testDefaults.object(forKey: "codexRocketEnabled") as? Bool
            let panel = activity.window!
            activity.energySavingActive = true
            activity.updatePolling()
            assert(activity.window == nil && panel.contentView == nil && !panel.isVisible,
                   "\(phase): saving must synchronously release even an in-flight card")
            assert(!activity.genie.isAnimating && !activity.cardAnimating && !activity.cardPresented
                   && activity.panelTask == nil && activity.pollTask == nil)
            assert(activity.tasks == [optionTask] && activity.answerDrafts == drafts && activity.readReminders == ignored,
                   "Saving must preserve real pending items, input drafts and local ignore history")
            assert(!activity.connected && activity.replyToken == nil && !activity.waiting && !activity.rocketVisible)
            activity.showRequests(anchor: anchor)
            activity.openRequestsFromKeyboard()
            activity.demonstrate("waiting")
            activity.submit("must not send", for: optionTask)
            advance(0.15)
            assert(activity.window == nil && activity.preview == nil && !activity.submitting.contains(optionTask.identity),
                   "Card, preview or reply entry point bypassed saving")
            assert(activity.completionSequence == completion && activity.enabled
                   && (testDefaults.object(forKey: "codexRocketEnabled") as? Bool) == preference)
            activity.energySavingActive = false
            assert(activity.waiting && activity.window == nil, "Restoration must retain reminders without auto-opening")
            activity.connected = true
            activity.showRequests(anchor: anchor); advance(0.04)
            assert(activity.window?.isVisible == true && activity.answerDrafts == drafts)
            activity.energySavingActive = true; activity.updatePolling()
        }
        activity.energySavingActive = false
        for phase in ["opening", "open", "closing"] {
            activity.preview = nil; activity.connected = true; activity.tasks = [optionTask]
            activity.reconcileRequests([optionTask])
            activity.showRequests(anchor: anchor)
            advance(phase == "opening" ? 0.04 : cordSettle)
            activity.selectOption(0, for: optionTask)
            if phase == "closing" { activity.closeRequests(); advance(0.04) }
            let drafts = activity.answerDrafts, ignored = activity.readReminders
            let completion = activity.completionSequence
            let panel = activity.window!
            testDefaults.set(true, forKey: "immersiveFocusEnabled")
            advance(0.08)
            assert(activity.immersiveFocusEnabled && !activity.presentationEnabled,
                   "The focus preference observer must suppress every Codex presentation")
            assert(activity.window == nil && panel.contentView == nil && !panel.isVisible,
                   "\(phase): focus must release an in-flight reminder immediately")
            assert(!activity.genie.isAnimating && !activity.cardAnimating && !activity.cardPresented
                   && activity.panelTask == nil)
            assert(activity.tasks == [optionTask] && activity.connected
                   && activity.answerDrafts == drafts && activity.readReminders == ignored,
                   "Focus must preserve pending requests and drafts without disconnecting the bridge")
            activity.showRequests(anchor: anchor)
            activity.openRequestsFromKeyboard()
            activity.demonstrate("waiting")
            activity.demonstrate("running")
            assert(activity.window == nil && activity.preview == nil && !activity.waiting && !activity.rocketVisible)
            assert(activity.completionSequence == completion && activity.enabled)
            testDefaults.set(false, forKey: "immersiveFocusEnabled")
            advance(0.08)
            assert(!activity.immersiveFocusEnabled && activity.waiting && activity.window == nil,
                   "Leaving focus restores pending reminders without automatically opening a card")
            activity.showRequests(anchor: anchor); advance(0.04)
            assert(activity.window?.isVisible == true && activity.answerDrafts == drafts)
            activity.hideRequestsImmediately()
        }
        testDefaults.removeObject(forKey: "immersiveFocusEnabled")
        print("PASS: focus preference hides rocket/reminders, cancels opening/open/closing cards, preserves pending requests and drafts, and restores manual access")
        print("PASS: smart saving cancels opening/open/closing Genie cards, preserves drafts/queue/preferences, blocks shortcuts and preview, and restores manual access")
        print("PASS: resolved hidden panels release hosted trees; pending drafts and rapid reopening stay intact")
        print("PASS: flipped anchors, early keyboard input, snapshot cleanup, rapid reversal, automatic-dismiss recovery, reminder resign-key toggle")
        activity.previewTask?.cancel()
        testDefaults.removePersistentDomain(forName: suite)
        print("PASS: reminder reset, submission cleanup, media-independent rocket width, initial/cached Genie cleanup, early close, immediate reopening and ignore hides card/fish")
    }
}
'''
fixture = fixture.replace('SLOT', slot)
shape = folder / 'NotchShape.swift'
shape_source = (root / 'boringNotch/components/Notch/NotchShape.swift').read_text().split('// One shared observer set', 1)[0]
shape_source = re.sub(r'#Preview \{.*?\n\}', '', shape_source, flags=re.S).replace('import Defaults\n', '')
shape.write_text(shape_source + '''
@MainActor final class NotchMotionEnvironment: ObservableObject {
    static let shared = NotchMotionEnvironment()
    @Published var suspended = false
    @Published var energySavingActive = false
    var lowPower = false
    static func decorativeFrameInterval(lowPower: Bool) -> Double { lowPower ? 1.0 / 10 : 1.0 / 20 }
}
''')
source = folder / 'InteractionCheck.swift'
genie = folder / 'InteractionGenie.swift'
# Expose diagnostics only in this generated fixture; production source retains its access control.
genie_source = (root / 'boringNotch/components/Notch/CodexGenieTransition.swift').read_text().replace('private(set) ', '').replace('private ', '')
if '--timing' in sys.argv:
    genie_source = genie_source.replace('        guard let parent = host.superview,', '        let setupStart = CACurrentMediaTime()\n        defer { print("GENIE_SETUP_MS showing=\\(showing) ms=\\((CACurrentMediaTime() - setupStart) * 1000)") }\n        guard let parent = host.superview,')
    genie_source = genie_source.replace('            host.layoutSubtreeIfNeeded()', '            let snapshotStart = CACurrentMediaTime()\n            host.layoutSubtreeIfNeeded()')
    genie_source = genie_source.replace('            let overlay = Overlay(frame: host.frame)', '            print("GENIE_SNAPSHOT_MS showing=\\(showing) ms=\\((CACurrentMediaTime() - snapshotStart) * 1000)")\n            let overlay = Overlay(frame: host.frame)')
genie.write_text(genie_source)
shortcuts = folder / 'CodexShortcuts.swift'
shortcuts.write_text((root / 'boringNotch/Shortcuts/CodexShortcuts.swift').read_text().replace('UserDefaults = .standard', 'UserDefaults = testDefaults'))
if '--profile' in sys.argv:
    probe = r'''
@MainActor final class FrameProbe: NSObject {
    static weak var owner: CodexActivity?
    static var phase = "setup"
    static var rows: [[String: Any]] = []
    static var marks: [[String: Any]] = []
    static func record(_ kind: String, _ value: Double) {
        rows.append(["time": ProcessInfo.processInfo.systemUptime, "phase": phase, "kind": kind, "value": value])
    }
    @objc static func sample(_ link: CADisplayLink) {
        guard let genie = owner?.genie else { return }
        if genie.isAnimating { record("genie", Double(genie.progress(at: CACurrentMediaTime()))) }
    }
    static func mark(_ name: String) {
        phase = name
        marks.append(["time": ProcessInfo.processInfo.systemUptime, "phase": name, "epoch": Date().timeIntervalSince1970])
    }
}
'''
    profile = r'''
        if CommandLine.arguments.contains("--profile") {
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Bounded component frame measurement")
            activity.preview = nil; activity.tasks = []
            let fish = NSPanel(contentRect: CGRect(x: screen.midX - 210, y: screen.maxY - 170, width: 420, height: 160),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            fish.isOpaque = false; fish.backgroundColor = .clear; fish.hasShadow = false
            fish.level = .mainMenu + 3; fish.isReleasedWhenClosed = false
            fish.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            fish.contentView = NSHostingView(rootView: FishFixture(activity: activity))
            fish.orderFront(nil)
            FrameProbe.owner = activity
            let link = fish.displayLink(target: FrameProbe.self, selector: #selector(FrameProbe.sample(_:)))
            link.add(to: .main, forMode: .common)
            func at(_ time: Double, _ name: String, _ action: @escaping () -> Void) {
                DispatchQueue.main.asyncAfter(deadline: .now() + time) { FrameProbe.mark(name); action() }
            }
            let openWait = CodexGenieTransition.duration + 0.15
            let closeWait = openWait
            let cyclePeriod = max(4, 1.3 + openWait + closeWait + 1.2)
            at(2, "hidden-idle") {}
            at(12, "fish-appear") { activity.preview = "waiting" }
            at(14, "fish-idle") {}
            at(22, "card-open") { activity.showRequests(anchor: reminderAnchor(fish)) }
            at(22 + max(1, openWait), "card-idle") {}
            at(31, "card-close") { activity.closeRequests() }
            at(31 + max(1, closeWait), "fish-retract") { activity.preview = nil }
            at(31 + max(3, closeWait + 2), "hidden-again") {}
            for cycle in 0..<6 {
                let t = 42 + Double(cycle) * cyclePeriod
                at(t, "appear-\(cycle)") { activity.preview = "waiting" }
                at(t + 1.3, "open-\(cycle)") { activity.showRequests(anchor: reminderAnchor(fish)) }
                at(t + 1.3 + openWait, "close-\(cycle)") { activity.closeRequests() }
                at(t + 1.3 + openWait + closeWait, "retract-\(cycle)") { activity.preview = nil }
            }
            at(42 + 6 * cyclePeriod + 1, "finished") {
                let result: [String: Any] = ["frames": FrameProbe.rows, "marks": FrameProbe.marks,
                    "screenHz": NSScreen.main?.maximumFramesPerSecond ?? 0]
                let data = try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                try! data.write(to: URL(fileURLWithPath: CommandLine.arguments.last!))
                link.invalidate()
                ProcessInfo.processInfo.endActivity(awake)
                testDefaults.removePersistentDomain(forName: suite)
                exit(0)
            }
            NSApp.activate(ignoringOtherApps: true)
            withExtendedLifetime(fish) { NSApp.run() }
            return
        }
'''
    fixture = fixture.replace('        if CommandLine.arguments.contains("--preview") {', profile + '        if CommandLine.arguments.contains("--preview") {')
    effects = (root / 'boringNotch/components/Notch/CodexNotchEffect.swift').read_text()
    (folder / 'ProfileEffects.swift').write_text(effects + probe)
else:
    (folder / 'InteractionEffects.swift').write_text((root / 'boringNotch/components/Notch/CodexNotchEffect.swift').read_text())
source.write_text(activity + fixture)
app = folder / 'Notch Component Preview.app'
(app / 'Contents/MacOS').mkdir(parents=True, exist_ok=True)
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier='local.interestingnotch.component-preview',
    CFBundleExecutable='Notch Component Preview', CFBundleName='Notch Component Preview', CFBundlePackageType='APPL', LSUIElement=True)))
localized = bool(os.environ.get('NOTCH_FIXTURE_SNAPSHOTS'))
if localized:
    catalog = json.loads((root / 'boringNotch/Localizable.xcstrings').read_text())['strings']
    for language in ('en', 'zh-Hans'):
        strings = {key: entry['localizations'][language]['stringUnit']['value'] for key, entry in catalog.items()
                   if 'stringUnit' in entry.get('localizations', {}).get(language, {})}
        bundle = app / 'Contents/Resources' / (language + '.lproj')
        bundle.mkdir(parents=True, exist_ok=True)
        (bundle / 'Localizable.strings').write_bytes(plistlib.dumps(strings))
binary = app / 'Contents/MacOS/Notch Component Preview'
env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
env.pop('SDKROOT', None)
subprocess.run(['xcrun', 'swiftc', '-O', '-assert-config', 'Debug', '-swift-version', '5', '-D', 'EDGE_CHECKS',
    str(root / 'boringNotch/sizing/NotchPresentation.swift'),
    str(root / 'boringNotch/components/Notch/CodexRequests.swift'),
    str(shortcuts), str(shape), str(root / 'boringNotch/components/Notch/MusicEdgeEffect.swift'),
    str(root / 'boringNotch/components/Notch/CodexPullCord.swift'),
    str(genie),
    str(folder / ('ProfileEffects.swift' if '--profile' in sys.argv else 'InteractionEffects.swift')), str(source), '-o', str(binary)], env=env, check=True)
if '--profile' in sys.argv:
    print(str(app))
elif '--preview' in sys.argv or '--handoff-preview' in sys.argv:
    preview_args = ['--preview']
    if '--handoff-preview' in sys.argv:
        preview_args.append('--handoff-preview')
    subprocess.run(['open', '-n', str(app), '--args'] + preview_args, check=True)
else:
    language = ['-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_CN'] if localized else []
    subprocess.run([str(binary), *language], check=True)
