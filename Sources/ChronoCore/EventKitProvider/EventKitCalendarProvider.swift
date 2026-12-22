import Foundation
@preconcurrency import EventKit
import AppKit

/// Real macOS EventKit calendar provider.
/// Uses `EKEventStore` to read/write directly to configured Google, iCloud, Exchange, CalDAV, and local accounts.
/// Never maintains a detached mirror calendar and never modifies titles, notes, or metadata unprompted.
public final class EventKitCalendarProvider: CalendarProviding, @unchecked Sendable {
    private let store: EKEventStore
    private let queue = DispatchQueue(label: "com.chrono.eventkit.calendar", qos: .userInitiated)

    public init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    public func authorizationStatus() -> PermissionStatus {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess:
            return .authorized
        case .authorized:
            return .authorized
        case .writeOnly:
            return .denied
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    public func requestAccess() async throws -> Bool {
        if authorizationStatus() == .authorized {
            return true
        }
        return try await store.requestFullAccessToEvents()
    }

    public func fetchAccountsAndCalendars() async throws -> (accounts: [ChronoAccount], calendars: [ChronoCalendar]) {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Calendar")
        }
        return await withCheckedContinuation { continuation in
            queue.async { [store] in
                let ekCalendars = store.calendars(for: .event)
                var accountMap: [String: ChronoAccount] = [:]
                var calendars: [ChronoCalendar] = []

                for cal in ekCalendars {
                    let source = cal.source
                    let sourceId = source?.sourceIdentifier ?? "local"
                    let sourceTitle = source?.title.isEmpty == false ? source!.title : "Local"
                    let sourceTypeLabel = Self.describe(sourceType: source?.sourceType ?? .local)

                    if accountMap[sourceId] == nil {
                        accountMap[sourceId] = ChronoAccount(
                            id: sourceId,
                            provider: .eventKitCalendar,
                            displayName: sourceTitle,
                            accountIdentifier: sourceId,
                            sourceTypeDescription: sourceTypeLabel
                        )
                    }

                    let color = Self.extractColor(from: cal.cgColor)
                    let readOnly = !cal.allowsContentModifications || cal.isImmutable || cal.type == .subscription || cal.type == .birthday

                    calendars.append(ChronoCalendar(
                        id: cal.calendarIdentifier,
                        accountId: sourceId,
                        accountName: sourceTitle,
                        title: cal.title,
                        color: color,
                        isReadOnly: readOnly,
                        isSubscribed: cal.type == .subscription || cal.isSubscribed,
                        supportsEventModifications: !readOnly,
                        sourceType: sourceTypeLabel
                    ))
                }

                let sortedAccounts = accountMap.values.sorted {
                    $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                }
                let sortedCalendars = calendars.sorted {
                    if $0.accountName != $1.accountName {
                        return $0.accountName.localizedCaseInsensitiveCompare($1.accountName) == .orderedAscending
                    }
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                continuation.resume(returning: (sortedAccounts, sortedCalendars))
            }
        }
    }

    public func fetchEvents(from startDate: Date, to endDate: Date, calendarIds: Set<String>?) async throws -> [ChronoEvent] {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Calendar")
        }
        return await withCheckedContinuation { continuation in
            queue.async { [store] in
                let allCalendars = store.calendars(for: .event)
                let targetCalendars: [EKCalendar]
                if let calendarIds {
                    targetCalendars = allCalendars.filter { calendarIds.contains($0.calendarIdentifier) }
                } else {
                    targetCalendars = allCalendars
                }
                guard !targetCalendars.isEmpty else {
                    continuation.resume(returning: [])
                    return
                }

                let predicate = store.predicateForEvents(withStart: startDate, end: endDate, calendars: targetCalendars)
                let ekEvents = store.events(matching: predicate)
                let mapped = ekEvents.map { Self.mapEvent($0) }
                    .sorted { lhs, rhs in
                        if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                        return lhs.endDate < rhs.endDate
                    }
                continuation.resume(returning: mapped)
            }
        }
    }

