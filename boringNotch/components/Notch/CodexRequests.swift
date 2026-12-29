import AppKit
import SwiftUI

// Keep AppKit's overlay fading and drag behavior; only use the compact scroller size.
struct CodexScrollAppearance: NSViewRepresentable {
    final class Probe: NSView {
        func configure() {
            guard let scroll = enclosingScrollView else { return }
            scroll.scrollerStyle = .overlay
            scroll.autohidesScrollers = true
            scroll.verticalScroller?.controlSize = .small
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); configure() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); configure() }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.configure() }
}

private let selectionColor = Color(red: 0.59, green: 0.84, blue: 1)

private struct RequestButtonStyle: ButtonStyle {
    var option = false
    var selected = false
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: option ? 11 : 7, style: .continuous)
        let pressed = configuration.isPressed && enabled
        let highlighted = hovered && enabled
        configuration.label
            .background((selected ? selectionColor : Color.white)
                .opacity(pressed ? 0.24 : highlighted ? 0.15 : selected ? 0.13 : option ? 0.075 : 0), in: shape)
            .overlay {
                if selected || contrast == .increased {
                    shape.strokeBorder(selected ? selectionColor : .white.opacity(0.55), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

struct CodexRequests: View {
    static let panelInset: CGFloat = 48
    let activity: CodexActivity
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var shortcuts = CodexShortcuts.shared
    @State private var lastRequest: CodexTask?
    private let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    var body: some View {
        let rows = activity.displayedRequests
        let index = rows.firstIndex { $0.identity == activity.keyboardRequestID } ?? 0
        let request = rows.isEmpty ? nil : rows[index]
        VStack(alignment: .leading, spacing: 16) {
            if let task = request ?? lastRequest {
                toolbar(task, index: index, count: rows.count)
                CodexQuestionRow(activity: activity, task: task)
                    .id(task.identity)
            } else {
                ContentUnavailableView("Waiting for Codex", systemImage: "wifi.slash",
                    description: Text("The request will reappear when Codex reconnects."))
            }
        }
        .accessibilityHidden(!activity.cardPresented)
        .onChange(of: request, initial: true) { _, task in
            // Keep the draft visible through a disconnect or an in-flight close.
            if let task { lastRequest = task }
        }
        .padding(22).frame(width: 420)
        .background {
            cardShape.fill(.black)
                .overlay { cardShape.strokeBorder(.white.opacity(contrast == .increased ? 0.65 : 0.2)) }
        }
        .clipShape(cardShape)
        .compositingGroup()
        .shadow(color: .black.opacity(0.30), radius: 18, y: 10)
        .shadow(color: .black.opacity(0.26), radius: 3, y: 1)
        .allowsHitTesting(activity.cardPresented && !activity.cardAnimating)
        .frame(height: 440, alignment: .top)
        .padding(Self.panelInset)
        .preferredColorScheme(.dark)
    }

    private func toolbar(_ task: CodexTask, index: Int, count: Int) -> some View {
        HStack(spacing: 4) {
            Text("Codex").font(.headline)
            if activity.preview != nil {
                Text("Preview").foregroundStyle(.secondary).padding(.leading, 3)
            } else if task.model != nil {
                let label = CodexActivity.modelLabel(task.model, effort: task.reasoningEffort)
                Text(label).foregroundStyle(.secondary).lineLimit(1).help(label).padding(.leading, 3)
                if task.isFastMode {
                    Image(systemName: "bolt.fill").foregroundStyle(selectionColor).accessibilityLabel("Fast mode")
                }
            }
            Spacer(minLength: 2)
            if count > 1 {
                iconButton("chevron.left", "Previous request", .previousRequest)
                Text(verbatim: "\(index + 1) / \(count)").monospacedDigit().fixedSize()
                    .accessibilityLabel("Request \(index + 1) of \(count)")
                iconButton("chevron.right", "Next request", .nextRequest)
                Divider().frame(height: 14).padding(.horizontal, 4)
            }
            Menu {
                Button("Hide this reminder") { activity.handleShortcut(.ignoreCurrent) }
                if count > 1 {
                    Button("Hide all reminders") { activity.handleShortcut(.ignoreAll) }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
            .disabled(count == 0)
            .accessibilityLabel("Reminder options")
            .help("Hiding a reminder leaves the request open in Codex.")
            iconButton("xmark", "Close card", .close)
        }
        .font(.system(size: 12, weight: .medium))
    }

    private func iconButton(_ icon: String, _ label: LocalizedStringKey, _ action: CodexShortcutAction) -> some View {
        Button { activity.handleShortcut(action) } label: {
            Image(systemName: icon).frame(width: 28, height: 28)
        }
        .buttonStyle(RequestButtonStyle())
        .accessibilityLabel(label)
        .help("\(Text(label))\(shortcuts.binding(for: action).map { "  \($0.label)" } ?? "")")
    }
}

private struct CodexQuestionRow: View {
    let activity: CodexActivity
    let task: CodexTask
    @ObservedObject private var shortcuts = CodexShortcuts.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var editing: Bool
    @State private var questionHeight: CGFloat?
    @State private var pinnedTitle = true
    private var response: CodexAnswerDraft { activity.answerDrafts[task.identity] ?? CodexAnswerDraft() }
    private var sending: Bool { activity.submitting.contains(task.identity) }
    private var usesQueue: Bool { activity.localQueue && activity.preview == nil }
    private var queued: Bool { activity.queued.contains(task.identity) }
    private var answer: String { response.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var editingHere: Bool { activity.editingRequestID == task.identity }
    private var text: Binding<String> {
        Binding(get: { response.selection == nil || editingHere ? response.text : "" },
                set: { activity.setAnswerText($0, for: task) })
    }

    var body: some View {
        let question = task.question
        let title = Text(question?.title ?? String(localized: "Review this request in Codex"))
            .font(.system(size: 17, weight: .semibold)).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 1)
            .onGeometryChange(for: Bool.self) { $0.size.height <= 88 } action: { pinnedTitle = $0 }
        if pinnedTitle { title }
        if !pinnedTitle || question?.options.isEmpty == false && question?.canReply == true {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !pinnedTitle { title }
                        if let question, question.canReply, !question.options.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(question.options.indices, id: \.self) { index in
                                    option(question.options[index], index: index).id(index)
                                }
                            }
                            .padding(.horizontal, 1)
                            .disabled(sending)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    .background(CodexScrollAppearance())
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { questionHeight = $0 }
                }
                .frame(maxHeight: questionHeight)
                .onChange(of: response.selection, initial: true) { _, index in
                    if let index { reader.scrollTo(index) }
                }
            }
        }
        if question?.canReply != true && !activity.localReadOnly {
            Text("This request needs your confirmation in Codex.").foregroundStyle(.secondary)
        }
        if let error = activity.navigationError ?? activity.replyErrors[task.identity] {
            Text(error).foregroundStyle(.orange).lineLimit(3).help(error).font(.callout)
        } else if !activity.connected && activity.preview == nil {
            Label("Disconnected. Your draft is saved in this window.", systemImage: "wifi.slash")
                .foregroundStyle(.orange).font(.callout)
        }
        if let question, question.canReply {
            composer(options: !question.options.isEmpty)
        } else {
            Button { activity.open(task) } label: {
                Label("Open in Codex", systemImage: "arrow.up.right").frame(maxWidth: .infinity)
            }
            .controlSize(.large).buttonStyle(.borderedProminent)
        }
    }

    private func option(_ title: String, index: Int) -> some View {
        let selected = response.selection == index
        return Button {
            activity.selectOption(index, for: task)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                let action = CodexShortcutAction.allCases.first { $0.optionIndex == index }
                let key = action.flatMap { shortcuts.binding(for: $0) }?.label
                Text(verbatim: key ?? "\(index + 1)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(selected ? selectionColor : .white.opacity(0.75))
                    .padding(.horizontal, 4).frame(minWidth: 21, minHeight: 21)
                    .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 5))
                    .fixedSize().accessibilityHidden(true)
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .font(.body).lineSpacing(2)
                Spacer(minLength: 0)
                Image(systemName: "checkmark").fontWeight(.bold)
                    .foregroundStyle(selectionColor).opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RequestButtonStyle(option: true, selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func composer(options: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(LocalizedStringKey(options ? "Write your own answer" : "Write a reply"), text: text, axis: .vertical)
                    .font(.body).lineLimit(options ? 1...4 : 3...6).textFieldStyle(.plain)
                    .focused($editing)
                    .padding(.vertical, 7).padding(.leading, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded {
                        activity.beginAnswerEditing(task)
                        editing = true
                    })
                    .disabled(sending)
                Button { activity.sendAnswer(for: task) } label: {
                    Image(systemName: queued ? "checkmark" : sending ? "clock" : "arrow.up")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 32, height: 32)
                        .background(.white, in: Circle())
                        .opacity(ready || queued ? 1 : 0.4)
                }
                .buttonStyle(.plain).disabled(!ready)
                .accessibilityLabel(queued ? Text("Queued in Codex") : usesQueue ? Text("Queue reply") : Text("Send answer"))
                .help(usesQueue ? Text("Queue reply") : Text("Send answer"))
            }
            .padding(7)
            .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(editingHere ? selectionColor : .white.opacity(contrast == .increased ? 0.6 : 0.12))
                    .allowsHitTesting(false)
            }
            HStack {
                if activity.preview != nil {
                    Text("Preview only. No reply is sent.")
                } else {
                    Button { activity.open(task) } label: {
                        HStack(spacing: 4) {
                            Text("Open in Codex")
                            Image(systemName: "arrow.up.right").font(.caption).accessibilityHidden(true)
                        }.frame(minHeight: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 4)
                if queued {
                    Text("Queued in Codex")
                } else if sending {
                    Text("Waiting for confirmation")
                } else if answer.unicodeScalars.count > 4000 {
                    Text("4,000 character limit").foregroundStyle(.orange)
                } else if !activity.canSend && activity.connected {
                    Text("Reply in Codex")
                } else if let key = shortcuts.binding(for: .confirm)?.label {
                    Text(verbatim: key).fontWeight(.medium)
                    if ready && usesQueue {
                        Text("Queue reply")
                    } else if ready && response.selection != nil {
                        Text("Send selection")
                    } else if ready && editingHere {
                        Text("Send")
                    } else if editingHere {
                        Text("Stop editing")
                    } else {
                        Text("Type a reply")
                    }
                    if editingHere { Text("⇧↩ New line") }
                }
            }
            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
            .frame(minHeight: 24)
        }
        .onChange(of: activity.editingRequestID, initial: true) { _, id in
            editing = id == task.identity
        }
        .onChange(of: editing) { _, value in
            if value, NSApp.currentEvent?.type == .keyDown, NSApp.currentEvent?.keyCode == 48 {
                activity.beginAnswerEditing(task)
            }
        }
    }

    private var ready: Bool {
        !sending && activity.canSend && CodexQuestion.validAnswer(answer)
    }
}
