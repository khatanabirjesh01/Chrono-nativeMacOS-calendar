import Foundation
import WidgetKit

/// Central application coordinator for Chrono.
/// Integrates EventKit Calendars, Apple Reminders, Google Tasks, Undo/Redo, Notifications, and Local Productivity metadata.
/// Strictly guarantees:
/// 1. No mock events in production.
/// 2. Every modification persists to its originating provider; failed saves roll back UI state atomically.
/// 3. External changes trigger live refreshes without silently overwriting external edits.
@MainActor
public final class CalendarService: ObservableObject {
    // Navigation & View State (Week View is default)
    @Published public var viewMode: ChronoViewMode = .week
    @Published public var selectedDate: Date = Date()
    @Published public var events: [ChronoEvent] = []
    @Published public var appleReminders: [ChronoReminder] = []
    @Published public var googleTasks: [ChronoReminder] = []
    @Published public var preferences: ChronoPreferences
    @Published public var calendarPermission: PermissionStatus = .notDetermined
    @Published public var remindersPermission: PermissionStatus = .notDetermined
    @Published public var isLoading: Bool = false

    // Active Focus Timer (local productivity metadata only)
    @Published public var activeFocusSession: FocusSessionRecord?

    // Pending recurrence scope prompt for drag/resize/delete
    @Published public var pendingRecurrenceAction: PendingRecurrenceAction?

    // Dependencies
    public let calendarProvider: CalendarProviding
    public let remindersProvider: RemindersProviding
    public let googleTasksProvider: GoogleTasksProvider
    public let accountManager: AccountManager
    public let syncManager: SynchronizationManager
    public let undoStack: ChronoUndoStack
    public let notificationManager: NotificationManager
    public let persistence: LocalPersistence

    private nonisolated(unsafe) var eventStoreObserverToken: AnyObject?
    private var refreshTask: Task<Void, Never>?

    public struct PendingRecurrenceAction: Identifiable, Sendable {
        public let id = UUID()
        public let event: ChronoEvent
        public let draft: EventDraft? // nil means delete
        public let actionLabel: String
    }

