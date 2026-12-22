import Foundation

/// Positioned event block inside a day's vertical timeline column.
public struct PositionedEventBlock: Identifiable, Sendable, Equatable {
    public let id: String
    public let event: ChronoEvent
    /// Vertical offset in points from 00:00 of `day`.
    public let topOffset: Double
    /// Height in points, strictly proportional to duration (clamped to a minimum readable height).
    public let height: Double
    /// 0-based column index within the overlap cluster.
    public let columnIndex: Int
    /// Total columns in the overlap cluster.
    public let totalColumns: Int
    /// Number of adjacent columns this block can expand into (1 by default).
    public let columnSpan: Int

    public init(
        event: ChronoEvent,
        topOffset: Double,
        height: Double,
        columnIndex: Int,
        totalColumns: Int,
        columnSpan: Int = 1
    ) {
        self.id = event.id
        self.event = event
        self.topOffset = topOffset
        self.height = height
        self.columnIndex = columnIndex
        self.totalColumns = totalColumns
        self.columnSpan = columnSpan
    }
}

/// Pure, deterministic layout engine for timeline positioning, overlap columns, snapping, conflicts, and free time.
public enum CalendarLayoutEngine {
    public static let minimumVisualHeight: Double = 22.0

    /// Computes vertical offset in points for `date` relative to start of `day`.
    public static func yOffset(for date: Date, on day: Date, hourHeight: Double, calendar: Calendar = .current) -> Double {
        let dayStart = calendar.startOfDay(for: day)
        let seconds = date.timeIntervalSince(dayStart)
        let clamped = max(0, min(86_400, seconds))
        return (clamped / 3600.0) * hourHeight
    }

    /// Computes height in points strictly proportional to the portion of the event falling on `day`.
    public static func blockHeight(
        startDate: Date,
        endDate: Date,
        on day: Date,
        hourHeight: Double,
        calendar: Calendar = .current
    ) -> Double {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let clippedStart = max(startDate, dayStart)
        let clippedEnd = min(endDate, dayEnd)
        let durationSeconds = max(0, clippedEnd.timeIntervalSince(clippedStart))
        let proportional = (durationSeconds / 3600.0) * hourHeight
        return max(minimumVisualHeight, proportional)
    }

    /// Snaps a date to the nearest configured `SnapInterval` (5, 10, 15, or 30 minutes).
    public static func snap(date: Date, interval: SnapInterval) -> Date {
        let step = interval.seconds
        let timestamp = date.timeIntervalSinceReferenceDate
        let snapped = (timestamp / step).rounded() * step
        return Date(timeIntervalSinceReferenceDate: snapped)
    }

    /// Converts a vertical Y position on `day` into a snapped `Date`.
    public static func date(forY y: Double, on day: Date, hourHeight: Double, snapInterval: SnapInterval, calendar: Calendar = .current) -> Date {
        let dayStart = calendar.startOfDay(for: day)
        let clampedY = max(0, min(hourHeight * 24.0, y))
        let seconds = (clampedY / hourHeight) * 3600.0
        let raw = dayStart.addingTimeInterval(seconds)
        return snap(date: raw, interval: snapInterval)
    }

    /// Lays out timed (non-all-day) events for a given day using connected-component overlap clustering and column assignment.
    public static func layoutEvents(
        _ events: [ChronoEvent],
        for day: Date,
        hourHeight: Double,
        calendar: Calendar = .current
    ) -> [PositionedEventBlock] {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        let timed = events
            .filter { !$0.isAllDay && $0.endDate > dayStart && $0.startDate < dayEnd }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
                return lhs.id < rhs.id
            }

        guard !timed.isEmpty else { return [] }

        // 1. Partition into connected overlap clusters.
        var clusters: [[ChronoEvent]] = []
        var currentCluster: [ChronoEvent] = []
        var clusterMaxEnd: Date = .distantPast

