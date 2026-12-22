# Chrono Architecture

Chrono separates core business logic (`ChronoCore`) from the macOS SwiftUI/AppKit presentation layer (`Chrono`) and `WidgetKit` extension (`ChronoWidgets`), using protocols and dependency injection so every provider and synchronization invariant can be tested without touching live user calendars.

## Module Breakdown

| Module | Path | Responsibility |
| --- | --- | --- |
| **Models** | `Sources/ChronoCore/Models/` | Provider-agnostic presentation models (`ChronoEvent`, `ChronoCalendar`, `ChronoAccount`, `ChronoReminder`, `ChronoTaskList`, `SyncState`, `SnapInterval`, `FocusSessionRecord`, `WidgetDataSnapshot`). Preserves stable source IDs (`eventIdentifier`, `calendarItemExternalIdentifier`, Google Task `id`). |
| **CalendarService** | `Sources/ChronoCore/CalendarService/` | `@MainActor` coordinator, `CalendarProviding` / `RemindersProviding` protocols, `ChronoError`, `ChronoUndoStack`, optimistic mutation with atomic rollback, and range-based fetching. |
| **EventKitProvider** | `Sources/ChronoCore/EventKitProvider/` | Real `EKEventStore` calendar reader/writer. Discovers all macOS Internet Accounts, enforces read-only guards, requires explicit `EKSpan` for recurring events, checks `lastModifiedDate` to prevent silent external overwrites, and observes `EKEventStoreChanged`. |
| **AppleRemindersProvider** | `Sources/ChronoCore/AppleRemindersProvider/` | Real `EKEventStore` reminder integration with separate permission flow, distinguishing timed, date-only, and undated reminders. |
| **GoogleTasksProvider** | `Sources/ChronoCore/GoogleTasksProvider/` | Multi-account Google Tasks REST API v1 client (`actor`), OAuth 2.0 Desktop + PKCE (`S256`) via system browser + ephemeral loopback server (`NWListener`), macOS Keychain storage (`KeychainTokenStore`), pagination (`nextPageToken`), token refresh, and HTTP 429/5xx exponential backoff. |
| **AccountManager** | `Sources/ChronoCore/AccountManager/` | Unified sidebar tree grouped by provider and account, independent visibility toggles per calendar/list, and completed-reminder filter. Never copies or merges data across providers. |
| **SynchronizationManager** | `Sources/ChronoCore/SynchronizationManager/` | Explicit sync state machine (`idle`, `saving`, `savedLocally`, `pendingSync`, `offline`, `statusUnavailable`, `permissionDenied`, `error`) backed by `NWPathMonitor`. Never reports remote sync success without provider evidence. |
| **CalendarLayoutEngine** | `Sources/ChronoCore/CalendarLayoutEngine/` | Deterministic timeline geometry: proportional block heights, connected-component overlap clustering, greedy column assignment + right-expansion, snapping (`5`/`10`/`15`/`30` min), conflict detection, and free time slot detection. |
| **NotificationManager** | `Sources/ChronoCore/NotificationManager/` | Native `UNUserNotificationCenter` scheduler respecting original `EKAlarm` offsets, deduplicating by stable identifier, and honoring per-calendar mute preferences. |
| **LocalPersistence** | `Sources/ChronoCore/LocalPersistence/` | Atomic JSON persistence in `~/Library/Application Support/Chrono/` for preferences, visibility toggles, local productivity metadata, and the shared WidgetKit snapshot. |
| **MenuBarInterface** | `Sources/Chrono/MenuBarInterface/` | Persistent `MenuBarExtra` status label + rich popover (stays alive when the main window closes via `applicationShouldTerminateAfterLastWindowClosed == false`). |
| **Settings & Views** | `Sources/Chrono/Views/`, `Settings/` | Native SwiftUI + AppKit windows: Week/Day/Month/Agenda/Reminders views, EventEditor, QuickCreate, FloatingAgenda (with `NSWindow.Level.floating`), ProductivityInspector, and Settings. |
| **Widgets** | `Sources/ChronoWidgets/` | `WidgetKit` `TimelineProvider` and Small/Medium/Large views reading `widget_snapshot.json` with optional title redaction. |
| **Tests** | `Sources/ChronoTestRunner/`, `Tests/ChronoTests/` | 16 automated acceptance tests using mock providers (zero real calendar mutations). |

## Key Engineering Decisions

1. **EventKit as Primary Source of Truth**: Rather than building a fragile local cache that drifts from Google Calendar or iCloud, Chrono reads and mutates `EKEventStore` directly and refreshes on `EKEventStoreChanged`. Because EventKit commits to the local macOS Calendar store while `CalendarAgent` syncs asynchronously to CalDAV/Google, `SynchronizationManager` honestly reports `Pending sync` (online) or `Saved locally` (offline) rather than falsely claiming instant remote server confirmation.
2. **External Conflict Protection**: Before saving an edited `EKEvent`, `EventKitCalendarProvider` compares `ekEvent.lastModifiedDate` against the loaded snapshot's `lastModifiedDate` and aborts with `ChronoError.externalModificationConflict` if modified externally.
3. **Google Tasks API v1 Due-Time Honesty**: Per Google's official REST API v1 documentation, `tasks.due` only stores date information and discards time-of-day. Chrono sends RFC 3339 midnight UTC (`YYYY-MM-DDT00:00:00.000Z`), displays Google Tasks in the date-only all-day strip and Tasks view, and explicitly labels the limitation in the UI.
4. **Swift 6 Concurrency & Apple Silicon Optimization**: Uses Swift structured concurrency (`async/await`, `actor` isolation for Google Tasks HTTP/token refresh, serial background dispatch queues for EventKit I/O) and range-scoped event queries to keep the main thread responsive and idle CPU near zero.
