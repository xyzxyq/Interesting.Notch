import SwiftUI
import AppKit

@main @MainActor struct CodexNotchChecks {
    static func main() throws {
        let activeQuestion = try JSONDecoder().decode(CodexTask.self, from: Data(#"{"id":"11111111-1111-1111-1111-111111111111","title":"test","state":"waiting","isRunning":true}"#.utf8))
        assert(activeQuestion.waiting && activeQuestion.working)
        var blockedQuestion = activeQuestion
        blockedQuestion.isRunning = false
        assert(blockedQuestion.waiting && !blockedQuestion.working)
        assert(CodexActivity.shouldShowRocket(enabled: true, running: true))
        assert(CodexActivity.shouldShowRocket(enabled: true, running: activeQuestion.working))
        assert(!CodexActivity.shouldShowRocket(enabled: true, running: false))
        assert(!CodexActivity.shouldShowRocket(enabled: false, running: true))
        let runningTask = CodexTask(id: activeQuestion.id, title: "test", state: "running", detail: nil)
        assert(CodexActivity.didFinishWork(previous: [runningTask], current: [], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(!CodexActivity.didFinishWork(previous: [runningTask], current: [activeQuestion], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(CodexActivity.didFinishWork(previous: [activeQuestion], current: [], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(CodexActivity.didFinishWork(previous: [activeQuestion], current: [blockedQuestion], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(!CodexActivity.didFinishWork(previous: [activeQuestion], current: [blockedQuestion], confirmedIdle: [], continuousConnection: true))
        assert(!CodexActivity.didFinishWork(previous: [blockedQuestion], current: [blockedQuestion], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(!CodexActivity.didFinishWork(previous: [runningTask], current: [], confirmedIdle: [runningTask.identity], continuousConnection: false))
        assert(!CodexActivity.didFinishWork(previous: [], current: [], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(!CodexActivity.didFinishWork(previous: [runningTask, blockedQuestion], current: [runningTask], confirmedIdle: [runningTask.identity], continuousConnection: true))
        assert(!CodexActivity.didFinishWork(previous: [runningTask], current: [], confirmedIdle: [], continuousConnection: true))
        assert(CodexCompletionCue.flameOutDuration > 0 && CodexCompletionCue.ribbonDuration > 0)
        assert(CodexCompletionCue.ribbonDuration == 1.5)
        for index in 0..<CodexCompletionCue.particleCount {
            assert(CodexCompletionCue.particle(index, at: -0.1).opacity == 0)
            assert(CodexCompletionCue.particle(index, at: 0).opacity == 0)
            assert(CodexCompletionCue.particle(index, at: 0.4).opacity > 0.9)
            assert(CodexCompletionCue.particle(index, at: 1.5).opacity == 0)
            var previousX = 0.0
            for elapsed in stride(from: 0.0, through: 1.5, by: 0.025) {
                let piece = CodexCompletionCue.particle(index, at: elapsed)
                assert(piece.position.x.isFinite && piece.position.y.isFinite)
                assert((0...1).contains(piece.opacity))
                assert(piece.position.x >= -1 && piece.position.x < 186)
                assert(piece.position.y > -12 && piece.position.y < 226)
                assert(abs(piece.position.x - previousX) < 10)
                previousX = piece.position.x
            }
        }

        assert(CodexActivity.shouldDismissRequests(enabled: true, preview: nil, connected: true, pendingCount: 0))
        assert(!CodexActivity.shouldDismissRequests(enabled: true, preview: nil, connected: true, pendingCount: 1))
        assert(!CodexActivity.shouldDismissRequests(enabled: true, preview: nil, connected: false, pendingCount: 0))
        assert(!CodexActivity.shouldDismissRequests(enabled: true, preview: "waiting", connected: true, pendingCount: 0))
        assert(CodexActivity.shouldDismissRequests(enabled: true, preview: "running", connected: false, pendingCount: 0))
        assert(CodexActivity.shouldDismissRequests(enabled: false, preview: nil, connected: false, pendingCount: 1))
        assert(CodexActivity.modelLabel("gpt-5.6-luna", effort: "medium") == "5.6-Luna mid")
        assert(CodexActivity.modelLabel("gpt-5.6-terra", effort: "medium") == "5.6-Terra mid")
        assert(CodexActivity.modelLabel("gpt-5.6-sol", effort: "high") == "5.6-Sol high")
        assert(CodexActivity.modelLabel("gpt-6-astra", effort: "ultra") == "Astra ultra")
        assert(CodexActivity.modelLabel("gpt-5.5", effort: "medium") == "5.5 mid")
        let fuel = CodexFuel(remainingPercent: 13, windowMinutes: 10080, resetsAt: 1000, updatedAt: 100)
        assert(fuel.valid(at: Date(timeIntervalSince1970: 110)))
        assert(!fuel.valid(at: Date(timeIntervalSince1970: 251)))
        assert(!fuel.valid(at: Date(timeIntervalSince1970: 90)))
        assert(!CodexFuel(remainingPercent: .nan, windowMinutes: 300, resetsAt: 1000, updatedAt: 100).valid(at: Date(timeIntervalSince1970: 110)))
        assert(!CodexFuel(remainingPercent: 50, windowMinutes: 60, resetsAt: 1000, updatedAt: 100).valid(at: Date(timeIntervalSince1970: 110)))
        let id = "01a09362-3f79-7bf3-ba10-7a8bd1c1c2d7"
        let task = CodexTask(id: id, title: "Codex task", state: "waiting", detail: nil)
        var multiQuestion = task
        multiQuestion.pendingQuestionIds = ["question-a", "question-b"]
        let reminders = CodexActivity.reminders(in: [multiQuestion])
        assert(reminders.count == 2 && reminders[0].identity != reminders[1].identity)
        let seen: Set<String> = [reminders[0].identity]
        assert(CodexActivity.unread(reminders, excluding: seen).count == 1)
        assert(CodexActivity.unread(reminders, excluding: Set(reminders.map(\.identity))).isEmpty)
        assert(CodexActivity.unread(reminders, excluding: seen).first?.identity == reminders[1].identity)
        // Deleting one reminder must not hide another host or a new question in the same task.
        var remoteReminder = reminders[0]
        remoteReminder.hostId = "remote"
        var nextReminder = reminders[0]
        nextReminder.requestId = "question-new"
        assert(CodexActivity.unread([reminders[0], reminders[1], remoteReminder, nextReminder], excluding: seen)
            .map(\.identity) == [reminders[1], remoteReminder, nextReminder].map(\.identity))
        multiQuestion.pendingQuestionIds = ["question-b"]
        assert(CodexActivity.reminders(in: [multiQuestion]).count == 1)
        assert(CodexActivity.retainedReadReminders(seen, tasks: [multiQuestion]).isEmpty,
               "Resolved request must not leave a permanent hidden reminder")
        assert(CodexActivity.retainedReadReminders([task.identity], tasks: [task]) == [task.identity])
        assert(CodexActivity.retainedReadReminders([task.identity], tasks: []).isEmpty,
               "A later approval in the same task must be visible again")
        let nativeQuestion = CodexQuestion(id: "approval", title: "Confirm", options: [], replyable: false)
        assert(!nativeQuestion.canReply)
        assert(CodexQuestion(id: "async", title: "Choose", options: ["A"]).canReply)
        var stability = CodexTaskStability()
        let base = Date(timeIntervalSince1970: 100)
        assert(stability.update([task], at: base) == [task])
        assert(stability.update([], at: base.addingTimeInterval(1)) == [task])
        let resumed = CodexTask(id: id, title: "Codex task", state: "running", detail: nil)
        assert(stability.update([resumed], at: base.addingTimeInterval(1.5)) == [task])
        assert(stability.update([resumed], at: base.addingTimeInterval(2)) == [resumed])
        assert(stability.update([], at: base.addingTimeInterval(4)) == [])
        assert(stability.update([resumed, task], at: base.addingTimeInterval(5)) == [task])
        stability.reset()
        assert(stability.update([], at: base.addingTimeInterval(5.1)) == [])
        let phase = MusicEdgePhase()
        phase.update(target: 0.4, paused: false, at: base)
        assert(abs(phase.value(at: base.addingTimeInterval(2)) - 0.8) < 0.0001)
        phase.update(target: 1, paused: false, at: base.addingTimeInterval(2))
        assert(abs(phase.value(at: base.addingTimeInterval(2)) - 0.8) < 0.0001)
        phase.update(target: 1, paused: true, at: base.addingTimeInterval(3))
        let frozen = phase.value(at: base.addingTimeInterval(3))
        assert(phase.value(at: base.addingTimeInterval(300)) == frozen)
        phase.update(target: 1, paused: false, at: base.addingTimeInterval(300))
        assert(phase.value(at: base.addingTimeInterval(300)) == frozen)
        assert(CodexActivity.modelLabel("gpt-5.5", effort: nil) == "5.5")
        assert(task.waiting && task.url?.absoluteString == "codex://threads/\(id)")
        assert(CodexTask(id: "../settings?x=1", title: "", state: "running", detail: nil).url == nil)
        assert(CodexThrust.frameInterval(lowPower: false) == 1.0 / 20)
        assert(CodexThrust.frameInterval(lowPower: true) == 1.0 / 10)
        for value in [-1, 0, 100, 101, Double.nan] {
            let sample = CodexFuel(remainingPercent: value, windowMinutes: 10080, resetsAt: 1000, updatedAt: 100)
            assert(sample.valid(at: Date(timeIntervalSince1970: 110)) == (value == 0 || value == 100))
        }
        assert(CodexThrust.levels.count == 7 && CodexThrust.levels.count == CodexThrust.labels.count)
        for level in 1..<CodexThrust.levels.count {
            assert(CodexThrust.length(level) > CodexThrust.length(level - 1))
            assert(CodexThrust.speed(level) > CodexThrust.speed(level - 1))
        }
        let wakeRect = CGRect(x: 48, y: 48, width: 280, height: 32)
        for lane in 0..<5 {
            for side in [-1.0, 1.0] {
                let start = CodexThrust.wakePoint(0, lane: lane, side: side, rect: wakeRect)
                assert(start == CGPoint(x: wakeRect.minX, y: wakeRect.midY))
                var lastX = start.x
                for t in stride(from: 0.0, through: 1, by: 0.01) {
                    let point = CodexThrust.wakePoint(t, lane: lane, side: side, rect: wakeRect)
                    assert(point.x >= wakeRect.minX && point.x >= lastX)
                    assert((point.y - wakeRect.midY) * side >= 0)
                    lastX = point.x
                }
            }
        }
        let running = CodexTask(id: "running", title: "", state: "running", detail: nil, reasoningEffort: "ultra", model: "gpt-6-astra")
        let persistent = CodexTask(id: "persistent", title: "", state: "running", detail: nil, reasoningEffort: "persistent")
        assert(CodexActivity.effort(for: [running, task]) == 5)
        assert(CodexActivity.effort(for: [running, persistent]) == 6)
        assert(CodexActivity.effort(for: [persistent, running]) == 6)
        assert(CodexActivity.effort(for: []) == -1)
        var ended = CodexTaskStability()
        _ = ended.update([running, persistent], at: base)
        assert(ended.update([], at: base.addingTimeInterval(0.1), ended: [persistent.identity]) == [running])
        assert(ended.update([], at: base.addingTimeInterval(0.2), ended: [running.identity]).isEmpty)
        let now = Date(timeIntervalSince1970: 100)
        assert(CodexSnapshot(connected: true, tasks: [task], updatedAt: 98).fresh(at: now))
        assert(!CodexSnapshot(connected: true, tasks: [], updatedAt: 50).fresh(at: now))
        assert(!CodexSnapshot(connected: true, tasks: [], updatedAt: 120).fresh(at: now))
        assert(!CodexSnapshot(connected: true, tasks: [], updatedAt: .nan).fresh(at: now))
        let rect = CGRect(x: 100, y: 30, width: 260, height: 32)
        for i in 0...20 {
            let shape = NotchShape(rocket: CGFloat(i) / 20)
            let path = shape.path(in: rect)
            assert(path.contains(CGPoint(x: rect.midX, y: rect.midY)))
            assert(path.boundingRect.minX.isFinite)
            assert(path.boundingRect.maxY <= rect.maxY + 0.001)
            assert(path.boundingRect.width < 310)
        }
        let rocket = NotchShape(rocket: 1).path(in: rect)
        assert(abs(rocket.boundingRect.minX - rect.minX) < 0.01)
        assert(abs(rocket.boundingRect.maxX - rect.maxX) < 0.01)
        assert(abs(rocket.boundingRect.width - rect.width) < 0.01)
        let noseEnd = rect.minX + NotchShape.rocketCoordinate(0, width: rect.width, height: rect.height)
        let nozzle = rect.minX + NotchShape.rocketCoordinate(rect.width + rect.height * 0.182, width: rect.width, height: rect.height)
        assert(rocket.contains(CGPoint(x: nozzle - 0.5, y: rect.midY)))
        assert(!rocket.contains(CGPoint(x: nozzle + 0.5, y: rect.midY)))
        for x in stride(from: rect.maxX - 12, to: rect.maxX, by: 0.5) {
            for y in stride(from: 0.3, to: rect.height / 2, by: 0.7) {
                assert(rocket.contains(CGPoint(x: x, y: rect.minY + y)) == rocket.contains(CGPoint(x: x, y: rect.maxY - y)))
            }
        }
        // Keep a tapered nose with only a small rounding at the tip.
        assert(rocket.contains(CGPoint(x: rect.minX + 2, y: rect.midY - 2)))
        assert(rocket.contains(CGPoint(x: rect.minX + 2, y: rect.midY + 2)))
        assert(!rocket.contains(CGPoint(x: rect.minX + 1, y: rect.midY - 6)))
        for x in stride(from: rect.minX + 0.3, to: noseEnd, by: 0.7) {
            for y in stride(from: 0.3, to: rect.height / 2, by: 0.7) {
                assert(rocket.contains(CGPoint(x: x, y: rect.minY + y)) == rocket.contains(CGPoint(x: x, y: rect.maxY - y)))
            }
        }
        // The central hardware area remains opaque at every step of the morph.
        for i in 0...10 {
            let path = NotchShape(rocket: CGFloat(i) / 10).path(in: rect)
            for x in stride(from: 125.0, through: 335.0, by: 10) {
                for y in stride(from: 32.0, through: 59.0, by: 3) { assert(path.contains(CGPoint(x: x, y: y))) }
            }
        }
        let housing = CGSize(width: 179, height: 32)
        let shape = NotchShape(rocket: 1)
        func body(_ level: Int, height: CGFloat) -> some View {
            shape.fill(.black)
                .overlay { CodexRocketSurface(shape: shape, effort: level, housing: housing, compactHeight: height) }
                .overlay { CodexFlame(active: true, effort: level, compactHeight: height) }
                .frame(width: 261, height: height)
        }
        // Match the native display's 179 × 32 pt camera mask, including custom island heights.
        for height: CGFloat in [15, 26, 32, 33, 38, 45] {
            for level in [5, 6] {
                let sample = ImageRenderer(content: body(level, height: height)
                    .frame(height: 52, alignment: .top))
                sample.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: sample.cgImage!)
                let throat = NotchShape.rocketCoordinate(261 + height * 0.182, width: 261, height: height)
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                    for x in stride(from: 0, to: Int(throat * 2), by: 3) {
                        let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                        if c.alphaComponent > 0.5 {
                            // Near black, a single quantization step can look fully saturated.
                            let spread = max(c.redComponent, c.greenComponent, c.blueComponent)
                                - min(c.redComponent, c.greenComponent, c.blueComponent)
                            assert(spread < 0.012, "Only the flame may carry colour")
                        }
                    }
                }
                if height == housing.height {
                    for x in 38...505 {
                        for y in [0, 63] {
                            let edge = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                            assert(edge.alphaComponent > 0.95 && edge.brightnessComponent < 0.5,
                                   "Both sides must meet the black body without a step")
                        }
                        assert(bitmap.colorAt(x: x, y: 64)!.alphaComponent < 0.02, "No extra rail below the camera")
                    }
                }
                for x in stride(from: 83, through: 439, by: 4) {
                    for y in [0, 4, 30, 60, 63] {
                        let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                        assert(c.alphaComponent > 0.98 && c.brightnessComponent < 0.02,
                               "The camera mask must stay black even if the island is shorter")
                    }
                }
            }
        }
        assert(CodexThrust.engineScale(height: 32, compactHeight: 0) == 0)
        assert(CodexThrust.engineScale(height: 32, compactHeight: 32) == 1)
        assert(CodexThrust.engineScale(height: 48, compactHeight: 32) == 0.5)
        assert(CodexThrust.engineScale(height: 64, compactHeight: 32) == 0)
        var lengths: [Int] = []
        for level in [5, 6] {
            for height: CGFloat in [32, 48, 64, 108, 190] {
                let image = ImageRenderer(content: CodexFlame(active: true, effort: level, compactHeight: 32)
                    .frame(width: 261, height: height).padding(.trailing, 150))
                let plume = NSBitmapImageRep(cgImage: image.cgImage!)
                let length = (261..<411).filter { plume.colorAt(x: $0, y: Int(height / 2))!.alphaComponent > 0.1 }.count
                assert((length > 0) == (height < 64), "The flame must retract before the player expands")
                if height == 32 {
                    let c = plume.colorAt(x: 278, y: 12)!.usingColorSpace(.sRGB)!
                    assert(c.blueComponent > max(c.redComponent, c.greenComponent))
                    assert(level == 5 ? c.greenComponent > c.redComponent : c.redComponent > c.greenComponent)
                    lengths.append(length)
                }
            }
        }
        assert(lengths[0] > 48 && lengths[0] < lengths[1] && lengths[1] < 80)
        let view = VStack(alignment: .leading, spacing: 21) {
            ForEach(CodexThrust.levels.indices, id: \.self) { level in
                HStack(spacing: 20) {
                    Text(CodexThrust.labels[level])
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 68, alignment: .trailing)
                    body(level, height: 32)
                }
            }
        }
        .padding(24).padding(.trailing, 145)
        .background(Color(red: 0.16, green: 0.19, blue: 0.24))
        let fuels = HStack(spacing: 24) {
            ForEach([85.0, 13.0, 5.0], id: \.self) { value in
                VStack {
                    CodexFuelGauge(fuel: CodexFuel(remainingPercent: value, windowMinutes: 10080, resetsAt: 1000, updatedAt: 100))
                        .frame(width: 22, height: 22)
                    Text("\(Int(value))%").foregroundStyle(.white)
                }
            }
            CodexFuelGauge(fuel: nil).frame(width: 22, height: 22)
        }.padding(24).background(.black)
        let fuelRenderer = ImageRenderer(content: fuels)
        fuelRenderer.scale = 3
        let fuelBitmap = NSBitmapImageRep(cgImage: fuelRenderer.cgImage!)
        try fuelBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/codex-fuel-preview.png"))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { fatalError("render failed") }
        let bitmap = NSBitmapImageRep(cgImage: image)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/codex-notch-preview.png"))
        print("Codex state freshness, navigation, hardware mask and contour checks passed; preview rendered")
    }
}