    public func createEvent(_ draft: EventDraft) async throws -> ChronoEvent {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Calendar")
        }
        guard draft.endDate > draft.startDate || draft.isAllDay else {
            throw ChronoError.invalidTimeRange
        }

        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [store] in
                guard let calendar = store.calendar(withIdentifier: draft.calendarId) else {
                    continuation.resume(throwing: ChronoError.calendarNotFound(calendarId: draft.calendarId))
                    return
                }
                if !calendar.allowsContentModifications || calendar.isImmutable {
                    continuation.resume(throwing: ChronoError.readOnlyCalendar(calendarTitle: calendar.title))
                    return
                }

                let ekEvent = EKEvent(eventStore: store)
                ekEvent.calendar = calendar
                Self.applyDraft(draft, to: ekEvent, isNew: true)

                do {
                    try store.save(ekEvent, span: .thisEvent, commit: true)
                    continuation.resume(returning: Self.mapEvent(ekEvent))
                } catch {
                    continuation.resume(throwing: ChronoError.saveFailed(reason: error.localizedDescription))
                }
            }
        }
    }

    public func updateEvent(_ event: ChronoEvent, with draft: EventDraft, scope: RecurrenceEditScope?) async throws -> ChronoEvent {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Calendar")
        }
        guard !event.isReadOnly else {
            throw ChronoError.readOnlyCalendar(calendarTitle: event.calendarTitle)
        }
        guard draft.endDate > draft.startDate || draft.isAllDay else {
            throw ChronoError.invalidTimeRange
        }
        if event.isRecurring && scope == nil {
            throw ChronoError.recurrenceScopeRequired
        }

        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [store] in
                guard let ekEvent = Self.locateOccurrence(in: store, event: event) else {
                    continuation.resume(throwing: ChronoError.eventNotFound(eventId: event.eventIdentifier))
                    return
                }
                if let cal = ekEvent.calendar, (!cal.allowsContentModifications || cal.isImmutable) {
                    continuation.resume(throwing: ChronoError.readOnlyCalendar(calendarTitle: cal.title))
                    return
                }

                // Guard against silently overwriting external modifications.
                if let knownModified = event.lastModifiedDate,
                   let currentModified = ekEvent.lastModifiedDate,
                   currentModified.timeIntervalSince(knownModified) > 2.0 {
                    continuation.resume(throwing: ChronoError.externalModificationConflict(eventTitle: event.title))
                    return
                }

                // Change calendar only if user explicitly chose a different writable calendar.
                if draft.calendarId != ekEvent.calendar.calendarIdentifier,
                   let newCal = store.calendar(withIdentifier: draft.calendarId) {
                    if !newCal.allowsContentModifications || newCal.isImmutable {
                        continuation.resume(throwing: ChronoError.readOnlyCalendar(calendarTitle: newCal.title))
                        return
                    }
                    ekEvent.calendar = newCal
                }

                Self.applyDraft(draft, to: ekEvent, isNew: false)

                let span: EKSpan = (scope == .thisAndFutureEvents) ? .futureEvents : .thisEvent
                do {
                    try store.save(ekEvent, span: span, commit: true)
                    continuation.resume(returning: Self.mapEvent(ekEvent))
                } catch {
                    continuation.resume(throwing: ChronoError.saveFailed(reason: error.localizedDescription))
                }
            }
        }
    }

    public func deleteEvent(_ event: ChronoEvent, scope: RecurrenceEditScope?) async throws {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Calendar")
        }
        guard !event.isReadOnly else {
            throw ChronoError.readOnlyCalendar(calendarTitle: event.calendarTitle)
        }
        if event.isRecurring && scope == nil {
            throw ChronoError.recurrenceScopeRequired
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [store] in
                guard let ekEvent = Self.locateOccurrence(in: store, event: event) else {
                    continuation.resume(throwing: ChronoError.eventNotFound(eventId: event.eventIdentifier))
                    return
                }
                let span: EKSpan = (scope == .thisAndFutureEvents) ? .futureEvents : .thisEvent
                do {
                    try store.remove(ekEvent, span: span, commit: true)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: ChronoError.saveFailed(reason: error.localizedDescription))
                }
            }
        }
    }

    public func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject? {
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: nil
        ) { _ in
            handler()
        }
    }

    // MARK: - Private Helpers

    /// Locates the exact `EKEvent` occurrence (critical for recurring events so edits do not hit the wrong occurrence or duplicate).
    private static func locateOccurrence(in store: EKEventStore, event: ChronoEvent) -> EKEvent? {
        if !event.isRecurring, let direct = store.event(withIdentifier: event.eventIdentifier) {
            return direct
        }
        let windowStart = event.occurrenceDate.addingTimeInterval(-60)
        let windowEnd = event.occurrenceDate.addingTimeInterval(max(60, event.duration + 60))
        let calendars = store.calendar(withIdentifier: event.calendarId).map { [$0] }
        let predicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: calendars)
        let candidates = store.events(matching: predicate)
        if let exact = candidates.first(where: {
            $0.eventIdentifier == event.eventIdentifier &&
            abs($0.startDate.timeIntervalSince(event.occurrenceDate)) < 2.0
        }) {
            return exact
        }
        return store.event(withIdentifier: event.eventIdentifier)
    }

    /// Applies only user-edited fields while preserving untouched EventKit metadata (attendees, organizer, structuredLocation, etc.).
    private static func applyDraft(_ draft: EventDraft, to ekEvent: EKEvent, isNew: Bool) {
        if isNew || ekEvent.title != draft.title {
            ekEvent.title = draft.title
        }
        ekEvent.isAllDay = draft.isAllDay
        ekEvent.startDate = draft.startDate
        ekEvent.endDate = draft.isAllDay ? max(draft.endDate, draft.startDate) : draft.endDate

        let trimmedLoc = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let newLoc: String? = trimmedLoc.isEmpty ? nil : draft.location
        if isNew || ekEvent.location != newLoc {
            ekEvent.location = newLoc
        }

        let newNotes: String? = draft.notes.isEmpty ? nil : draft.notes
        if isNew || ekEvent.notes != newNotes {
            ekEvent.notes = newNotes
        }

        let trimmedURL = draft.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let newURL = trimmedURL.isEmpty ? nil : URL(string: trimmedURL)
        if isNew || ekEvent.url != newURL {
            ekEvent.url = newURL
        }

        if let tz = TimeZone(identifier: draft.timeZoneIdentifier) {
            if isNew || ekEvent.timeZone?.identifier != tz.identifier {
                ekEvent.timeZone = tz
            }
        }

        // Update alarms only if changed
        let existingAlarms = (ekEvent.alarms ?? []).map {
            ChronoAlarm(relativeOffset: $0.relativeOffset, absoluteDate: $0.absoluteDate)
        }
        if isNew || existingAlarms.map(\.relativeOffset) != draft.alarms.map(\.relativeOffset) {
            ekEvent.alarms = draft.alarms.map { alarm in
                if let absDate = alarm.absoluteDate {
                    return EKAlarm(absoluteDate: absDate)
                }
                return EKAlarm(relativeOffset: alarm.relativeOffset)
            }
        }

        // Update recurrence rule only if changed
        let existingRule = ekEvent.recurrenceRules?.first.map(Self.mapRecurrenceRule)
        if isNew || existingRule != draft.recurrenceRule {
            if let rule = draft.recurrenceRule {
                ekEvent.recurrenceRules = [Self.makeEKRecurrenceRule(from: rule)]
            } else if !isNew {
                ekEvent.recurrenceRules = nil
            }
        }
    }

    private static func mapEvent(_ ek: EKEvent) -> ChronoEvent {
        let cal = ek.calendar
        let readOnly = !(cal?.allowsContentModifications ?? false) || (cal?.isImmutable ?? true) || cal?.type == .subscription || cal?.type == .birthday
        let alarms = (ek.alarms ?? []).enumerated().map { idx, alarm in
            ChronoAlarm(
                id: "\(ek.eventIdentifier ?? "ev")-alarm-\(idx)",
                relativeOffset: alarm.relativeOffset,
                absoluteDate: alarm.absoluteDate
            )
        }
        let rule = ek.recurrenceRules?.first.map(Self.mapRecurrenceRule)

        return ChronoEvent(
            eventIdentifier: ek.eventIdentifier ?? UUID().uuidString,
            externalIdentifier: ek.calendarItemExternalIdentifier,
            calendarId: cal?.calendarIdentifier ?? "",
            calendarTitle: cal?.title ?? "Calendar",
            accountName: cal?.source?.title ?? "Local",
            calendarColor: extractColor(from: cal?.cgColor),
            title: ek.title ?? "(No Title)",
            startDate: ek.startDate,
            endDate: ek.endDate,
            isAllDay: ek.isAllDay,
            location: ek.location,
            notes: ek.notes,
            url: ek.url,
            timeZoneIdentifier: ek.timeZone?.identifier,
            isRecurring: ek.hasRecurrenceRules,
            recurrenceRule: rule,
            alarms: alarms,
            isReadOnly: readOnly,
            isDetached: ek.isDetached,
            lastModifiedDate: ek.lastModifiedDate,
            occurrenceDate: ek.occurrenceDate ?? ek.startDate
        )
    }

    private static func mapRecurrenceRule(_ rule: EKRecurrenceRule) -> ChronoRecurrenceRule {
        let freq: RecurrenceFrequency
        switch rule.frequency {
        case .daily: freq = .daily
        case .weekly: freq = .weekly
        case .monthly: freq = .monthly
        case .yearly: freq = .yearly
        @unknown default: freq = .weekly
        }
        return ChronoRecurrenceRule(
            frequency: freq,
            interval: rule.interval,
            endDate: rule.recurrenceEnd?.endDate,
            occurrenceCount: (rule.recurrenceEnd?.occurrenceCount ?? 0) > 0 ? rule.recurrenceEnd?.occurrenceCount : nil
        )
    }

    private static func makeEKRecurrenceRule(from rule: ChronoRecurrenceRule) -> EKRecurrenceRule {
        let freq: EKRecurrenceFrequency
        switch rule.frequency {
        case .daily: freq = .daily
        case .weekly: freq = .weekly
        case .monthly: freq = .monthly
        case .yearly: freq = .yearly
        }
        let end: EKRecurrenceEnd?
        if let endDate = rule.endDate {
            end = EKRecurrenceEnd(end: endDate)
        } else if let count = rule.occurrenceCount, count > 0 {
            end = EKRecurrenceEnd(occurrenceCount: count)
        } else {
            end = nil
        }
        return EKRecurrenceRule(recurrenceWith: freq, interval: rule.interval, end: end)
    }

    private static func extractColor(from cgColor: CGColor?) -> RGBAColor {
        guard let cgColor,
              let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) else {
            return .defaultBlue
        }
        return RGBAColor(
            red: Double(nsColor.redComponent),
            green: Double(nsColor.greenComponent),
            blue: Double(nsColor.blueComponent),
            alpha: Double(nsColor.alphaComponent)
        )
    }

    private static func describe(sourceType: EKSourceType) -> String {
        switch sourceType {
        case .local: return "Local"
        case .exchange: return "Exchange"
        case .calDAV: return "CalDAV"
        case .mobileMe: return "iCloud"
        case .subscribed: return "Subscribed"
        case .birthdays: return "Birthdays"
        @unknown default: return "Account"
        }
    }
}
