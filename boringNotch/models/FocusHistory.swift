import Combine
import Foundation

struct FocusSession: Codable, Identifiable, Equatable, Sendable {
    let start: Date
    let end: Date

    var id: Date { start }
    var duration: TimeInterval { end.timeIntervalSince(start) }

    func overlap(with interval: DateInterval) -> TimeInterval {
        max(0, min(end, interval.end).timeIntervalSince(max(start, interval.start)))
    }
}

struct FocusReport {
    struct Day: Identifiable {
        let id: Date
        let duration: TimeInterval
    }

    let interval: DateInterval
    let sessions: [FocusSession]
    let days: [Day]
    let duration: TimeInterval

    init(history: [FocusSession], active: Date?, now: Date, interval: DateInterval, calendar: Calendar) {
        self.interval = interval
        var entries = history.filter { $0.overlap(with: interval) > 0 }
        if let active, active < now {
            let current = FocusSession(start: active, end: now)
            if current.overlap(with: interval) > 0 && !entries.contains(where: { $0.start == active }) {
                entries.insert(current, at: 0)
            }
        }
        sessions = entries
        duration = entries.reduce(0) { $0 + $1.overlap(with: interval) }
        // Split only at actual local midnights, including days with a clock change.
        var totals: [Date: TimeInterval] = [:]
        for session in entries {
            var cursor = max(session.start, interval.start)
            let end = min(session.end, interval.end)
            while cursor < end, let day = calendar.dateInterval(of: .day, for: cursor), day.end > cursor {
                totals[day.start, default: 0] += min(end, day.end).timeIntervalSince(cursor)
                cursor = day.end
            }
        }
        var result: [Day] = []
        var cursor = interval.start
        while cursor < interval.end, let day = calendar.dateInterval(of: .day, for: cursor), day.end > cursor {
            result.append(Day(id: day.start, duration: totals[day.start, default: 0]))
            cursor = day.end
        }
        days = result
    }
}

struct FocusHeatmap {
    let days: [FocusReport.Day]
    let padding: Int
    let columns: Int
    let months: [(column: Int, date: Date)]
    let lastIndex: Int

    init(report: FocusReport, calendar: Calendar, now: Date) {
        days = report.days
        let offset = (calendar.component(.weekday, from: report.interval.start) - calendar.firstWeekday + 7) % 7
        padding = offset
        columns = (offset + days.count + 6) / 7
        months = report.days.enumerated().compactMap { index, day in
            calendar.component(.day, from: day.id) == 1 ? ((index + offset) / 7, day.id) : nil
        }
        lastIndex = report.days.lastIndex { $0.id <= now } ?? -1
    }

    func index(column: Int, row: Int) -> Int? {
        guard column >= 0, column < columns, (0..<7).contains(row) else { return nil }
        let index = column * 7 + row - padding
        return index >= 0 && index <= lastIndex ? index : nil
    }

    static func level(_ duration: TimeInterval) -> Int {
        guard duration > 0 else { return 0 }
        return [1800, 3600, 7200, 14400].firstIndex { duration < Double($0) }.map { $0 + 1 } ?? 5
    }
}

@MainActor
final class FocusHistory: ObservableObject {
    static let shared = FocusHistory(file: URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "InterestingNotch")
        .appending(path: "FocusSessions.json"), defaults: .standard)

    @Published private(set) var sessions: [FocusSession]?
    @Published private(set) var failed = false

    private let file: URL
    private let defaults: UserDefaults
    private let pendingKey = "pendingFocusSessions"
    private var pending: [FocusSession]
    private var syncing = false

    init(file: URL, defaults: UserDefaults) {
        self.file = file
        self.defaults = defaults
        let saved = defaults.array(forKey: pendingKey) as? [[Date]] ?? []
        pending = saved.compactMap {
            guard $0.count == 2, $0[0] < $0[1] else { return nil }
            return FocusSession(start: $0[0], end: $0[1])
        }
        if !pending.isEmpty { load() }
    }

    func record(from start: Date, to end: Date) {
        guard start < end, end.timeIntervalSince(start).isFinite else { return }
        pending.append(FocusSession(start: start, end: end))
        // Keep the end time across a quit or disk failure until the atomic write succeeds.
        savePending()
        load()
    }

    private func savePending() {
        if pending.isEmpty { defaults.removeObject(forKey: pendingKey) }
        else { defaults.set(pending.map { [$0.start, $0.end] }, forKey: pendingKey) }
    }

    func load() {
        guard !syncing, failed || sessions == nil || !pending.isEmpty else { return }
        syncing = true
        let batch = pending
        let file = file
        Task {
            do {
                sessions = try await Task.detached(priority: .utility) {
                    try Self.merge(batch, into: file)
                }.value
                failed = false
                pending.removeFirst(batch.count)
                if !batch.isEmpty { savePending() }
                syncing = false
                if !pending.isEmpty { load() }
            } catch {
                failed = true
                syncing = false
            }
        }
    }

    private nonisolated static func merge(_ batch: [FocusSession], into file: URL) throws -> [FocusSession] {
        var entries: [FocusSession]
        do {
            entries = try JSONDecoder().decode([FocusSession].self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            entries = []
        }
        var starts = Set(entries.map(\.start))
        guard starts.count == entries.count, entries.allSatisfy({ $0.duration > 0 && $0.duration.isFinite }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let additions = batch.filter { starts.insert($0.start).inserted }
        entries.append(contentsOf: additions)
        entries.sort { $0.start > $1.start }
        if !additions.isEmpty {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        }
        return entries
    }
}