        for event in timed {
            let effEnd = max(event.endDate, event.startDate.addingTimeInterval(300))
            if currentCluster.isEmpty {
                currentCluster = [event]
                clusterMaxEnd = effEnd
            } else if event.startDate < clusterMaxEnd {
                currentCluster.append(event)
                if effEnd > clusterMaxEnd {
                    clusterMaxEnd = effEnd
                }
            } else {
                clusters.append(currentCluster)
                currentCluster = [event]
                clusterMaxEnd = effEnd
            }
        }
        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        // 2. Greedy column assignment per cluster.
        var result: [PositionedEventBlock] = []
        for cluster in clusters {
            var columnEndDates: [Date] = []
            var assigned: [(event: ChronoEvent, column: Int)] = []

            for event in cluster {
                let effEnd = max(event.endDate, event.startDate.addingTimeInterval(300))
                if let reusableCol = columnEndDates.firstIndex(where: { $0 <= event.startDate }) {
                    columnEndDates[reusableCol] = effEnd
                    assigned.append((event, reusableCol))
                } else {
                    columnEndDates.append(effEnd)
                    assigned.append((event, columnEndDates.count - 1))
                }
            }

            let totalColumns = max(1, columnEndDates.count)
            for item in assigned {
                // Expand into adjacent empty columns to the right if no overlapping event occupies them.
                var span = 1
                while item.column + span < totalColumns {
                    let nextCol = item.column + span
                    let collides = assigned.contains { other in
                        other.column == nextCol &&
                        other.event.startDate < item.event.endDate &&
                        other.event.endDate > item.event.startDate
                    }
                    if collides { break }
                    span += 1
                }

                let top = yOffset(for: max(item.event.startDate, dayStart), on: day, hourHeight: hourHeight, calendar: calendar)
                let height = blockHeight(startDate: item.event.startDate, endDate: item.event.endDate, on: day, hourHeight: hourHeight, calendar: calendar)
                result.append(PositionedEventBlock(
                    event: item.event,
                    topOffset: top,
                    height: height,
                    columnIndex: item.column,
                    totalColumns: totalColumns,
                    columnSpan: span
                ))
            }
        }

        return result
    }

    /// Detects overlapping timed events (schedule conflicts).
    public static func detectConflicts(in events: [ChronoEvent]) -> [ScheduleConflict] {
        let timed = events.filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
        var conflicts: [ScheduleConflict] = []
        for i in 0..<timed.count {
            for j in (i + 1)..<timed.count {
                let a = timed[i]
                let b = timed[j]
                if b.startDate >= a.endDate { break }
                let overlapStart = max(a.startDate, b.startDate)
                let overlapEnd = min(a.endDate, b.endDate)
                if overlapEnd > overlapStart {
                    conflicts.append(ScheduleConflict(
                        firstEvent: a,
                        secondEvent: b,
                        overlapStart: overlapStart,
                        overlapEnd: overlapEnd
                    ))
                }
            }
        }
        return conflicts
    }

    /// Detects free time slots on `day` within working hours (`workdayStartHour..<workdayEndHour`).
    public static func detectFreeTimeSlots(
        in events: [ChronoEvent],
        on day: Date,
        workdayStartHour: Int = 8,
        workdayEndHour: Int = 22,
        minimumMinutes: Int = 30,
        calendar: Calendar = .current
    ) -> [FreeTimeSlot] {
        let dayStart = calendar.startOfDay(for: day)
        guard let windowStart = calendar.date(byAdding: .hour, value: workdayStartHour, to: dayStart),
              let windowEnd = calendar.date(byAdding: .hour, value: workdayEndHour, to: dayStart) else {
            return []
        }

        let busy = events
            .filter { !$0.isAllDay && $0.endDate > windowStart && $0.startDate < windowEnd }
            .map { (start: max($0.startDate, windowStart), end: min($0.endDate, windowEnd)) }
            .sorted { $0.start < $1.start }

        var merged: [(start: Date, end: Date)] = []
        for interval in busy {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1].end = max(last.end, interval.end)
            } else {
                merged.append(interval)
            }
        }

        var free: [FreeTimeSlot] = []
        var cursor = windowStart
        let minSeconds = TimeInterval(minimumMinutes * 60)

        for interval in merged {
            if interval.start.timeIntervalSince(cursor) >= minSeconds {
                free.append(FreeTimeSlot(start: cursor, end: interval.start))
            }
            cursor = max(cursor, interval.end)
        }
        if windowEnd.timeIntervalSince(cursor) >= minSeconds {
            free.append(FreeTimeSlot(start: cursor, end: windowEnd))
        }
        return free
    }
}
