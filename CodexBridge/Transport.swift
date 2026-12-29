import Foundation
import Darwin
import SQLite3

let maxFrame = 256 * 1024 * 1024
func monotonic() -> Double { ProcessInfo.processInfo.systemUptime }

private func waitForDescriptor(_ fd: Int32, _ events: Int16, until deadline: Double) throws {
    while true {
        let remaining = deadline - monotonic()
        guard remaining > 0 else { throw BridgeError.timeout }
        var p = pollfd(fd: fd, events: events, revents: 0)
        let result = Darwin.poll(&p, 1, Int32(min(Double(Int32.max), ceil(remaining * 1000))))
        if result < 0 && errno == EINTR { continue }
        if result == 0 { throw BridgeError.timeout }
        guard result > 0, p.revents & events != 0 else { throw BridgeError.disconnected }
        return
    }
}

final class Socket {
    let fd: Int32
    init(_ fd: Int32) throws {
        guard fd >= 0 else { throw BridgeError.disconnected }
        self.fd = fd
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    }
    deinit { Darwin.close(fd) }
    func read(until deadline: Double, maximum: Int = 65536) throws -> Data {
        while true {
            try waitForDescriptor(fd, Int16(POLLIN), until: deadline)
            var bytes = [UInt8](repeating: 0, count: maximum)
            let count = Darwin.recv(fd, &bytes, bytes.count, 0)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            guard count > 0 else { throw BridgeError.disconnected }
            return Data(bytes.prefix(count))
        }
    }
    func write(_ data: Data, until deadline: Double) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < data.count {
                try waitForDescriptor(fd, Int16(POLLOUT), until: deadline)
                let count = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), data.count - offset, 0)
                if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard count > 0 else { throw BridgeError.disconnected }
                offset += count
            }
        }
    }
    func send(_ message: Object, until deadline: Double = monotonic() + 20) throws {
        let body = try json(message)
        guard body.count <= maxFrame else { throw BridgeError.invalid("Frame too large") }
        var length = UInt32(body.count).littleEndian
        var frame = withUnsafeBytes(of: &length) { Data($0) }
        frame.append(body)
        try write(frame, until: deadline)
    }
    static func unix(_ path: String) throws -> Socket {
        let sock = try Socket(Darwin.socket(AF_UNIX, SOCK_STREAM, 0))
        var address = sockaddr_un()
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw BridgeError.invalid("Socket path too long") }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(sock.fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { throw BridgeError.disconnected }
            try waitForDescriptor(sock.fd, Int16(POLLOUT), until: monotonic() + 20)
            var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(sock.fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { throw BridgeError.disconnected }
        }
        return sock
    }
}

struct Frames {
    private var buffer = Data()
    private var offset = 0
    mutating func append(_ data: Data) throws -> [Object] {
        buffer.append(data)
        var messages: [Object] = []
        while buffer.count - offset >= 4 {
            let size = Int(buffer.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) })
            guard size > 0, size <= maxFrame else { throw BridgeError.invalid("Invalid IPC frame") }
            guard buffer.count - offset >= size + 4 else { break }
            guard let message = try JSONSerialization.jsonObject(with: buffer.subdata(in: (offset + 4)..<(offset + 4 + size))) as? Object else { throw BridgeError.invalid("Invalid IPC message") }
            messages.append(message)
            offset += size + 4
        }
        // Compact once per receive, not once per message in a burst.
        if offset > 0 { buffer = Data(buffer.dropFirst(offset)); offset = 0 }
        return messages
    }
}

