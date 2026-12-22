import SwiftUI
import AppKit
import ChronoCore

@MainActor
final class ChronoAppDelegate: NSObject, NSApplicationDelegate {
    let hotkeyManager = GlobalHotkeyManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        hotkeyManager.registerDefaultShortcut {
            NSApp.activate(ignoringOtherApps: true)
            if let mainWindow = NSApp.windows.first(where: { $0.title == "Chrono" || $0.isVisible }) {
                mainWindow.makeKeyAndOrderFront(nil)
            } else {
                NotificationCenter.default.post(name: .chronoOpenMainWindow, object: nil)
            }
        }
    }

    /// Keeps Chrono running in the menu bar even when the main window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregister()
    }
}

extension Notification.Name {
    static let chronoOpenMainWindow = Notification.Name("com.chrono.openMainWindow")
    static let chronoShowNewEvent = Notification.Name("com.chrono.showNewEvent")
    static let chronoShowNewReminder = Notification.Name("com.chrono.showNewReminder")
}

@main
struct ChronoApp: App {
    @NSApplicationDelegateAdaptor(ChronoAppDelegate.self) private var appDelegate
    @StateObject private var service = CalendarService()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // Primary Main Window (Week View default)
        WindowGroup("Chrono", id: "main") {
            MainWindowView(service: service)
                .frame(minWidth: 960, minHeight: 620)
                .task {
                    await service.bootstrap()
                }
                .onReceive(NotificationCenter.default.publisher(for: .chronoOpenMainWindow)) { _ in
                    openWindow(id: "main")
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Event…") {
                    NotificationCenter.default.post(name: .chronoShowNewEvent, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Reminder or Task…") {
                    NotificationCenter.default.post(name: .chronoShowNewReminder, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Quick Create Window") {
                    openWindow(id: "quick-create")
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Floating Agenda Window") {
                    openWindow(id: "floating-agenda")
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .undoRedo) {
                Button(service.undoStack.nextUndoLabel.map { "Undo \($0)" } ?? "Undo") {
                    Task { await service.undoLastEventChange() }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!service.undoStack.canUndo)

                Button(service.undoStack.nextRedoLabel.map { "Redo \($0)" } ?? "Redo") {
                    Task { await service.redoLastEventChange() }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!service.undoStack.canRedo)
            }

            CommandMenu("View") {
                Button("Day View") { service.setViewMode(.day) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Week View") { service.setViewMode(.week) }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Month View") { service.setViewMode(.month) }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Agenda View") { service.setViewMode(.agenda) }
                    .keyboardShortcut("4", modifiers: .command)
                Button("Reminders & Tasks") { service.setViewMode(.reminders) }
                    .keyboardShortcut("5", modifiers: .command)

                Divider()

                Button("Go to Today") { service.jumpToToday() }
                    .keyboardShortcut("t", modifiers: .command)
                Button("Previous") { service.navigate(by: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Next") { service.navigate(by: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: .command)

                Divider()

                Button("Refresh Calendars & Tasks") {
                    Task { await service.refreshAll() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        // Quick Event & Reminder Creation Window
        Window("Quick Create", id: "quick-create") {
            QuickCreateView(service: service)
                .frame(width: 460, height: 340)
        }
        .windowResizability(.contentSize)

        // Optional Compact Floating Agenda Window (with Always-on-Top support)
        Window("Chrono Agenda", id: "floating-agenda") {
            FloatingAgendaView(service: service)
                .frame(minWidth: 300, idealWidth: 340, minHeight: 380, idealHeight: 500)
        }

        // Persistent Menu Bar Extra (works even when Main Window is closed)
        MenuBarExtra {
            MenuBarPopoverView(service: service)
        } label: {
            MenuBarLabelView(service: service)
        }
        .menuBarExtraStyle(.window)

        // Native macOS Settings Window
        Settings {
            SettingsView(service: service)
        }
    }
}
