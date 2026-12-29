import Charts
import Defaults
import SwiftUI

struct FocusStatisticsView: View {
    @ObservedObject private var history = FocusHistory.shared
    @Default(.immersiveFocusStartedAt) private var start
    @Default(.immersiveFocusEnabled) private var enabled
    @Environment(\.calendar) private var calendar
    private enum Period: String {
        case week, month, heatmap
        var component: Calendar.Component {
            switch self {
            case .week: .weekOfYear
            case .month: .month
            case .heatmap: .year
            }
        }
    }
    @AppStorage("focusStatisticsPeriod") private var period: Period = .week
    @State private var selectedDay: Date?
    @State private var viewedDate: Date?
    @State private var today = Date.now

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker("Period", selection: $period) {
                    Text("Week").tag(Period.week)
                    Text("Month").tag(Period.month)
                    Text("Heatmap").tag(Period.heatmap)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .onChange(of: period) {
                    viewedDate = nil
                    selectedDay = nil
                }
                .onChange(of: viewedDate) { selectedDay = nil }
                Spacer()
                Button {
                    selectedDay = nil
                    enabled.toggle()
                    viewedDate = nil
                    today = .now
                } label: {
                    if enabled { Label("End focus", systemImage: "stop.fill") }
                    else { Label("Start focus", systemImage: "play.fill") }
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 22).padding(.vertical, 12)

            if history.failed {
                HStack {
                    Label("Couldn’t access focus history. Unsaved sessions will be retried.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry") { history.load() }
                }
                .padding(.horizontal, 22).padding(.bottom, 12)
            }
            if let sessions = history.sessions {
                if enabled, let start {
                    TimelineView(.periodic(from: start, by: 60)) { _ in
                        report(sessions, active: start, now: .now)
                    }
                } else {
                    report(sessions, active: nil, now: today)
                }
            } else if !history.failed {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Focus statistics")
        .onAppear { history.load(); today = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = .now }
        .onChange(of: calendar) { selectedDay = nil }
        .onChange(of: calendar.component(.year, from: today)) { selectedDay = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in today = .now }
    }

    @ViewBuilder
    private func report(_ sessions: [FocusSession], active: Date?, now: Date) -> some View {
        if let interval = calendar.dateInterval(of: period.component, for: viewedDate ?? now) {
            let report = FocusReport(history: sessions, active: active, now: now, interval: interval, calendar: calendar)
            let current = interval.end > now
            let day = selectedDay.flatMap { calendar.dateInterval(of: .day, for: $0) }
            let scope = day ?? interval
            let entries = day == nil ? report.sessions : report.sessions.filter { $0.overlap(with: scope) > 0 }
            let total = day == nil ? report.duration : entries.reduce(0) { $0 + $1.overlap(with: scope) }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Group {
                            if let selectedDay {
                                Text(selectedDay, format: .dateTime.year().month().day().weekday())
                            } else if period == .heatmap {
                                Text(interval.start, format: .dateTime.year())
                            } else {
                                Text((interval.start..<interval.end.addingTimeInterval(-1)).formatted(.interval.year().month().day()))
                            }
                        }.font(.headline)
                        Spacer()
                        if !current { Button("Today") { viewedDate = nil } }
                        Button {
                            viewedDate = interval.start.addingTimeInterval(-1)
                        } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Previous period")
                        Button {
                            viewedDate = interval.end
                        } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next period")
                        .disabled(current)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(Self.duration(total)).font(.largeTitle.weight(.semibold)).monospacedDigit()
                        Spacer()
                        Text("Sessions").foregroundStyle(.secondary)
                        Text(entries.count, format: .number).font(.title2.weight(.medium))
                    }
                    if period == .heatmap {
                        FocusHeatmapView(map: FocusHeatmap(report: report, calendar: calendar, now: now),
                                         selectedDay: $selectedDay)
                            .id(interval.start)
                    } else if !report.sessions.isEmpty {
                        chart(report)
                    }
                    if !report.sessions.isEmpty || selectedDay != nil {
                        Divider()
                        HStack {
                            Text("Session history").font(.headline)
                            if selectedDay != nil {
                                Spacer()
                                Button("All days") { selectedDay = nil }
                            }
                        }
                        if entries.isEmpty {
                            Text("No focus sessions on this day.").foregroundStyle(.secondary)
                        } else if entries.contains(where: { $0.start < scope.start || $0.end > scope.end }) {
                            Text("Totals include only the part of each session in this period.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(entries) { session in
                                entry(session, active: active)
                            }
                        }
                    } else {
                        ContentUnavailableView("No sessions in this period", systemImage: "timer",
                            description: Text("Start focus to track your time here. Records stay on this Mac."))
                            .frame(maxWidth: .infinity).padding(.top, 24)
                    }
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 22)
            }
        }
    }

    private func chart(_ report: FocusReport) -> some View {
        let peak = report.days.map(\.duration).max() ?? 0
        let step = [1, 5, 10, 15, 30, 60, 300, 600, 900, 1800, 3600, 7200, 14400, 28800, 43200]
            .first { Double($0) * 3 >= peak } ?? 43200
        let ticks = (0...3).map { Double(step * $0) }
        return Chart(report.days) { day in
            BarMark(x: .value("Date", day.id, unit: .day),
                    y: .value("Focus time", day.duration), width: .ratio(0.62))
                .cornerRadius(3)
                .foregroundStyle(Color.effectiveAccent)
                .accessibilityLabel(Text(day.id, format: .dateTime.month().day().weekday()))
                .accessibilityValue(Self.duration(day.duration))
        }
        .chartYScale(domain: 0...ticks[3])
        .chartXScale(domain: report.interval.start...report.interval.end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: period == .week ? 1 : 5)) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        Text(date, format: period == .week ? .dateTime.weekday() : .dateTime.day())
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: ticks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let seconds = value.as(Double.self) { Text(seconds == 0 ? "0" : Self.duration(seconds)) }
                }
            }
        }
        .frame(height: 132)
    }

    private func entry(_ session: FocusSession, active: Date?) -> some View {
        let sameDay = calendar.isDate(session.start, inSameDayAs: session.end)
        let running = session.start == active
        let brief = !running && session.duration < 60
        let timestamp: Date.FormatStyle = brief ? .dateTime.hour().minute().second() : .dateTime.hour().minute()
        return HStack(alignment: .firstTextBaseline) {
            Text(session.start, format: timestamp.month().day())
            if running {
                Label("In progress", systemImage: "timer").foregroundStyle(.secondary)
            } else {
                Text("–").foregroundStyle(.secondary)
                Text(session.end, format: sameDay ? timestamp : timestamp.month().day())
            }
            Spacer()
            if running {
                Text(session.start, style: .timer).fontWeight(.medium).fixedSize()
            } else {
                Text(Self.duration(session.duration)).fontWeight(.medium)
            }
        }
        .monospacedDigit().accessibilityElement(children: .combine)
    }

    fileprivate static func duration(_ seconds: TimeInterval) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 60 ? [.hours, .minutes] : [.seconds]
        return Duration.seconds(seconds >= 60 ? floor(seconds / 60) * 60 : max(seconds > 0 ? 1 : 0, floor(seconds))).formatted(.units(allowed: units, width: .abbreviated))
    }
}