func recentTasks(home: URL) throws -> [TaskKey] {
    var db: OpaquePointer?, query: OpaquePointer?
    guard sqlite3_open_v2(home.appendingPathComponent("state_5.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
        if let db { sqlite3_close(db) }; throw BridgeError.invalid("Task database unavailable")
    }
    defer { sqlite3_finalize(query); sqlite3_close(db) }
    guard sqlite3_prepare_v2(db, "SELECT id FROM threads WHERE archived = 0 ORDER BY updated_at DESC LIMIT 100", -1, &query, nil) == SQLITE_OK else { throw BridgeError.invalid("Task query unavailable") }
    var result: [TaskKey] = []
    while sqlite3_step(query) == SQLITE_ROW {
        if let id = sqlite3_column_text(query, 0) { result.append(TaskKey(host: "local", id: String(cString: id))) }
    }
    // Desktop already records remote task hosts; only task IDs/host IDs leave this read.
    // ponytail: bootstrap 100 known remote tasks; use a supported live catalog if this ceiling matters.
    let data = try? Data(contentsOf: home.appendingPathComponent(".codex-global-state.json"))
    let state = object(data.flatMap { try? JSONSerialization.jsonObject(with: $0) })
    var hosts = object(state["thread-project-membership-host-ids"]).compactMapValues { $0 as? String }
    for (id, value) in object(state["thread-project-assignments"]) where hosts[id] == nil {
        hosts[id] = object(value)["hostId"] as? String
    }
    hosts = hosts.filter { UUID(uuidString: $0.key) != nil && !$0.value.isEmpty && $0.value != "local" && $0.value.utf8.count <= 256 }
    result += hosts.keys.sorted().suffix(100).map { TaskKey(host: hosts[$0]!, id: $0) }
    return result
}

func ipcRequest(home: URL, method: String, version: Int, params: Object, owner: String, host: String) throws -> Object {
    let socket = try Socket.unix(home.appendingPathComponent("ipc/ipc.sock").path)
    let deadline = monotonic() + 20
    var frames = Frames()
    try socket.send(["type": "request", "requestId": "reply-init", "method": "initialize", "version": 0,
                     "params": ["clientType": "interesting-notch-reply"]], until: deadline)
    let requestID = UUID().uuidString.lowercased()
    while true {
        for message in try frames.append(socket.read(until: deadline)) {
            if text(message["requestId"]) == "reply-init" {
                guard text(message["resultType"]) == "success" else { throw BridgeError.disconnected }
                var request: Object = ["type": "request", "requestId": requestID, "method": method,
                                       "version": version + (host == "local" ? 0 : 1), "params": params,
                                       "targetClientId": owner, "timeoutMs": 18000]
                if host != "local" { request["hostId"] = host }
                try socket.send(request, until: deadline)
            } else if text(message["type"]) == "response", text(message["requestId"]) == requestID { return message }
        }
    }
}

func codexBinary(environment: [String: String], applications: String = "/Applications") -> String? {
    // Current desktop bundles nest the CLI in CodexCLI.app; retain older layouts.
    let bundled = ["ChatGPT", "Codex"].flatMap { app in
        ["codex-cli/CodexCLI.app/Contents/MacOS/codex", "codex"].map {
            "\(applications)/\(app).app/Contents/Resources/\($0)"
        }
    }
    let candidates = environment["CODEX_BRIDGE_CODEX_PATH"].map { [$0] } ?? (bundled
        + (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/codex" }
    )
    return candidates.first { path in
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
            && !directory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }
}

// A short-lived client talks to the bundled CLI. Neither questions nor answers go in argv.
func appServer(home: URL, method: String, params: Object? = nil, timeout: Double = 5) throws -> Object {
    guard let binary = codexBinary(environment: ProcessInfo.processInfo.environment) else { throw BridgeError.disconnected }
    let process = Process(), input = Pipe(), output = Pipe(), exited = DispatchSemaphore(value: 0)
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = ["app-server"]
    process.environment = ProcessInfo.processInfo.environment.merging(["CODEX_HOME": home.path]) { _, new in new }
    process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
    process.terminationHandler = { _ in exited.signal() }
    try process.run()
    defer {
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if exited.wait(timeout: .now() + 0.15) == .timedOut, process.isRunning {
            process.terminate()
            if exited.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 0.5)
            }
        }
    }
    let deadline = monotonic() + timeout
    let reader = output.fileHandleForReading.fileDescriptor
    let writer = input.fileHandleForWriting.fileDescriptor
    guard fcntl(writer, F_SETFL, O_NONBLOCK) == 0 else { throw BridgeError.disconnected }
    func send(_ value: Object) throws {
        var data = try json(value); data.append(10)
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                try waitForDescriptor(writer, Int16(POLLOUT), until: deadline)
                let written = Darwin.write(writer, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if written < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard written > 0 else { throw BridgeError.disconnected }
                offset += written
            }
        }
    }
    var initialization: Object = ["clientInfo": ["name": "interesting_notch", "version": "1.0"]]
    if method.hasPrefix("thread/queue/") { initialization["capabilities"] = ["experimentalApi": true] }
    try send(["id": 1, "method": "initialize", "params": initialization])
    var initialized = false
    var buffer = Data()
    var bytes = [UInt8](repeating: 0, count: 65536)
    while monotonic() < deadline {
        try waitForDescriptor(reader, Int16(POLLIN), until: deadline)
        let count = Darwin.read(reader, &bytes, bytes.count)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { throw BridgeError.disconnected }
        buffer.append(contentsOf: bytes.prefix(count))
        guard buffer.count <= 2_000_000 else { throw BridgeError.disconnected }
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<newline]); buffer.removeSubrange(...newline)
            let message = object(try JSONSerialization.jsonObject(with: line))
            guard message["method"] == nil else { continue }
            if number(message["id"]) == 1, !initialized {
                guard message["error"] == nil, message["result"] is Object else { throw BridgeError.disconnected }
                initialized = true
                try send(["method": "initialized"])
                var request: Object = ["id": 2, "method": method]
                if let params { request["params"] = params }
                try send(request)
            } else if number(message["id"]) == 2, initialized {
                guard message["error"] == nil else { throw BridgeError.invalid("Codex 未接受请求，请在 Codex 中确认。") }
                guard let result = message["result"] as? Object else { throw BridgeError.disconnected }
                return result
            }
        }
    }
    throw BridgeError.timeout
}

