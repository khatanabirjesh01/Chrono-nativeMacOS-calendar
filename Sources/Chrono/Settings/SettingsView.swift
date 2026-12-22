import SwiftUI
import ChronoCore

struct SettingsView: View {
    @ObservedObject var service: CalendarService

    var body: some View {
        TabView {
            GeneralSettingsTab(service: service)
                .tabItem { Label("General", systemImage: "gearshape") }

            AccountsSettingsTab(service: service)
                .tabItem { Label("Accounts", systemImage: "person.2") }

            NotificationsSettingsTab(service: service)
                .tabItem { Label("Notifications", systemImage: "bell") }

            WidgetsPrivacySettingsTab(service: service)
                .tabItem { Label("Widgets & Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 580, height: 460)
    }
}

private struct GeneralSettingsTab: View {
    @ObservedObject var service: CalendarService
    @State private var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Calendar Interaction") {
                Picker("Drag & Resize Snapping", selection: Binding(
                    get: { service.preferences.snapInterval },
                    set: {
                        service.preferences.snapInterval = $0
                        service.persistPreferences()
                    }
                )) {
                    ForEach(SnapInterval.allCases) { interval in
                        Text(interval.label).tag(interval)
                    }
                }
            }

            Section("Menu Bar Display") {
                Toggle("Show Current Event Title", isOn: binding(\.showCurrentEventTitle))
                Toggle("Show Remaining Time", isOn: binding(\.showRemainingTime))
                Toggle("Show Countdown to Next Event", isOn: binding(\.showUpcomingCountdown))
                Toggle("Show Pending Reminders Count", isOn: binding(\.showPendingRemindersCount))
                Toggle("Show Current Date", isOn: binding(\.showCurrentDate))
            }

            Section("System & Shortcuts") {
                Toggle("Launch Chrono at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            try LaunchAtLoginManager.setEnabled(enabled)
                            launchError = nil
                        } catch {
                            launchError = "Launch at Login requires running Chrono from /Applications: \(error.localizedDescription)"
                            launchAtLogin = LaunchAtLoginManager.isEnabled
                        }
                    }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.orange)
                }
                LabeledContent("Global Bring-to-Front Shortcut") {
                    Text("⌃⌥Space")
                        .font(.callout.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private func binding(_ keyPath: WritableKeyPath<MenuBarDisplayPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { service.preferences.menuBarDisplay[keyPath: keyPath] },
            set: {
                service.preferences.menuBarDisplay[keyPath: keyPath] = $0
                service.persistPreferences()
            }
        )
    }
}

private struct AccountsSettingsTab: View {
    @ObservedObject var service: CalendarService
    @State private var clientId: String = ""
    @State private var clientSecret: String = ""
    @State private var authStatusMessage: String?
    @State private var isAuthorizing: Bool = false

