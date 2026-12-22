import SwiftUI
import Combine
import AppKit
import ChronoCore

struct MenuBarLabelView: View {
    @ObservedObject var service: CalendarService
    @State private var now: Date = Date()
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "calendar.badge.clock")
            Text(labelText)
                .lineLimit(1)
        }
        .onReceive(timer) { tick in
            now = tick
        }
    }

    private var labelText: String {
        let prefs = service.preferences.menuBarDisplay
        var segments: [String] = []

        if let current = service.currentEvent(at: now) {
            if prefs.showCurrentEventTitle {
                let remaining = max(0, current.endDate.timeIntervalSince(now))
                if prefs.showRemainingTime {
                    segments.append("\(current.title) (\(ChronoDateFormatters.durationString(remaining)) left)")
                } else {
                    segments.append(current.title)
                }
            }
        } else if let upcoming = service.nextUpcomingEvent(at: now), prefs.showUpcomingCountdown {
            let until = max(0, upcoming.startDate.timeIntervalSince(now))
            if until <= 6 * 3600 {
                segments.append("\(upcoming.title) in \(ChronoDateFormatters.durationString(until))")
            }
        }

        if prefs.showPendingRemindersCount && service.pendingRemindersCount > 0 {
            segments.append("✓\(service.pendingRemindersCount)")
        }

        if prefs.showCurrentDate || segments.isEmpty {
            segments.append(ChronoDateFormatters.compactDate.string(from: now))
        }

        return segments.joined(separator: " • ")
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var service: CalendarService
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @State private var popoverDate: Date = Date()
    @State private var quickTitle: String = ""
    @State private var quickMode: QuickMode = .event
    @State private var quickError: String?

    enum QuickMode: String, CaseIterable {
        case event = "Event"
        case reminder = "Reminder"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack {
                Text("Chrono")
                    .font(.headline)
                Spacer()
                Text(service.syncManager.compositeState.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await service.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
            }

            MiniMonthCalendarView(selectedDate: $popoverDate)

            Divider()

            // Current Event Highlight
            if let current = service.currentEvent() {
                VStack(alignment: .leading, spacing: 2) {
                    Text("NOW")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                    HStack {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(current.calendarColor.swiftUIColor)
                            .frame(width: 3, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(current.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("Ends \(ChronoDateFormatters.timeShort.string(from: current.endDate)) • \(ChronoDateFormatters.durationString(current.endDate.timeIntervalSinceNow)) left")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let link = current.detectedMeetingLink {
                            Button("Join") { NSWorkspace.shared.open(link) }
                                .controlSize(.mini)
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(8)
                .background(current.calendarColor.swiftUIColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            // Today's Timeline & Upcoming
            VStack(alignment: .leading, spacing: 4) {
                Text("Today's Schedule")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                let todayItems = service.todayEvents()
                if todayItems.isEmpty {
                    Text("No events scheduled today.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(todayItems.prefix(6)) { event in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(event.calendarColor.swiftUIColor)
                                        .frame(width: 7, height: 7)
                                    Text(event.isAllDay ? "All-day" : ChronoDateFormatters.timeShort.string(from: event.startDate))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 54, alignment: .leading)
                                    Text(event.title)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Spacer()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                }
            }

            // Pending Reminders
            let pending = service.allRemindersAndTasks.filter { !$0.isCompleted }
            if !pending.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pending Reminders (\(pending.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(pending.prefix(4)) { rem in
                        HStack(spacing: 6) {
                            Button {
                                Task { await service.toggleReminderCompleted(rem) }
                            } label: {
                                Image(systemName: "circle")
                                    .font(.caption)
                                    .foregroundStyle(rem.color.swiftUIColor)
                            }
                            .buttonStyle(.plain)
                            Text(rem.title)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
            }

            Divider()

            // Quick Event / Reminder Creation
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Picker("", selection: $quickMode) {
                        ForEach(QuickMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 145)

                    TextField(quickMode == .event ? "Quick event (1 hr)…" : "Quick reminder…", text: $quickTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { createQuickItem() }

                    Button("Add") { createQuickItem() }
                        .controlSize(.small)
                        .disabled(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let quickError {
                    Text(quickError)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }

            Divider()

            // Footer Actions
            HStack {
                Button("Open Chrono") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Floating Agenda") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "floating-agenda")
                }
                .controlSize(.small)

                Spacer()

                Button("Settings…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                .controlSize(.small)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func createQuickItem() {
        let trimmed = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        quickError = nil

        Task {
            do {
                switch quickMode {
                case .event:
                    guard let cal = service.accountManager.writableCalendars.first else {
                        quickError = "No writable calendar available."
                        return
                    }
                    let start = CalendarLayoutEngine.snap(date: Date().addingTimeInterval(900), interval: service.preferences.snapInterval)
                    let draft = EventDraft(title: trimmed, calendarId: cal.id, startDate: start, endDate: start.addingTimeInterval(3600))
                    _ = try await service.createEvent(draft)
                case .reminder:
                    guard let list = (service.accountManager.appleReminderLists + service.accountManager.googleTaskLists).first else {
                        quickError = "No reminder or task list available."
                        return
                    }
                    _ = try await service.createReminder(title: trimmed, list: list, dueDate: popoverDate, hasDueTime: false)
                }
                quickTitle = ""
            } catch {
                quickError = error.localizedDescription
            }
        }
    }
}
