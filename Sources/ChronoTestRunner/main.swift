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
            isReadOnly: cal.isReadOnly,
            lastModifiedDate: Date()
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
        if let known = event.lastModifiedDate,
           let current = events[idx].lastModifiedDate,
           current.timeIntervalSince(known) > 2.0 {
            throw ChronoError.externalModificationConflict(eventTitle: event.title)
        }
        var updated = events[idx]
        updated.title = draft.title
        updated.startDate = draft.startDate
        updated.endDate = draft.endDate
        updated.location = draft.location.isEmpty ? nil : draft.location
        updated.notes = draft.notes.isEmpty ? nil : draft.notes
        updated.lastModifiedDate = Date()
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

// MARK: - Mock URLProtocol for Google Tasks REST API v1 Integration Tests

final class MockGoogleTasksURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

func makeMockURLSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockGoogleTasksURLProtocol.self]
    return URLSession(configuration: config)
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
            ("16. PKCE Verifier & S256 Challenge Generation", testPKCEGeneration),
            ("17. Google Tasks API Pagination & Original ID Preservation", testGoogleTasksPaginationAndIds),
            ("18. Google Tasks Completion & Reopen Two-Way PATCH Sync", testGoogleTasksCompletionSync),
            ("19. Google Tasks HTTP 401 Auth Failure Marks Reauth Needed", testGoogleTasksAuthFailure),
            ("20. Google Tasks HTTP 429 Rate Limit Handling", testGoogleTasksRateLimit),
            ("21. External Modification Conflict Prevents Silent Overwrite", testExternalModificationConflict),
            ("22. Account-Level & Calendar-Level Visibility Toggles", testVisibilityToggles),
            ("23. Widget Snapshot Privacy Redaction & 1,000-Event Layout Benchmark", testWidgetPrivacyAndPerformanceBenchmark)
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
        let baseModified = Date(timeIntervalSince1970: 1_766_400_000)
        mockCal.events = [
            ChronoEvent(
                eventIdentifier: "ev-ml-1",
                calendarId: "cal-college",
                calendarTitle: "College",
                accountName: "Google — Personal",
                calendarColor: .defaultBlue,
                title: "Machine Learning Study",
                startDate: day.addingTimeInterval(9 * 3600),
                endDate: day.addingTimeInterval(11 * 3600),
                lastModifiedDate: baseModified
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
                isReadOnly: true,
                lastModifiedDate: baseModified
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
        let day = makeBaseDay().addingTimeInterval(15 * 3600 + 30 * 60)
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
            // Expected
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

    // MARK: - New Deep Integration & Benchmark Tests (17-23)

    static func testGoogleTasksPaginationAndIds() async throws {
        let tokenStore = InMemoryTokenStore()
        let account = GoogleAccountProfile(id: "sub-1", email: "personal@gmail.com", displayName: "Personal")
        try tokenStore.saveToken(
            GoogleOAuthToken(accessToken: "valid-token", refreshToken: "ref-1", expiresAt: Date().addingTimeInterval(3600), scope: "tasks"),
            forAccount: account.id
        )

        MockGoogleTasksURLProtocol.handler = { req in
            let url = req.url!
            let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if url.absoluteString.contains("pageToken=page2") {
                let json = #"{"items":[{"id":"gtask-002","etag":"\"e2\"","title":"Revise OS Notes","status":"needsAction","due":"2026-12-23T00:00:00.000Z"}]}"#
                return (http, Data(json.utf8))
            } else {
                let json = #"{"items":[{"id":"gtask-001","etag":"\"e1\"","title":"Prepare ML Slides","status":"needsAction","due":"2026-12-22T00:00:00.000Z"}],"nextPageToken":"page2"}"#
                return (http, Data(json.utf8))
            }
        }

        let provider = GoogleTasksProvider(tokenStore: tokenStore, urlSession: makeMockURLSession(), accounts: [account])
        let list = ChronoTaskList(id: GoogleTasksProvider.compositeListId(accountId: account.id, listId: "list-abc"), provider: .googleTasks, accountId: account.id, accountName: "Google Tasks — personal@gmail.com", title: "My Tasks", color: .defaultGreen)
        let tasks = try await provider.fetchTasks(for: list, includeCompleted: false)
        try expectEqual(tasks.count, 2, "Must paginate across both pages")
        try expectEqual(tasks[0].id, "gtask-001", "Original Google Task ID page 1 preserved")
        try expectEqual(tasks[1].id, "gtask-002", "Original Google Task ID page 2 preserved")
        try expectEqual(tasks[0].hasDueTime, false, "Google Tasks must always report hasDueTime == false")
        try expect(tasks[0].dueTimeLimitationNote != nil, "Google Tasks must explicitly include due-time limitation note")
    }

    static func testGoogleTasksCompletionSync() async throws {
        let tokenStore = InMemoryTokenStore()
        let account = GoogleAccountProfile(id: "sub-2", email: "work@gmail.com", displayName: "Work")
        try tokenStore.saveToken(
            GoogleOAuthToken(accessToken: "valid-token", refreshToken: "ref-2", expiresAt: Date().addingTimeInterval(3600), scope: "tasks"),
            forAccount: account.id
        )

        MockGoogleTasksURLProtocol.handler = { req in
            let url = req.url!
            let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if req.httpMethod == "PATCH" {
                let json = #"{"id":"gtask-99","title":"Deploy Build","status":"completed","completed":"2026-12-22T16:30:00.000Z"}"#
                return (http, Data(json.utf8))
            }
            return (http, Data("{}".utf8))
        }

        let provider = GoogleTasksProvider(tokenStore: tokenStore, urlSession: makeMockURLSession(), accounts: [account])
        let list = ChronoTaskList(id: GoogleTasksProvider.compositeListId(accountId: account.id, listId: "list-work"), provider: .googleTasks, accountId: account.id, accountName: "Google Tasks — work@gmail.com", title: "Work", color: .defaultGreen)
        let task = ChronoReminder(id: "gtask-99", provider: .googleTasks, listId: list.id, listTitle: "Work", accountId: account.id, accountName: list.accountName, title: "Deploy Build", isCompleted: false)
        let saved = try await provider.setCompleted(task, isCompleted: true, in: list)
        try expectEqual(saved.id, "gtask-99", "Original task ID preserved after completion")
        try expectEqual(saved.isCompleted, true, "Completion state synced via PATCH")
    }

    static func testGoogleTasksAuthFailure() async throws {
        let tokenStore = InMemoryTokenStore()
        let account = GoogleAccountProfile(id: "sub-3", email: "expired@gmail.com", displayName: "Expired")
        try tokenStore.saveToken(
            GoogleOAuthToken(accessToken: "stale-token", refreshToken: nil, expiresAt: Date().addingTimeInterval(3600), scope: "tasks"),
            forAccount: account.id
        )

        MockGoogleTasksURLProtocol.handler = { req in
            let http = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (http, Data(#"{"error":{"code":401}}"#.utf8))
        }

        let provider = GoogleTasksProvider(tokenStore: tokenStore, urlSession: makeMockURLSession(), accounts: [account])
        var caughtAuth = false
        do {
            _ = try await provider.fetchTaskLists(for: account)
        } catch ChronoError.authenticationRequired {
            caughtAuth = true
        }
        try expect(caughtAuth, "401 without refresh token must throw ChronoError.authenticationRequired")
        let updatedAccounts = await provider.configuredAccounts()
        try expectEqual(updatedAccounts.first?.needsReauthorization, true, "Account must be flagged needsReauthorization")
    }

    static func testGoogleTasksRateLimit() async throws {
        let tokenStore = InMemoryTokenStore()
        let account = GoogleAccountProfile(id: "sub-4", email: "quota@gmail.com", displayName: "Quota")
        try tokenStore.saveToken(
            GoogleOAuthToken(accessToken: "valid-token", refreshToken: "ref", expiresAt: Date().addingTimeInterval(3600), scope: "tasks"),
            forAccount: account.id
        )

        MockGoogleTasksURLProtocol.handler = { req in
            let http = HTTPURLResponse(url: req.url!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "0"])!
            return (http, Data(#"{"error":{"code":429}}"#.utf8))
        }

        let provider = GoogleTasksProvider(tokenStore: tokenStore, urlSession: makeMockURLSession(), accounts: [account])
        var caughtRateLimit = false
        do {
            _ = try await provider.fetchTaskLists(for: account)
        } catch ChronoError.rateLimited {
            caughtRateLimit = true
        }
        try expect(caughtRateLimit, "Sustained HTTP 429 must throw ChronoError.rateLimited")
    }

    static func testExternalModificationConflict() async throws {
        let (service, mockCal, _) = await makeTestService()
        let event = await MainActor.run { service.events.first { $0.eventIdentifier == "ev-ml-1" }! }
        // Simulate external edit bumping lastModifiedDate on provider after Chrono loaded it
        if let idx = mockCal.events.firstIndex(where: { $0.eventIdentifier == "ev-ml-1" }) {
            mockCal.events[idx].lastModifiedDate = Date().addingTimeInterval(120)
        }
        var draft = EventDraft(from: event)
        draft.title = "Conflicting Local Title"

        var caughtConflict = false
        do {
            _ = try await service.updateEvent(event, with: draft)
        } catch ChronoError.externalModificationConflict {
            caughtConflict = true
        }
        try expect(caughtConflict, "Must reject overwrite with ChronoError.externalModificationConflict")
    }

    static func testVisibilityToggles() async throws {
        let (service, _, _) = await makeTestService()
        await MainActor.run { service.toggleCalendarVisibility("cal-college") }
        await service.refreshEventsOnly()
        let remaining = await MainActor.run { service.events }
        try expect(!remaining.contains(where: { $0.calendarId == "cal-college" }), "Hidden calendar events must not appear")

        await MainActor.run { service.toggleCalendarVisibility("cal-college") }
        await service.refreshEventsOnly()
        let restored = await MainActor.run { service.events }
        try expect(restored.contains(where: { $0.calendarId == "cal-college" }), "Re-enabled calendar events must reappear")
    }

    static func testWidgetPrivacyAndPerformanceBenchmark() async throws {
        let (service, _, _) = await makeTestService()
        await MainActor.run {
            service.preferences.widgetPrivacyRedactTitles = true
        }
        await service.syncNotificationsAndWidgets()
        let snapshotURL = await MainActor.run { service.persistence.widgetSnapshotURL }
        let snapshot = LocalPersistence.loadWidgetSnapshot(from: snapshotURL)
        try expect(snapshot != nil, "Widget snapshot JSON must be written")
        try expectEqual(snapshot?.privacyRedactTitles, true, "Widget privacy flag must persist in snapshot")

        // Performance Benchmark: Layout 1,000 overlapping events across 7 days
        let baseDay = makeBaseDay()
        var syntheticEvents: [ChronoEvent] = []
        syntheticEvents.reserveCapacity(1000)
        for i in 0..<1000 {
            let dayOffset = Double(i % 7) * 86400.0
            let startMin = Double((i * 17) % (22 * 60))
            let start = baseDay.addingTimeInterval(dayOffset + startMin * 60.0)
            let end = start.addingTimeInterval(Double(30 + (i % 4) * 30) * 60.0)
            syntheticEvents.append(ChronoEvent(
                eventIdentifier: "bench-\(i)",
                calendarId: "cal-bench",
                calendarTitle: "Bench",
                accountName: "Test",
                calendarColor: .defaultBlue,
                title: "Event \(i)",
                startDate: start,
                endDate: end
            ))
        }

        let t0 = CFAbsoluteTimeGetCurrent()
        var totalBlocks = 0
        for d in 0..<7 {
            let day = baseDay.addingTimeInterval(Double(d) * 86400.0)
            totalBlocks += CalendarLayoutEngine.layoutEvents(syntheticEvents, for: day, hourHeight: 64).count
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        print(String(format: "  [Benchmark] 1,000-event 7-day overlap layout -> %d blocks in %.2f ms", totalBlocks, elapsedMs))
        try expect(totalBlocks >= 1000, "All 1,000 events must be laid out")
        try expect(elapsedMs < 250.0, "1,000-event 7-day layout must complete in under 250ms on Apple Silicon")
    }
}