    var body: some View {
        Form {
            Section("macOS Internet Accounts (EventKit)") {
                LabeledContent("Calendar Permission") {
                    Text(service.calendarPermission.rawValue.capitalized)
                        .foregroundStyle(service.calendarPermission == .authorized ? .green : .orange)
                }
                LabeledContent("Apple Reminders Permission") {
                    Text(service.remindersPermission.rawValue.capitalized)
                        .foregroundStyle(service.remindersPermission == .authorized ? .green : .orange)
                }
                Text("Google Calendar, iCloud, Exchange, and CalDAV accounts configured in System Settings → Internet Accounts appear automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Google Tasks (Multi-Account OAuth 2.0 + PKCE)") {
                TextField("Google Cloud OAuth Desktop Client ID", text: $clientId)
                SecureField("Optional Client Secret (Desktop OAuth)", text: $clientSecret)

                HStack {
                    Button("Save Credentials") {
                        Task {
                            await service.updateGoogleOAuthCredentials(clientId: clientId, clientSecret: clientSecret)
                            authStatusMessage = "Credentials saved locally."
                        }
                    }
                    Button("Add Google Account…") {
                        addGoogleAccount()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isAuthorizing || clientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let authStatusMessage {
                    Text(authStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if service.preferences.googleAccounts.isEmpty {
                    Text("No Google Tasks accounts connected. See GOOGLE_OAUTH_SETUP.md for step-by-step free Google Cloud Console setup.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.preferences.googleAccounts) { acc in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(acc.displayName).font(.subheadline.weight(.medium))
                                Text(acc.email).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if acc.needsReauthorization {
                                Text("Reauth Needed")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                            Button("Reauthorize") {
                                reauthorize(acc)
                            }
                            .controlSize(.small)
                            Button("Remove", role: .destructive) {
                                Task { try? await service.removeGoogleTasksAccount(acc) }
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Text("Note: \(GoogleTasksProvider.dueTimeLimitationText). Tokens are stored exclusively in macOS Keychain.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(8)
        .onAppear {
            clientId = service.preferences.googleOAuthClientId
            clientSecret = service.preferences.googleOAuthClientSecret
        }
    }

    private func addGoogleAccount() {
        isAuthorizing = true
        authStatusMessage = "Opening browser for Google sign-in…"
        Task {
            await service.updateGoogleOAuthCredentials(clientId: clientId, clientSecret: clientSecret)
            do {
                let profile = try await service.connectGoogleTasksAccount()
                authStatusMessage = "Connected \(profile.email)."
            } catch {
                authStatusMessage = error.localizedDescription
            }
            isAuthorizing = false
        }
    }

    private func reauthorize(_ account: GoogleAccountProfile) {
        isAuthorizing = true
        authStatusMessage = "Reauthorizing \(account.email)…"
        Task {
            do {
                _ = try await service.reauthorizeGoogleTasksAccount(account)
                authStatusMessage = "Reauthorized \(account.email)."
            } catch {
                authStatusMessage = error.localizedDescription
            }
            isAuthorizing = false
        }
    }
}

private struct NotificationsSettingsTab: View {
    @ObservedObject var service: CalendarService

    var body: some View {
        Form {
            Section("Native macOS Notifications") {
                Toggle("Enable Chrono Notifications", isOn: Binding(
                    get: { service.preferences.notificationsEnabled },
                    set: {
                        service.preferences.notificationsEnabled = $0
                        service.persistPreferences()
                        Task { await service.syncNotificationsAndWidgets() }
                    }
                ))
                Text("Respects original event alarms and deduplicates scheduled notifications.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Per-Calendar Notification Preferences") {
                if service.accountManager.calendars.isEmpty {
                    Text("No calendars discovered yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.accountManager.calendars) { cal in
                        Toggle(isOn: Binding(
                            get: { !service.preferences.mutedCalendarIdsForNotifications.contains(cal.id) },
                            set: { enabled in
                                if enabled {
                                    service.preferences.mutedCalendarIdsForNotifications.remove(cal.id)
                                } else {
                                    service.preferences.mutedCalendarIdsForNotifications.insert(cal.id)
                                }
                                service.persistPreferences()
                                Task { await service.syncNotificationsAndWidgets() }
                            }
                        )) {
                            HStack(spacing: 6) {
                                Circle().fill(cal.color.swiftUIColor).frame(width: 8, height: 8)
                                Text("\(cal.title) — \(cal.accountName)")
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }
}

private struct WidgetsPrivacySettingsTab: View {
    @ObservedObject var service: CalendarService

    var body: some View {
        Form {
            Section("WidgetKit Privacy") {
                Toggle("Redact Event Titles in Desktop & Notification Center Widgets", isOn: Binding(
                    get: { service.preferences.widgetPrivacyRedactTitles },
                    set: {
                        service.preferences.widgetPrivacyRedactTitles = $0
                        service.persistPreferences()
                        Task { await service.syncNotificationsAndWidgets() }
                    }
                ))
                Text("When enabled, widgets display time blocks and calendar names without exposing event titles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Privacy & Security Guarantees") {
                Label("No telemetry, analytics, or advertisements.", systemImage: "checkmark.shield")
                Label("No account passwords stored; OAuth tokens live in macOS Keychain.", systemImage: "key.fill")
                Label("Direct communication only with Apple EventKit and Google Tasks API.", systemImage: "network")
                Label("Free for personal use with zero paid backend infrastructure.", systemImage: "heart")
            }
            .font(.caption)
        }
        .formStyle(.grouped)
        .padding(8)
    }
}
