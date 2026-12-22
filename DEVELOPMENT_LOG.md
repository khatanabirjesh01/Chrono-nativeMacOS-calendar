# Chrono Development Log

## Environment Inspection (2026-12-22)

- **Host**: Apple Silicon (`arm64`), macOS `27.0` (Build `26A428`).
- **Toolchain**: Xcode Command Line Tools (`Apple Swift version 6.4.4`, `swiftlang-6.4.4.3.6`, `clang-2100.5.3.3`). Full `Xcode.app` is not installed in `/Applications`.
- **Available SDKs**: `MacOSX27.3.sdk` and `MacOSX26.5.sdk`.
- **SDK Note**: Under Command Line Tools without `Xcode.app`, `MacOSX27.3.sdk` references the `SwiftUIMacros.StateMacro` compiler plugin which is bundled only inside `Xcode.app`. `MacOSX26.5.sdk` compiles SwiftUI, AppKit, EventKit, WidgetKit, UserNotifications, ServiceManagement, Security, Network, and Carbon cleanly on `arm64` in Swift 6 mode. `scripts/build.sh` automatically selects `MacOSX26.5.sdk` on CLT hosts and the active Xcode SDK when `Xcode.app` is installed.
- **Google Tasks API v1 Verification**: Verified against official Google Tasks REST API v1 reference (`developers.google.com/tasks/reference/rest/v1/tasks`) that the `due` field only records date information and discards time-of-day.

## Implementation Phases

- **Phase 1–3 (Core Models, EventKit Provider, Two-Way Editing)**: Implemented `ChronoModels`, `CalendarProtocols`, `EventKitCalendarProvider`, `CalendarService`, and `LocalPersistence`. Added read-only guards, explicit `RecurrenceEditScope` (`EKSpan`), `lastModifiedDate` conflict guard, `ChronoUndoStack`, and atomic UI rollback on failed saves.
- **Phase 4–5 (Apple Reminders & Google Tasks)**: Implemented `AppleRemindersProvider` with separate reminder permissions and `GoogleTasksProvider` with multi-account OAuth 2.0 Desktop + PKCE (`S256`), `NWListener` loopback callback, `KeychainTokenStore`, pagination, token refresh, and 429/5xx backoff.
- **Phase 6 (Menu Bar, Quick Actions, Notifications, Views)**: Implemented `ChronoApp`, persistent `MenuBarExtra` (`applicationShouldTerminateAfterLastWindowClosed == false`), `TimelineCalendarView` (drag move, cross-day move, top/bottom edge resize, drag-to-create, live proposed-time pill), `MonthCalendarView`, `AgendaListView`, `RemindersTasksView`, `EventEditorView`, `QuickCreateView`, `FloatingAgendaView` (always-on-top), `GlobalHotkeyManager` (`⌃⌥Space`), `LaunchAtLoginManager` (`SMAppService`), and `NotificationManager`.
- **Phase 7 (Widgets & Local Productivity)**: Implemented `ChronoWidgets` (`WidgetKit` Small/Medium/Large with title-redaction privacy toggle) and `ProductivityInspectorView` (event-linked Focus Timer, planned vs actual, conflict detection, free time detection, time distribution, reusable daily routines).
- **Phase 8 (Testing, App Icon, Build & DMG Packaging)**:
  - Fixed Swift 6 strict concurrency diagnostics (`LoopbackCallbackServer` state capture, `nonisolated(unsafe)` observer token, `@preconcurrency import EventKit`, explicit `import Combine`).
  - Built and executed `ChronoTestRunner`: **16/16 automated tests passed** using mock providers (zero live calendar mutations).
  - Rendered `Resources/AppIcon.icns` natively via AppKit + `iconutil`.
  - Built `dist/Chrono.app` (`arm64` Release), ad-hoc signed with entitlements, verified with `codesign --verify`, and packaged `dist/Chrono.dmg` containing `Chrono.app` + `/Applications` symlink, verified with `hdiutil verify`.
