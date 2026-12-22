import WidgetKit
import SwiftUI
import ChronoCore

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

public struct ChronoWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    public let entry: ChronoWidgetEntry

    public init(entry: ChronoWidgetEntry) {
        self.entry = entry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Chrono")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if entry.snapshot.pendingReminderCount > 0 {
                    Label("\(entry.snapshot.pendingReminderCount)", systemImage: "checklist")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if entry.snapshot.upcomingEvents.isEmpty {
                Spacer()
                Text("No upcoming events")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                let limit = (family == .systemSmall) ? 2 : (family == .systemMedium ? 4 : 7)
                ForEach(entry.snapshot.upcomingEvents.prefix(limit)) { event in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(.sRGB, red: event.color.red, green: event.color.green, blue: event.color.blue, opacity: event.color.alpha))
                            .frame(width: 3, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.snapshot.privacyRedactTitles ? "Busy (\(event.calendarTitle))" : event.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Text(timeLabel(for: event))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func timeLabel(for event: WidgetEventSnapshot) -> String {
        if event.isAllDay { return "All-day" }
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        return "\(fmt.string(from: event.startDate)) – \(fmt.string(from: event.endDate))"
    }
}

public struct ChronoUpcomingWidget: Widget {
    public let kind: String = "com.chrono.macos.upcoming-widget"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ChronoWidgetProvider()) { entry in
            ChronoWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Chrono Schedule")
        .description("Displays real upcoming calendar events and pending reminder count with optional title redaction.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
