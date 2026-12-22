import WidgetKit
import SwiftUI
import ChronoCore

// MARK: - Shared Timeline Entry & Provider

public struct ChronoWidgetEntry: TimelineEntry {
    public let date: Date
    public let snapshot: WidgetDataSnapshot

    public init(date: Date, snapshot: WidgetDataSnapshot) {
        self.date = date
        self.snapshot = snapshot
    }
}

public struct ChronoWidgetProvider: TimelineProvider {
    public init() {}

    public func placeholder(in context: Context) -> ChronoWidgetEntry {
        ChronoWidgetEntry(date: Date(), snapshot: WidgetDataSnapshot())
    }

    public func getSnapshot(in context: Context, completion: @escaping (ChronoWidgetEntry) -> Void) {
        let snapshot = LocalPersistence.loadWidgetSnapshot() ?? WidgetDataSnapshot()
        completion(ChronoWidgetEntry(date: Date(), snapshot: snapshot))
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<ChronoWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = LocalPersistence.loadWidgetSnapshot() ?? WidgetDataSnapshot(generatedAt: now)
        let entry = ChronoWidgetEntry(date: now, snapshot: snapshot)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - Desktop / Notification Center Schedule Widget (Small, Medium, Large, Extra Large)

public struct ChronoScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    public let entry: ChronoWidgetEntry

    public init(entry: ChronoWidgetEntry) {
        self.entry = entry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Header
            HStack {
                HStack(spacing: 5) {
                    Text(dayNumberString(entry.date))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(weekdayString(entry.date).uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(monthString(entry.date))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if entry.snapshot.pendingReminderCount > 0 {
                    Label("\(entry.snapshot.pendingReminderCount)", systemImage: "checklist")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }

            Divider()

            if entry.snapshot.upcomingEvents.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 2) {
                    Text("No upcoming events")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Open Chrono to add or sync events.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            } else {
                let limit = eventLimit(for: family)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.snapshot.upcomingEvents.prefix(limit)) { event in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(.sRGB, red: event.color.red, green: event.color.green, blue: event.color.blue, opacity: event.color.alpha))
                                .frame(width: 3, height: family == .systemSmall ? 20 : 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.snapshot.privacyRedactTitles ? "Busy (\(event.calendarTitle))" : event.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Text(timeLabel(for: event))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if family != .systemSmall, let loc = event.location, !loc.isEmpty, !entry.snapshot.privacyRedactTitles {
                                        Text("• \(loc)")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func eventLimit(for family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: return 2
        case .systemMedium: return 3
        case .systemLarge: return 7
        case .systemExtraLarge: return 8
        @unknown default: return 4
        }
    }

    private func timeLabel(for event: WidgetEventSnapshot) -> String {
        if event.isAllDay { return "All-day" }
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        return "\(fmt.string(from: event.startDate)) – \(fmt.string(from: event.endDate))"
    }

    private func dayNumberString(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "d"; return f.string(from: date)
    }
    private func weekdayString(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f.string(from: date)
    }
    private func monthString(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM"; return f.string(from: date)
    }
}

public struct ChronoUpcomingWidget: Widget {
    public let kind: String = "com.chrono.macos.upcoming-widget"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ChronoWidgetProvider()) { entry in
            ChronoScheduleWidgetView(entry: entry)
        }
        .configurationDisplayName("Chrono Schedule")
        .description("Live desktop & Notification Center schedule from your connected calendars with optional title redaction.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

// MARK: - Desktop / Notification Center Reminders & Tasks Widget

public struct ChronoRemindersWidgetView: View {
    @Environment(\.widgetFamily) private var family
    public let entry: ChronoWidgetEntry

    public init(entry: ChronoWidgetEntry) {
        self.entry = entry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Reminders & Tasks", systemImage: "checklist")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(entry.snapshot.pendingReminderCount)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }

            Divider()

            if entry.snapshot.pendingReminders.isEmpty {
                Spacer()
                Text("All caught up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                let limit = (family == .systemSmall) ? 3 : (family == .systemMedium ? 4 : 8)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.snapshot.pendingReminders.prefix(limit)) { rem in
                        HStack(spacing: 6) {
                            Circle()
                                .strokeBorder(Color(.sRGB, red: rem.color.red, green: rem.color.green, blue: rem.color.blue, opacity: rem.color.alpha), lineWidth: 1.5)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.snapshot.privacyRedactTitles ? "Task (\(rem.listTitle))" : rem.title)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Text(rem.listTitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if let due = rem.dueDate {
                                        Text("• \(dueLabel(due, hasTime: rem.hasDueTime))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func dueLabel(_ date: Date, hasTime: Bool) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = hasTime ? "MMM d, h:mm a" : "MMM d"
        return fmt.string(from: date)
    }
}

public struct ChronoRemindersWidget: Widget {
    public let kind: String = "com.chrono.macos.reminders-widget"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ChronoWidgetProvider()) { entry in
            ChronoRemindersWidgetView(entry: entry)
        }
        .configurationDisplayName("Chrono Reminders & Tasks")
        .description("Displays pending Apple Reminders and Google Tasks on your macOS Desktop and Notification Center.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - WidgetBundle Entry Point (.appex)

@main
struct ChronoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ChronoUpcomingWidget()
        ChronoRemindersWidget()
    }
}