    public init(
        calendarProvider: CalendarProviding = EventKitCalendarProvider(),
        remindersProvider: RemindersProviding = AppleRemindersProvider(),
        googleTasksProvider: GoogleTasksProvider = GoogleTasksProvider(),
        persistence: LocalPersistence = LocalPersistence(),
        syncManager: SynchronizationManager? = nil,
        notificationManager: NotificationManager = NotificationManager(),
        observeExternalNotifications: Bool = true
    ) {
        let loadedPrefs = persistence.loadPreferences()
        self.calendarProvider = calendarProvider
        self.remindersProvider = remindersProvider
        self.googleTasksProvider = googleTasksProvider
        self.persistence = persistence
        self.preferences = loadedPrefs
        self.accountManager = AccountManager(preferences: loadedPrefs)
        self.syncManager = syncManager ?? SynchronizationManager(startNetworkMonitor: observeExternalNotifications)
        self.undoStack = ChronoUndoStack()
        self.notificationManager = notificationManager

        self.calendarPermission = calendarProvider.authorizationStatus()
        self.remindersPermission = remindersProvider.authorizationStatus()

        Task {
            await googleTasksProvider.configure(
                clientId: loadedPrefs.googleOAuthClientId,
                clientSecret: loadedPrefs.googleOAuthClientSecret.isEmpty ? nil : loadedPrefs.googleOAuthClientSecret
            )
            await googleTasksProvider.setAccounts(loadedPrefs.googleAccounts)
        }

        if observeExternalNotifications {
            self.eventStoreObserverToken = calendarProvider.observeExternalChanges { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedExternalRefresh()
                }
            }
        }
    }

    deinit {
        if let token = eventStoreObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
    }

    // MARK: - Boot & Permissions

    public func bootstrap() async {
        calendarPermission = calendarProvider.authorizationStatus()
        remindersPermission = remindersProvider.authorizationStatus()

        if calendarPermission == .notDetermined {
            do {
                let granted = try await calendarProvider.requestAccess()
                calendarPermission = granted ? .authorized : .denied
            } catch {
                calendarPermission = .denied
                syncManager.markCalendarError(error)
            }
        }

        if remindersPermission == .notDetermined {
            do {
                let granted = try await remindersProvider.requestAccess()
                remindersPermission = granted ? .authorized : .denied
            } catch {
                remindersPermission = .denied
                syncManager.markRemindersState(.permissionDenied(scope: "Reminders"))
            }
        }

        _ = await notificationManager.requestAuthorization()
        await refreshAll()
    }

    public func requestCalendarPermission() async {
        do {
            let granted = try await calendarProvider.requestAccess()
            calendarPermission = granted ? .authorized : .denied
            if granted { await refreshCalendarsAndEvents() }
        } catch {
            calendarPermission = .denied
            syncManager.markCalendarError(error)
        }
    }

    public func requestRemindersPermission() async {
        do {
            let granted = try await remindersProvider.requestAccess()
            remindersPermission = granted ? .authorized : .denied
            if granted { await refreshAppleReminders() }
        } catch {
            remindersPermission = .denied
            syncManager.markRemindersState(.permissionDenied(scope: "Reminders"))
        }
    }

    // MARK: - Navigation & Date Range Window

    public var visibleDateRange: (start: Date, end: Date) {
        let cal = Calendar.current
        switch viewMode {
        case .day:
            let start = cal.startOfDay(for: selectedDate)
            let end = cal.date(byAdding: .day, value: 1, to: start)!
            return (start, end)
        case .week:
            let startOfWeek = Self.startOfWeek(for: selectedDate, calendar: cal)
            let end = cal.date(byAdding: .day, value: 7, to: startOfWeek)!
            return (startOfWeek, end)
        case .month:
            let comps = cal.dateComponents([.year, .month], from: selectedDate)
            let monthStart = cal.date(from: comps)!
            let rangeStart = cal.date(byAdding: .day, value: -7, to: monthStart)!
            let rangeEnd = cal.date(byAdding: .day, value: 42, to: monthStart)!
            return (rangeStart, rangeEnd)
        case .agenda, .reminders:
            let start = cal.startOfDay(for: selectedDate)
            let end = cal.date(byAdding: .day, value: 30, to: start)!
            return (start, end)
        }
    }

    public static func startOfWeek(for date: Date, calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: comps) ?? calendar.startOfDay(for: date)
    }

    public func navigate(by step: Int) {
        let cal = Calendar.current
        switch viewMode {
        case .day:
            selectedDate = cal.date(byAdding: .day, value: step, to: selectedDate) ?? selectedDate
        case .week:
            selectedDate = cal.date(byAdding: .day, value: step * 7, to: selectedDate) ?? selectedDate
        case .month:
            selectedDate = cal.date(byAdding: .month, value: step, to: selectedDate) ?? selectedDate
        case .agenda, .reminders:
            selectedDate = cal.date(byAdding: .day, value: step * 7, to: selectedDate) ?? selectedDate
        }
        Task { await refreshEventsOnly() }
    }

    public func jumpToToday() {
        selectedDate = Date()
        Task { await refreshEventsOnly() }
    }

    public func setViewMode(_ mode: ChronoViewMode) {
        viewMode = mode
        Task { await refreshEventsOnly() }
    }

    // MARK: - Refreshing Real Provider Data

    public func refreshAll() async {
        isLoading = true
        defer { isLoading = false }
        await refreshCalendarsAndEvents()
        await refreshAppleReminders()
        await refreshGoogleTasks()
        await syncNotificationsAndWidgets()
    }

    public func refreshCalendarsAndEvents() async {
        calendarPermission = calendarProvider.authorizationStatus()
        guard calendarPermission == .authorized else {
            syncManager.markCalendarError(ChronoError.permissionDenied(scope: "Calendar"))
            return
        }
        do {
            let (accounts, calendars) = try await calendarProvider.fetchAccountsAndCalendars()
            accountManager.accounts = accounts
            accountManager.calendars = calendars
            await refreshEventsOnly()
        } catch {
            syncManager.markCalendarError(error)
        }
    }

    public func refreshEventsOnly() async {
        guard calendarProvider.authorizationStatus() == .authorized else { return }
        let range = visibleDateRange
        // Fetch a modest buffer around the visible range for smooth navigation & menu bar lookahead.
        let fetchStart = min(range.start, Calendar.current.startOfDay(for: Date()))
        let fetchEnd = max(range.end, Date().addingTimeInterval(48 * 3600))
        let visibleIds = accountManager.calendars.isEmpty ? nil : accountManager.visibleCalendarIds

        do {
            let fetched = try await calendarProvider.fetchEvents(from: fetchStart, to: fetchEnd, calendarIds: visibleIds)
            events = fetched
            syncManager.markCalendarRefreshed()
            await syncNotificationsAndWidgets()
        } catch {
            syncManager.markCalendarError(error)
        }
    }

    public func refreshAppleReminders() async {
        remindersPermission = remindersProvider.authorizationStatus()
        guard remindersPermission == .authorized else {
            syncManager.markRemindersState(.permissionDenied(scope: "Reminders"))
            return
        }
        do {
            let lists = try await remindersProvider.fetchTaskLists()
            accountManager.appleReminderLists = lists
            let visibleIds = accountManager.visibleAppleReminderListIds
            let fetched = try await remindersProvider.fetchReminders(
                in: visibleIds,
                includeCompleted: accountManager.showCompletedReminders
            )
            appleReminders = fetched
            syncManager.markRemindersState(.idle(lastRefreshed: Date()))
        } catch {
            syncManager.markRemindersState(.error(message: error.localizedDescription))
        }
    }

    public func refreshGoogleTasks() async {
        let accounts = await googleTasksProvider.configuredAccounts()
        guard !accounts.isEmpty else {
            accountManager.googleTaskLists = []
            googleTasks = []
            return
        }
        guard syncManager.isOnline else {
            syncManager.markGoogleTasksState(.offline)
            return
        }
        do {
            let lists = try await googleTasksProvider.fetchAllTaskLists()
            accountManager.googleTaskLists = lists
            var loaded: [ChronoReminder] = []
            for list in accountManager.visibleGoogleTaskLists {
                let tasks = try await googleTasksProvider.fetchTasks(
                    for: list,
                    includeCompleted: accountManager.showCompletedReminders
                )
                loaded.append(contentsOf: tasks)
            }
            googleTasks = loaded
            syncManager.markGoogleTasksState(.idle(lastRefreshed: Date()))
            preferences.googleAccounts = await googleTasksProvider.configuredAccounts()
            persistPreferences()
        } catch {
            syncManager.markGoogleTasksState(.error(message: error.localizedDescription))
            preferences.googleAccounts = await googleTasksProvider.configuredAccounts()
            persistPreferences()
        }
    }

    private func scheduleDebouncedExternalRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.refreshCalendarsAndEvents()
            await self?.refreshAppleReminders()
        }
    }

    // MARK: - Two-Way Calendar Event Mutations (with Rollback & Undo)

    public func createEvent(_ draft: EventDraft) async throws -> ChronoEvent {
        syncManager.beginCalendarSave()
        do {
            let created = try await calendarProvider.createEvent(draft)
            events.append(created)
            events.sort { $0.startDate < $1.startDate }
            let sourceType = accountManager.calendars.first(where: { $0.id == created.calendarId })?.sourceType ?? "CalDAV"
            syncManager.completeEventKitSave(calendarSourceType: sourceType)
            await syncNotificationsAndWidgets()
            return created
        } catch {
            syncManager.markCalendarError(error)
            throw error
        }
    }

    /// Updates an event with optimistic UI + atomic rollback on failure.
    /// If the event is recurring and `scope == nil`, surfaces `pendingRecurrenceAction` rather than guessing.
    public func updateEvent(
        _ event: ChronoEvent,
        with draft: EventDraft,
        scope: RecurrenceEditScope? = nil,
        recordUndo: Bool = true,
        actionLabel: String = "Edit Event"
    ) async throws -> ChronoEvent {
        if event.isReadOnly {
            let err = ChronoError.readOnlyCalendar(calendarTitle: event.calendarTitle)
            syncManager.markCalendarError(err)
            throw err
        }
        if event.isRecurring && scope == nil {
            pendingRecurrenceAction = PendingRecurrenceAction(event: event, draft: draft, actionLabel: actionLabel)
            throw ChronoError.recurrenceScopeRequired
        }

        let previousEvents = events
        let beforeDraft = EventDraft(from: event)

        // Optimistic update
        if let idx = events.firstIndex(where: { $0.id == event.id }) {
            var optimistic = events[idx]
            optimistic.title = draft.title
            optimistic.startDate = draft.startDate
            optimistic.endDate = draft.endDate
            optimistic.isAllDay = draft.isAllDay
            optimistic.location = draft.location.isEmpty ? nil : draft.location
            optimistic.notes = draft.notes.isEmpty ? nil : draft.notes
            events[idx] = optimistic
        }

        syncManager.beginCalendarSave()
        do {
            let saved = try await calendarProvider.updateEvent(event, with: draft, scope: scope)
            if let idx = events.firstIndex(where: { $0.id == event.id }) {
                events[idx] = saved
            } else {
                await refreshEventsOnly()
            }
            if recordUndo {
                undoStack.record(EventModificationSnapshot(
                    eventId: saved.eventIdentifier,
                    before: beforeDraft,
                    after: draft,
                    scope: scope,
                    actionLabel: actionLabel
                ))
            }
            let sourceType = accountManager.calendars.first(where: { $0.id == saved.calendarId })?.sourceType ?? "CalDAV"
            syncManager.completeEventKitSave(calendarSourceType: sourceType)
            await syncNotificationsAndWidgets()
            return saved
        } catch {
            // Atomic rollback of UI state on save failure
            events = previousEvents
            syncManager.markCalendarError(error)
            throw error
        }
    }

    public func deleteEvent(_ event: ChronoEvent, scope: RecurrenceEditScope? = nil) async throws {
        if event.isReadOnly {
            let err = ChronoError.readOnlyCalendar(calendarTitle: event.calendarTitle)
            syncManager.markCalendarError(err)
            throw err
        }
        if event.isRecurring && scope == nil {
            pendingRecurrenceAction = PendingRecurrenceAction(event: event, draft: nil, actionLabel: "Delete Event")
            throw ChronoError.recurrenceScopeRequired
        }

        let previousEvents = events
        events.removeAll { $0.id == event.id }
        syncManager.beginCalendarSave()
        do {
            try await calendarProvider.deleteEvent(event, scope: scope)
            let sourceType = accountManager.calendars.first(where: { $0.id == event.calendarId })?.sourceType ?? "CalDAV"
            syncManager.completeEventKitSave(calendarSourceType: sourceType)
            if scope == .thisAndFutureEvents {
                await refreshEventsOnly()
            }
            await syncNotificationsAndWidgets()
        } catch {
            events = previousEvents
            syncManager.markCalendarError(error)
            throw error
        }
    }

    public func resolvePendingRecurrenceAction(with scope: RecurrenceEditScope) async {
        guard let pending = pendingRecurrenceAction else { return }
        pendingRecurrenceAction = nil
        if let draft = pending.draft {
            _ = try? await updateEvent(pending.event, with: draft, scope: scope, actionLabel: pending.actionLabel)
        } else {
            try? await deleteEvent(pending.event, scope: scope)
        }
    }

    public func undoLastEventChange() async {
        guard let snap = undoStack.popUndo(),
              let current = events.first(where: { $0.eventIdentifier == snap.eventId }) else { return }
        _ = try? await updateEvent(current, with: snap.before, scope: snap.scope, recordUndo: false, actionLabel: "Undo")
    }

    public func redoLastEventChange() async {
        guard let snap = undoStack.popRedo(),
              let current = events.first(where: { $0.eventIdentifier == snap.eventId }) else { return }
        _ = try? await updateEvent(current, with: snap.after, scope: snap.scope, recordUndo: false, actionLabel: "Redo")
    }

    // MARK: - Reminders & Google Tasks Mutations

    public var allRemindersAndTasks: [ChronoReminder] {
        (appleReminders + googleTasks).sorted { lhs, rhs in
            if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
            switch (lhs.dueDate, rhs.dueDate) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
    }

    public var pendingRemindersCount: Int {
        allRemindersAndTasks.filter { !$0.isCompleted }.count
    }

    public func createReminder(
        title: String,
        list: ChronoTaskList,
        dueDate: Date?,
        hasDueTime: Bool,
        priority: Int = 0,
        notes: String? = nil
    ) async throws -> ChronoReminder {
        switch list.provider {
        case .appleReminders:
            let created = try await remindersProvider.createReminder(
                title: title,
                listId: list.id,
                dueDate: dueDate,
                hasDueTime: hasDueTime,
                priority: priority,
                notes: notes
            )
            appleReminders.append(created)
            await syncNotificationsAndWidgets()
            return created
        case .googleTasks:
            let created = try await googleTasksProvider.createTask(
                title: title,
                in: list,
                dueDate: dueDate,
                notes: notes
            )
            googleTasks.append(created)
            await syncNotificationsAndWidgets()
            return created
        }
    }

    public func toggleReminderCompleted(_ reminder: ChronoReminder) async {
        let newState = !reminder.isCompleted
        switch reminder.provider {
        case .appleReminders:
            let previous = appleReminders
            if let idx = appleReminders.firstIndex(where: { $0.id == reminder.id }) {
                appleReminders[idx].isCompleted = newState
            }
            do {
                let saved = try await remindersProvider.setCompleted(reminder, isCompleted: newState)
                if let idx = appleReminders.firstIndex(where: { $0.id == reminder.id }) {
                    if !accountManager.showCompletedReminders && saved.isCompleted {
                        appleReminders.remove(at: idx)
                    } else {
                        appleReminders[idx] = saved
                    }
                }
                await syncNotificationsAndWidgets()
            } catch {
                appleReminders = previous
                syncManager.markRemindersState(.error(message: error.localizedDescription))
            }
        case .googleTasks:
            guard let list = accountManager.googleTaskLists.first(where: { $0.id == reminder.listId }) else { return }
            let previous = googleTasks
            if let idx = googleTasks.firstIndex(where: { $0.id == reminder.id }) {
                googleTasks[idx].isCompleted = newState
            }
            do {
                let saved = try await googleTasksProvider.setCompleted(reminder, isCompleted: newState, in: list)
                if let idx = googleTasks.firstIndex(where: { $0.id == reminder.id }) {
                    if !accountManager.showCompletedReminders && saved.isCompleted {
                        googleTasks.remove(at: idx)
                    } else {
                        googleTasks[idx] = saved
                    }
                }
                await syncNotificationsAndWidgets()
            } catch {
                googleTasks = previous
                syncManager.markGoogleTasksState(.error(message: error.localizedDescription))
            }
        }
    }

    public func updateReminder(_ reminder: ChronoReminder) async throws {
        switch reminder.provider {
        case .appleReminders:
            let previous = appleReminders
            do {
                let saved = try await remindersProvider.updateReminder(reminder)
                if let idx = appleReminders.firstIndex(where: { $0.id == reminder.id }) {
                    appleReminders[idx] = saved
                }
                await syncNotificationsAndWidgets()
            } catch {
                appleReminders = previous
                syncManager.markRemindersState(.error(message: error.localizedDescription))
                throw error
            }
        case .googleTasks:
            guard let list = accountManager.googleTaskLists.first(where: { $0.id == reminder.listId }) else { return }
            let previous = googleTasks
            do {
                let saved = try await googleTasksProvider.updateTask(reminder, in: list)
                if let idx = googleTasks.firstIndex(where: { $0.id == reminder.id }) {
                    googleTasks[idx] = saved
                }
                await syncNotificationsAndWidgets()
            } catch {
                googleTasks = previous
                syncManager.markGoogleTasksState(.error(message: error.localizedDescription))
                throw error
            }
        }
    }

    public func deleteReminder(_ reminder: ChronoReminder) async throws {
        switch reminder.provider {
        case .appleReminders:
            let previous = appleReminders
            appleReminders.removeAll { $0.id == reminder.id }
            do {
                try await remindersProvider.deleteReminder(reminder)
                await syncNotificationsAndWidgets()
            } catch {
                appleReminders = previous
                syncManager.markRemindersState(.error(message: error.localizedDescription))
                throw error
            }
        case .googleTasks:
            guard let list = accountManager.googleTaskLists.first(where: { $0.id == reminder.listId }) else { return }
            let previous = googleTasks
            googleTasks.removeAll { $0.id == reminder.id }
            do {
                try await googleTasksProvider.deleteTask(reminder, in: list)
                await syncNotificationsAndWidgets()
            } catch {
                googleTasks = previous
                syncManager.markGoogleTasksState(.error(message: error.localizedDescription))
                throw error
            }
        }
    }

    // MARK: - Google Tasks Account Management

    public func updateGoogleOAuthCredentials(clientId: String, clientSecret: String) async {
        preferences.googleOAuthClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.googleOAuthClientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        persistPreferences()
        await googleTasksProvider.configure(
            clientId: preferences.googleOAuthClientId,
            clientSecret: preferences.googleOAuthClientSecret.isEmpty ? nil : preferences.googleOAuthClientSecret
        )
    }

    public func connectGoogleTasksAccount() async throws -> GoogleAccountProfile {
        let profile = try await googleTasksProvider.addAccount()
        preferences.googleAccounts = await googleTasksProvider.configuredAccounts()
        persistPreferences()
        await refreshGoogleTasks()
        return profile
    }

    public func reauthorizeGoogleTasksAccount(_ account: GoogleAccountProfile) async throws -> GoogleAccountProfile {
        let profile = try await googleTasksProvider.reauthorizeAccount(account)
        preferences.googleAccounts = await googleTasksProvider.configuredAccounts()
        persistPreferences()
        await refreshGoogleTasks()
        return profile
    }

    public func removeGoogleTasksAccount(_ account: GoogleAccountProfile) async throws {
        try await googleTasksProvider.removeAccount(account.id)
        preferences.googleAccounts = await googleTasksProvider.configuredAccounts()
        persistPreferences()
        googleTasks.removeAll { $0.accountId == account.id }
        accountManager.googleTaskLists.removeAll { $0.accountId == account.id }
    }

    // MARK: - Visibility & Preferences

    public func toggleCalendarVisibility(_ calendarId: String) {
        accountManager.toggleCalendarVisibility(calendarId)
        preferences.hiddenCalendarIds = accountManager.hiddenCalendarIds
        persistPreferences()
        Task { await refreshEventsOnly() }
    }

    public func toggleTaskListVisibility(_ listId: String) {
        accountManager.toggleTaskListVisibility(listId)
        preferences.hiddenTaskListIds = accountManager.hiddenTaskListIds
        persistPreferences()
        Task {
            await refreshAppleReminders()
            await refreshGoogleTasks()
        }
    }

    public func setShowCompletedReminders(_ show: Bool) {
        accountManager.showCompletedReminders = show
        preferences.showCompletedReminders = show
        persistPreferences()
        Task {
            await refreshAppleReminders()
            await refreshGoogleTasks()
        }
    }

    public func persistPreferences() {
        persistence.savePreferences(preferences)
    }

    // MARK: - Current & Upcoming Event Helpers (Menu Bar & Widgets)

    public func currentEvent(at now: Date = Date()) -> ChronoEvent? {
        events.first { !$0.isAllDay && $0.startDate <= now && $0.endDate > now }
    }

    public func nextUpcomingEvent(at now: Date = Date()) -> ChronoEvent? {
        events
            .filter { !$0.isAllDay && $0.startDate > now }
            .sorted { $0.startDate < $1.startDate }
            .first
    }

    public func todayEvents(at now: Date = Date()) -> [ChronoEvent] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        return events.filter { $0.endDate > start && $0.startDate < end }
    }

    // MARK: - Local Productivity Metadata (Never Mutates Source Events)

    public func startFocusTimer(for event: ChronoEvent) {
        activeFocusSession = FocusSessionRecord(
            linkedEventId: event.id,
            linkedEventTitle: event.title,
            plannedDuration: max(300, event.duration),
            startedAt: Date()
        )
    }

    public func stopFocusTimer(completed: Bool) {
        guard var session = activeFocusSession else { return }
        session.endedAt = Date()
        session.completed = completed
        preferences.focusSessions.insert(session, at: 0)
        if preferences.focusSessions.count > 200 {
            preferences.focusSessions = Array(preferences.focusSessions.prefix(200))
        }
        activeFocusSession = nil
        persistPreferences()
    }

    public func addDailyRoutine(_ item: DailyRoutineItem) {
        preferences.dailyRoutines.append(item)
        persistPreferences()
    }

    public func removeDailyRoutine(_ id: String) {
        preferences.dailyRoutines.removeAll { $0.id == id }
        persistPreferences()
    }

    public func applyRoutineItem(_ item: DailyRoutineItem, on day: Date) async throws {
        guard let targetCalId = item.targetCalendarId ?? accountManager.writableCalendars.first?.id else {
            throw ChronoError.calendarNotFound(calendarId: "")
        }
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        guard let start = cal.date(bySettingHour: item.startHour, minute: item.startMinute, second: 0, of: dayStart) else {
            throw ChronoError.invalidTimeRange
        }
        let end = start.addingTimeInterval(TimeInterval(item.durationMinutes * 60))
        let draft = EventDraft(title: item.title, calendarId: targetCalId, startDate: start, endDate: end)
        _ = try await createEvent(draft)
    }

    // MARK: - Notifications & WidgetKit Snapshot

    public func syncNotificationsAndWidgets() async {
        await notificationManager.syncNotifications(
            events: events,
            reminders: appleReminders,
            preferences: preferences
        )
        let now = Date()
        let upcoming = events
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(12)
            .map { WidgetEventSnapshot(from: $0) }
        let pendingRems = allRemindersAndTasks
            .filter { !$0.isCompleted }
            .prefix(12)
            .map { WidgetReminderSnapshot(from: $0) }
        let snapshot = WidgetDataSnapshot(
            generatedAt: now,
            privacyRedactTitles: preferences.widgetPrivacyRedactTitles,
            upcomingEvents: Array(upcoming),
            pendingReminderCount: pendingRemindersCount,
            pendingReminders: Array(pendingRems)
        )
        persistence.saveWidgetSnapshot(snapshot)
        if Bundle.main.bundlePath.hasSuffix(".app") {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
