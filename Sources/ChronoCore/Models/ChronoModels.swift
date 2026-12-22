import Foundation

// MARK: - Provider & Account Identity

public enum ProviderKind: String, Codable, Sendable, CaseIterable, Hashable {
    case eventKitCalendar
    case appleReminders
    case googleTasks
}

public struct RGBAColor: Codable, Sendable, Equatable, Hashable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let defaultBlue = RGBAColor(red: 0.20, green: 0.47, blue: 0.96)
    public static let defaultOrange = RGBAColor(red: 0.95, green: 0.55, blue: 0.15)
    public static let defaultGreen = RGBAColor(red: 0.18, green: 0.68, blue: 0.42)
}

public struct ChronoAccount: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let provider: ProviderKind
    public let displayName: String
    public let accountIdentifier: String
    public let sourceTypeDescription: String

    public init(
        id: String,
        provider: ProviderKind,
        displayName: String,
        accountIdentifier: String,
        sourceTypeDescription: String
    ) {
        self.id = id
        self.provider = provider
        self.displayName = displayName
        self.accountIdentifier = accountIdentifier
        self.sourceTypeDescription = sourceTypeDescription
    }
}

public struct ChronoCalendar: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String // EKCalendar.calendarIdentifier
    public let accountId: String
    public let accountName: String
    public let title: String
    public let color: RGBAColor
    public let isReadOnly: Bool
    public let isSubscribed: Bool
    public let supportsEventModifications: Bool
    public let sourceType: String

    public init(
        id: String,
        accountId: String,
        accountName: String,
        title: String,
        color: RGBAColor,
        isReadOnly: Bool,
        isSubscribed: Bool = false,
        supportsEventModifications: Bool = true,
        sourceType: String = "CalDAV"
    ) {
        self.id = id
        self.accountId = accountId
        self.accountName = accountName
        self.title = title
        self.color = color
        self.isReadOnly = isReadOnly
        self.isSubscribed = isSubscribed
        self.supportsEventModifications = supportsEventModifications
        self.sourceType = sourceType
    }
}

// MARK: - Alarms & Recurrence

public struct ChronoAlarm: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    /// Negative offset in seconds relative to start date (e.g. -900 = 15 min before).
    public var relativeOffset: TimeInterval
    public var absoluteDate: Date?

    public init(id: String = UUID().uuidString, relativeOffset: TimeInterval = -900, absoluteDate: Date? = nil) {
        self.id = id
        self.relativeOffset = relativeOffset
        self.absoluteDate = absoluteDate
    }

    public var humanDescription: String {
        if let absoluteDate {
            let fmt = DateFormatter()
            fmt.dateStyle = .short
            fmt.timeStyle = .short
            return fmt.string(from: absoluteDate)
        }
        let minutes = Int(round(-relativeOffset / 60.0))
        if minutes == 0 { return "At time of event" }
        if minutes > 0 && minutes < 60 { return "\(minutes) min before" }
        if minutes >= 60 && minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "1 hour before" : "\(hours) hours before"
        }
        if minutes < 0 { return "\(abs(minutes)) min after" }
        return "\(minutes) min before"
    }
}

public enum RecurrenceFrequency: String, Codable, Sendable, CaseIterable, Hashable {
    case daily
    case weekly
    case monthly
    case yearly

    public var displayName: String {
        switch self {
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }
}

public struct ChronoRecurrenceRule: Codable, Sendable, Equatable, Hashable {
    public var frequency: RecurrenceFrequency
    public var interval: Int
    public var endDate: Date?
    public var occurrenceCount: Int?

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        endDate: Date? = nil,
        occurrenceCount: Int? = nil
    ) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.endDate = endDate
        self.occurrenceCount = occurrenceCount
    }
}

public enum RecurrenceEditScope: String, Codable, Sendable, CaseIterable {
    case thisEventOnly
    case thisAndFutureEvents
}

// MARK: - Calendar Event