func queueList(home: URL, threadID: String, probe: Bool = false) throws -> [Object] {
    let result = try appServer(home: home, method: "thread/queue/list",
                               params: ["threadId": threadID, "limit": probe ? 1 : 100], timeout: probe ? 2 : 5)
    guard let rows = result["data"] as? [Object], probe || text(result["nextCursor"]).isEmpty else {
        throw BridgeError.invalid("无法核对待发送的回复，请在 Codex 中查看。")
    }
    return rows
}

func readFuel(home: URL) -> (Object?, [Object]) {
    guard let result = try? appServer(home: home, method: "account/rateLimits/read", timeout: 20) else { return (nil, []) }
    let now = Date().timeIntervalSince1970
    let main = Projection.fuel(result, now: now), week = Projection.fuel(result, now: now, weekly: true)
    var windows: [Int: Object] = [:]
    for value in [main, week].compactMap({ $0 }) { windows[Int(number(value["windowMinutes"])!)] = value }
    return (main, windows.keys.sorted().compactMap { windows[$0] })
}

func serve(port: UInt16, bridge: Bridge) throws {
    let listener = try Socket(Darwin.socket(AF_INET, SOCK_STREAM, 0))
    var yes: Int32 = 1
    setsockopt(listener.fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian; address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener.fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard bound == 0, listen(listener.fd, 16) == 0 else { throw BridgeError.invalid("Loopback port unavailable") }
    _ = fcntl(listener.fd, F_SETFL, 0) // accept blocks until work arrives; no polling timer.
    let slots = DispatchSemaphore(value: 16)
    while true {
        let fd = accept(listener.fd, nil, nil)
        if fd < 0 && errno == EINTR { continue }
        guard fd >= 0 else { throw BridgeError.disconnected }
        guard slots.wait(timeout: .now()) == .success else { Darwin.close(fd); continue }
        DispatchQueue.global(qos: .utility).async {
            defer { slots.signal() }
            autoreleasepool {
                guard let socket = try? Socket(fd) else { return }
                try? handleHTTP(socket, port: port, bridge: bridge)
            }
        }
    }
}

func handleHTTP(_ socket: Socket, port: UInt16, bridge: Bridge) throws {
    let connectionDeadline = monotonic() + 30
    var buffer = Data()
    for requestIndex in 0..<32 {
        let deadline = min(connectionDeadline, monotonic() + (requestIndex == 0 ? 5 : 2.5))
        var headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
        while headerEnd == nil {
            buffer.append(try socket.read(until: deadline, maximum: 16384))
            headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
            guard (headerEnd?.upperBound ?? buffer.count) <= 16384 else { throw BridgeError.invalid("Headers too large") }
        }
        let split = headerEnd!
        guard split.upperBound <= 16384 else { throw BridgeError.invalid("Headers too large") }
        guard let header = String(data: buffer[..<split.lowerBound], encoding: .utf8) else { throw BridgeError.invalid("Invalid headers") }
        let lines = header.components(separatedBy: "\r\n"), request = lines[0].split(separator: " ")
        guard request.count == 3, ["HTTP/1.0", "HTTP/1.1"].contains(String(request[2])) else { throw BridgeError.invalid("Invalid request") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { throw BridgeError.invalid("Invalid header") }
            let key = line[..<colon].lowercased()
            guard headers[key] == nil else { throw BridgeError.invalid("Duplicate header") }
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        func respond(_ status: Int, _ value: Object, keepAlive: Bool = false) throws {
            var body = try json(value)
            // The app rejects snapshots over 256 KB. Keep busy threads visible and open oversized prompts in Codex.
            if body.count >= 256_000, var tasks = value["tasks"] as? [Object] {
                for i in tasks.indices {
                    tasks[i].removeValue(forKey: "questions")
                    tasks[i].removeValue(forKey: "pendingQuestionIds")
                }
                var compact = value
                compact["tasks"] = tasks
                body = try json(compact)
            }
            let response = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
            try socket.write(Data(response.utf8) + body, until: monotonic() + 5)
        }
        guard headers["origin"] == nil, headers["host"] == "127.0.0.1:\(port)", headers["transfer-encoding"] == nil else { try respond(403, [:]); return }
        if request[0] == "GET" {
            guard request[1] == "/state" else { try respond(404, [:]); return }
            // Reuse only bodyless state reads; replies and malformed requests always close.
            let closeRequested = (headers["connection"] ?? "").split(separator: ",")
                .contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "close" }
            let keepAlive = request[2] == "HTTP/1.1" && !closeRequested && headers["expect"] == nil
                && (headers["content-length"] == nil || headers["content-length"] == "0")
                && requestIndex < 31 && monotonic() + 2.5 < connectionDeadline
            try respond(200, bridge.snapshot(), keepAlive: keepAlive)
            guard keepAlive else { return }
            buffer = Data(buffer[split.upperBound...])
            continue
        }
        guard request[0] == "POST", request[1] == "/answer", bridge.validToken(headers["x-notch-token"]) else { try respond(403, [:]); return }
        guard let raw = headers["content-length"], let length = Int(raw), length > 0, length <= 32768 else { try respond(409, ["error": "Invalid request size"]); return }
        var body = Data(buffer[split.upperBound...])
        guard body.count <= length else { try respond(409, ["error": "Invalid request size"]); return }
        let bodyDeadline = requestIndex == 0 ? deadline : monotonic() + 5
        do {
            while body.count < length { body.append(try socket.read(until: bodyDeadline, maximum: length - body.count)) }
            guard let data = try JSONSerialization.jsonObject(with: body) as? Object else { throw BridgeError.invalid("Invalid answer request") }
            try respond(200, bridge.answer(data))
        } catch BridgeError.invalid(let message) { try respond(409, ["error": message]) }
        catch { try respond(409, ["error": "提交结果暂未确认，请等待 Codex 同步，勿重复提交。"] ) }
        return
    }
}
