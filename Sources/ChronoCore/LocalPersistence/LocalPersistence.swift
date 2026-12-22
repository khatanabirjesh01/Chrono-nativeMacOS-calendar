import Foundation

public struct MenuBarDisplayPreferences: Codable, Sendable, Equatable {
    public var showCurrentEventTitle: Bool
    public var showRemainingTime: Bool
    public var showUpcomingCountdown: Bool
    public var showPendingRemindersCount: Bool
    public var showCurrentDate: Bool

    public init(
        showCurrentEventTitle: Bool = true,
        showRemainingTime: Bool = true,
        showUpcomingCountdown: Bool = true,
        showPendingRemindersCount: Bool = true,
        showCurrentDate: Bool = false
    ) {
        self.showCurrentEventTitle = showCurrentEventTitle
        self.showRemainingTime = showRemainingTime
        self.showUpcomingCountdown = showUpcomingCountdown
        self.showPendingRemindersCount = showPendingRemindersCount
        self.showCurrentDate = showCurrentDate
    }
}

public struct ChronoPreferences: Codable, Sendable, Equatable {
    public var hiddenCalendarIds: Set<String>
    public var hiddenTaskListIds: Set<String>
    public var showCompletedReminders: Bool
    public var snapInterval: SnapInterval
    public var notificationsEnabled: Bool
    public var mutedCalendarIdsForNotifications: Set<String>
    public var mutedAccountIdsForNotifications: Set<String>
    public var menuBarDisplay: MenuBarDisplayPreferences
    public var floatingAgendaAlwaysOnTop: Bool
    public var widgetPrivacyRedactTitles: Bool
    public var googleOAuthClientId: String
    public var googleOAuthClientSecret: String
    public var googleAccounts: [GoogleAccountProfile]
    public var focusSessions: [FocusSessionRecord]
    public var dailyRoutines: [DailyRoutineItem]

    public init(
        hiddenCalendarIds: Set<String> = [],
        hiddenTaskListIds: Set<String> = [],
        showCompletedReminders: Bool = false,
        snapInterval: SnapInterval = .fifteenMinutes,
        notificationsEnabled: Bool = true,
        mutedCalendarIdsForNotifications: Set<String> = [],
        mutedAccountIdsForNotifications: Set<String> = [],
        menuBarDisplay: MenuBarDisplayPreferences = MenuBarDisplayPreferences(),
        floatingAgendaAlwaysOnTop: Bool = true,
        widgetPrivacyRedactTitles: Bool = false,
        googleOAuthClientId: String = "",
        googleOAuthClientSecret: String = "",
        googleAccounts: [GoogleAccountProfile] = [],
        focusSessions: [FocusSessionRecord] = [],
        dailyRoutines: [DailyRoutineItem] = []
    ) {
        self.hiddenCalendarIds = hiddenCalendarIds
        self.hiddenTaskListIds = hiddenTaskListIds
        self.showCompletedReminders = showCompletedReminders
        self.snapInterval = snapInterval
        self.notificationsEnabled = notificationsEnabled
        self.mutedCalendarIdsForNotifications = mutedCalendarIdsForNotifications
        self.mutedAccountIdsForNotifications = mutedAccountIdsForNotifications
        self.menuBarDisplay = menuBarDisplay
        self.floatingAgendaAlwaysOnTop = floatingAgendaAlwaysOnTop
        self.widgetPrivacyRedactTitles = widgetPrivacyRedactTitles
        self.googleOAuthClientId = googleOAuthClientId
        self.googleOAuthClientSecret = googleOAuthClientSecret
        self.googleAccounts = googleAccounts
        self.focusSessions = focusSessions
        self.dailyRoutines = dailyRoutines
    }
}

/// Local JSON persistence in `~/Library/Application Support/Chrono/`.
/// Stores only app preferences, visibility toggles, local productivity metadata, and WidgetKit snapshot — never duplicates or forks calendar events.
public final class LocalPersistence: Sendable {
    public let baseDirectory: URL
    private let preferencesURL: URL
    public let widgetSnapshotURL: URL

    public init(baseDirectory: URL? = nil) {
        let dir: URL
        if let baseDirectory {
            dir = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = appSupport.appendingPathComponent("Chrono", isDirectory: true)
        }
        self.baseDirectory = dir
        self.preferencesURL = dir.appendingPathComponent("preferences.json")
        self.widgetSnapshotURL = dir.appendingPathComponent("widget_snapshot.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    public func loadPreferences() -> ChronoPreferences {
        guard let data = try? Data(contentsOf: preferencesURL),
              let decoded = try? JSONDecoder().decode(ChronoPreferences.self, from: data) else {
            return ChronoPreferences()
        }
        return decoded
    }

    public func savePreferences(_ preferences: ChronoPreferences) {
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(preferences) {
            try? data.write(to: preferencesURL, options: .atomic)
        }
    }

    public func saveWidgetSnapshot(_ snapshot: WidgetDataSnapshot) {
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: widgetSnapshotURL, options: .atomic)
        }
    }

    public static func loadWidgetSnapshot(from url: URL? = nil) -> WidgetDataSnapshot? {
        let target: URL
        if let url {
            target = url
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            target = appSupport.appendingPathComponent("Chrono/widget_snapshot.json")
        }
        guard let data = try? Data(contentsOf: target) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetDataSnapshot.self, from: data)
    }
}
