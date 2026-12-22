# Chrono — Native macOS Calendar, Reminders & Schedule Manager

Chrono is a native Apple Silicon (`arm64`) macOS application built with Swift 6, SwiftUI, AppKit, EventKit, and WidgetKit. It provides a unified, editable timeline for all your macOS Internet Accounts (multiple Google Calendar accounts, iCloud, Exchange, CalDAV), Apple Reminders, and multi-account Google Tasks — without maintaining a disconnected mirror calendar, subscriptions, telemetry, or paid infrastructure.

## Key Features

- **Unified Two-Way Calendar Integration (EventKit)**: Automatically discovers all calendars configured in macOS System Settings → Internet Accounts. Preserves exact original titles, descriptions, colors, locations, meeting links, time zones, alarms, and recurrence rules. Detects read-only calendars and enforces explicit occurrence scope (`This Occurrence Only` vs `This and Future Occurrences`) for recurring events.
- **Interactive Native Views**: Week View (default), Day View, Month View, Agenda View, and Reminders & Tasks View.
- **Direct Manipulation**:
  - Drag events vertically to reschedule time and horizontally across days in Week View.
  - Resize events from top or bottom edges.
  - Click and drag across empty timeline space to create a new event.
  - Configurable snapping intervals (`5`, `10`, `15`, `30` minutes) with live proposed-time indicator.
  - Commits changes only on drag release (never continuously), with Undo (`⌘Z`) / Redo (`⇧⌘Z`) and atomic UI rollback on failure.
- **Apple Reminders (EventKit)**: Separate permission flow, full read/write across all accounts, timed reminders plotted on the calendar timeline, date-only reminders in the all-day strip, and undated reminders in the Tasks view.
- **Google Tasks (Multi-Account OAuth 2.0 + PKCE)**: Independent desktop OAuth 2.0 flow using system browser + ephemeral `127.0.0.1` loopback callback and macOS Keychain token storage. Explicitly surfaces Google Tasks REST API v1's date-only due field limitation without fabricating due times.
- **Persistent Menu Bar & Desktop Access**: Menu bar extra remains active when the main window closes, with configurable status text, mini calendar, today's schedule, quick event/reminder creation, global hotkey (`⌃⌥Space`), Quick Create window (`⌘K`), Floating Always-on-Top Agenda (`⇧⌘J`), optional Launch at Login (`SMAppService`), and native WidgetKit source with title-redaction privacy controls.
- **Local Productivity Tools**: Focus timer linked to existing events (planned vs actual duration), conflict detection, free time detection, weekly time distribution, and reusable daily routines — stored strictly locally without altering external calendar events.

## Quick Start

1. Open `dist/Chrono.dmg` and drag **Chrono.app** to **Applications**.
2. Launch Chrono and grant **Calendar** and **Reminders** permissions when prompted.
3. Optional: Configure Google Tasks OAuth credentials in **Settings → Accounts** (see [GOOGLE_OAUTH_SETUP.md](GOOGLE_OAUTH_SETUP.md)).

## Privacy & Security

- Zero telemetry, zero analytics, zero advertisements.
- No passwords stored; Google OAuth tokens are stored exclusively in macOS Keychain.
- Communicates directly with macOS EventKit and Google Tasks REST API v1.
- Never disables Gatekeeper, SIP, or macOS security features.
