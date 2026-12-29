import Foundation

@main @MainActor struct FocusHistoryChecks {
    static func main() async throws {
        let id = "focus-checks-\(UUID())"
        let defaults = UserDefaults(suiteName: id)!
        let folder = URL.temporaryDirectory.appending(path: id)
        let url = folder.appending(path: "FocusSessions.json")
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: folder)
        }
        func wait(until done: () -> Bool) async throws {
            for _ in 0..<300 {
                if done() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Focus history did not settle")
        }

        let history = FocusHistory(file: url, defaults: defaults)
        history.load()
        try await wait { history.sessions == [] }
        let base = Date(timeIntervalSinceReferenceDate: 812_345_678.915)
        history.record(from: base, to: base)
        history.record(from: base, to: base.addingTimeInterval(-1))
        precondition(!FileManager.default.fileExists(atPath: url.path))
        for index in 0..<100 {
            let start = base.addingTimeInterval(Double(index) * 120)
            history.record(from: start, to: start.addingTimeInterval(90))
        }
        history.record(from: base, to: base.addingTimeInterval(90))
        try await wait { history.sessions?.count == 100 && defaults.object(forKey: "pendingFocusSessions") == nil }
        let reopened = FocusHistory(file: url, defaults: defaults)
        reopened.load()
        try await wait { reopened.sessions == history.sessions }
        precondition(reopened.sessions?.last?.start == base && reopened.sessions?.first?.start == base.addingTimeInterval(11880))

        let valid = try Data(contentsOf: url)
        let broken = Data("invalid history".utf8)
        try broken.write(to: url)
        let next = base.addingTimeInterval(12000)
        reopened.record(from: next, to: next.addingTimeInterval(5))
        try await wait { reopened.failed }
        let untouched = try Data(contentsOf: url)
        precondition(untouched == broken, "Corrupt history was overwritten")
        try valid.write(to: url)
        let restored = FocusHistory(file: url, defaults: defaults)
        try await wait { restored.sessions?.count == 101 }
        precondition(restored.sessions?.first?.duration == 5)
        precondition(defaults.object(forKey: "pendingFocusSessions") == nil)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let midnight = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
            let end = calendar.date(byAdding: .day, value: 1, to: midnight)!
            let session = FocusSession(start: midnight.addingTimeInterval(-30), end: end.addingTimeInterval(30))
            let report = FocusReport(history: [session], active: session.start, now: end,
                                     interval: DateInterval(start: midnight, end: end), calendar: calendar)
            precondition(report.sessions == [session] && report.days.count == 1)
            precondition(report.duration == Double(hours) * 3600 && report.days[0].duration == report.duration)
            let monthInterval = calendar.dateInterval(of: .month, for: midnight)!
            let running = FocusReport(history: [], active: session.start, now: session.end, interval: monthInterval, calendar: calendar)
            precondition(running.days.count == (month == 3 ? 31 : 30))
            precondition(running.days.reduce(0) { $0 + $1.duration } == running.duration)
            precondition(running.duration == session.duration - (day == 1 ? 30 : 0))
            precondition(running.days[day - 1].duration == report.duration && running.days[day].duration == 30)
        }
        for (year, firstWeekday, count, columns) in [(2024, 2, 366, 53), (2024, 3, 366, 54), (2026, 1, 365, 53)] {
            calendar.firstWeekday = firstWeekday
            let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
            let yearInterval = calendar.dateInterval(of: .year, for: first)!
            let split = calendar.date(from: DateComponents(year: year, month: 3, day: 1))!
            let morning = split.addingTimeInterval(7200)
            let entries = [FocusSession(start: split.addingTimeInterval(-1800), end: split.addingTimeInterval(90)),
                           FocusSession(start: first.addingTimeInterval(-1800), end: first.addingTimeInterval(60))]
            let report = FocusReport(history: entries, active: morning, now: morning.addingTimeInterval(60),
                                     interval: yearInterval, calendar: calendar)
            let map = FocusHeatmap(report: report, calendar: calendar, now: morning)
            precondition(map.days.count == count && map.columns == columns && map.months.count == 12)
            precondition(map.days.first?.duration == 60 && map.days[map.lastIndex].duration == 150)
            precondition(map.days[map.lastIndex - 1].duration == 1800 && report.duration == 2010)
            precondition(map.months[2].column == (map.padding + map.lastIndex) / 7)
            precondition(map.index(column: -1, row: 0) == nil && map.index(column: 1, row: 7) == nil)
            for slot in 0..<(map.columns * 7) {
                let i = map.index(column: slot / 7, row: slot % 7)
                if slot < map.padding || slot > map.padding + map.lastIndex { precondition(i == nil) }
                else { precondition(i == slot - map.padding) }
            }
            let full = FocusHeatmap(report: report, calendar: calendar, now: yearInterval.end)
            precondition(full.lastIndex == count - 1)
            precondition(full.index(column: columns - 1, row: (count - 1 + full.padding) % 7) == count - 1)
        }
        precondition([0.0, 1, 1799, 1800, 3599, 3600, 7200, 14400].map(FocusHeatmap.level) == [0, 1, 1, 2, 2, 3, 4, 5])
        print("PASS: calendar heatmap, leap day, 53/54 weeks, first weekday, disabled future dates, cross-year and intraday totals")
        print("PASS: 100 queued sessions, duplicate/invalid times, relaunch, corrupt file recovery, both DST boundaries, month slicing, active session")
    }
}
