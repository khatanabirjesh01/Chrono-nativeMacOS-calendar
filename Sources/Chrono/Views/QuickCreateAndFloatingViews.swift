import SwiftUI
import AppKit
import ChronoCore

struct QuickCreateView: View {
    @ObservedObject var service: CalendarService
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .event
    @State private var title: String = ""
    @State private var startDate: Date = CalendarLayoutEngine.snap(date: Date().addingTimeInterval(900), interval: .fifteenMinutes)
    @State private var durationMinutes: Int = 60
    @State private var selectedCalendarId: String = ""
    @State private var selectedListId: String = ""
    @State private var errorMessage: String?

    enum Mode: String, CaseIterable {
        case event = "Calendar Event"
        case reminder = "Reminder / Task"
    }

    var body: some View {
        VStack(spacing: 14) {
            Picker("Type", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            TextField(mode == .event ? "Event title" : "Reminder or task title", text: $title)
                .textFieldStyle(.roundedBorder)

            if mode == .event {
                DatePicker("Starts", selection: $startDate)
                Picker("Duration", selection: $durationMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                }
                Picker("Calendar", selection: $selectedCalendarId) {
                    ForEach(service.accountManager.writableCalendars) { cal in
                        Text("\(cal.title) — \(cal.accountName)").tag(cal.id)
                    }
                }
            } else {
                DatePicker("Due Date", selection: $startDate, displayedComponents: [.date, .hourAndMinute])
                Picker("List", selection: $selectedListId) {
                    ForEach(service.accountManager.appleReminderLists + service.accountManager.googleTaskLists) { list in
                        Text("\(list.title) (\(list.accountName))").tag(list.id)
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Spacer()

            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") { submit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .onAppear {
            if selectedCalendarId.isEmpty {
                selectedCalendarId = service.accountManager.writableCalendars.first?.id ?? ""
            }
            if selectedListId.isEmpty {
                selectedListId = (service.accountManager.appleReminderLists + service.accountManager.googleTaskLists).first?.id ?? ""
            }
        }
    }

    private func submit() {
        errorMessage = nil
        Task {
            do {
                if mode == .event {
                    let end = startDate.addingTimeInterval(TimeInterval(durationMinutes * 60))
                    let draft = EventDraft(title: title, calendarId: selectedCalendarId, startDate: startDate, endDate: end)
                    _ = try await service.createEvent(draft)
                } else {
                    let lists = service.accountManager.appleReminderLists + service.accountManager.googleTaskLists
                    guard let list = lists.first(where: { $0.id == selectedListId }) else {
                        errorMessage = "Select a destination list."
                        return
                    }
                    _ = try await service.createReminder(
                        title: title,
                        list: list,
                        dueDate: startDate,
                        hasDueTime: list.provider == .appleReminders
                    )
                }
                title = ""
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Compact Floating Agenda window with optional Always-on-Top (`NSWindow.Level.floating`) behavior.
struct FloatingAgendaView: View {
    @ObservedObject var service: CalendarService
    @State private var alwaysOnTop: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Today's Agenda")
                    .font(.headline)
                Spacer()
                Toggle("Pin on Top", isOn: $alwaysOnTop)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            .padding(10)
            .background(.bar)

            Divider()

            List {
                Section("Events") {
                    let today = service.todayEvents()
                    if today.isEmpty {
                        Text("No events today.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(today) { ev in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(ev.calendarColor.swiftUIColor)
                                    .frame(width: 3, height: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(ev.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(ev.isAllDay ? "All-day" : "\(ChronoDateFormatters.timeShort.string(from: ev.startDate)) – \(ChronoDateFormatters.timeShort.string(from: ev.endDate))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section("Pending Reminders") {
                    let pending = service.allRemindersAndTasks.filter { !$0.isCompleted }
                    if pending.isEmpty {
                        Text("All caught up.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pending.prefix(10)) { rem in
                            HStack(spacing: 6) {
                                Button {
                                    Task { await service.toggleReminderCompleted(rem) }
                                } label: {
                                    Image(systemName: "circle")
                                        .foregroundStyle(rem.color.swiftUIColor)
                                }
                                .buttonStyle(.plain)
                                Text(rem.title).font(.caption).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .background(FloatingWindowLevelSetter(isFloating: alwaysOnTop))
        .onAppear {
            alwaysOnTop = service.preferences.floatingAgendaAlwaysOnTop
        }
        .onChange(of: alwaysOnTop) { _, newVal in
            service.preferences.floatingAgendaAlwaysOnTop = newVal
            service.persistPreferences()
        }
    }
}

private struct FloatingWindowLevelSetter: NSViewRepresentable {
    let isFloating: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.level = isFloating ? .floating : .normal
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.level = isFloating ? .floating : .normal
        }
    }
}
