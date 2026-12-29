import AppKit
import Combine
import SwiftUI
import OSLog

struct CodexQuestion: Decodable, Equatable {
    let id: String
    let title: String
    let options: [String]
    var replyable: Bool? = nil
    var canReply: Bool { replyable != false }
    static func validAnswer(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.unicodeScalars.count <= 4000
    }
}

// A first confirmation enters the editor; only an explicit selection or editing can send.
struct CodexAnswerDraft: Equatable {
    var text = ""
    var selection: Int?
    var customText = ""
    enum Confirmation { case edit, cancelEditing, submit, none }
    func confirmation(editing: Bool) -> Confirmation {
        if !editing && selection == nil { return .edit }
        if editing && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .cancelEditing }
        return CodexQuestion.validAnswer(text) ? .submit : .none
    }
    mutating func select(_ index: Int, options: [String], toggle: Bool = true) -> Bool {
        guard options.indices.contains(index) else { return false }
        if selection == nil { customText = text }
        if toggle && selection == index {
            selection = nil; text = customText; return false
        }
        if ["其他", "自行输入", "自定义", "other"].contains(options[index].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            selection = nil; text = customText; return true
        }
        selection = index; text = options[index]; return false
    }
}

struct CodexTask: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let state: String
    let detail: String?
    var isRunning: Bool? = nil
    var working: Bool { isRunning ?? (state == "running") }
    var reasoningEffort: String? = nil
    var hostId: String? = nil
    var model: String? = nil
    var modelProvider: String? = nil
    var serviceTier: String? = nil
    var isFastMode: Bool { serviceTier == "priority" }
    var pendingQuestionIds: [String]? = nil
    var questions: [CodexQuestion]? = nil
    var question: CodexQuestion? { questions?.first { $0.id == requestId } }
    var requestId: String? = nil
    var identity: String { "\(hostId ?? "local")/\(id)" + (requestId.map { "/" + $0 } ?? "") }
    var waiting: Bool { state == "waiting" }
    var url: URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/\(id)")
    }
}

struct CodexFuel: Decodable, Equatable {
    let remainingPercent: Double
    let windowMinutes: Int
    let resetsAt: Double
    let updatedAt: Double
    func valid(at now: Date) -> Bool {
        remainingPercent.isFinite && (0...100).contains(remainingPercent)
            && [300, 10080].contains(windowMinutes) && resetsAt.isFinite && updatedAt.isFinite
            && now.timeIntervalSince1970 < resetsAt
            && (-5..<150).contains(now.timeIntervalSince1970 - updatedAt)
    }
    var description: String {
        "Codex · \(windowMinutes == 300 ? "5 小时" : "周")剩余 \(Int(remainingPercent.rounded()))%\n重置时间：\(Date(timeIntervalSince1970: resetsAt).formatted(date: .abbreviated, time: .shortened))"
    }
}

struct CodexSnapshot: Decodable {
    let connected: Bool
    let tasks: [CodexTask]
    let updatedAt: Double
    var idleTaskIds: [String]? = nil
    var interruptedTaskIds: [String]? = nil
    var fuel: CodexFuel? = nil
    var replyToken: String? = nil
    var localReadOnly: Bool? = nil
    var localQueue: Bool? = nil
    func fresh(at now: Date) -> Bool {
        updatedAt.isFinite && now.timeIntervalSince1970 - updatedAt < 35
            && updatedAt - now.timeIntervalSince1970 < 5
    }
}

// Brief missing/running samples must not dismiss a pending request immediately.
struct CodexTaskStability {
    private var retained: [String: (task: CodexTask, seen: Date)] = [:]
    mutating func update(_ incoming: [CodexTask], at now: Date, ended: [String] = []) -> [CodexTask] {
        var result = Dictionary(incoming.map { ($0.identity, $0) }, uniquingKeysWith: { first, next in next.waiting ? next : first })
        // A confirmed completion or cancellation is never a dropped sample.
        for (id, entry) in retained where !ended.contains(id) {
            let age = now.timeIntervalSince(entry.seen)
            if age >= 0 && age < 2 && (result[id] == nil || (entry.task.waiting && result[id]?.waiting == false)) {
                result[id] = entry.task
            }
        }
        for task in incoming {
            if result[task.identity] == task { retained[task.identity] = (task, now) }
        }
        retained = retained.filter { result[$0.key] != nil }
        return result.values.sorted { $0.identity < $1.identity }
    }
    mutating func reset() { retained.removeAll() }
}