public struct ChronoEvent: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable composite identifier for a specific occurrence (`eventIdentifier` + occurrence start timestamp).
    public let id: String
    /// Provider's event identifier (`EKEvent.eventIdentifier`).
    public let eventIdentifier: String
    /// Provider's external cross-device identifier (`EKEvent.calendarItemExternalIdentifier`).
    public let externalIdentifier: String?
    public var calendarId: String
    public var calendarTitle: String
    public var accountName: String
    public var calendarColor: RGBAColor
    /// Exact original title from source calendar — never renamed or summarized.
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var url: URL?
    public var timeZoneIdentifier: String?
    public var isRecurring: Bool
    public var recurrenceRule: ChronoRecurrenceRule?
    public var alarms: [ChronoAlarm]
    public var isReadOnly: Bool
    public var isDetached: Bool
    public var lastModifiedDate: Date?
    /// Original occurrence start date used to locate the exact recurring occurrence in EventKit.
    public let occurrenceDate: Date

    public init(
        id: String? = nil,
        eventIdentifier: String,
        externalIdentifier: String? = nil,
        calendarId: String,
        calendarTitle: String,
        accountName: String,
        calendarColor: RGBAColor,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        notes: String? = nil,
        url: URL? = nil,
        timeZoneIdentifier: String? = nil,
        isRecurring: Bool = false,
        recurrenceRule: ChronoRecurrenceRule? = nil,
        alarms: [ChronoAlarm] = [],
        isReadOnly: Bool = false,
        isDetached: Bool = false,
        lastModifiedDate: Date? = nil,
        occurrenceDate: Date? = nil
    ) {
        let occDate = occurrenceDate ?? startDate
        self.occurrenceDate = occDate
        self.id = id ?? "\(eventIdentifier)::\(Int(occDate.timeIntervalSince1970))"
        self.eventIdentifier = eventIdentifier
        self.externalIdentifier = externalIdentifier
        self.calendarId = calendarId
        self.calendarTitle = calendarTitle
        self.accountName = accountName
        self.calendarColor = calendarColor
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.url = url
        self.timeZoneIdentifier = timeZoneIdentifier
        self.isRecurring = isRecurring
        self.recurrenceRule = recurrenceRule
        self.alarms = alarms
        self.isReadOnly = isReadOnly
        self.isDetached = isDetached
        self.lastModifiedDate = lastModifiedDate
    }

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    public var hasAlarms: Bool {
        !alarms.isEmpty
    }

    /// Extracts a meeting link from `url`, `location`, or `notes` if present.
    public var detectedMeetingLink: URL? {
        if let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            return url
        }
        let candidates = [location, notes].compactMap { $0 }.joined(separator: " ")
        guard !candidates.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(candidates.startIndex..., in: candidates)
        let matches = detector.matches(in: candidates, options: [], range: range)
        for match in matches {
            if let found = match.url {
                let host = found.host?.lowercased() ?? ""
                if host.contains("meet.google.com") || host.contains("zoom.us") || host.contains("teams.microsoft.com") || host.contains("webex.com") {
                    return found
                }
            }
        }
        return matches.first?.url
    }
}

public struct EventDraft: Sendable, Equatable {
    public var title: String
    public var calendarId: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var location: String
    public var notes: String
    public var urlString: String
    public var timeZoneIdentifier: String
    public var recurrenceRule: ChronoRecurrenceRule?
    public var alarms: [ChronoAlarm]

    public init(
        title: String = "",
        calendarId: String = "",
        startDate: Date = Date(),
        endDate: Date = Date().addingTimeInterval(3600),
        isAllDay: Bool = false,
        location: String = "",
        notes: String = "",
        urlString: String = "",
        timeZoneIdentifier: String = TimeZone.current.identifier,
        recurrenceRule: ChronoRecurrenceRule? = nil,
        alarms: [ChronoAlarm] = [ChronoAlarm(relativeOffset: -900)]
    ) {
        self.title = title
        self.calendarId = calendarId
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.urlString = urlString
        self.timeZoneIdentifier = timeZoneIdentifier
        self.recurrenceRule = recurrenceRule
        self.alarms = alarms
    }

    public init(from event: ChronoEvent) {
        self.title = event.title
        self.calendarId = event.calendarId
        self.startDate = event.startDate
        self.endDate = event.endDate
        self.isAllDay = event.isAllDay
        self.location = event.location ?? ""
        self.notes = event.notes ?? ""
        self.urlString = event.url?.absoluteString ?? ""
        self.timeZoneIdentifier = event.timeZoneIdentifier ?? TimeZone.current.identifier
        self.recurrenceRule = event.recurrenceRule
        self.alarms = event.alarms
    }
}

// MARK: - Reminders & Tasks

public enum TaskProviderKind: String, Codable, Sendable, Hashable {
    case appleReminders
    case googleTasks
}

