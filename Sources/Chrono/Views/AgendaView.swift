import SwiftUI
import ChronoCore

struct AgendaListView: View {
    @ObservedObject var service: CalendarService
    let onEditEvent: (ChronoEvent) -> Void

    private let calendar = Calendar.current

    var body: some View {
        let grouped = groupedEventsByDay
        let conflicts = CalendarLayoutEngine.detectConflicts(in: service.events)

        List {
            if !conflicts.isEmpty {
                Section("Schedule Conflicts (\(conflicts.count))") {
                    ForEach(conflicts) { conflict in
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(conflict.firstEvent.title) overlaps with \(conflict.secondEvent.title)")
                                    .font(.subheadline.weight(.medium))
                                Text("\(ChronoDateFormatters.compactDate.string(from: conflict.overlapStart)) • \(ChronoDateFormatters.timeShort.string(from: conflict.overlapStart)) – \(ChronoDateFormatters.timeShort.string(from: conflict.overlapEnd))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if grouped.isEmpty {
                ContentUnavailableView(
                    "No Upcoming Events",
                    systemImage: "calendar",
                    description: Text("No events found in the active 30-day window for your visible calendars.")
                )
            } else {
                ForEach(grouped, id: \.day) { section in
                    Section(header: Text(ChronoDateFormatters.fullDayTitle.string(from: section.day))) {
                        ForEach(section.events) { event in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(event.calendarColor.swiftUIColor)
                                    .frame(width: 4, height: 36)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(event.title)
                                            .font(.body.weight(.semibold))
                                        if event.isRecurring {
                                            Image(systemName: "repeat")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        if event.isReadOnly {
                                            Image(systemName: "lock.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    HStack(spacing: 8) {
                                        Text(event.isAllDay ? "All-day" : "\(ChronoDateFormatters.timeShort.string(from: event.startDate)) – \(ChronoDateFormatters.timeShort.string(from: event.endDate))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text("• \(event.calendarTitle) (\(event.accountName))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if let loc = event.location, !loc.isEmpty {
                                            Label(loc, systemImage: "mappin")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }

                                Spacer()

                                if let link = event.detectedMeetingLink {
                                    Button("Join") {
                                        NSWorkspace.shared.open(link)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                Button("Focus") {
                                    service.startFocusTimer(for: event)
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { onEditEvent(event) }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var groupedEventsByDay: [(day: Date, events: [ChronoEvent])] {
        let dict = Dictionary(grouping: service.events) { event in
            calendar.startOfDay(for: event.startDate)
        }
        return dict.keys.sorted().map { day in
            (day, (dict[day] ?? []).sorted { $0.startDate < $1.startDate })
        }
    }
}
