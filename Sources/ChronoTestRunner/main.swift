import Foundation
import ChronoCore

// MARK: - Lightweight Zero-Dependency Test Harness (Runs natively on macOS CLT without Xcode.app)

struct TestFailure: Error {
    let message: String
}

func expect(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw TestFailure(message: message)
    }
}

func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String) throws {
    if a != b {
        throw TestFailure(message: "\(message) — expected \(b), got \(a)")
    }
}

// MARK: - Mock Providers (Never touches real user calendars during automated tests)

final class MockCalendarProvider: CalendarProviding, @unchecked Sendable {
    var permission: PermissionStatus = .authorized
    var accounts: [ChronoAccount] = []
    var calendars: [ChronoCalendar] = []
    var events: [ChronoEvent] = []
    var shouldFailNextSave: ChronoError?
    var externalChangeHandler: (@Sendable () -> Void)?

    func authorizationStatus() -> PermissionStatus { permission }
    func requestAccess() async throws -> Bool { permission == .authorized }

    func fetchAccountsAndCalendars() async throws -> (accounts: [ChronoAccount], calendars: [ChronoCalendar]) {
        guard permission == .authorized else { throw ChronoError.permissionDenied(scope: "Calendar") }
        return (accounts, calendars)
    }

    func fetchEvents(from startDate: Date, to endDate: Date, calendarIds: Set<String>?) async throws -> [ChronoEvent] {
        guard permission == .authorized else { throw ChronoError.permissionDenied(scope: "Calendar") }
        return events.filter { ev in
            let inCal = calendarIds?.contains(ev.calendarId) ?? true
            return inCal && ev.endDate > startDate && ev.startDate < endDate
        }
    }

    func createEvent(_ draft: EventDraft) async throws -> ChronoEvent {
        if let err = shouldFailNextSave { shouldFailNextSave = nil; throw err }
        guard let cal = calendars.first(where: { $0.id == draft.calendarId }) else {
            throw ChronoError.calendarNotFound(calendarId: draft.calendarId)
        }
        if cal.isReadOnly { throw ChronoError.readOnlyCalendar(calendarTitle: cal.title) }
        let ev = ChronoEvent(
            eventIdentifier: UUID().uuidString,
            calendarId: cal.id,
            calendarTitle: cal.title,
            accountName: cal.accountName,
            calendarColor: cal.color,
            title: draft.title,
            startDate: draft.startDate,
            endDate: draft.endDate,
            isAllDay: draft.isAllDay,
            location: draft.location.isEmpty ? nil : draft.location,
            notes: draft.notes.isEmpty ? nil : draft.notes,
            isRecurring: draft.recurrenceRule != nil,
            recurrenceRule: draft.recurrenceRule,
            alarms: draft.alarms,
            isReadOnly: cal.isReadOnly
        )
        events.append(ev)
        return ev
    }

    func updateEvent(_ event: ChronoEvent, with draft: EventDraft, scope: RecurrenceEditScope?) async throws -> ChronoEvent {
        if let err = shouldFailNextSave { shouldFailNextSave = nil; throw err }
        if event.isReadOnly { throw ChronoError.readOnlyCalendar(calendarTitle: event.calendarTitle) }
        if event.isRecurring && scope == nil { throw ChronoError.recurrenceScopeRequired }
        guard let idx = events.firstIndex(where: { $0.eventIdentifier == event.eventIdentifier }) else {
            throw ChronoError.eventNotFound(eventId: event.eventIdentifier)
        }
        var updated = events[idx]
        updated.title = draft.title
        updated.startDate = draft.startDate
        updated.endDate = draft.endDate
        updated.location = draft.location.isEmpty ? nil : draft.location
        updated.notes = draft.notes.isEmpty ? nil : draft.notes
        events[idx] = updated
        return updated
    }

    func deleteEvent(_ event: ChronoEvent, scope: RecurrenceEditScope?) async throws {
        if event.isReadOnly { throw ChronoError.readOnlyCalendar(calendarTitle: event.calendarTitle) }
        if event.isRecurring && scope == nil { throw ChronoError.recurrenceScopeRequired }
        events.removeAll { $0.eventIdentifier == event.eventIdentifier }
    }

