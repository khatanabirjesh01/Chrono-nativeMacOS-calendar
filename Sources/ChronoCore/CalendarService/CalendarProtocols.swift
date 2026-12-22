import Foundation

// MARK: - Typed Errors

public enum ChronoError: LocalizedError, Equatable, Sendable {
    case permissionDenied(scope: String)
    case readOnlyCalendar(calendarTitle: String)
    case calendarNotFound(calendarId: String)
    case eventNotFound(eventId: String)
    case reminderNotFound(reminderId: String)
    case recurrenceScopeRequired
    case externalModificationConflict(eventTitle: String)
    case invalidTimeRange
    case offline(action: String)
    case authenticationRequired(accountEmail: String)
    case authenticationFailed(reason: String)
    case rateLimited(retryAfterSeconds: Int?)
    case networkFailure(message: String)
    case saveFailed(reason: String)
    case unsupportedOperation(reason: String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied(let scope):
            return "\(scope) access is denied. Enable it in System Settings → Privacy & Security."
        case .readOnlyCalendar(let title):
            return "“\(title)” is a read-only calendar and cannot be modified."
        case .calendarNotFound:
            return "The target calendar could not be found in your configured accounts."
        case .eventNotFound:
            return "The event could not be found. It may have been deleted externally."
        case .reminderNotFound:
            return "The reminder or task could not be found. It may have been deleted externally."
        case .recurrenceScopeRequired:
            return "Choose whether to apply this change to this occurrence only or to this and future occurrences."
        case .externalModificationConflict(let title):
            return "“\(title)” was modified externally after Chrono loaded it. Refresh before saving to avoid overwriting external changes."
        case .invalidTimeRange:
            return "The event end time must be after the start time."
        case .offline(let action):
            return "You are currently offline. \(action) could not reach the remote server."
        case .authenticationRequired(let email):
            return "Reauthorization required for \(email)."
        case .authenticationFailed(let reason):
            return "Google sign-in failed: \(reason)"
        case .rateLimited(let retry):
            if let retry {
                return "Google Tasks API rate limit reached. Try again in \(retry) seconds."
            }
            return "Google Tasks API rate limit reached. Try again shortly."
        case .networkFailure(let message):
            return "Network error: \(message)"
        case .saveFailed(let reason):
            return "Could not save changes: \(reason)"
        case .unsupportedOperation(let reason):
            return reason
        }
    }
}

// MARK: - Provider Protocols

public enum PermissionStatus: String, Sendable, Equatable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

public protocol CalendarProviding: Sendable {
    func authorizationStatus() -> PermissionStatus
    func requestAccess() async throws -> Bool
    func fetchAccountsAndCalendars() async throws -> (accounts: [ChronoAccount], calendars: [ChronoCalendar])
    func fetchEvents(from startDate: Date, to endDate: Date, calendarIds: Set<String>?) async throws -> [ChronoEvent]
    func createEvent(_ draft: EventDraft) async throws -> ChronoEvent
    func updateEvent(_ event: ChronoEvent, with draft: EventDraft, scope: RecurrenceEditScope?) async throws -> ChronoEvent
    func deleteEvent(_ event: ChronoEvent, scope: RecurrenceEditScope?) async throws
    func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject?
}

public protocol RemindersProviding: Sendable {
    func authorizationStatus() -> PermissionStatus
    func requestAccess() async throws -> Bool
    func fetchTaskLists() async throws -> [ChronoTaskList]
    func fetchReminders(in listIds: Set<String>?, includeCompleted: Bool) async throws -> [ChronoReminder]
    func createReminder(
        title: String,
        listId: String,
        dueDate: Date?,
        hasDueTime: Bool,
        priority: Int,
        notes: String?
    ) async throws -> ChronoReminder
    func updateReminder(_ reminder: ChronoReminder) async throws -> ChronoReminder
    func setCompleted(_ reminder: ChronoReminder, isCompleted: Bool) async throws -> ChronoReminder
    func deleteReminder(_ reminder: ChronoReminder) async throws
}

// MARK: - Undo / Redo Command Support

public struct EventModificationSnapshot: Sendable, Equatable {
    public let eventId: String
    public let before: EventDraft
    public let after: EventDraft
    public let scope: RecurrenceEditScope?
    public let actionLabel: String

    public init(
        eventId: String,
        before: EventDraft,
        after: EventDraft,
        scope: RecurrenceEditScope?,
        actionLabel: String
    ) {
        self.eventId = eventId
        self.before = before
        self.after = after
        self.scope = scope
        self.actionLabel = actionLabel
    }
}

@MainActor
public final class ChronoUndoStack: ObservableObject {
    @Published public private(set) var undoStack: [EventModificationSnapshot] = []
    @Published public private(set) var redoStack: [EventModificationSnapshot] = []
    private let maxDepth: Int

    public init(maxDepth: Int = 50) {
        self.maxDepth = maxDepth
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var nextUndoLabel: String? { undoStack.last?.actionLabel }
    public var nextRedoLabel: String? { redoStack.last?.actionLabel }

    public func record(_ snapshot: EventModificationSnapshot) {
        undoStack.append(snapshot)
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        redoStack.removeAll()
    }

    public func popUndo() -> EventModificationSnapshot? {
        guard let item = undoStack.popLast() else { return nil }
        redoStack.append(item)
        return item
    }

    public func popRedo() -> EventModificationSnapshot? {
        guard let item = redoStack.popLast() else { return nil }
        undoStack.append(item)
        return item
    }

    public func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
