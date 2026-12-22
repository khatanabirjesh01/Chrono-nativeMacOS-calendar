import Foundation
@preconcurrency import EventKit
import AppKit

/// Real Apple Reminders provider backed by EventKit's reminder APIs.
/// Requests separate reminder permissions and persists all mutations directly to the originating reminder list.
public final class AppleRemindersProvider: RemindersProviding, @unchecked Sendable {
    private let store: EKEventStore
    private let queue = DispatchQueue(label: "com.chrono.eventkit.reminders", qos: .userInitiated)

    public init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    public func authorizationStatus() -> PermissionStatus {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .fullAccess, .authorized:
            return .authorized
        case .writeOnly, .denied:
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
        return try await store.requestFullAccessToReminders()
    }

    public func fetchTaskLists() async throws -> [ChronoTaskList] {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Reminders")
        }
        return await withCheckedContinuation { continuation in
            queue.async { [store] in
                let lists = store.calendars(for: .reminder).map { cal -> ChronoTaskList in
                    let color = Self.extractColor(from: cal.cgColor)
                    return ChronoTaskList(
                        id: cal.calendarIdentifier,
                        provider: .appleReminders,
                        accountId: cal.source?.sourceIdentifier ?? "local-reminders",
                        accountName: cal.source?.title ?? "Apple Reminders",
                        title: cal.title,
                        color: color,
                        isReadOnly: !cal.allowsContentModifications || cal.isImmutable
                    )
                }.sorted {
                    if $0.accountName != $1.accountName {
                        return $0.accountName.localizedCaseInsensitiveCompare($1.accountName) == .orderedAscending
                    }
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                continuation.resume(returning: lists)
            }
        }
    }