    func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject? {
        externalChangeHandler = handler
        return NSObject()
    }
}

final class MockRemindersProvider: RemindersProviding, @unchecked Sendable {
    var lists: [ChronoTaskList] = []
    var reminders: [ChronoReminder] = []

    func authorizationStatus() -> PermissionStatus { .authorized }
    func requestAccess() async throws -> Bool { true }
    func fetchTaskLists() async throws -> [ChronoTaskList] { lists }

    func fetchReminders(in listIds: Set<String>?, includeCompleted: Bool) async throws -> [ChronoReminder] {
        reminders.filter { rem in
            let inList = listIds?.contains(rem.listId) ?? true
            let compOk = includeCompleted || !rem.isCompleted
            return inList && compOk
        }
    }

    func createReminder(title: String, listId: String, dueDate: Date?, hasDueTime: Bool, priority: Int, notes: String?) async throws -> ChronoReminder {
        let list = lists.first { $0.id == listId }!
        let r = ChronoReminder(
            id: UUID().uuidString,
            provider: .appleReminders,
            listId: listId,
            listTitle: list.title,
            accountId: list.accountId,
            accountName: list.accountName,
            title: title,
            notes: notes,
            dueDate: dueDate,
            hasDueTime: hasDueTime,
            priority: priority
        )
        reminders.append(r)
        return r
    }

    func updateReminder(_ reminder: ChronoReminder) async throws -> ChronoReminder {
        guard let idx = reminders.firstIndex(where: { $0.id == reminder.id }) else {
            throw ChronoError.reminderNotFound(reminderId: reminder.id)
        }
        reminders[idx] = reminder
        return reminder
    }

    func setCompleted(_ reminder: ChronoReminder, isCompleted: Bool) async throws -> ChronoReminder {
        var copy = reminder
        copy.isCompleted = isCompleted
        return try await updateReminder(copy)
    }

    func deleteReminder(_ reminder: ChronoReminder) async throws {
        reminders.removeAll { $0.id == reminder.id }
    }
}

final class InMemoryTokenStore: TokenStoring, @unchecked Sendable {
    private var tokens: [String: GoogleOAuthToken] = [:]
    func saveToken(_ token: GoogleOAuthToken, forAccount accountId: String) throws { tokens[accountId] = token }
    func loadToken(forAccount accountId: String) throws -> GoogleOAuthToken? { tokens[accountId] }
    func deleteToken(forAccount accountId: String) throws { tokens.removeValue(forKey: accountId) }
}

// MARK: - Test Suite Runner

@main
struct ChronoTestRunner {
    static func main() async {
        let tests: [(String, @Sendable () async throws -> Void)] = [
            ("1. Exact Event Titles & Multi-Account Discovery", testMultiAccountAndExactTitles),
            ("2. Proportional Block Height & Overlap Column Layout", testProportionalLayoutAndOverlaps),
            ("3. Snapping Intervals (5, 10, 15, 30 min)", testSnappingIntervals),
            ("4. Two-Way Drag Reschedule Without Duplication", testTwoWayDragRescheduleNoDuplicate),
            ("5. Two-Way Resize Updates Duration", testTwoWayResizeDuration),
            ("6. Renaming Preserves Event Identity (No Duplicate)", testRenameNoDuplicate),
            ("7. Read-Only Calendar Guard", testReadOnlyCalendarBlocked),
            ("8. Recurring Event Requires Explicit Scope", testRecurringEventScopeRequired),
            ("9. Failed Save Rolls Back UI State Atomically", testFailedSaveRollback),
            ("10. Undo and Redo Event Modifications", testUndoRedo),
            ("11. External Change Refresh Syncs Edits", testExternalChangeRefresh),
            ("12. Apple Reminders Completion Two-Way Sync", testAppleRemindersCompletion),
            ("13. Google Tasks Date-Only Formatting & Parsing", testGoogleTasksDateOnlyFormatting),
            ("14. Offline Sync State & Honest Local-Save Reporting", testOfflineAndHonestSyncState),
            ("15. Conflict Detection & Free Time Slots", testConflictsAndFreeTime),
            ("16. PKCE Verifier & S256 Challenge Generation", testPKCEGeneration)
        ]

        var passed = 0
        var failed = 0
        for (name, fn) in tests {
            do {
                try await fn()
                print("PASS: \(name)")
                passed += 1
            } catch {
                print("FAIL: \(name) -> \(error)")
                failed += 1
            }
        }
        print("\nChronoTestRunner Summary: \(passed) passed, \(failed) failed out of \(tests.count) tests.")
        if failed > 0 {
            exit(1)
        }
    }