public struct ChronoTaskList: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let provider: TaskProviderKind
    public let accountId: String
    public let accountName: String
    public let title: String
    public let color: RGBAColor
    public let isReadOnly: Bool

    public init(
        id: String,
        provider: TaskProviderKind,
        accountId: String,
        accountName: String,
        title: String,
        color: RGBAColor,
        isReadOnly: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.accountId = accountId
        self.accountName = accountName
        self.title = title
        self.color = color
        self.isReadOnly = isReadOnly
    }
}

public struct ChronoReminder: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let provider: TaskProviderKind
    public let listId: String
    public let listTitle: String
    public let accountId: String
    public let accountName: String
    public var title: String
    public var notes: String?
    public var dueDate: Date?
    /// True if `dueDate` includes a specific time-of-day (Apple Reminders only; Google Tasks API is date-only).
    public var hasDueTime: Bool
    /// Explicit API capability note when a provider does not support due times (e.g. Google Tasks REST API v1).
    public var dueTimeLimitationNote: String?
    public var priority: Int // 0 = none, 1-4 = high, 5 = medium, 6-9 = low (Apple Reminders convention)
    public var isCompleted: Bool
    public var completionDate: Date?
    public var color: RGBAColor
    public var lastModifiedDate: Date?
    public var etag: String?

    public init(
        id: String,
        provider: TaskProviderKind,
        listId: String,
        listTitle: String,
        accountId: String,
        accountName: String,
        title: String,
        notes: String? = nil,
        dueDate: Date? = nil,
        hasDueTime: Bool = false,
        dueTimeLimitationNote: String? = nil,
        priority: Int = 0,
        isCompleted: Bool = false,
        completionDate: Date? = nil,
        color: RGBAColor = .defaultOrange,
        lastModifiedDate: Date? = nil,
        etag: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.listId = listId
        self.listTitle = listTitle
        self.accountId = accountId
        self.accountName = accountName
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.hasDueTime = hasDueTime
        self.dueTimeLimitationNote = dueTimeLimitationNote
        self.priority = priority
        self.isCompleted = isCompleted
        self.completionDate = completionDate
        self.color = color
        self.lastModifiedDate = lastModifiedDate
        self.etag = etag
    }

    public var isDateOnly: Bool {
        dueDate != nil && !hasDueTime
    }

    public var isUndated: Bool {
        dueDate == nil
    }

    public var priorityLabel: String? {
        switch priority {
        case 1...4: return "High"
        case 5: return "Medium"
        case 6...9: return "Low"
        default: return nil
        }
    }
}

// MARK: - Sync & Settings Models

public enum SyncState: Equatable, Sendable {
    case idle(lastRefreshed: Date?)
    case saving
    case savedLocally(note: String)
    case pendingSync(note: String)
    case offline
    case statusUnavailable(reason: String)
    case permissionDenied(scope: String)
    case error(message: String)

    public var label: String {
        switch self {
        case .idle(let lastRefreshed):
            if let lastRefreshed {
                let fmt = DateFormatter()
                fmt.timeStyle = .short
                return "Synced \(fmt.string(from: lastRefreshed))"
            }
            return "Ready"
        case .saving:
            return "Saving…"
        case .savedLocally:
            return "Saved locally"
        case .pendingSync:
            return "Pending sync"
        case .offline:
            return "Offline"
        case .statusUnavailable:
            return "Sync status unavailable"
        case .permissionDenied(let scope):
            return "\(scope) access denied"
        case .error:
            return "Sync error"
        }
    }

    public var detail: String? {
        switch self {
        case .savedLocally(let note): return note
        case .pendingSync(let note): return note
        case .statusUnavailable(let reason): return reason
        case .error(let message): return message
        case .offline: return "Network unavailable. Local EventKit saves will sync when macOS reconnects."
        case .permissionDenied(let scope): return "Grant \(scope) permission in System Settings > Privacy & Security."
        default: return nil
        }
    }
}

public enum SnapInterval: Int, Codable, Sendable, CaseIterable, Identifiable {
    case fiveMinutes = 5
    case tenMinutes = 10
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    public var id: Int { rawValue }
    public var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    public var label: String { "\(rawValue) min" }
}

public enum ChronoViewMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case day = "Day"
    case week = "Week"
    case month = "Month"
    case agenda = "Agenda"
    case reminders = "Reminders & Tasks"

    public var id: String { rawValue }
}

// MARK: - Optional Local Productivity Models (Never Mutate Source Events)

