import SwiftUI
import ChronoCore

struct RemindersTasksView: View {
    @ObservedObject var service: CalendarService
    @State private var selectedFilter: FilterScope = .all
    @State private var editingReminder: ChronoReminder?
    @State private var showCreateSheet: Bool = false
    @State private var pendingDeleteReminder: ChronoReminder?

    enum FilterScope: String, CaseIterable, Identifiable {
        case all = "All"
        case apple = "Apple Reminders"
        case google = "Google Tasks"
        case undated = "Undated"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Filter", selection: $selectedFilter) {
                    ForEach(FilterScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)

                Spacer()

                Toggle("Show Completed", isOn: Binding(
                    get: { service.accountManager.showCompletedReminders },
                    set: { service.setShowCompletedReminders($0) }
                ))
                .controlSize(.small)

                Button {
                    showCreateSheet = true
                } label: {
                    Label("New Reminder / Task", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(12)
            .background(.bar)

            Divider()

            if service.remindersPermission == .denied || service.remindersPermission == .restricted {
                HStack {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text("Apple Reminders access is denied. Enable it in System Settings → Privacy & Security → Reminders.")
                        .font(.caption)
                    Spacer()
                    Button("Request Access") {
                        Task { await service.requestRemindersPermission() }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(.orange.opacity(0.1))
                Divider()
            }

            List {
                let items = filteredItems
                if items.isEmpty {
                    ContentUnavailableView(
                        "No Reminders or Tasks",
                        systemImage: "checklist",
                        description: Text("Items from Apple Reminders and connected Google Tasks accounts appear here.")
                    )
                } else {
                    ForEach(items) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                Task { await service.toggleReminderCompleted(item) }
                            } label: {
                                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(item.isCompleted ? .green : item.color.swiftUIColor)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(.body.weight(.medium))
                                        .strikethrough(item.isCompleted)
                                        .foregroundStyle(item.isCompleted ? .secondary : .primary)

                                    if let prio = item.priorityLabel {
                                        Text(prio)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(prio == "High" ? Color.red.opacity(0.16) : Color.orange.opacity(0.16), in: Capsule())
                                    }
                                }

                                HStack(spacing: 8) {
                                    Label(item.listTitle, systemImage: item.provider == .googleTasks ? "checkmark.circle" : "list.bullet")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("• \(item.accountName)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    if let due = item.dueDate {
                                        if item.hasDueTime {
                                            Label("\(ChronoDateFormatters.compactDate.string(from: due)), \(ChronoDateFormatters.timeShort.string(from: due))", systemImage: "clock")
                                                .font(.caption)
                                                .foregroundStyle(due < Date() && !item.isCompleted ? .red : .secondary)
                                        } else {
                                            Label("\(ChronoDateFormatters.compactDate.string(from: due)) (Date only)", systemImage: "calendar")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Text("Undated")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }

                                if let limitation = item.dueTimeLimitationNote, item.provider == .googleTasks {
                                    Text(limitation)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                if let notes = item.notes, !notes.isEmpty {
                                    Text(notes)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }

                            Spacer()

                            Button {
                                editingReminder = item
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)

                            Button(role: .destructive) {
                                pendingDeleteReminder = item
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listStyle(.inset)
        }
        .sheet(isPresented: $showCreateSheet) {
            ReminderEditorSheet(service: service, existingReminder: nil)
        }
        .sheet(item: $editingReminder) { rem in
            ReminderEditorSheet(service: service, existingReminder: rem)
        }
        .confirmationDialog(
            "Delete Reminder?",
            isPresented: Binding(
                get: { pendingDeleteReminder != nil },
                set: { if !$0 { pendingDeleteReminder = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let rem = pendingDeleteReminder {
                    pendingDeleteReminder = nil
                    Task { try? await service.deleteReminder(rem) }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteReminder = nil
            }
        } message: {
            if let rem = pendingDeleteReminder {
                Text("This will permanently delete “\(rem.title)” from \(rem.listTitle) (\(rem.accountName)).")
            }
        }
    }

    private var filteredItems: [ChronoReminder] {
        let all = service.allRemindersAndTasks
        switch selectedFilter {
        case .all: return all
        case .apple: return service.appleReminders
        case .google: return service.googleTasks
        case .undated: return all.filter { $0.isUndated }
        }
    }
}

struct ReminderEditorSheet: View {
    @ObservedObject var service: CalendarService
    let existingReminder: ChronoReminder?

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var notes: String
    @State private var selectedListId: String
    @State private var hasDueDate: Bool
    @State private var hasDueTime: Bool
    @State private var dueDate: Date
    @State private var priority: Int
    @State private var errorMessage: String?
    @State private var isSaving: Bool = false

    init(service: CalendarService, existingReminder: ChronoReminder?) {
        self.service = service
        self.existingReminder = existingReminder
        let allLists = service.accountManager.appleReminderLists + service.accountManager.googleTaskLists
        self._title = State(initialValue: existingReminder?.title ?? "")
        self._notes = State(initialValue: existingReminder?.notes ?? "")
        self._selectedListId = State(initialValue: existingReminder?.listId ?? allLists.first?.id ?? "")
        self._hasDueDate = State(initialValue: existingReminder?.dueDate != nil)
        self._hasDueTime = State(initialValue: existingReminder?.hasDueTime ?? false)
        self._dueDate = State(initialValue: existingReminder?.dueDate ?? Date().addingTimeInterval(3600))
        self._priority = State(initialValue: existingReminder?.priority ?? 0)
    }

    private var allWritableLists: [ChronoTaskList] {
        (service.accountManager.appleReminderLists + service.accountManager.googleTaskLists).filter { !$0.isReadOnly }
    }

    private var selectedList: ChronoTaskList? {
        allWritableLists.first { $0.id == selectedListId }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(existingReminder == nil ? "New Reminder or Task" : "Edit Reminder / Task")
                    .font(.headline)
                Spacer()
            }
            .padding(16)
            Divider()

            Form {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).font(.callout)
                }

                TextField("Title", text: $title)

                Picker("List", selection: $selectedListId) {
                    ForEach(allWritableLists) { list in
                        Text("\(list.title) (\(list.accountName))").tag(list.id)
                    }
                }
                .disabled(existingReminder != nil)

                Toggle("Set Due Date", isOn: $hasDueDate)

                if hasDueDate {
                    if selectedList?.provider == .googleTasks {
                        DatePicker("Due Date", selection: $dueDate, displayedComponents: [.date])
                        Label(GoogleTasksProvider.dueTimeLimitationText, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Toggle("Include Specific Time", isOn: $hasDueTime)
                        DatePicker("Due", selection: $dueDate, displayedComponents: hasDueTime ? [.date, .hourAndMinute] : [.date])
                    }
                }

                if selectedList?.provider != .googleTasks {
                    Picker("Priority", selection: $priority) {
                        Text("None").tag(0)
                        Text("High").tag(1)
                        Text("Medium").tag(5)
                        Text("Low").tag(9)
                    }
                }

                Section("Notes") {
                    TextEditor(text: $notes)
                        .frame(minHeight: 70)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(existingReminder == nil ? "Create" : "Save") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedList == nil)
            }
            .padding(14)
        }
        .frame(width: 460, height: 470)
    }

    private func save() {
        guard let list = selectedList else { return }
        isSaving = true
        errorMessage = nil
        let effectiveDue: Date? = hasDueDate ? dueDate : nil
        let effectiveHasTime = (list.provider == .appleReminders) ? (hasDueDate && hasDueTime) : false

        Task {
            do {
                if var existing = existingReminder {
                    existing.title = title
                    existing.notes = notes.isEmpty ? nil : notes
                    existing.dueDate = effectiveDue
                    existing.hasDueTime = effectiveHasTime
                    existing.priority = priority
                    try await service.updateReminder(existing)
                } else {
                    _ = try await service.createReminder(
                        title: title,
                        list: list,
                        dueDate: effectiveDue,
                        hasDueTime: effectiveHasTime,
                        priority: priority,
                        notes: notes.isEmpty ? nil : notes
                    )
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }
}
