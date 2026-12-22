import SwiftUI
import ChronoCore

struct EventEditorView: View {
    @ObservedObject var service: CalendarService
    let existingEvent: ChronoEvent?
    @State var draft: EventDraft

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving: Bool = false
    @State private var errorMessage: String?
    @State private var showRecurrenceScopeForSave: Bool = false
    @State private var showRecurrenceScopeForDelete: Bool = false

    // Recurrence UI helpers
    @State private var repeatEnabled: Bool
    @State private var repeatFrequency: RecurrenceFrequency
    @State private var repeatInterval: Int

    init(service: CalendarService, existingEvent: ChronoEvent?, initialDraft: EventDraft) {
        self.service = service
        self.existingEvent = existingEvent
        self._draft = State(initialValue: initialDraft)
        self._repeatEnabled = State(initialValue: initialDraft.recurrenceRule != nil)
        self._repeatFrequency = State(initialValue: initialDraft.recurrenceRule?.frequency ?? .weekly)
        self._repeatInterval = State(initialValue: initialDraft.recurrenceRule?.interval ?? 1)
    }

    private var isReadOnly: Bool {
        existingEvent?.isReadOnly ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(existingEvent == nil ? "New Event" : (isReadOnly ? "Event Details (Read-Only)" : "Edit Event"))
                    .font(.headline)
                Spacer()
                if let existingEvent, existingEvent.isRecurring {
                    Label("Recurring", systemImage: "repeat")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)

            Divider()

            Form {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Section("Event") {
                    TextField("Title", text: $draft.title)
                        .disabled(isReadOnly)

                    Picker("Calendar", selection: $draft.calendarId) {
                        ForEach(service.accountManager.writableCalendars) { cal in
                            HStack {
                                Circle().fill(cal.color.swiftUIColor).frame(width: 8, height: 8)
                                Text("\(cal.title) — \(cal.accountName)")
                            }
                            .tag(cal.id)
                        }
                    }
                    .disabled(isReadOnly)
                }

                Section("Time") {
                    Toggle("All-day", isOn: $draft.isAllDay)
                        .disabled(isReadOnly)

                    DatePicker("Starts", selection: $draft.startDate, displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute])
                        .disabled(isReadOnly)
                        .onChange(of: draft.startDate) { _, newStart in
                            if draft.endDate <= newStart && !draft.isAllDay {
                                draft.endDate = newStart.addingTimeInterval(3600)
                            }
                        }

                    DatePicker("Ends", selection: $draft.endDate, displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute])
                        .disabled(isReadOnly)

                    Picker("Time Zone", selection: $draft.timeZoneIdentifier) {
                        ForEach(commonTimeZones, id: \.self) { tz in
                            Text(tz).tag(tz)
                        }
                    }
                    .disabled(isReadOnly)
                }

                Section("Location & Meeting Link") {
                    TextField("Location", text: $draft.location)
                        .disabled(isReadOnly)
                    TextField("URL / Meeting Link", text: $draft.urlString)
                        .disabled(isReadOnly)
                }

                Section("Recurrence & Alarms") {
                    Toggle("Repeats", isOn: $repeatEnabled)
                        .disabled(isReadOnly)
                    if repeatEnabled {
                        Picker("Frequency", selection: $repeatFrequency) {
                            ForEach(RecurrenceFrequency.allCases, id: \.self) { freq in
                                Text(freq.displayName).tag(freq)
                            }
                        }
                        .disabled(isReadOnly)
                        Stepper("Every \(repeatInterval) \(repeatFrequency.rawValue)", value: $repeatInterval, in: 1...30)
                            .disabled(isReadOnly)
                    }

                    Picker("Alert", selection: Binding(
                        get: { draft.alarms.first?.relativeOffset ?? -999_999 },
                        set: { newVal in
                            if newVal == -999_999 {
                                draft.alarms = []
                            } else {
                                draft.alarms = [ChronoAlarm(relativeOffset: newVal)]
                            }
                        }
                    )) {
                        Text("None").tag(TimeInterval(-999_999))
                        Text("At time of event").tag(TimeInterval(0))
                        Text("5 minutes before").tag(TimeInterval(-300))
                        Text("10 minutes before").tag(TimeInterval(-600))
                        Text("15 minutes before").tag(TimeInterval(-900))
                        Text("30 minutes before").tag(TimeInterval(-1800))
                        Text("1 hour before").tag(TimeInterval(-3600))
                    }
                    .disabled(isReadOnly)
                }

                Section("Notes") {
                    TextEditor(text: $draft.notes)
                        .frame(minHeight: 70)
                        .disabled(isReadOnly)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if let existingEvent, !isReadOnly {
                    Button("Delete", role: .destructive) {
                        if existingEvent.isRecurring {
                            showRecurrenceScopeForDelete = true
                        } else {
                            performDelete(scope: .thisEventOnly)
                        }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                if !isReadOnly {
                    Button(existingEvent == nil ? "Create" : "Save") {
                        if let existingEvent, existingEvent.isRecurring {
                            showRecurrenceScopeForSave = true
                        } else {
                            performSave(scope: .thisEventOnly)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.calendarId.isEmpty)
                }
            }
            .padding(14)
        }
        .frame(width: 500, height: 610)
        .confirmationDialog("Save Recurring Event", isPresented: $showRecurrenceScopeForSave, titleVisibility: .visible) {
            Button("This Occurrence Only") { performSave(scope: .thisEventOnly) }
            Button("This and Future Occurrences") { performSave(scope: .thisAndFutureEvents) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete Recurring Event", isPresented: $showRecurrenceScopeForDelete, titleVisibility: .visible) {
            Button("This Occurrence Only", role: .destructive) { performDelete(scope: .thisEventOnly) }
            Button("This and Future Occurrences", role: .destructive) { performDelete(scope: .thisAndFutureEvents) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func performSave(scope: RecurrenceEditScope) {
        isSaving = true
        errorMessage = nil
        var finalDraft = draft
        finalDraft.recurrenceRule = repeatEnabled ? ChronoRecurrenceRule(frequency: repeatFrequency, interval: repeatInterval) : nil

        Task {
            do {
                if let existingEvent {
                    _ = try await service.updateEvent(existingEvent, with: finalDraft, scope: scope, actionLabel: "Edit Event")
                } else {
                    _ = try await service.createEvent(finalDraft)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }

    private func performDelete(scope: RecurrenceEditScope) {
        guard let existingEvent else { return }
        isSaving = true
        Task {
            do {
                try await service.deleteEvent(existingEvent, scope: scope)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }

    private var commonTimeZones: [String] {
        var list = [
            TimeZone.current.identifier,
            "UTC",
            "Asia/Kolkata",
            "America/New_York",
            "America/Los_Angeles",
            "Europe/London",
            "Europe/Berlin",
            "Asia/Tokyo",
            "Asia/Singapore",
            "Australia/Sydney"
        ]
        if !list.contains(draft.timeZoneIdentifier) {
            list.insert(draft.timeZoneIdentifier, at: 0)
        }
        return Array(NSOrderedSet(array: list).compactMap { $0 as? String })
    }
}