public struct FocusSessionRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let linkedEventId: String?
    public let linkedEventTitle: String
    public let plannedDuration: TimeInterval
    public let startedAt: Date
    public var endedAt: Date?
    public var completed: Bool

    public init(
        id: String = UUID().uuidString,
        linkedEventId: String?,
        linkedEventTitle: String,
        plannedDuration: TimeInterval,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        completed: Bool = false
    ) {
        self.id = id
        self.linkedEventId = linkedEventId
        self.linkedEventTitle = linkedEventTitle
        self.plannedDuration = plannedDuration
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.completed = completed
    }

    public var actualDuration: TimeInterval {
        (endedAt ?? Date()).timeIntervalSince(startedAt)
    }
}

public struct DailyRoutineItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var startHour: Int
    public var startMinute: Int
    public var durationMinutes: Int
    public var targetCalendarId: String?

    public init(
        id: String = UUID().uuidString,
        title: String,
        startHour: Int,
        startMinute: Int,
        durationMinutes: Int,
        targetCalendarId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startHour = startHour
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.targetCalendarId = targetCalendarId
    }
}

public struct ScheduleConflict: Identifiable, Sendable, Equatable {
    public let id: String
    public let firstEvent: ChronoEvent
    public let secondEvent: ChronoEvent
    public let overlapStart: Date
    public let overlapEnd: Date

    public init(firstEvent: ChronoEvent, secondEvent: ChronoEvent, overlapStart: Date, overlapEnd: Date) {
        self.id = "\(firstEvent.id)|\(secondEvent.id)"
        self.firstEvent = firstEvent
        self.secondEvent = secondEvent
        self.overlapStart = overlapStart
        self.overlapEnd = overlapEnd
    }
}

public struct FreeTimeSlot: Identifiable, Sendable, Equatable {
    public let id: String
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.id = "\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))"
        self.start = start
        self.end = end
    }

    public var durationMinutes: Int {
        Int(end.timeIntervalSince(start) / 60.0)
    }
}

// MARK: - Widget Snapshot (Shared JSON for WidgetKit)

public struct WidgetEventSnapshot: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let calendarTitle: String
    public let color: RGBAColor
    public let location: String?

    public init(from event: ChronoEvent) {
        self.id = event.id
        self.title = event.title
        self.startDate = event.startDate
        self.endDate = event.endDate
        self.isAllDay = event.isAllDay
        self.calendarTitle = event.calendarTitle
        self.color = event.calendarColor
        self.location = event.location
    }
}

public struct WidgetReminderSnapshot: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let listTitle: String
    public let dueDate: Date?
    public let hasDueTime: Bool
    public let color: RGBAColor

    public init(from reminder: ChronoReminder) {
        self.id = reminder.id
        self.title = reminder.title
        self.listTitle = reminder.listTitle
        self.dueDate = reminder.dueDate
        self.hasDueTime = reminder.hasDueTime
        self.color = reminder.color
    }
}

public struct WidgetDataSnapshot: Codable, Sendable, Equatable {
    public let generatedAt: Date
    public let privacyRedactTitles: Bool
    public let upcomingEvents: [WidgetEventSnapshot]
    public let pendingReminderCount: Int
    public let pendingReminders: [WidgetReminderSnapshot]

    public init(
        generatedAt: Date = Date(),
        privacyRedactTitles: Bool = false,
        upcomingEvents: [WidgetEventSnapshot] = [],
        pendingReminderCount: Int = 0,
        pendingReminders: [WidgetReminderSnapshot] = []
    ) {
        self.generatedAt = generatedAt
        self.privacyRedactTitles = privacyRedactTitles
        self.upcomingEvents = upcomingEvents
        self.pendingReminderCount = pendingReminderCount
        self.pendingReminders = pendingReminders
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt, privacyRedactTitles, upcomingEvents, pendingReminderCount, pendingReminders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
        self.privacyRedactTitles = try c.decodeIfPresent(Bool.self, forKey: .privacyRedactTitles) ?? false
        self.upcomingEvents = try c.decodeIfPresent([WidgetEventSnapshot].self, forKey: .upcomingEvents) ?? []
        self.pendingReminderCount = try c.decodeIfPresent(Int.self, forKey: .pendingReminderCount) ?? 0
        self.pendingReminders = try c.decodeIfPresent([WidgetReminderSnapshot].self, forKey: .pendingReminders) ?? []
    }
}
