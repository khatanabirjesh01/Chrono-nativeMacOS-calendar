import Foundation

/// Sidebar grouping model representing an account and its calendars / task lists.
public struct SidebarAccountGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let provider: ProviderKind
    public let calendars: [ChronoCalendar]
    public let taskLists: [ChronoTaskList]

    public init(
        id: String,
        title: String,
        subtitle: String,
        provider: ProviderKind,
        calendars: [ChronoCalendar],
        taskLists: [ChronoTaskList]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.provider = provider
        self.calendars = calendars
        self.taskLists = taskLists
    }
}

/// Manages unified multi-account grouping and independent visibility toggles across EventKit calendars, Apple Reminders, and Google Tasks.
/// Never merges, copies, or transfers data between providers.
@MainActor
public final class AccountManager: ObservableObject {
    @Published public var accounts: [ChronoAccount] = []
    @Published public var calendars: [ChronoCalendar] = []
    @Published public var appleReminderLists: [ChronoTaskList] = []
    @Published public var googleTaskLists: [ChronoTaskList] = []
    @Published public var hiddenCalendarIds: Set<String>
    @Published public var hiddenTaskListIds: Set<String>
    @Published public var showCompletedReminders: Bool

    public init(preferences: ChronoPreferences) {
        self.hiddenCalendarIds = preferences.hiddenCalendarIds
        self.hiddenTaskListIds = preferences.hiddenTaskListIds
        self.showCompletedReminders = preferences.showCompletedReminders
    }

    public var visibleCalendarIds: Set<String> {
        Set(calendars.map(\.id)).subtracting(hiddenCalendarIds)
    }

    public var visibleAppleReminderListIds: Set<String> {
        Set(appleReminderLists.map(\.id)).subtracting(hiddenTaskListIds)
    }

    public var visibleGoogleTaskLists: [ChronoTaskList] {
        googleTaskLists.filter { !hiddenTaskListIds.contains($0.id) }
    }

    public var writableCalendars: [ChronoCalendar] {
        calendars.filter { !$0.isReadOnly && $0.supportsEventModifications }
    }

    public func isCalendarVisible(_ calendarId: String) -> Bool {
        !hiddenCalendarIds.contains(calendarId)
    }

    public func toggleCalendarVisibility(_ calendarId: String) {
        if hiddenCalendarIds.contains(calendarId) {
            hiddenCalendarIds.remove(calendarId)
        } else {
            hiddenCalendarIds.insert(calendarId)
        }
    }

    public func setAccountCalendarsVisible(_ accountId: String, visible: Bool) {
        let ids = calendars.filter { $0.accountId == accountId }.map(\.id)
        for id in ids {
            if visible {
                hiddenCalendarIds.remove(id)
            } else {
                hiddenCalendarIds.insert(id)
            }
        }
    }

    public func isTaskListVisible(_ listId: String) -> Bool {
        !hiddenTaskListIds.contains(listId)
    }

    public func toggleTaskListVisibility(_ listId: String) {
        if hiddenTaskListIds.contains(listId) {
            hiddenTaskListIds.remove(listId)
        } else {
            hiddenTaskListIds.insert(listId)
        }
    }

    /// Produces the collapsible sidebar hierarchy organized by provider and account.
    public var sidebarGroups: [SidebarAccountGroup] {
        var groups: [SidebarAccountGroup] = []

        // 1. Calendar accounts from EventKit (Google, iCloud, Exchange, CalDAV, Local)
        for account in accounts {
            let accCals = calendars.filter { $0.accountId == account.id }
            let matchingReminderLists = appleReminderLists.filter { $0.accountId == account.id || $0.accountName == account.displayName }
            groups.append(SidebarAccountGroup(
                id: "cal-\(account.id)",
                title: account.displayName,
                subtitle: account.sourceTypeDescription,
                provider: .eventKitCalendar,
                calendars: accCals,
                taskLists: matchingReminderLists
            ))
        }

        // 2. Any Apple Reminders lists whose account wasn't already paired with a calendar account
        let pairedReminderIds = Set(groups.flatMap { $0.taskLists.map(\.id) })
        let remainingReminders = appleReminderLists.filter { !pairedReminderIds.contains($0.id) }
        if !remainingReminders.isEmpty {
            let byAccount = Dictionary(grouping: remainingReminders, by: \.accountName)
            for (accName, lists) in byAccount.sorted(by: { $0.key < $1.key }) {
                groups.append(SidebarAccountGroup(
                    id: "rem-\(accName)",
                    title: "\(accName) — Reminders",
                    subtitle: "Apple Reminders",
                    provider: .appleReminders,
                    calendars: [],
                    taskLists: lists
                ))
            }
        }

        // 3. Connected Google Tasks accounts (independent multi-account OAuth)
        if !googleTaskLists.isEmpty {
            let byAccount = Dictionary(grouping: googleTaskLists, by: \.accountId)
            for (accId, lists) in byAccount.sorted(by: { ($0.value.first?.accountName ?? "") < ($1.value.first?.accountName ?? "") }) {
                let title = lists.first?.accountName ?? "Google Tasks"
                groups.append(SidebarAccountGroup(
                    id: "gtasks-\(accId)",
                    title: title,
                    subtitle: "Google Tasks API",
                    provider: .googleTasks,
                    calendars: [],
                    taskLists: lists
                ))
            }
        }

        return groups
    }
}