// Viewing or hiding reminders is not resolution; retain uncertain requests across transport gaps.
struct CodexFishQueue {
    private var pending: [String: Set<String?>] = [:]
    private var retainedWaitingSince: Date?
    private(set) var waitingSince: Date?

    mutating func update(_ snapshot: CodexSnapshot, at now: Date) {
        guard snapshot.connected, snapshot.fresh(at: now) else { return }
        let tasks = Dictionary(snapshot.tasks.filter {
            UUID(uuidString: $0.id) != nil && ["running", "waiting"].contains($0.state)
        }.map { ("\($0.hostId ?? "local")/\($0.id)", $0) }, uniquingKeysWith: { first, next in
            next.waiting ? next : first
        })
        let waiting = tasks.filter { $0.value.waiting }.mapValues { task -> Set<String?> in
            let ids = task.pendingQuestionIds ?? []
            return ids.isEmpty ? [nil] : Set(ids.map(Optional.some))
        }
        if waitingSince == nil, !waiting.isEmpty, !waiting.contains(where: { key, ids in
            guard let previous = pending[key] else { return false }
            return ids.contains(nil) || previous.contains(nil) || !ids.isDisjoint(with: previous)
        }) {
            // A wholly new queue after a fresh empty snapshot must not inherit abandoned uncertainty.
            pending.removeAll(); retainedWaitingSince = nil
        }
        let idle = Set(snapshot.idleTaskIds ?? [])
        var resolved = false
        for (key, requests) in pending {
            guard let task = tasks[key] else {
                if idle.contains(key) { pending.removeValue(forKey: key); resolved = true }
                continue
            }
            if task.state == "running" {
                pending.removeValue(forKey: key); resolved = true
            } else if let ids = task.pendingQuestionIds {
                let current = Set(ids.map(Optional.some))
                if requests.contains(where: { $0 != nil && !current.contains($0) }) { resolved = true }
                // A nil ID represents an unclassified waiting flag, not an additional question.
                pending[key] = current.isEmpty ? [nil] : current
            }
        }
        for (key, ids) in waiting {
            if tasks[key]?.pendingQuestionIds != nil {
                pending[key] = ids
            } else if pending[key] == nil {
                pending[key] = [nil]
            }
        }
        if pending.isEmpty { retainedWaitingSince = nil }
        else if retainedWaitingSince == nil || resolved { retainedWaitingSince = now }
        waitingSince = waiting.isEmpty ? nil : retainedWaitingSince
    }
}

