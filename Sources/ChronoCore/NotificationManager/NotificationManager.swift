import Foundation
import UserNotifications

/// Native macOS notification manager.
/// Schedules alerts for upcoming events, starting events, and due reminders while respecting original alarms,
/// deduplicating by stable identifier, and honoring per-calendar / per-account notification preferences.
public final class NotificationManager: @unchecked Sendable {
    private let center: UNUserNotificationCenter?

    public init() {
        // UNUserNotificationCenter.current() requires a valid app bundle identifier when running as an .app.
        if Bundle.main.bundleIdentifier != nil {
            self.center = UNUserNotificationCenter.current()
        } else {
            self.center = nil
        }
    }

    public func requestAuthorization() async -> Bool {
        guard let center else { return false }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    public func syncNotifications(
        events: [ChronoEvent],
        reminders: [ChronoReminder],
        preferences: ChronoPreferences,
        now: Date = Date()
    ) async {
        guard let center else { return }
        guard preferences.notificationsEnabled else {
            center.removeAllPendingNotificationRequests()
            return
        }

        let horizon = now.addingTimeInterval(48 * 3600)
        var requests: [UNNotificationRequest] = []
        var seenIds = Set<String>()

        for event in events where !event.isAllDay && event.startDate > now && event.startDate <= horizon {
            if preferences.mutedCalendarIdsForNotifications.contains(event.calendarId) { continue }

            // Respect original event alarms; if none exist, schedule a single "Event starting" alert.
            let fireDates: [(Date, String, String)]
            if !event.alarms.isEmpty {
                fireDates = event.alarms.compactMap { alarm in
                    let fire = alarm.absoluteDate ?? event.startDate.addingTimeInterval(alarm.relativeOffset)
                    guard fire > now else { return nil }
                    return (fire, "chrono-ev-\(event.id)-\(Int(alarm.relativeOffset))", alarm.humanDescription)
                }
            } else {
                fireDates = [(event.startDate, "chrono-ev-\(event.id)-start", "Starting now")]
            }

            for (fireDate, identifier, subtitle) in fireDates {
                guard seenIds.insert(identifier).inserted else { continue }
                let content = UNMutableNotificationContent()
                content.title = event.title
                content.subtitle = "\(event.calendarTitle) • \(subtitle)"
                if let loc = event.location, !loc.isEmpty {
                    content.body = loc
                }
                content.sound = .default

                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                requests.append(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            }
        }

        for reminder in reminders where !reminder.isCompleted {
            guard let due = reminder.dueDate, reminder.hasDueTime, due > now, due <= horizon else { continue }
            let identifier = "chrono-rem-\(reminder.id)-\(Int(due.timeIntervalSince1970))"
            guard seenIds.insert(identifier).inserted else { continue }

            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.subtitle = "Reminder • \(reminder.listTitle)"
            if let notes = reminder.notes, !notes.isEmpty {
                content.body = notes
            }
            content.sound = .default

            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: due)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            requests.append(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }

        // Replace Chrono-managed pending notifications cleanly to avoid duplicates.
        let existing = await center.pendingNotificationRequests()
        let chronoIds = existing.map(\.identifier).filter { $0.hasPrefix("chrono-") }
        center.removePendingNotificationRequests(withIdentifiers: chronoIds)

        // Cap to macOS pending notification budget (64).
        for req in requests.prefix(60) {
            try? await center.add(req)
        }
    }
}