    static func makeBaseDay() -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 22
        comps.hour = 0
        comps.minute = 0
        return Calendar.current.date(from: comps)!
    }

    static func makeTestService() async -> (CalendarService, MockCalendarProvider, MockRemindersProvider) {
        let mockCal = MockCalendarProvider()
        let mockRem = MockRemindersProvider()
        let acc1 = ChronoAccount(id: "g-personal", provider: .eventKitCalendar, displayName: "Google — Personal", accountIdentifier: "g1", sourceTypeDescription: "CalDAV")
        let acc2 = ChronoAccount(id: "icloud", provider: .eventKitCalendar, displayName: "iCloud", accountIdentifier: "ic1", sourceTypeDescription: "iCloud")
        mockCal.accounts = [acc1, acc2]
        mockCal.calendars = [
            ChronoCalendar(id: "cal-college", accountId: "g-personal", accountName: "Google — Personal", title: "College", color: .defaultBlue, isReadOnly: false),
            ChronoCalendar(id: "cal-holidays", accountId: "icloud", accountName: "iCloud", title: "Holidays", color: .defaultGreen, isReadOnly: true, isSubscribed: true, supportsEventModifications: false)
        ]

        let day = makeBaseDay()
        mockCal.events = [
            ChronoEvent(
                eventIdentifier: "ev-ml-1",
                calendarId: "cal-college",
                calendarTitle: "College",
                accountName: "Google — Personal",
                calendarColor: .defaultBlue,
                title: "Machine Learning Study",
                startDate: day.addingTimeInterval(9 * 3600),
                endDate: day.addingTimeInterval(11 * 3600)
            ),
            ChronoEvent(
                eventIdentifier: "ev-holiday-1",
                calendarId: "cal-holidays",
                calendarTitle: "Holidays",
                accountName: "iCloud",
                calendarColor: .defaultGreen,
                title: "National Holiday",
                startDate: day,
                endDate: day.addingTimeInterval(86400),
                isAllDay: true,
                isReadOnly: true
            )
        ]

        mockRem.lists = [
            ChronoTaskList(id: "rem-list-1", provider: .appleReminders, accountId: "icloud", accountName: "iCloud", title: "Reminders", color: .defaultOrange)
        ]
        mockRem.reminders = [
            ChronoReminder(
                id: "rem-1",
                provider: .appleReminders,
                listId: "rem-list-1",
                listTitle: "Reminders",
                accountId: "icloud",
                accountName: "iCloud",
                title: "Submit OS Lab Report",
                dueDate: day.addingTimeInterval(14 * 3600),
                hasDueTime: true
            )
        ]

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ChronoTest-\(UUID().uuidString)")
        let persistence = LocalPersistence(baseDirectory: tempDir)
        let service = await MainActor.run {
            let s = CalendarService(
                calendarProvider: mockCal,
                remindersProvider: mockRem,
                persistence: persistence,
                observeExternalNotifications: false
            )
            s.selectedDate = day
            return s
        }
        await service.refreshAll()
        return (service, mockCal, mockRem)
    }

    static func testMultiAccountAndExactTitles() async throws {
        let (service, _, _) = await makeTestService()
        let (accountsCount, events) = await MainActor.run { (service.accountManager.accounts.count, service.events) }
        try expectEqual(accountsCount, 2, "Should discover both Google and iCloud accounts")
        try expect(events.contains(where: { $0.title == "Machine Learning Study" }), "Exact original title must be preserved")
    }

    static func testProportionalLayoutAndOverlaps() async throws {
        let day = makeBaseDay()
        let e1 = ChronoEvent(eventIdentifier: "a", calendarId: "c", calendarTitle: "C", accountName: "A", calendarColor: .defaultBlue, title: "2h Block", startDate: day.addingTimeInterval(9 * 3600), endDate: day.addingTimeInterval(11 * 3600))
        let e2 = ChronoEvent(eventIdentifier: "b", calendarId: "c", calendarTitle: "C", accountName: "A", calendarColor: .defaultGreen, title: "1h Overlap", startDate: day.addingTimeInterval(10 * 3600), endDate: day.addingTimeInterval(11 * 3600))
        let blocks = CalendarLayoutEngine.layoutEvents([e1, e2], for: day, hourHeight: 60)
        try expectEqual(blocks.count, 2, "Both overlapping events should be positioned")
        let b1 = blocks.first { $0.event.eventIdentifier == "a" }!
        let b2 = blocks.first { $0.event.eventIdentifier == "b" }!
        try expectEqual(b1.height, 120.0, "2h event at 60pt/hr must be 120pt tall")
        try expectEqual(b2.height, 60.0, "1h event at 60pt/hr must be 60pt tall")
        try expectEqual(b1.totalColumns, 2, "Overlapping cluster must have 2 columns")
        try expect(b1.columnIndex != b2.columnIndex, "Overlapping events must occupy distinct columns")
    }

    static func testSnappingIntervals() async throws {
        let day = makeBaseDay()
        let raw = day.addingTimeInterval(9 * 3600 + 7 * 60) // 09:07
        try expectEqual(CalendarLayoutEngine.snap(date: raw, interval: .fiveMinutes), day.addingTimeInterval(9 * 3600 + 5 * 60), "5m snap")
        try expectEqual(CalendarLayoutEngine.snap(date: raw, interval: .tenMinutes), day.addingTimeInterval(9 * 3600 + 10 * 60), "10m snap")
        try expectEqual(CalendarLayoutEngine.snap(date: raw, interval: .fifteenMinutes), day.addingTimeInterval(9 * 3600), "15m snap")
        try expectEqual(CalendarLayoutEngine.snap(date: raw, interval: .thirtyMinutes), day.addingTimeInterval(9 * 3600), "30m snap")
    }

    static func testTwoWayDragRescheduleNoDuplicate() async throws {
        let (service, mockCal, _) = await makeTestService()
        let day = makeBaseDay()
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        var draft = EventDraft(from: event)
        draft.startDate = day.addingTimeInterval(10 * 3600)
        draft.endDate = day.addingTimeInterval(12 * 3600)
        _ = try await service.updateEvent(event, with: draft, actionLabel: "Move Event")

        try expectEqual(mockCal.events.filter { $0.title == "Machine Learning Study" }.count, 1, "Must not create duplicate event")
        let updated = mockCal.events.first { $0.eventIdentifier == "ev-ml-1" }!
        try expectEqual(updated.startDate, day.addingTimeInterval(10 * 3600), "Originating calendar start time must become 10 AM")
        try expectEqual(updated.endDate, day.addingTimeInterval(12 * 3600), "Originating calendar end time must become 12 PM")
    }

    static func testTwoWayResizeDuration() async throws {
        let (service, mockCal, _) = await makeTestService()
        let day = makeBaseDay()
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        var draft = EventDraft(from: event)
        draft.endDate = day.addingTimeInterval(12 * 3600 + 1800) // 12:30 PM
        _ = try await service.updateEvent(event, with: draft, actionLabel: "Resize Event")
        let updated = mockCal.events.first { $0.eventIdentifier == "ev-ml-1" }!
        try expectEqual(updated.duration, 3.5 * 3600, "Resized duration must persist to provider")
    }

    static func testRenameNoDuplicate() async throws {
        let (service, mockCal, _) = await makeTestService()
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        var draft = EventDraft(from: event)
        draft.title = "Machine Learning Deep Dive"
        _ = try await service.updateEvent(event, with: draft, actionLabel: "Rename Event")
        try expectEqual(mockCal.events.count, 2, "Total event count must remain unchanged")
        try expectEqual(mockCal.events.first { $0.eventIdentifier == "ev-ml-1" }?.title, "Machine Learning Deep Dive", "Renamed title persisted")
    }

    static func testReadOnlyCalendarBlocked() async throws {
        let (service, _, _) = await makeTestService()
        let roEvent = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-holiday-1" }! }
        var draft = EventDraft(from: roEvent)
        draft.title = "Attempted Edit"
        var caughtReadOnly = false
        do {
            _ = try await service.updateEvent(roEvent, with: draft)
        } catch ChronoError.readOnlyCalendar {
            caughtReadOnly = true
        }
        try expect(caughtReadOnly, "Read-only calendar edits must throw ChronoError.readOnlyCalendar")
    }

    static func testRecurringEventScopeRequired() async throws {
        let (service, mockCal, _) = await makeTestService()
        let day = makeBaseDay()
        let recurring = ChronoEvent(
            eventIdentifier: "ev-rec-1",
            calendarId: "cal-college",
            calendarTitle: "College",
            accountName: "Google — Personal",
            calendarColor: .defaultBlue,
            title: "Weekly Standup",
            startDate: day.addingTimeInterval(15 * 3600),
            endDate: day.addingTimeInterval(16 * 3600),
            isRecurring: true,
            recurrenceRule: ChronoRecurrenceRule(frequency: .weekly)
        )
        mockCal.events.append(recurring)
        await service.refreshEventsOnly()

        var draft = EventDraft(from: recurring)
        draft.startDate = day.addingTimeInterval(16 * 3600)
        draft.endDate = day.addingTimeInterval(17 * 3600)

        var caughtScope = false
        do {
            _ = try await service.updateEvent(recurring, with: draft, scope: nil)
        } catch ChronoError.recurrenceScopeRequired {
            caughtScope = true
        }
        try expect(caughtScope, "Recurring edit without scope must require explicit scope")
        let pendingExists = await MainActor.run { service.pendingRecurrenceAction != nil }
        try expect(pendingExists, "Pending recurrence prompt must be populated")

        await service.resolvePendingRecurrenceAction(with: .thisEventOnly)
        try expectEqual(mockCal.events.first { $0.eventIdentifier == "ev-rec-1" }?.startDate, day.addingTimeInterval(16 * 3600), "Resolving scope must apply update")
    }

    static func testFailedSaveRollback() async throws {
        let (service, mockCal, _) = await makeTestService()
        let day = makeBaseDay()
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        mockCal.shouldFailNextSave = .saveFailed(reason: "Simulated EventKit write failure")

        var draft = EventDraft(from: event)
        draft.startDate = day.addingTimeInterval(13 * 3600)
        draft.endDate = day.addingTimeInterval(15 * 3600)

        var threw = false
        do {
            _ = try await service.updateEvent(event, with: draft)
        } catch {
            threw = true
        }
        try expect(threw, "Failed save must throw")
        let uiStart = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }!.startDate }
        try expectEqual(uiStart, day.addingTimeInterval(9 * 3600), "UI state must roll back to 9 AM on failed save")
    }

    static func testUndoRedo() async throws {
        let (service, mockCal, _) = await makeTestService()
        let day = makeBaseDay()
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        var draft = EventDraft(from: event)
        draft.startDate = day.addingTimeInterval(10 * 3600)
        draft.endDate = day.addingTimeInterval(12 * 3600)
        _ = try await service.updateEvent(event, with: draft, actionLabel: "Move")

        await service.undoLastEventChange()
        try expectEqual(mockCal.events.first { $0.eventIdentifier == "ev-ml-1" }?.startDate, day.addingTimeInterval(9 * 3600), "Undo restores 9 AM")

        await service.redoLastEventChange()
        try expectEqual(mockCal.events.first { $0.eventIdentifier == "ev-ml-1" }?.startDate, day.addingTimeInterval(10 * 3600), "Redo reapplies 10 AM")
    }

    static func testExternalChangeRefresh() async throws {
        let (service, mockCal, _) = await makeTestService()
        // Simulate external edit in Google Calendar / Apple Calendar
        if let idx = mockCal.events.firstIndex(where: { $0.eventIdentifier == "ev-ml-1" }) {
            mockCal.events[idx].title = "Machine Learning Study (Edited on iPhone)"
        }
        await service.refreshEventsOnly()
        let updatedTitle = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }?.title }
        try expectEqual(updatedTitle, "Machine Learning Study (Edited on iPhone)", "External calendar edits must appear in Chrono")
    }

    static func testAppleRemindersCompletion() async throws {
        let (service, _, mockRem) = await makeTestService()
        let rem = await MainActor.run { service.appleReminders.first { $0.id == "rem-1" }! }
        await service.toggleReminderCompleted(rem)
        try expectEqual(mockRem.reminders.first { $0.id == "rem-1" }?.isCompleted, true, "Apple Reminders completion must persist")
    }

    static func testGoogleTasksDateOnlyFormatting() async throws {
        let day = makeBaseDay().addingTimeInterval(15 * 3600 + 30 * 60) // 15:30 local
        let formatted = GoogleTasksProvider.formatGoogleTasksDueDate(day)
        try expectEqual(formatted, "2026-12-22T00:00:00.000Z", "Google Tasks due date must be RFC 3339 midnight UTC date-only")
        let parsed = GoogleTasksProvider.parseGoogleTasksDueDate(formatted)
        try expect(parsed != nil, "Should parse RFC 3339 date")
        try expectEqual(Calendar.current.component(.day, from: parsed!), 22, "Parsed day matches")
    }

    static func testOfflineAndHonestSyncState() async throws {
        let (service, _, _) = await makeTestService()
        await MainActor.run { service.syncManager.setOnlineForTesting(false) }
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        var draft = EventDraft(from: event)
        draft.title = "Offline Edit"
        _ = try await service.updateEvent(event, with: draft)
        let state = await MainActor.run { service.syncManager.calendarSyncState }
        if case .savedLocally = state {
            // Expected honest offline local-save state
        } else {
            throw TestFailure(message: "Expected .savedLocally when offline, got \(state)")
        }
    }

    static func testConflictsAndFreeTime() async throws {
        let day = makeBaseDay()
        let a = ChronoEvent(eventIdentifier: "1", calendarId: "c", calendarTitle: "C", accountName: "A", calendarColor: .defaultBlue, title: "A", startDate: day.addingTimeInterval(9 * 3600), endDate: day.addingTimeInterval(11 * 3600))
        let b = ChronoEvent(eventIdentifier: "2", calendarId: "c", calendarTitle: "C", accountName: "A", calendarColor: .defaultBlue, title: "B", startDate: day.addingTimeInterval(10 * 3600), endDate: day.addingTimeInterval(12 * 3600))
        let conflicts = CalendarLayoutEngine.detectConflicts(in: [a, b])
        try expectEqual(conflicts.count, 1, "Should detect 1 schedule conflict")
        let free = CalendarLayoutEngine.detectFreeTimeSlots(in: [a, b], on: day, workdayStartHour: 8, workdayEndHour: 14, minimumMinutes: 30)
        try expectEqual(free.count, 2, "Should detect 8-9 AM and 12-2 PM free slots")
    }

    static func testPKCEGeneration() async throws {
        let verifier = GoogleOAuthClient.generateCodeVerifier()
        let challenge = GoogleOAuthClient.codeChallenge(for: verifier)
        try expect(verifier.count >= 43, "PKCE verifier must be >= 43 chars")
        try expect(!challenge.contains("=") && !challenge.contains("+") && !challenge.contains("/"), "PKCE S256 challenge must be base64url encoded")
    }
}