@MainActor @Observable final class CodexActivity {
    static let shared = CodexActivity()
    static let log = Logger(subsystem: "theboringteam.boringnotch", category: "CodexActivity")
    private(set) var cardPresented = false
    private(set) var cardAnimating = false
    private let genie = CodexGenieTransition()
    private var cardSource = CGPoint.zero
    private var automaticCordDismiss = false
    var enabled = (UserDefaults.standard.object(forKey: "codexRocketEnabled") == nil || UserDefaults.standard.bool(forKey: "codexRocketEnabled")) {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: "codexRocketEnabled")
            updatePolling()
            dismissResolvedRequests()
        }
    }
    private(set) var energySavingActive = false
    private(set) var immersiveFocusEnabled = UserDefaults.standard.bool(forKey: "immersiveFocusEnabled") {
        didSet {
            guard immersiveFocusEnabled, immersiveFocusEnabled != oldValue else { return }
            previewTask?.cancel(); previewTask = nil
            preview = nil
            hideRequestsImmediately()
        }
    }
    var presentationEnabled: Bool { enabled && !energySavingActive && !immersiveFocusEnabled }
    private(set) var tasks: [CodexTask] = [] { didSet { dismissResolvedRequests() } }
    private(set) var completionSequence = 0
    private(set) var localReadOnly = false
    private(set) var localQueue = false
    private var bridgeReachable = false
    private(set) var connected = false { didSet { dismissResolvedRequests() } }
    private(set) var fuel: CodexFuel?
    private(set) var preview: String? {
        didSet {
            if preview != oldValue { previewWaitingSince = preview == "waiting" ? .now : nil }
            dismissResolvedRequests()
        }
    }
    private var fishQueueWaitingSince: Date?
    private var fishQueue = CodexFishQueue()
    private var previewWaitingSince: Date?
    var fishWaitingSince: Date? { preview == "waiting" ? previewWaitingSince : fishQueueWaitingSince }
    var navigationError: String?
    private var stability = CodexTaskStability()
    private var lastSuccess = Date.distantPast
    private var previewTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var motionObservation: AnyCancellable?
    private var focusObservation: AnyCancellable?
    private var suspended = false
    private var window: NSPanel?
    var keyboardRequestID: String? {
        didSet {
            if oldValue != keyboardRequestID { navigationError = nil }
        }
    }
    private(set) var answerDrafts: [String: CodexAnswerDraft] = [:]
    private(set) var editingRequestID: String?
    var displayedRequests: [CodexTask] {
        guard preview != nil else { return pending }
        return (0..<previewCount).map { index in
            CodexTask(id: "11111111-1111-4111-8111-111111111111", title: String(localized: "Preview request"), state: "waiting", detail: nil,
                questions: [CodexQuestion(id: "preview-\(index)", title: String(localized: "What would you like to improve first?"),
                    options: [String(localized: "The reminder and card design"), String(localized: "Request reliability"), String(localized: "Both together")])], requestId: "preview-\(index)")
        }
    }
    var keyboardRequest: CodexTask? {
        let rows = displayedRequests
        return rows.first { $0.identity == keyboardRequestID } ?? rows.first
    }

    private var replyToken: String?
    var canSend: Bool { preview != nil || (connected && !localReadOnly && replyToken?.isEmpty == false) }
    private(set) var submitting = Set<String>()
    private(set) var queued = Set<String>()
    private(set) var replyErrors: [String: String] = [:]
    // Legacy task-wide hides must not silence the next approval in that task.
    private var readReminders = Set((UserDefaults.standard.stringArray(forKey: "codexHiddenQuestionReminders") ?? [])
        .filter { $0.split(separator: "/", maxSplits: 2).count == 3 })
    private var panelTask: Task<Void, Never>?
    var waiting: Bool { presentationEnabled && (preview == "waiting" || (preview == nil && !pending.isEmpty)) }
    var running: Bool { presentationEnabled && (preview == "running" || (preview == nil && tasks.contains { $0.working })) }
    // A pending question must not hide work in another task.
    static func shouldShowRocket(enabled: Bool, running: Bool) -> Bool {
        enabled && running
    }
    var rocketVisible: Bool { Self.shouldShowRocket(enabled: presentationEnabled, running: running) }
    // The bridge reports active tasks, not success/failure. Only a fresh, connected
    // transition to idle counts; old reminders may remain after work finishes.
    static func didFinishWork(previous: [CodexTask], current: [CodexTask], confirmedIdle: [String], continuousConnection: Bool) -> Bool {
        let working = previous.filter(\.working)
        return continuousConnection && !current.contains(where: \.working) && !working.isEmpty
            && working.allSatisfy { confirmedIdle.contains($0.identity) }
    }

    var effort: Int {
        if preview == "running" { return previewEffort }
        return Self.effort(for: tasks)
    }
    static func effort(for tasks: [CodexTask]) -> Int {
        tasks.lazy.filter(\.working).compactMap {
            CodexThrust.levels.firstIndex(of: $0.reasoningEffort?.lowercased() ?? "")
        }.max() ?? -1
    }
    var previewEffort = 2
    var previewCount = 1
    static func modelLabel(_ model: String?, effort: String?) -> String {
        let names = ["gpt-6-astra": "Astra", "gpt-5.6-luna": "5.6-Luna",
                     "gpt-5.6-terra": "5.6-Terra", "gpt-5.6-sol": "5.6-Sol",
                     "gpt-5.5": "5.5", "gpt-5.3-codex-spark": "5.3-Codex-Spark"]
        let raw = model ?? "模型未知"
        let name = names[raw.lowercased()] ?? (raw.lowercased().hasPrefix("gpt-") ? String(raw.dropFirst(4)) : raw)
        guard let effort, !effort.isEmpty else { return name }
        return name + " " + (effort == "medium" ? "mid" : effort)
    }

    static func reminders(in tasks: [CodexTask]) -> [CodexTask] {
        tasks.filter(\.waiting).flatMap { task -> [CodexTask] in
            let ids = Array(Set(task.pendingQuestionIds ?? [])).sorted()
            if ids.isEmpty { return [task] }
            return ids.map { id in
                var reminder = task
                reminder.requestId = id
                return reminder
            }
        }
    }
    static func unread(_ reminders: [CodexTask], excluding read: Set<String>) -> [CodexTask] {
        reminders.filter { !read.contains($0.identity) }
    }
    var pending: [CodexTask] { Self.unread(Self.reminders(in: tasks), excluding: readReminders) }
    static func retainedReadReminders(_ read: Set<String>, tasks: [CodexTask]) -> Set<String> {
        read.intersection(reminders(in: tasks).map(\.identity))
    }
    private func reconcileRequests(_ current: [CodexTask]) {
        let retained = Self.retainedReadReminders(readReminders, tasks: current)
        if retained != readReminders {
            readReminders = retained
            UserDefaults.standard.set(Array(retained).sorted(), forKey: "codexHiddenQuestionReminders")
        }
        var ids = Set(Self.reminders(in: current).map(\.identity))
        if preview == "waiting" { ids.formUnion(displayedRequests.map(\.identity)) }
        let drafts = answerDrafts.filter { ids.contains($0.key) }
        if drafts != answerDrafts { answerDrafts = drafts }
        if let editingRequestID, !ids.contains(editingRequestID) { self.editingRequestID = nil }
        let activeSubmissions = submitting.intersection(ids)
        if activeSubmissions != submitting { submitting = activeSubmissions }
        if !queued.isSubset(of: ids) { queued.formIntersection(ids) }
        let errors = replyErrors.filter { ids.contains($0.key) }
        if errors != replyErrors { replyErrors = errors }
    }
    private func markRead(_ reminders: [CodexTask]) {
        readReminders.formUnion(reminders.map(\.identity))
        UserDefaults.standard.set(Array(readReminders).sorted(), forKey: "codexHiddenQuestionReminders")
        dismissResolvedRequests()
    }
    func removeRequest(_ task: CodexTask) { markRead([task]) }
    func removePreviewRequest() {
        previewCount = max(0, previewCount - 1)
        keyboardRequestID = keyboardRequest?.identity
        if previewCount == 0 { demonstrate("running") }
    }
    func clearRequests() {
        if preview != nil { demonstrate("running") }
        else { markRead(pending) }
    }
    var status: String {
        if !enabled { return String(localized: "Codex effects are off") }
        if energySavingActive { return String(localized: "Energy saver paused Codex reminders and effects") }
        if immersiveFocusEnabled { return String(localized: "Focus is hiding Codex reminders and effects") }
        if preview != nil { return String(localized: "Live status returns after the 20-second preview") }
        if !bridgeReachable { return String(localized: "Codex bridge disconnected") }
        if !connected { return String(localized: "Bridge active. Waiting for Codex task data.") }
        if waiting { return String(localized: "Pending requests: \(pending.count)") }
        guard running else { return String(localized: "No active Codex tasks") }
        let level = effort >= 0 ? CodexThrust.labels[effort] : String(localized: "Unknown effort")
        return String(localized: "Codex running · \(level)")
    }
    private init() {
        focusObservation = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let enabled = UserDefaults.standard.bool(forKey: "immersiveFocusEnabled")
                if self.immersiveFocusEnabled != enabled { self.immersiveFocusEnabled = enabled }
            }
        let motion = NotchMotionEnvironment.shared
        motionObservation = motion.$suspended.combineLatest(motion.$energySavingActive)
            .removeDuplicates { $0 == $1 }.sink { [weak self] suspended, saving in
            guard let self else { return }
            self.suspended = suspended
            self.energySavingActive = saving
            self.updatePolling()
        }
    }
    private func updatePolling() {
        pollTask?.cancel()
        pollTask = nil
        bridgeReachable = false
        localReadOnly = false
        localQueue = false
        if energySavingActive && enabled {
            previewTask?.cancel(); previewTask = nil
            preview = nil
            stability.reset()
            connected = false; replyToken = nil; lastSuccess = .distantPast
            hideRequestsImmediately()
            return
        }
        guard enabled && !suspended else {
            previewTask?.cancel(); previewTask = nil
            tasks = []; preview = nil; stability.reset()
            connected = false; replyToken = nil
            fuel = nil; lastSuccess = .distantPast
            return
        }
        pollTask = Task { [weak self] in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 2
            configuration.timeoutIntervalForResource = 3
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            while !Task.isCancelled {
                // Keep pending requests current while focus suppresses their presentation.
                guard let self, self.enabled, !self.energySavingActive, !self.suspended else { return }
                var receivedSnapshot = false
                do {
                    let (data, response) = try await session.data(from: URL(string: "http://127.0.0.1:19427/state")!)
                    try Task.checkCancellation()
                    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 256_000 else { throw URLError(.badServerResponse) }
                    let snapshot = try JSONDecoder().decode(CodexSnapshot.self, from: data)
                    receivedSnapshot = true
                    if !self.bridgeReachable { self.bridgeReachable = true }
                    // Quota has its own freshness; a task-owner disconnect cannot invalidate it.
                    let fuel = [snapshot.fuel, self.fuel].compactMap { $0 }.first { $0.valid(at: .now) }
                    if self.fuel != fuel { self.fuel = fuel }
                    guard snapshot.connected, snapshot.fresh(at: .now) else { throw URLError(.cannotConnectToHost) }
                    let local = snapshot.localReadOnly == true
                    if self.localReadOnly != local { self.localReadOnly = local }
                    let usesQueue = !local && snapshot.localQueue == true
                    if self.localQueue != usesQueue { self.localQueue = usesQueue }
                    self.fishQueue.update(snapshot, at: .now)
                    if self.fishQueueWaitingSince != self.fishQueue.waitingSince {
                        self.fishQueueWaitingSince = self.fishQueue.waitingSince
                    }
                    self.lastSuccess = .now
                    if self.replyToken != snapshot.replyToken { self.replyToken = snapshot.replyToken }
                    let tasks = snapshot.tasks.filter { UUID(uuidString: $0.id) != nil && ["running", "waiting"].contains($0.state) }
                    let stable = self.stability.update(tasks, at: .now, ended: (snapshot.idleTaskIds ?? []) + (snapshot.interruptedTaskIds ?? []))
                    let finished = Self.didFinishWork(previous: self.tasks, current: stable,
                                                      confirmedIdle: snapshot.idleTaskIds ?? [], continuousConnection: self.connected)
                    self.reconcileRequests(stable)
                    if self.tasks != stable {
                        self.tasks = stable
                        Self.log.info("Task state updated: active=\(stable.filter(\.working).count, privacy: .public), waiting=\(stable.filter(\.waiting).count, privacy: .public)")
                    }
                    if finished && self.presentationEnabled && self.preview == nil {
                        self.completionSequence += 1
                        Self.log.info("Completion accepted: sequence=\(self.completionSequence, privacy: .public)")
                    }
                    if !self.connected {
                        self.connected = true
                        Self.log.info("Task bridge connected")
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    if self.bridgeReachable != receivedSnapshot { self.bridgeReachable = receivedSnapshot }
                    if self.localReadOnly { self.localReadOnly = false }
                    if self.localQueue { self.localQueue = false }
                    if self.connected {
                        self.connected = false
                        Self.log.info("Task bridge unavailable")
                    }
                    if self.fuel?.valid(at: .now) == false { self.fuel = nil }
                    // Retain the presentation for short transport failures; never indefinitely.
                    if Date.now.timeIntervalSince(self.lastSuccess) >= 5 {
                        if !self.tasks.isEmpty { self.tasks = [] }
                        self.stability.reset()
                    }
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
    func demonstrate(_ state: String?) {
        guard !energySavingActive && !immersiveFocusEnabled else { return }
        previewTask?.cancel()
        if state == "waiting" { previewCount = 1 }
        preview = state
        if state != nil {
            enabled = true
            previewTask = Task {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                preview = nil
            }
        }
    }
    func open(_ task: CodexTask) {
        guard preview == nil, let url = task.url else { return }
        guard NSWorkspace.shared.open(url) else {
            navigationError = String(localized: "Couldn’t open Codex. Check that it’s installed.")
            return
        }
        navigationError = nil
    }
    func submit(_ answer: String, for task: CodexTask) {
        let answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard presentationEnabled, preview == nil, canSend, CodexQuestion.validAnswer(answer),
              let question = task.question, question.canReply,
              pending.contains(where: { $0.identity == task.identity && $0.question == question }),
              let replyToken, !submitting.contains(task.identity) else { return }
        submitting.insert(task.identity)
        replyErrors[task.identity] = nil
        Task { @MainActor in
            do {
                var request = URLRequest(url: URL(string: "http://127.0.0.1:19427/answer")!)
                request.httpMethod = "POST"
                request.timeoutInterval = 25
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(replyToken, forHTTPHeaderField: "X-Notch-Token")
                request.httpBody = try JSONSerialization.data(withJSONObject: [
                    "hostId": task.hostId ?? "local", "taskId": task.id,
                    "questionId": question.id, "answer": answer
                ])
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
                    throw NSError(domain: "CodexAnswer", code: 1, userInfo: [NSLocalizedDescriptionKey: error?["error"] ?? String(localized: "Couldn’t send. Try again.")])
                }
                guard let receipt = try? JSONDecoder().decode([String: Bool].self, from: data),
                      receipt["accepted"] == true else { throw URLError(.cannotParseResponse) }
                if receipt["queued"] == true {
                    guard submitting.contains(task.identity) else { return }
                    queued.insert(task.identity)
                    if editingRequestID == task.identity { endAnswerEditing() }
                    try await Task.sleep(for: .milliseconds(900))
                    if queued.remove(task.identity) != nil {
                        removeRequest(task)
                        submitting.remove(task.identity)
                        answerDrafts[task.identity] = nil
                    }
                    return
                }
                // One bounded acknowledgement wait, no extra polling or automatic resend.
                try await Task.sleep(for: .seconds(12))
                if submitting.contains(task.identity) {
                    replyErrors[task.identity] = String(localized: "Sent. Check Codex before replying again.")
                }
            } catch {
                guard submitting.remove(task.identity) != nil else { return }
                replyErrors[task.identity] = error is URLError
                    ? String(localized: "Couldn’t send. Check the connection and retry.") : error.localizedDescription
            }
        }
    }

    static func shouldDismissRequests(enabled: Bool, preview: String?, connected: Bool, pendingCount: Int) -> Bool {
        if !enabled { return true }
        if let preview { return preview != "waiting" }
        // A disconnected bridge cannot confirm that the user resolved a request.
        return connected && pendingCount == 0
    }
    private func releaseResolvedPanelIfHidden() {
        guard Self.shouldDismissRequests(enabled: enabled, preview: preview, connected: connected, pendingCount: pending.count),
              let panel = window, !panel.isVisible, !genie.isAnimating else { return }
        // Keep warm reopening while reminders remain; release the rendered tree when the queue is done.
        panel.initialFirstResponder = nil
        panel.contentView = nil
        panel.close()
        window = nil
    }
    private func dismissResolvedRequests() {
        guard !energySavingActive && !immersiveFocusEnabled else { hideRequestsImmediately(); return }
        let resolved = Self.shouldDismissRequests(enabled: enabled, preview: preview, connected: connected, pendingCount: pending.count)
        if resolved { releaseResolvedPanelIfHidden() }
        else if window != nil, let current = keyboardRequest, keyboardRequestID != current.identity {
            keyboardRequestID = current.identity
        }
        if resolved {
            guard window?.isVisible == true, cardPresented else { return }
            closeRequests()
            automaticCordDismiss = window?.isVisible == true
        } else if automaticCordDismiss && window?.isVisible == true && waiting && !suspended {
            automaticCordDismiss = false
            showRequests(anchor: cardSource)
        }
    }

    private func hideRequestsImmediately() {
        panelTask?.cancel(); panelTask = nil
        genie.cancel()
        cardAnimating = false; cardPresented = false
        automaticCordDismiss = false
        editingRequestID = nil
        window?.orderOut(nil)
        window?.initialFirstResponder = nil
        window?.contentView = nil
        window?.close()
        window = nil
    }

    func openRequestsFromKeyboard() {
        guard waiting, !suspended, !CodexShortcuts.shared.isRecording else { return }
        if let window, window.isVisible, cardPresented {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let anchor = reminderAnchor() else { return }
        showRequests(anchor: CodexPullCordButton.topAnchor(view: anchor))
    }

    private func reminderAnchor() -> NSView? {
        let identifier = "codex-cord-anchor"
        func findAnchor(_ view: NSView) -> NSView? {
            if view.identifier?.rawValue == identifier, !view.isHiddenOrHasHiddenAncestor { return view }
            return view.subviews.lazy.compactMap { findAnchor($0) }.first
        }
        let candidates = NSApp.windows.filter { $0.isVisible }.compactMap { $0.contentView.flatMap(findAnchor) }
        return candidates.first { $0.window?.screen?.frame.contains(NSEvent.mouseLocation) == true } ?? candidates.first
    }
    private func pointerOverReminder() -> Bool {
        guard waiting, let anchor = reminderAnchor(), let owner = anchor.window else { return false }
        return owner.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(NSEvent.mouseLocation)
    }

    func setAnswerText(_ text: String, for task: CodexTask) {
        guard editingRequestID == task.identity, !submitting.contains(task.identity) else { return }
        var draft = answerDrafts[task.identity] ?? CodexAnswerDraft()
        draft.text = text
        if let index = draft.selection, task.question?.options.indices.contains(index) != true
            || task.question?.options[index] != text { draft.selection = nil }
        answerDrafts[task.identity] = draft
    }
    func beginAnswerEditing(_ task: CodexTask) {
        guard task.question?.canReply == true, !submitting.contains(task.identity) else { return }
        keyboardRequestID = task.identity
        if var draft = answerDrafts[task.identity], draft.selection != nil, !draft.customText.isEmpty {
            draft.text = draft.customText
            draft.selection = nil
            answerDrafts[task.identity] = draft
        }
        editingRequestID = task.identity
    }
    func endAnswerEditing() {
        window?.makeFirstResponder(window?.contentView)
        editingRequestID = nil
    }
    func selectOption(_ index: Int, for task: CodexTask, toggle: Bool = true) {
        guard let question = task.question, question.canReply, !submitting.contains(task.identity),
              question.options.indices.contains(index) else { return }
        keyboardRequestID = task.identity
        endAnswerEditing()
        var draft = answerDrafts[task.identity] ?? CodexAnswerDraft()
        let custom = draft.select(index, options: question.options, toggle: toggle)
        answerDrafts[task.identity] = draft
        if custom { beginAnswerEditing(task) }
    }
    func sendAnswer(for task: CodexTask) {
        let answer = (answerDrafts[task.identity]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitting.contains(task.identity), task.question?.canReply == true,
              CodexQuestion.validAnswer(answer), canSend, keyboardRequest?.identity == task.identity else { return }
        endAnswerEditing()
        if preview != nil { answerDrafts[task.identity] = nil; removePreviewRequest() }
        else { submit(answer, for: task) }
    }
    @discardableResult
    func handleShortcut(_ action: CodexShortcutAction) -> Bool {
        guard window?.isKeyWindow == true, cardPresented else { return false }
        if action == .close { closeRequests(); return true }
        guard waiting else { return true }
        if action == .ignoreAll { endAnswerEditing(); clearRequests(); return true }
        guard let current = keyboardRequest else { return true }
        switch action {
        case .ignoreCurrent:
            endAnswerEditing()
            if preview != nil { removePreviewRequest() } else { removeRequest(current) }
        case .nextRequest, .previousRequest:
            let rows = displayedRequests
            let index = rows.firstIndex { $0.identity == current.identity } ?? 0
            endAnswerEditing()
            keyboardRequestID = rows[(index + (action == .nextRequest ? 1 : rows.count - 1)) % rows.count].identity
        default:
            guard let question = current.question, question.canReply, !submitting.contains(current.identity) else { return true }
            let draft = answerDrafts[current.identity] ?? CodexAnswerDraft()
            switch action {
            case .confirm:
                switch draft.confirmation(editing: editingRequestID == current.identity) {
                case .edit: beginAnswerEditing(current)
                case .cancelEditing: endAnswerEditing()
                case .submit: sendAnswer(for: current)
                case .none: break
                }
            case .nextOption, .previousOption:
                guard !question.options.isEmpty else { return true }
                let count = question.options.count
                let index = draft.selection.map { ($0 + (action == .nextOption ? 1 : count - 1)) % count }
                    ?? (action == .nextOption ? 0 : count - 1)
                selectOption(index, for: current, toggle: false)
            default:
                if let index = action.optionIndex { selectOption(index, for: current) }
            }
        }
        return true
    }
    func closeRequests() {
        guard window?.isVisible == true, cardPresented else { return }
        endAnswerEditing()
        cardPresented = false
        automaticCordDismiss = false
        panelTask?.cancel(); panelTask = nil
        if window?.alphaValue == 0 && !genie.isAnimating {
            window?.orderOut(nil)
            window?.alphaValue = 1
            releaseResolvedPanelIfHidden()
            return
        }
        animateCord(showing: false)
    }

    func prepareRequests() {
        guard window == nil, presentationEnabled, !suspended, waiting else { return }
        let panel = CodexRequestPanel(contentRect: NSRect(x: 0, y: 0, width: 516, height: 536),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
        panel.onCancel = { [weak self] in self?.closeRequests() }
        panel.onShortcut = { [weak self] action in self?.handleShortcut(action) ?? false }
        panel.isEditingAnswer = { [weak self] in self?.editingRequestID != nil }
        panel.keepOpenOnResign = { [weak self] in self?.pointerOverReminder() == true }
        panel.title = String(localized: "Codex request")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Avoid a second AppKit animation over the Genie transition.
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = CodexRequestsHost(rootView: CodexRequests(activity: self))
        panel.initialFirstResponder = panel.contentView
        window = panel
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    func showRequests(anchor: CGPoint) {
        guard presentationEnabled, !suspended, waiting else { return }
        navigationError = nil
        endAnswerEditing()
        keyboardRequestID = displayedRequests.first?.identity
        if window?.isVisible == true {
            if cardPresented { closeRequests(); return }
            panelTask?.cancel(); panelTask = nil
            cardPresented = true
            automaticCordDismiss = false
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            animateCord(showing: true)
            return
        }
        panelTask?.cancel(); panelTask = nil
        genie.cancel()
        cardAnimating = false
        automaticCordDismiss = false
        cardSource = anchor
        cardPresented = true
        prepareRequests()
        guard let window else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.alphaValue = reduced ? 1 : 0
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? NSScreen.main
        if let screen {
            // Keep the expansion attached to the clicked reminder's screen-space anchor.
            let bounds = screen.visibleFrame
            let x = max(bounds.minX, min(bounds.maxX - window.frame.width, anchor.x - window.frame.width / 2))
            // The panel's transparent shadow margin is also the space for the reeled-in fish.
            let y = max(bounds.minY, min(screen.frame.maxY, anchor.y) - window.frame.height)
            window.setFrameOrigin(NSPoint(x: x, y: y))
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard !reduced else { return }
        panelTask = Task { @MainActor in
            do {
                await Task.yield()
                try Task.checkCancellation()
                // SwiftUI can mount its field editor after makeKeyAndOrderFront.
                if editingRequestID == nil { window.makeFirstResponder(window.contentView) }
                animateCord(showing: true)
                panelTask = nil
            } catch { }
        }
    }

    private func animateCord(showing: Bool) {
        guard let window, let host = window.contentView else { return }
        let point = host.convert(window.convertPoint(fromScreen: cardSource), from: nil)
        let anchorY = host.isFlipped ? point.y : host.bounds.height - point.y
        let source = CGPoint(x: point.x, y: anchorY + CodexPullCordArtwork.openFishTail)
        let rect = CGRect(origin: .zero, size: host.bounds.size)
        let finish = { [weak self] in
            guard let self, self.cardPresented == showing else { return }
            self.cardAnimating = false
            self.automaticCordDismiss = false
            if !showing {
                self.window?.orderOut(nil)
                self.releaseResolvedPanelIfHidden()
            }
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            genie.cancel()
            cardAnimating = false
        } else {
            cardAnimating = genie.animate(host: host, snapshotRect: rect, source: source, showing: showing, completion: finish)
        }
        window.alphaValue = 1
        if !cardAnimating { finish() }
    }
}

// Keep initial keyboard focus on the card instead of AppKit's first editable field.
private final class CodexRequestsHost: NSHostingView<CodexRequests> {
    override var acceptsFirstResponder: Bool { true }
}

private class CodexRequestPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // The transparent transition area must reach the notch above the menu-bar safe area.
        frameRect
    }
    var onCancel: (() -> Void)?
    var onShortcut: ((CodexShortcutAction) -> Bool)?
    var isEditingAnswer: () -> Bool = { false }
    var keepOpenOnResign: () -> Bool = { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, CodexKeyBinding(event: event).isNewline,
           isEditingAnswer(), let editor = firstResponder as? NSTextView,
           editor.isEditable, !editor.hasMarkedText() {
            // A multiline field editor otherwise treats Return as an editing command.
            if !event.isARepeat { editor.insertText("\n", replacementRange: editor.selectedRange()) }
            return
        }
        if event.type == .keyDown, let action = CodexShortcuts.shared.action(for: event) {
            let editor = firstResponder as? NSTextView
            // Let the text system commit marked text and keep number/navigation keys as typing.
            if editor?.hasMarkedText() != true,
               editor == nil || !isEditingAnswer() || [.confirm, .close, .ignoreCurrent, .ignoreAll, .nextRequest, .previousRequest].contains(action) {
                if event.isARepeat { return }
                if onShortcut?(action) == true { return }
            }
        }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) {
        // Configured key events are handled in sendEvent; unbound Escape must stay unbound.
        if NSApp.currentEvent?.type != .keyDown { onCancel?() }
    }
    override func resignKey() {
        super.resignKey()
        if !keepOpenOnResign() { onCancel?() }
    }
}

struct CodexActivitySettings: View {
    @Bindable private var activity = CodexActivity.shared
    var body: some View {
        Toggle(isOn: $activity.enabled) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Codex rocket and reminders")
                Text(activity.status).font(.caption).foregroundStyle(.secondary)
            }
        }
        if activity.enabled {
            if activity.presentationEnabled && activity.preview == nil {
                if activity.localQueue {
                    Label("Card replies go to the original chat. During active work, Codex reads them next turn.", systemImage: "tray.and.arrow.down")
                        .font(.caption).foregroundStyle(.secondary)
                } else if activity.localReadOnly {
                    Label("Local tasks are read-only. Answer requests in Codex.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                CodexPullCordArtwork(stretch: 0, isOpen: false, count: 1)
                    .frame(width: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Little fish").fontWeight(.medium)
                    Text("Click the fish to open or close a pending request.")
                        .font(.callout)
                    Text("The fish slows after 2 minutes, goes still after 10, and turns into a skeleton after 20. Resolving a request resets the timer.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Text("The flame shows reasoning effort. Speed lines appear at high effort and above.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
