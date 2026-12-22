import SwiftUI
import ChronoCore

struct MainWindowView: View {
    @ObservedObject var service: CalendarService
    @Environment(\.openWindow) private var openWindow

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showProductivityInspector: Bool = false
    @State private var showSyncPopover: Bool = false

    // Editor sheets
    @State private var editingEvent: ChronoEvent?
    @State private var newEventDraft: EventDraft?
    @State private var showNewEventSheet: Bool = false
    @State private var showNewReminderSheet: Bool = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(service: service)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
        } detail: {
            VStack(spacing: 0) {
                // Permission / Error Banners
                if service.calendarPermission == .denied || service.calendarPermission == .restricted {
                    permissionBanner(
                        title: "Calendar Access Required",
                        message: "Chrono reads and updates your macOS calendars directly via EventKit. Grant Calendar access in System Settings → Privacy & Security → Calendars.",
                        buttonTitle: "Request Access"
                    ) {
                        Task { await service.requestCalendarPermission() }
                    }
                }

                if let errorMsg = service.syncManager.lastActionableError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(errorMsg)
                            .font(.callout)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            service.syncManager.lastActionableError = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.orange.opacity(0.12))
                    Divider()
                }

                // Active Focus Timer Bar (when running)
                if let focus = service.activeFocusSession {
                    ActiveFocusTimerBar(service: service, session: focus)
                    Divider()
                }

                // Primary Workspace Content
                HStack(spacing: 0) {
                    Group {
                        switch service.viewMode {
                        case .day:
                            TimelineCalendarView(
                                service: service,
                                days: [Calendar.current.startOfDay(for: service.selectedDate)],
                                onEditEvent: { editingEvent = $0 },
                                onCreateRange: { start, end in
                                    openNewEvent(start: start, end: end)
                                }
                            )
                        case .week:
                            let startOfWeek = CalendarService.startOfWeek(for: service.selectedDate)
                            let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: startOfWeek) }
                            TimelineCalendarView(
                                service: service,
                                days: days,
                                onEditEvent: { editingEvent = $0 },
                                onCreateRange: { start, end in
                                    openNewEvent(start: start, end: end)
                                }
                            )
                        case .month:
                            MonthCalendarView(
                                service: service,
                                onEditEvent: { editingEvent = $0 },
                                onCreateOnDay: { day in
                                    let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
                                    openNewEvent(start: start, end: start.addingTimeInterval(3600))
                                }
                            )
                        case .agenda:
                            AgendaListView(
                                service: service,
                                onEditEvent: { editingEvent = $0 }
                            )
                        case .reminders:
                            RemindersTasksView(service: service)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if showProductivityInspector {
                        Divider()
                        ProductivityInspectorView(service: service)
                            .frame(width: 300)
                    }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        service.navigate(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("Previous")

                    Button("Today") {
                        service.jumpToToday()
                    }
                    .help("Jump to Today (⌘T)")

                    Button {
                        service.navigate(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .help("Next")

                    Text(headerTitle)
                        .font(.headline)
                        .padding(.leading, 6)
                }

                ToolbarItem(placement: .principal) {
                    Picker("View", selection: Binding(
                        get: { service.viewMode },
                        set: { service.setViewMode($0) }
                    )) {
                        ForEach(ChronoViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 420)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    // Snap Interval Selector
                    Menu {
                        ForEach(SnapInterval.allCases) { interval in
                            Button {
                                service.preferences.snapInterval = interval
                                service.persistPreferences()
                            } label: {
                                if service.preferences.snapInterval == interval {
                                    Label(interval.label, systemImage: "checkmark")
                                } else {
                                    Text(interval.label)
                                }
                            }
                        }
                    } label: {
                        Label("Snap: \(service.preferences.snapInterval.label)", systemImage: "ruler")
                    }
                    .help("Drag and resize snapping interval")

                    // Sync Status Pill
                    Button {
                        showSyncPopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            syncIcon
                            Text(service.syncManager.compositeState.label)
                                .font(.caption)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showSyncPopover) {
                        SyncStatusPopoverView(service: service)
                    }

                    // New Event / Reminder Menu
                    Menu {
                        Button("New Event…") {
                            openNewEvent(start: nextRoundedHour(), end: nextRoundedHour().addingTimeInterval(3600))
                        }
                        Button("New Reminder or Task…") {
                            showNewReminderSheet = true
                        }
                        Divider()
                        Button("Quick Create Window (⌘K)") {
                            openWindow(id: "quick-create")
                        }
                        Button("Floating Agenda (⇧⌘J)") {
                            openWindow(id: "floating-agenda")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Create Event or Reminder")

                    // Productivity & Analytics Inspector Toggle
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showProductivityInspector.toggle()
                        }
                    } label: {
                        Image(systemName: showProductivityInspector ? "chart.bar.doc.horizontal.fill" : "chart.bar.doc.horizontal")
                    }
                    .help("Toggle Focus Timer & Local Productivity Inspector")
                }
            }
        }
        .sheet(item: $editingEvent) { event in
            EventEditorView(service: service, existingEvent: event, initialDraft: EventDraft(from: event))
        }
        .sheet(isPresented: $showNewEventSheet) {
            if let draft = newEventDraft {
                EventEditorView(service: service, existingEvent: nil, initialDraft: draft)
            }
        }
        .sheet(isPresented: $showNewReminderSheet) {
            ReminderEditorSheet(service: service, existingReminder: nil)
        }
        .confirmationDialog(
            "Recurring Event Modification",
            isPresented: Binding(
                get: { service.pendingRecurrenceAction != nil },
                set: { if !$0 { service.pendingRecurrenceAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("This Occurrence Only") {
                Task { await service.resolvePendingRecurrenceAction(with: .thisEventOnly) }
            }
            Button("This and Future Occurrences") {
                Task { await service.resolvePendingRecurrenceAction(with: .thisAndFutureEvents) }
            }
            Button("Cancel", role: .cancel) {
                service.pendingRecurrenceAction = nil
            }
        } message: {
            if let pending = service.pendingRecurrenceAction {
                Text("“\(pending.event.title)” is a recurring event. Choose how to apply “\(pending.actionLabel)”.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronoShowNewEvent)) { _ in
            openNewEvent(start: nextRoundedHour(), end: nextRoundedHour().addingTimeInterval(3600))
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronoShowNewReminder)) { _ in
            showNewReminderSheet = true
        }
    }

    private var headerTitle: String {
        switch service.viewMode {
        case .day:
            return ChronoDateFormatters.fullDayTitle.string(from: service.selectedDate)
        case .week, .month:
            return ChronoDateFormatters.monthYear.string(from: service.selectedDate)
        case .agenda:
            return "Upcoming Agenda"
        case .reminders:
            return "Reminders & Tasks"
        }
    }

    @ViewBuilder
    private var syncIcon: some View {
        switch service.syncManager.compositeState {
        case .idle:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .saving:
            ProgressView().controlSize(.mini)
        case .savedLocally:
            Image(systemName: "internaldrive.fill").foregroundStyle(.blue)
        case .pendingSync:
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.orange)
        case .offline:
            Image(systemName: "wifi.slash").foregroundStyle(.secondary)
        case .statusUnavailable:
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        case .permissionDenied, .error:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func openNewEvent(start: Date, end: Date) {
        let defaultCalId = service.accountManager.writableCalendars.first?.id ?? ""
        newEventDraft = EventDraft(title: "", calendarId: defaultCalId, startDate: start, endDate: end)
        showNewEventSheet = true
    }

    private func nextRoundedHour() -> Date {
        let cal = Calendar.current
        let next = cal.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: next)
        return cal.date(from: comps) ?? next
    }

    private func permissionBanner(title: String, message: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(12)
        .background(.red.opacity(0.08))
    }
}

private struct SyncStatusPopoverView: View {
    @ObservedObject var service: CalendarService

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Synchronization Status")
                .font(.headline)

            statusRow(title: "Calendars (EventKit)", state: service.syncManager.calendarSyncState)
            statusRow(title: "Apple Reminders", state: service.syncManager.remindersSyncState)
            statusRow(title: "Google Tasks", state: service.syncManager.googleTasksSyncState)

            Divider()

            HStack {
                Label(service.syncManager.isOnline ? "Network Online" : "Network Offline", systemImage: service.syncManager.isOnline ? "wifi" : "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh Now") {
                    Task { await service.refreshAll() }
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func statusRow(title: String, state: SyncState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Text(state.label).font(.caption).foregroundStyle(.secondary)
            }
            if let detail = state.detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
