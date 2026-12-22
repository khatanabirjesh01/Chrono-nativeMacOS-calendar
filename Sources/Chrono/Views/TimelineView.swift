import SwiftUI
import Combine
import AppKit
import ChronoCore

struct TimelineCalendarView: View {
    @ObservedObject var service: CalendarService
    let days: [Date]
    let onEditEvent: (ChronoEvent) -> Void
    let onCreateRange: (Date, Date) -> Void

    private let hourHeight: CGFloat = 64
    private let timeGutterWidth: CGFloat = 58
    private let calendar = Calendar.current

    // Live drag/resize state (persisted ONLY on release)
    @State private var activeDrag: ActiveEventDrag?
    @State private var activeCreate: ActiveCreateDrag?
    @State private var now: Date = Date()

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    struct ActiveEventDrag {
        enum Mode { case move, resizeTop, resizeBottom }
        let event: ChronoEvent
        let mode: Mode
        var proposedStart: Date
        var proposedEnd: Date
        var dayDelta: Int
    }

    struct ActiveCreateDrag {
        let dayIndex: Int
        var startDate: Date
        var endDate: Date
    }

    var body: some View {
        VStack(spacing: 0) {
            // Day Header Strip
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: timeGutterWidth, height: 48)
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    let isToday = calendar.isDateInToday(day)
                    VStack(spacing: 2) {
                        Text(ChronoDateFormatters.dayHeaderWeekday.string(from: day).uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isToday ? Color.accentColor : .secondary)
                        Text(ChronoDateFormatters.dayHeaderNumber.string(from: day))
                            .font(.system(size: 18, weight: isToday ? .bold : .medium))
                            .frame(width: 30, height: 28)
                            .background(Circle().fill(isToday ? Color.accentColor : Color.clear))
                            .foregroundStyle(isToday ? .white : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .overlay(alignment: .leading) { Divider() }
                }
            }
            .background(.bar)

            Divider()

            // All-Day Events + Date-Only Reminders/Tasks Strip
            allDayStrip

            Divider()

            // Scrollable 24-Hour Timeline Grid
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    GeometryReader { geo in
                        let gridWidth = max(1, geo.size.width - timeGutterWidth)
                        let dayWidth = gridWidth / CGFloat(max(1, days.count))

                        ZStack(alignment: .topLeading) {
                            // Hour lines & time gutter
                            VStack(spacing: 0) {
                                ForEach(0..<24, id: \.self) { hour in
                                    HStack(alignment: .top, spacing: 0) {
                                        Text(formatHourLabel(hour))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: timeGutterWidth - 8, alignment: .trailing)
                                            .offset(y: -6)
                                            .padding(.trailing, 8)
                                        VStack(spacing: 0) {
                                            Divider()
                                            Spacer()
                                        }
                                    }
                                    .frame(height: hourHeight)
                                    .id("hour-\(hour)")
                                }
                            }

                            // Day Columns
                            HStack(spacing: 0) {
                                Color.clear.frame(width: timeGutterWidth)
                                ForEach(Array(days.enumerated()), id: \.offset) { dayIndex, day in
                                    dayColumn(
                                        day: day,
                                        dayIndex: dayIndex,
                                        dayWidth: dayWidth
                                    )
                                    .frame(width: dayWidth, height: hourHeight * 24)
                                    .overlay(alignment: .leading) { Divider() }
                                }
                            }

                            // Live Current Time Indicator
                            if let todayIdx = days.firstIndex(where: { calendar.isDateInToday($0) }) {
                                let y = CalendarLayoutEngine.yOffset(for: now, on: days[todayIdx], hourHeight: Double(hourHeight))
                                let xOffset = timeGutterWidth + CGFloat(todayIdx) * dayWidth
                                HStack(spacing: 0) {
                                    Circle()
                                        .fill(Color.red)
                                        .frame(width: 8, height: 8)
                                    Rectangle()
                                        .fill(Color.red)
                                        .frame(width: max(0, dayWidth - 8), height: 1.5)
                                }
                                .offset(x: xOffset - 4, y: CGFloat(y) - 4)
                                .allowsHitTesting(false)
                            }
                        }
                    }
                    .frame(height: hourHeight * 24)
                }
                .onAppear {
                    let currentHour = max(0, calendar.component(.hour, from: Date()) - 1)
                    proxy.scrollTo("hour-\(currentHour)", anchor: .top)
                }
            }
        }
        .onReceive(timer) { tick in
            now = tick
        }
    }

    // MARK: - All-Day & Date-Only Strip

    @ViewBuilder
    private var allDayStrip: some View {
        let hasAny = days.contains { day in
            !allDayEvents(on: day).isEmpty || !dateOnlyReminders(on: day).isEmpty
        }
        if hasAny {
            HStack(alignment: .top, spacing: 0) {
                Text("All-day")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: timeGutterWidth, alignment: .trailing)
                    .padding(.trailing, 6)
                    .padding(.top, 6)

                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(allDayEvents(on: day)) { event in
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(event.calendarColor.swiftUIColor)
                                    .frame(width: 3)
                                Text(event.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if event.isReadOnly {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 8))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(event.calendarColor.swiftUIColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                            .onTapGesture(count: 2) { onEditEvent(event) }
                            .contextMenu { eventContextMenu(event) }
                        }

                        ForEach(dateOnlyReminders(on: day)) { reminder in
                            HStack(spacing: 4) {
                                Button {
                                    Task { await service.toggleReminderCompleted(reminder) }
                                } label: {
                                    Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 10))
                                        .foregroundStyle(reminder.color.swiftUIColor)
                                }
                                .buttonStyle(.plain)
                                Text(reminder.title)
                                    .font(.system(size: 10.5))
                                    .strikethrough(reminder.isCompleted)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if reminder.provider == .googleTasks {
                                    Text("GT")
                                        .font(.system(size: 8, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .help(GoogleTasksProvider.dueTimeLimitationText)
                                }
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(reminder.color.swiftUIColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                            )
                        }
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { Divider() }
                }
            }
            .background(.background.opacity(0.6))
        }
    }

    // MARK: - Single Day Column with Direct Manipulation

    private func dayColumn(day: Date, dayIndex: Int, dayWidth: CGFloat) -> some View {
        let blocks = CalendarLayoutEngine.layoutEvents(service.events, for: day, hourHeight: Double(hourHeight))
        let timedReminders = scheduledTimedReminders(on: day)

        return ZStack(alignment: .topLeading) {
            // Empty-space click & drag to create event
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .local)
                        .onChanged { value in
                            let snap = service.preferences.snapInterval
                            let start = CalendarLayoutEngine.date(
                                forY: Double(min(value.startLocation.y, value.location.y)),
                                on: day,
                                hourHeight: Double(hourHeight),
                                snapInterval: snap
                            )
                            var end = CalendarLayoutEngine.date(
                                forY: Double(max(value.startLocation.y, value.location.y)),
                                on: day,
                                hourHeight: Double(hourHeight),
                                snapInterval: snap
                            )
                            if end.timeIntervalSince(start) < snap.seconds {
                                end = start.addingTimeInterval(max(snap.seconds, 1800))
                            }
                            activeCreate = ActiveCreateDrag(dayIndex: dayIndex, startDate: start, endDate: end)
                        }
                        .onEnded { _ in
                            if let create = activeCreate {
                                activeCreate = nil
                                onCreateRange(create.startDate, create.endDate)
                            }
                        }
                )

            // Live Creation Preview Block
            if let create = activeCreate, create.dayIndex == dayIndex {
                let top = CalendarLayoutEngine.yOffset(for: create.startDate, on: day, hourHeight: Double(hourHeight))
                let height = CalendarLayoutEngine.blockHeight(startDate: create.startDate, endDate: create.endDate, on: day, hourHeight: Double(hourHeight))
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    )
                    .overlay(alignment: .topLeading) {
                        Text("New Event • \(ChronoDateFormatters.timeShort.string(from: create.startDate)) – \(ChronoDateFormatters.timeShort.string(from: create.endDate))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(5)
                    }
                    .frame(width: max(10, dayWidth - 6), height: CGFloat(height))
                    .offset(x: 3, y: CGFloat(top))
                    .allowsHitTesting(false)
            }

            // Positioned Event Blocks
            ForEach(blocks) { block in
                eventBlockView(block: block, day: day, dayWidth: dayWidth)
            }

            // Scheduled Apple Reminders (distinct visual pill on timeline)
            ForEach(timedReminders) { reminder in
                if let due = reminder.dueDate {
                    let top = CalendarLayoutEngine.yOffset(for: due, on: day, hourHeight: Double(hourHeight))
                    HStack(spacing: 4) {
                        Button {
                            Task { await service.toggleReminderCompleted(reminder) }
                        } label: {
                            Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11))
                                .foregroundStyle(reminder.color.swiftUIColor)
                        }
                        .buttonStyle(.plain)
                        Text(reminder.title)
                            .font(.system(size: 11, weight: .medium))
                            .strikethrough(reminder.isCompleted)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(ChronoDateFormatters.timeShort.string(from: due))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(width: max(20, dayWidth - 8), height: 22, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(reminder.color.swiftUIColor, style: StrokeStyle(lineWidth: 1, dash: [4, 2]))
                    )
                    .offset(x: 4, y: CGFloat(top))
                }
            }
        }
    }

    // MARK: - Event Block View & Direct Manipulation Gestures

    @ViewBuilder
    private func eventBlockView(block: PositionedEventBlock, day: Date, dayWidth: CGFloat) -> some View {
        let event = block.event
        let isDraggingThis = activeDrag?.event.id == event.id
        let displayStart = isDraggingThis ? (activeDrag?.proposedStart ?? event.startDate) : event.startDate
        let displayEnd = isDraggingThis ? (activeDrag?.proposedEnd ?? event.endDate) : event.endDate
        let dayDelta = isDraggingThis ? (activeDrag?.dayDelta ?? 0) : 0

        let colWidth = (dayWidth - 4) / CGFloat(block.totalColumns)
        let blockWidth = max(18, colWidth * CGFloat(block.columnSpan) - 2)
        let baseX = 2 + CGFloat(block.columnIndex) * colWidth
        let xOffset = baseX + CGFloat(dayDelta) * dayWidth

        let effectiveTop = isDraggingThis
            ? CalendarLayoutEngine.yOffset(for: displayStart, on: displayStart, hourHeight: Double(hourHeight))
            : block.topOffset
        let effectiveHeight = isDraggingThis
            ? max(CalendarLayoutEngine.minimumVisualHeight, (displayEnd.timeIntervalSince(displayStart) / 3600.0) * Double(hourHeight))
            : block.height

        let baseColor = event.calendarColor.swiftUIColor

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(baseColor.opacity(isDraggingThis ? 0.34 : 0.20))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(baseColor.opacity(isDraggingThis ? 1.0 : 0.72), lineWidth: isDraggingThis ? 1.8 : 1.0)
                )
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(baseColor)
                        .frame(width: 3.5)
                        .padding(.vertical, 2)
                }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(event.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(effectiveHeight >= 46 ? 2 : 1)
                    Spacer(minLength: 2)
                    if event.hasAlarms {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                    if event.isRecurring {
                        Image(systemName: "repeat")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                    if event.isReadOnly {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                }

                if effectiveHeight >= 30 {
                    Text("\(ChronoDateFormatters.timeShort.string(from: displayStart)) – \(ChronoDateFormatters.timeShort.string(from: displayEnd))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if effectiveHeight >= 46 {
                    Text("\(event.calendarTitle) • \(event.accountName)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary.opacity(0.9))
                        .lineLimit(1)
                }

                if effectiveHeight >= 64, let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 5)
            .padding(.vertical, 3)

            // Top resize handle (writable events only)
            if !event.isReadOnly {
                Color.clear
                    .frame(height: 6)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
                    .gesture(resizeGesture(for: event, mode: .resizeTop))
            }

            // Bottom resize handle (writable events only)
            if !event.isReadOnly {
                VStack {
                    Spacer()
                    Color.clear
                        .frame(height: 6)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                        }
                        .gesture(resizeGesture(for: event, mode: .resizeBottom))
                }
            }

            // Live proposed time pill while dragging/resizing
            if isDraggingThis {
                Text("\(ChronoDateFormatters.timeShort.string(from: displayStart)) – \(ChronoDateFormatters.timeShort.string(from: displayEnd))")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(baseColor, lineWidth: 1))
                    .offset(y: -20)
            }
        }
        .frame(width: blockWidth, height: CGFloat(effectiveHeight))
        .offset(x: xOffset, y: CGFloat(effectiveTop))
        .zIndex(isDraggingThis ? 100 : 1)
        .onTapGesture(count: 2) {
            onEditEvent(event)
        }
        .contextMenu {
            eventContextMenu(event)
        }
        .gesture(moveGesture(for: event, dayWidth: dayWidth))
    }

    private func moveGesture(for event: ChronoEvent, dayWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                guard !event.isReadOnly else { return }
                let snap = service.preferences.snapInterval
                let minutesDelta = (Double(value.translation.height) / Double(hourHeight)) * 60.0
                let dayShift = days.count > 1 ? Int((value.translation.width / dayWidth).rounded()) : 0
                let rawStart = event.startDate.addingTimeInterval(minutesDelta * 60.0 + Double(dayShift) * 86_400.0)
                let snappedStart = CalendarLayoutEngine.snap(date: rawStart, interval: snap)
                let snappedEnd = snappedStart.addingTimeInterval(event.duration)

                activeDrag = ActiveEventDrag(
                    event: event,
                    mode: .move,
                    proposedStart: snappedStart,
                    proposedEnd: snappedEnd,
                    dayDelta: dayShift
                )
            }
            .onEnded { _ in
                guard let drag = activeDrag, drag.event.id == event.id else { return }
                activeDrag = nil
                guard drag.proposedStart != event.startDate || drag.proposedEnd != event.endDate else { return }
                var draft = EventDraft(from: event)
                draft.startDate = drag.proposedStart
                draft.endDate = drag.proposedEnd
                Task {
                    _ = try? await service.updateEvent(event, with: draft, actionLabel: "Move Event")
                }
            }
    }

    private func resizeGesture(for event: ChronoEvent, mode: ActiveEventDrag.Mode) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard !event.isReadOnly else { return }
                let snap = service.preferences.snapInterval
                let secondsDelta = (Double(value.translation.height) / Double(hourHeight)) * 3600.0
                let minDuration = snap.seconds

                var newStart = event.startDate
                var newEnd = event.endDate
                if mode == .resizeTop {
                    newStart = CalendarLayoutEngine.snap(date: event.startDate.addingTimeInterval(secondsDelta), interval: snap)
                    if newEnd.timeIntervalSince(newStart) < minDuration {
                        newStart = newEnd.addingTimeInterval(-minDuration)
                    }
                } else {
                    newEnd = CalendarLayoutEngine.snap(date: event.endDate.addingTimeInterval(secondsDelta), interval: snap)
                    if newEnd.timeIntervalSince(newStart) < minDuration {
                        newEnd = newStart.addingTimeInterval(minDuration)
                    }
                }

                activeDrag = ActiveEventDrag(
                    event: event,
                    mode: mode,
                    proposedStart: newStart,
                    proposedEnd: newEnd,
                    dayDelta: 0
                )
            }
            .onEnded { _ in
                guard let drag = activeDrag, drag.event.id == event.id else { return }
                activeDrag = nil
                guard drag.proposedStart != event.startDate || drag.proposedEnd != event.endDate else { return }
                var draft = EventDraft(from: event)
                draft.startDate = drag.proposedStart
                draft.endDate = drag.proposedEnd
                Task {
                    _ = try? await service.updateEvent(event, with: draft, actionLabel: "Resize Event")
                }
            }
    }

    // MARK: - Context Menu & Helpers

    @ViewBuilder
    private func eventContextMenu(_ event: ChronoEvent) -> some View {
        Button("Edit Event…") {
            onEditEvent(event)
        }
        Button("Start Focus Timer") {
            service.startFocusTimer(for: event)
        }
        if let link = event.detectedMeetingLink {
            Button("Open Meeting Link") {
                NSWorkspace.shared.open(link)
            }
        }
        Divider()
        if !event.isReadOnly {
            Button("Delete Event", role: .destructive) {
                Task { try? await service.deleteEvent(event) }
            }
        } else {
            Text("Read-only calendar (\(event.calendarTitle))")
        }
    }

    private func allDayEvents(on day: Date) -> [ChronoEvent] {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        return service.events.filter { $0.isAllDay && $0.endDate > dayStart && $0.startDate < dayEnd }
    }

    private func dateOnlyReminders(on day: Date) -> [ChronoReminder] {
        service.allRemindersAndTasks.filter { rem in
            guard let due = rem.dueDate, rem.isDateOnly else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }
    }

    private func scheduledTimedReminders(on day: Date) -> [ChronoReminder] {
        service.appleReminders.filter { rem in
            guard let due = rem.dueDate, rem.hasDueTime else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }
    }

    private func formatHourLabel(_ hour: Int) -> String {
        if hour == 0 { return "12 AM" }
        if hour < 12 { return "\(hour) AM" }
        if hour == 12 { return "12 PM" }
        return "\(hour - 12) PM"
    }
}
