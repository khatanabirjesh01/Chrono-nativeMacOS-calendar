import SwiftUI
import Combine
import ChronoCore

struct ActiveFocusTimerBar: View {
    @ObservedObject var service: CalendarService
    let session: FocusSessionRecord
    @State private var now: Date = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let elapsed = max(0, now.timeIntervalSince(session.startedAt))
        let remaining = max(0, session.plannedDuration - elapsed)

        HStack(spacing: 12) {
            Image(systemName: "timer")
                .foregroundStyle(Color.accentColor)
            Text("Focus: \(session.linkedEventTitle)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text("Elapsed \(formatMMSS(elapsed)) • Planned \(ChronoDateFormatters.durationString(session.plannedDuration)) • Remaining \(formatMMSS(remaining))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button("Complete") {
                service.stopFocusTimer(completed: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button("Stop") {
                service.stopFocusTimer(completed: false)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.10))
        .onReceive(timer) { tick in
            now = tick
        }
    }

    private func formatMMSS(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Optional local productivity inspector.
/// All metadata (focus sessions, planned vs actual, daily routines) is stored strictly locally and never modifies original calendar events.
struct ProductivityInspectorView: View {
    @ObservedObject var service: CalendarService
    @State private var newRoutineTitle: String = ""
    @State private var newRoutineHour: Int = 9
    @State private var newRoutineDuration: Int = 45

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Productivity & Analytics")
                    .font(.headline)

                // Schedule Conflicts
                let conflicts = CalendarLayoutEngine.detectConflicts(in: service.events)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Conflicts (\(conflicts.count))", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                    if conflicts.isEmpty {
                        Text("No overlapping events in the visible window.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(conflicts.prefix(4)) { c in
                            Text("• \(c.firstEvent.title) ↔ \(c.secondEvent.title)")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Divider()

                // Free Time Detection (Selected Day)
                let freeSlots = CalendarLayoutEngine.detectFreeTimeSlots(in: service.events, on: service.selectedDate)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Free Time (\(ChronoDateFormatters.compactDate.string(from: service.selectedDate)))", systemImage: "clock.badge.checkmark")
                        .font(.subheadline.weight(.semibold))
                    if freeSlots.isEmpty {
                        Text("No free blocks ≥ 30 min detected.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(freeSlots) { slot in
                            HStack {
                                Text("\(ChronoDateFormatters.timeShort.string(from: slot.start)) – \(ChronoDateFormatters.timeShort.string(from: slot.end))")
                                    .font(.caption.monospacedDigit())
                                Spacer()
                                Text("\(slot.durationMinutes)m")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Divider()

                // Weekly Time Distribution by Calendar
                VStack(alignment: .leading, spacing: 6) {
                    Label("Time Distribution", systemImage: "chart.bar")
                        .font(.subheadline.weight(.semibold))
                    let dist = calendarTimeDistribution
                    if dist.isEmpty {
                        Text("No timed events in current view.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        let maxHours = max(0.5, dist.map(\.hours).max() ?? 1)
                        ForEach(dist, id: \.calendarTitle) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(row.calendarTitle).font(.caption).lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.1fh", row.hours))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                GeometryReader { geo in
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(row.color.swiftUIColor)
                                        .frame(width: max(4, geo.size.width * CGFloat(row.hours / maxHours)), height: 6)
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                }

                Divider()

                // Planned vs Actual Focus Sessions (Daily Review)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Focus Sessions (Local)", systemImage: "target")
                        .font(.subheadline.weight(.semibold))
                    if service.preferences.focusSessions.isEmpty {
                        Text("Right-click any event → Start Focus Timer to track planned vs actual time locally.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(service.preferences.focusSessions.prefix(5)) { session in
                            HStack {
                                Image(systemName: session.completed ? "checkmark.circle.fill" : "circle.dashed")
                                    .foregroundStyle(session.completed ? .green : .secondary)
                                    .font(.caption)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(session.linkedEventTitle).font(.caption).lineLimit(1)
                                    Text("Planned \(ChronoDateFormatters.durationString(session.plannedDuration)) • Actual \(ChronoDateFormatters.durationString(session.actualDuration))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Divider()

                // Reusable Daily Routines
                VStack(alignment: .leading, spacing: 6) {
                    Label("Reusable Routines", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))

                    HStack(spacing: 4) {
                        TextField("Routine title…", text: $newRoutineTitle)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                        Button("Add") {
                            let trimmed = newRoutineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            service.addDailyRoutine(DailyRoutineItem(
                                title: trimmed,
                                startHour: newRoutineHour,
                                startMinute: 0,
                                durationMinutes: newRoutineDuration
                            ))
                            newRoutineTitle = ""
                        }
                        .controlSize(.small)
                    }

                    ForEach(service.preferences.dailyRoutines) { routine in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(routine.title).font(.caption.weight(.medium))
                                Text("\(routine.startHour):00 • \(routine.durationMinutes)m")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Schedule") {
                                Task { try? await service.applyRoutineItem(routine, on: service.selectedDate) }
                            }
                            .controlSize(.mini)
                            Button {
                                service.removeDailyRoutine(routine.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(.background)
    }

    private var calendarTimeDistribution: [(calendarTitle: String, hours: Double, color: RGBAColor)] {
        let timed = service.events.filter { !$0.isAllDay }
        let grouped = Dictionary(grouping: timed, by: \.calendarTitle)
        return grouped.map { title, items in
            let totalHours = items.reduce(0.0) { $0 + $1.duration / 3600.0 }
            let color = items.first?.calendarColor ?? .defaultBlue
            return (title, totalHours, color)
        }
        .sorted { $0.hours > $1.hours }
    }
}
