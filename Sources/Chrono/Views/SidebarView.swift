import SwiftUI
import ChronoCore

struct SidebarView: View {
    @ObservedObject var service: CalendarService
    @State private var expandedGroups: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            MiniMonthCalendarView(selectedDate: Binding(
                get: { service.selectedDate },
                set: { newDate in
                    service.selectedDate = newDate
                    Task { await service.refreshEventsOnly() }
                }
            ))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            List {
                if service.accountManager.sidebarGroups.isEmpty {
                    Section("Accounts") {
                        Text("No calendars or task lists loaded yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if service.calendarPermission != .authorized {
                            Button("Grant Calendar Access") {
                                Task { await service.requestCalendarPermission() }
                            }
                            .controlSize(.small)
                        }
                        if service.remindersPermission != .authorized {
                            Button("Grant Reminders Access") {
                                Task { await service.requestRemindersPermission() }
                            }
                            .controlSize(.small)
                        }
                    }
                } else {
                    ForEach(service.accountManager.sidebarGroups) { group in
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { !expandedGroups.contains(group.id) },
                                set: { isExp in
                                    if isExp {
                                        expandedGroups.remove(group.id)
                                    } else {
                                        expandedGroups.insert(group.id)
                                    }
                                }
                            )
                        ) {
                            ForEach(group.calendars) { cal in
                                HStack(spacing: 8) {
                                    Toggle(isOn: Binding(
                                        get: { service.accountManager.isCalendarVisible(cal.id) },
                                        set: { _ in service.toggleCalendarVisibility(cal.id) }
                                    )) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(cal.color.swiftUIColor)
                                                .frame(width: 9, height: 9)
                                            Text(cal.title)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            if cal.isReadOnly {
                                                Image(systemName: "lock.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .help("Read-only calendar")
                                            }
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }

                            ForEach(group.taskLists) { list in
                                HStack(spacing: 8) {
                                    Toggle(isOn: Binding(
                                        get: { service.accountManager.isTaskListVisible(list.id) },
                                        set: { _ in service.toggleTaskListVisibility(list.id) }
                                    )) {
                                        HStack(spacing: 6) {
                                            Image(systemName: list.provider == .googleTasks ? "checkmark.circle" : "checklist")
                                                .font(.caption)
                                                .foregroundStyle(list.color.swiftUIColor)
                                            Text(list.title)
                                                .lineLimit(1)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(group.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(group.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Display Options") {
                    Toggle("Show Completed Reminders", isOn: Binding(
                        get: { service.accountManager.showCompletedReminders },
                        set: { service.setShowCompletedReminders($0) }
                    ))
                    .font(.caption)
                }
            }
            .listStyle(.sidebar)
        }
    }
}

struct MiniMonthCalendarView: View {
    @Binding var selectedDate: Date
    private let calendar = Calendar.current
    private let weekdays = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: selectedDate)) ?? selectedDate
        let days = makeMonthGrid(for: monthStart)

        VStack(spacing: 6) {
            HStack {
                Text(ChronoDateFormatters.monthYear.string(from: monthStart))
                    .font(.caption.weight(.semibold))
                Spacer()
                Button {
                    if let prev = calendar.date(byAdding: .month, value: -1, to: selectedDate) {
                        selectedDate = prev
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                Button {
                    if let next = calendar.date(byAdding: .month, value: 1, to: selectedDate) {
                        selectedDate = next
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 3) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                ForEach(days, id: \.self) { day in
                    let isCurrentMonth = calendar.isDate(day, equalTo: monthStart, toGranularity: .month)
                    let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
                    let isToday = calendar.isDateInToday(day)

                    Button {
                        selectedDate = day
                    } label: {
                        Text("\(calendar.component(.day, from: day))")
                            .font(.system(size: 11, weight: isToday || isSelected ? .semibold : .regular))
                            .frame(width: 24, height: 22)
                            .background(
                                Circle()
                                    .fill(isToday ? Color.accentColor : (isSelected ? Color.accentColor.opacity(0.22) : Color.clear))
                            )
                            .foregroundStyle(isToday ? .white : (isCurrentMonth ? .primary : .secondary.opacity(0.45)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func makeMonthGrid(for monthStart: Date) -> [Date] {
        let weekday = calendar.component(.weekday, from: monthStart) // 1 = Sun
        let leading = weekday - 1
        let gridStart = calendar.date(byAdding: .day, value: -leading, to: monthStart) ?? monthStart
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: gridStart) }
    }
}