private struct FocusHeatmapView: View {
    let map: FocusHeatmap
    @Binding var selectedDay: Date?
    @State private var hover: Int?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private let accent = Color.effectiveAccent
    private var selected: Int? { map.days.firstIndex { $0.id == selectedDay } }
    private var current: Int? { hover ?? selected ?? (map.lastIndex >= 0 ? map.lastIndex : nil) }

    private func color(_ level: Int) -> Color {
        if level == 0 { return Color.primary.opacity(contrast == .increased ? 0.15 : 0.065) }
        return accent.opacity(0.04 + Double(level) * 0.192)
    }

    var body: some View {
        VStack(spacing: 10) {
            // A single drawing and tracking area keeps a year of cells out of the view hierarchy.
            GeometryReader { proxy in
                let step = proxy.size.width / CGFloat(max(1, map.columns))
                let selectedIndex = selected
                Canvas { context, _ in
                    for (index, day) in map.days.enumerated() {
                        let slot = index + map.padding
                        let rect = CGRect(x: CGFloat(slot / 7) * step, y: CGFloat(slot % 7) * step,
                                          width: step, height: step).insetBy(dx: 0.8, dy: 0.8)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                        let level = FocusHeatmap.level(day.duration)
                        context.fill(path, with: .color(index <= map.lastIndex ? color(level) : .primary.opacity(0.025)))
                        if differentiate && level > 0 {
                            context.fill(Path(ellipseIn: rect.insetBy(dx: 2, dy: 2)), with: .color(.primary))
                        }
                        if index == selectedIndex || index == hover {
                            context.stroke(path, with: .color(.primary), lineWidth: index == selectedIndex ? 1.6 : 1)
                        }
                    }
                    for month in map.months {
                        let label = Text(month.date, format: .dateTime.month(.abbreviated)).font(.caption).foregroundStyle(.secondary)
                        context.draw(label, at: CGPoint(x: CGFloat(month.column) * step, y: 7 * step + 6), anchor: .topLeading)
                    }
                }
                .frame(height: step * 7 + 22)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        hover = map.index(column: Int(point.x / step), row: Int(point.y / step))
                    } else { hover = nil }
                }
                .onTapGesture { point in
                    guard let index = map.index(column: Int(point.x / step), row: Int(point.y / step)) else { return }
                    selectedDay = index == selected ? nil : map.days[index].id
                }
            }
            .aspectRatio(CGFloat(max(1, map.columns)) / 7, contentMode: .fit)
            .padding(.bottom, 22)
            .focusable()
            .onKeyPress(.escape) {
                guard selectedDay != nil else { return .ignored }
                selectedDay = nil
                return .handled
            }
            .onMoveCommand { direction in
                switch direction {
                case .left: move(-7)
                case .right: move(7)
                case .up: move(-1)
                case .down: move(1)
                default: break
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Daily focus time")
            .accessibilityValue(summary)
            .accessibilityAdjustableAction { direction in move(direction == .increment ? 1 : -1) }
            HStack(spacing: 4) {
                summary.monospacedDigit()
                Spacer()
                Text("0")
                ForEach(0..<6) { level in
                    RoundedRectangle(cornerRadius: 2).fill(color(level)).frame(width: 9, height: 9)
                }
                Text("4h+")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var summary: Text {
        guard let current else { return Text("Daily focus time") }
        let day = map.days[current]
        return Text(day.id, format: .dateTime.month().day().weekday()) + Text("  ·  ") + Text(FocusStatisticsView.duration(day.duration))
    }

    private func move(_ amount: Int) {
        guard let current else { return }
        hover = nil
        selectedDay = map.days[min(map.lastIndex, max(0, current + amount))].id
    }
}
