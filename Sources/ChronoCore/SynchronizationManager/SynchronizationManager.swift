import Foundation
import Network

/// Tracks explicit synchronization states and live network reachability.
/// Never reports remote synchronization success without provider evidence.
@MainActor
public final class SynchronizationManager: ObservableObject {
    @Published public private(set) var calendarSyncState: SyncState = .idle(lastRefreshed: nil)
    @Published public private(set) var remindersSyncState: SyncState = .idle(lastRefreshed: nil)
    @Published public private(set) var googleTasksSyncState: SyncState = .idle(lastRefreshed: nil)
    @Published public private(set) var isOnline: Bool = true
    @Published public var lastActionableError: String?

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.chrono.network.monitor")

    public init(startNetworkMonitor: Bool = true) {
        if startNetworkMonitor {
            monitor.pathUpdateHandler = { [weak self] path in
                let online = (path.status == .satisfied)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isOnline = online
                    if !online {
                        self.calendarSyncState = .offline
                        self.googleTasksSyncState = .offline
                    } else if case .offline = self.calendarSyncState {
                        self.calendarSyncState = .idle(lastRefreshed: Date())
                    }
                }
            }
            monitor.start(queue: monitorQueue)
        }
    }

    deinit {
        monitor.cancel()
    }

    public func setOnlineForTesting(_ online: Bool) {
        isOnline = online
        if !online {
            calendarSyncState = .offline
            googleTasksSyncState = .offline
        }
    }

    public func beginCalendarSave() {
        lastActionableError = nil
        calendarSyncState = .saving
    }

    /// EventKit persists immediately to the macOS Calendar database; remote CalDAV/Google sync is managed asynchronously by macOS CalendarAgent.
    /// Therefore Chrono honestly reports `savedLocally` / `pendingSync` rather than falsely claiming instant remote server confirmation.
    public func completeEventKitSave(calendarSourceType: String) {
        if !isOnline {
            calendarSyncState = .savedLocally(note: "Saved in macOS Calendar store while offline; macOS will sync when reconnected.")
        } else if calendarSourceType == "Local" {
            calendarSyncState = .savedLocally(note: "Saved to local macOS calendar.")
        } else {
            calendarSyncState = .pendingSync(note: "Saved to macOS EventKit; \(calendarSourceType) background sync pending via macOS.")
        }
    }

    public func markCalendarRefreshed() {
        if !isOnline {
            calendarSyncState = .offline
        } else {
            calendarSyncState = .idle(lastRefreshed: Date())
        }
    }

    public func markCalendarError(_ error: Error) {
        if case ChronoError.permissionDenied(let scope) = error {
            calendarSyncState = .permissionDenied(scope: scope)
        } else {
            calendarSyncState = .error(message: error.localizedDescription)
        }
        lastActionableError = error.localizedDescription
    }

    public func markRemindersState(_ state: SyncState) {
        remindersSyncState = state
        if case .error(let msg) = state {
            lastActionableError = msg
        }
    }

    public func markGoogleTasksState(_ state: SyncState) {
        googleTasksSyncState = state
        if case .error(let msg) = state {
            lastActionableError = msg
        }
    }

    public var compositeState: SyncState {
        if case .error = calendarSyncState { return calendarSyncState }
        if case .error = googleTasksSyncState { return googleTasksSyncState }
        if case .permissionDenied = calendarSyncState { return calendarSyncState }
        if !isOnline { return .offline }
        if case .saving = calendarSyncState { return .saving }
        if case .pendingSync = calendarSyncState { return calendarSyncState }
        if case .savedLocally = calendarSyncState { return calendarSyncState }
        return calendarSyncState
    }
}
