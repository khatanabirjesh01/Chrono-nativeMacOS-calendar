import SwiftUI
import ChronoCore

struct MonthCalendarView: View {
    @ObservedObject var service: CalendarService
    let onEditEvent: (ChronoEvent) -> Void
    let onCreateOnDay: (Date) -> Void

    private let calendar = Calendar.current
    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: service.selectedDate)) ?? service.selectedDate
        let days = makeMonthGrid(for: monthStart)

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(weekdays, id: \.self) { label in
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .background(.bar)
            Divider()

            GeometryReader { geo in
                let rowHeight = max(90, geo.size.height / 6.0)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        dayCell(day: day, monthStart: monthStart)
                            .frame(height: rowHeight)
                            .border(Color.secondary.opacity(0.18), width: 0.5)
                    }
                }
            }
        }
    }

    private func dayCell(day: Date, monthStart: Date) -> some View {
        let isCurrentMonth = calendar.isDate(day, equalTo: monthStart, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let dayEvents = service.events.filter { $0.endDate > dayStart && $0.startDate < dayEnd }
        let dayReminders = service.allRemindersAndTasks.filter { rem in
            guard let due = rem.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 12, weight: isToday ? .bold : .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isToday ? Color.accentColor : Color.clear))
                    .foregroundStyle(isToday ? .white : (isCurrentMonth ? .primary : .secondary.opacity(0.5)))
                Spacer()
                Button {
                    onCreateOnDay(day)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Create event on this day")
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(dayEvents.prefix(5)) { event in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(event.calendarColor.swiftUIColor)
                                .frame(width: 6, height: 6)
                            Text(event.title)
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if !event.isAllDay {
                                Text(ChronoDateFormatters.timeShort.string(from: event.startDate))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(event.calendarColor.swiftUIColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                        .onTapGesture(count: 2) { onEditEvent(event) }
                    }

                    ForEach(dayReminders.prefix(2)) { reminder in
                        HStack(spacing: 3) {
                            Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 9))
                                .foregroundStyle(reminder.color.swiftUIColor)
                            Text(reminder.title)
                                .font(.system(size: 10))
                                .strikethrough(reminder.isCompleted)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 3)
                    }

                    if dayEvents.count > 5 {
                        Text("+\(dayEvents.count - 5) more")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(5)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            service.selectedDate = day
            service.setViewMode(.day)
        }
    }

    private func makeMonthGrid(for monthStart: Date) -> [Date] {
        let weekday = calendar.component(.weekday, from: monthStart)
        let leading = weekday - 1
        let gridStart = calendar.date(byAdding: .day, value: -leading, to: monthStart) ?? monthStart
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: gridStart) }
    }
}
