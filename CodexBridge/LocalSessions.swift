import Darwin
import Foundation
import SQLite3

// Current ChatGPT builds can write local turn events without serving the desktop IPC socket.
// Read only lifecycle markers and bounded, explicit questions. Replies go through Codex, never file writes.
struct LocalSessions {
    private struct Cursor {
        enum Phase { case unknown, active, completed, interrupted }
        var inode: ino_t = 0
        var offset: UInt64 = 0
        var modified = 0.0
        var phase = Phase.unknown
        var turnID = ""
        var pending: [String: (question: Object, created: Double)] = [:]
        var lastEvent = 0.0

        mutating func consume(_ line: Data, clock: ISO8601DateFormatter) {
            let header = String(decoding: line.prefix(180), as: UTF8.self)
            guard header.contains("event_msg") || header.contains("response_item") else { return }
            if header.contains("item_completed"), phase == .completed || phase == .interrupted { return }
            let lifecycle = ["task_started", "task_complete", "turn_aborted", "item_completed"].contains { header.contains($0) }
            guard lifecycle || (header.contains("function_call") && line.range(of: Data("request_user_input_async".utf8)) != nil)
                    || (header.contains("message") && line.range(of: Data("<send_user_message_question_reply>".utf8)) != nil),
                  let event = try? JSONSerialization.jsonObject(with: line) as? Object,
                  let date = clock.date(from: text(event["timestamp"])) else { return }
            let payload = object(event["payload"])
            let turn = text(payload["turn_id"])
            if text(event["type"]) == "event_msg", text(payload["type"]) != "task_started",
               !turnID.isEmpty, !turn.isEmpty, turn != turnID { return }
            switch (text(event["type"]), text(payload["type"])) {
            case ("event_msg", "task_started"):
                phase = .active
                turnID = turn
                // An answer may start the next turn before the remaining questions are answered.
            case ("event_msg", "item_completed"):
                // A long running turn can start before the initial tail.
                guard !turn.isEmpty else { return }
                turnID = turn
                phase = .active
            case ("event_msg", "task_complete"):
                phase = .completed
            case ("event_msg", "turn_aborted"):
                phase = .interrupted
                pending.removeAll()
            case ("response_item", "function_call"):
                let call = text(payload["call_id"])
                guard text(payload["name"]) == "request_user_input_async", !call.isEmpty, call.utf8.count <= 200,
                      let data = text(payload["arguments"]).data(using: .utf8),
                      let args = try? JSONSerialization.jsonObject(with: data) as? Object,
                      let questions = args["questions"] as? [Object] else { return }
                guard phase != .interrupted else { return }
                for (i, item) in questions.prefix(20).enumerated() where pending.count < 20 {
                    guard !text(item["title"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          let value = (Projection.questions([item], key: "questions") as? [Object])?.first,
                          let key = try? json(["request_user_input_async", call, i]) else { continue }
                    let id = String(decoding: key, as: UTF8.self)
                    var question = value
                    question["id"] = id
                    pending[id] = (question, date.timeIntervalSince1970)
                }
            case ("response_item", "message") where text(payload["role"]) == "user":
                for part in payload["content"] as? [Object] ?? [] {
                    for id in Projection.replyIDs(text(part["text"])) { pending.removeValue(forKey: id) }
                }
            default: return
            }
            lastEvent = date.timeIntervalSince1970
        }

        mutating func read(_ file: URL, clock: ISO8601DateFormatter) throws {
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw BridgeError.disconnected }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else {
                throw BridgeError.disconnected
            }
            let length = UInt64(info.st_size)
            let timestamp = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
            if inode != info.st_ino || length < offset || (length == offset && modified != timestamp) {
                self = Cursor()
                inode = info.st_ino
            }
            modified = timestamp
            guard offset < length else { return }
            // shortcut: read at most the last MiB after a restart or burst. Prefer live IPC for full history.
            let start = max(offset, length - min(length, 1_048_576))
            try handle.seek(toOffset: start)
            guard let data = try handle.read(upToCount: Int(length - start)) else { return }
            if start > offset { phase = .unknown; turnID = ""; pending.removeAll() }
            var position = start == offset ? 0 : (data.firstIndex(of: 10).map { $0 + 1 } ?? data.count)
            while let end = data[position...].firstIndex(of: 10) {
                consume(data[position..<end], clock: clock)
                position = end + 1
            }
            offset = start + UInt64(position)
        }
    }

    private var cursors: [String: Cursor] = [:]
    private let clock: ISO8601DateFormatter = {
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return clock
    }()

    mutating func read(home: URL, now: Double) -> (entries: [TaskKey: Entry], probeThread: String)? {
        let root = home.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        var db: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        let query = """
            SELECT id, rollout_path, model, model_provider, reasoning_effort FROM threads
            WHERE archived = 0 AND agent_role IS NULL ORDER BY updated_at DESC LIMIT 12
            """
        guard sqlite3_open_v2(home.appendingPathComponent("state_5.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        var next: [String: Cursor] = [:], entries: [TaskKey: Entry] = [:]
        func field(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            let id = field(0), path = field(1)
            guard UUID(uuidString: id) != nil, path.hasSuffix("-\(id).jsonl") else { continue }
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard url.path.hasPrefix(root), url.lastPathComponent.hasSuffix("-\(id).jsonl") else { continue }
            var cursor = cursors[id] ?? Cursor()
            do { try cursor.read(url, clock: clock) } catch { continue }
            cursor.pending = cursor.pending.filter { (-5..<3600).contains(now - $0.value.created) }
            next[id] = cursor
            let age = now - cursor.lastEvent
            guard age >= -5, age < 300 || !cursor.pending.isEmpty,
                  cursor.phase != .unknown || !cursor.pending.isEmpty else { continue }
            let pending = cursor.pending.keys.sorted().compactMap { cursor.pending[$0]?.question }
            let state: String
            switch cursor.phase {
            case .completed: state = "idle"
            case .interrupted: state = "interrupted"
            case .active where age < 300: state = "active"
            default: state = "waiting"
            }
            entries[TaskKey(host: "local", id: id)] = Entry(runtime: ["type": state], pending: pending,
                effort: bounded(field(4), 32), model: ["model": bounded(field(2), 100), "modelProvider": bounded(field(3), 64)],
                receivedAt: now)
        }
        guard step == SQLITE_DONE, let valid = next.first(where: { $0.value.lastEvent > 0 }) else { return nil }
        cursors = next
        return (entries, entries.keys.first?.id ?? valid.key)
    }
}