    public func fetchReminders(in listIds: Set<String>?, includeCompleted: Bool) async throws -> [ChronoReminder] {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Reminders")
        }
        return await withCheckedContinuation { continuation in
            queue.async { [store] in
                let allLists = store.calendars(for: .reminder)
                let targetLists: [EKCalendar]
                if let listIds {
                    targetLists = allLists.filter { listIds.contains($0.calendarIdentifier) }
                } else {
                    targetLists = allLists
                }
                guard !targetLists.isEmpty else {
                    continuation.resume(returning: [])
                    return
                }

                let predicate: NSPredicate
                if includeCompleted {
                    predicate = store.predicateForReminders(in: targetLists)
                } else {
                    predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: targetLists)
                }

                store.fetchReminders(matching: predicate) { ekReminders in
                    let mapped = (ekReminders ?? []).map { Self.mapReminder($0) }
                        .sorted { lhs, rhs in
                            if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
                            switch (lhs.dueDate, rhs.dueDate) {
                            case let (l?, r?): return l < r
                            case (_?, nil): return true
                            case (nil, _?): return false
                            case (nil, nil): return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                            }
                        }
                    continuation.resume(returning: mapped)
                }
            }
        }
    }

    public func createReminder(
        title: String,
        listId: String,
        dueDate: Date?,
        hasDueTime: Bool,
        priority: Int,
        notes: String?
    ) async throws -> ChronoReminder {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Reminders")
        }

        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [store] in
                let targetList = store.calendar(withIdentifier: listId) ?? store.defaultCalendarForNewReminders()
                guard let calendar = targetList else {
                    continuation.resume(throwing: ChronoError.calendarNotFound(calendarId: listId))
                    return
                }
                if !calendar.allowsContentModifications || calendar.isImmutable {
                    continuation.resume(throwing: ChronoError.readOnlyCalendar(calendarTitle: calendar.title))
                    return
                }

                let ekReminder = EKReminder(eventStore: store)
                ekReminder.calendar = calendar
                ekReminder.title = title
                ekReminder.notes = notes?.isEmpty == true ? nil : notes
                ekReminder.priority = priority
                if let dueDate {
                    ekReminder.dueDateComponents = Self.dateComponents(for: dueDate, includeTime: hasDueTime)
                    if hasDueTime {
                        ekReminder.addAlarm(EKAlarm(absoluteDate: dueDate))
                    }
                }

                do {
                    try store.save(ekReminder, commit: true)
                    continuation.resume(returning: Self.mapReminder(ekReminder))
                } catch {
                    continuation.resume(throwing: ChronoError.saveFailed(reason: error.localizedDescription))
                }
            }
        }
    }

    public func updateReminder(_ reminder: ChronoReminder) async throws -> ChronoReminder {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Reminders")
        }

        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [store] in
                guard let ekReminder = store.calendarItem(withIdentifier: reminder.id) as? EKReminder else {
                    continuation.resume(throwing: ChronoError.reminderNotFound(reminderId: reminder.id))
                    return
                }
                if let cal = ekReminder.calendar, (!cal.allowsContentModifications || cal.isImmutable) {
                    continuation.resume(throwing: ChronoError.readOnlyCalendar(calendarTitle: cal.title))
                    return
                }

                if ekReminder.calendar.calendarIdentifier != reminder.listId,
                   let newCal = store.calendar(withIdentifier: reminder.listId) {
                    ekReminder.calendar = newCal
                }

                ekReminder.title = reminder.title
                ekReminder.notes = reminder.notes?.isEmpty == true ? nil : reminder.notes
                ekReminder.priority = reminder.priority
                ekReminder.isCompleted = reminder.isCompleted
                ekReminder.completionDate = reminder.isCompleted ? (reminder.completionDate ?? Date()) : nil

                if let dueDate = reminder.dueDate {
                    ekReminder.dueDateComponents = Self.dateComponents(for: dueDate, includeTime: reminder.hasDueTime)
                } else {
                    ekReminder.dueDateComponents = nil
                }

                do {
                    try store.save(ekReminder, commit: true)
                    continuation.resume(returning: Self.mapReminder(ekReminder))
                } catch {
                    continuation.resume(throwing: ChronoError.saveFailed(reason: error.localizedDescription))
                }
            }
        }
    }

    public func setCompleted(_ reminder: ChronoReminder, isCompleted: Bool) async throws -> ChronoReminder {
        var updated = reminder
        updated.isCompleted = isCompleted
        updated.completionDate = isCompleted ? Date() : nil
        return try await updateReminder(updated)
    }

    public func deleteReminder(_ reminder: ChronoReminder) async throws {
        guard authorizationStatus() == .authorized else {
            throw ChronoError.permissionDenied(scope: "Reminders")
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [store] in
                guard let ekReminder = store.calendarItem(withIdentifier: reminder.id) as? EKReminder else {
                    continuation.resume(throwing: ChronoError.reminderNotFound(reminderId: reminder.id))
                    return
                }
                do {
                    try store.remove(ekReminder, commit: true)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: ChronoError.saveFailed(reason: error.localizedDescription))
                }
            }
        }
    }

    // MARK: - Helpers

    private static func mapReminder(_ ek: EKReminder) -> ChronoReminder {
        let cal = ek.calendar
        let comps = ek.dueDateComponents
        let hasTime = (comps?.hour != nil && comps?.minute != nil)
        let dueDate = comps.flatMap { Calendar.current.date(from: $0) }

        return ChronoReminder(
            id: ek.calendarItemIdentifier,
            provider: .appleReminders,
            listId: cal?.calendarIdentifier ?? "",
            listTitle: cal?.title ?? "Reminders",
            accountId: cal?.source?.sourceIdentifier ?? "local-reminders",
            accountName: cal?.source?.title ?? "Apple Reminders",
            title: ek.title ?? "(Untitled Reminder)",
            notes: ek.notes,
            dueDate: dueDate,
            hasDueTime: hasTime,
            dueTimeLimitationNote: nil,
            priority: ek.priority,
            isCompleted: ek.isCompleted,
            completionDate: ek.completionDate,
            color: extractColor(from: cal?.cgColor),
            lastModifiedDate: ek.lastModifiedDate
        )
    }

    private static func dateComponents(for date: Date, includeTime: Bool) -> DateComponents {
        let cal = Calendar.current
        if includeTime {
            return cal.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: date)
        } else {
            return cal.dateComponents([.calendar, .year, .month, .day], from: date)
        }
    }

    private static func extractColor(from cgColor: CGColor?) -> RGBAColor {
        guard let cgColor,
              let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) else {
            return .defaultOrange
        }
        return RGBAColor(
            red: Double(nsColor.redComponent),
            green: Double(nsColor.greenComponent),
            blue: Double(nsColor.blueComponent),
            alpha: Double(nsColor.alphaComponent)
        )
    }
}
