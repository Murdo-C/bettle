import Foundation

/// Default daily Watch Smart Stack relevance windows (edit to match your coffee routine):
/// - Morning: 9:00 AM - 9:30 AM
/// - Midday / afternoon: 12:00 PM - 2:00 PM
enum SmartStackSchedule {
    struct DailyWindow: Sendable, Equatable {
        let startHour: Int
        let startMinute: Int
        let endHour: Int
        let endMinute: Int
    }

    static let windows: [DailyWindow] = [
        DailyWindow(startHour: 9, startMinute: 0, endHour: 9, endMinute: 30),
        DailyWindow(startHour: 12, startMinute: 0, endHour: 14, endMinute: 0)
    ]

    /// Returns the currently active coffee window interval if `date` falls inside `[start, end)`.
    static func activeWindow(at date: Date, calendar: Calendar = .current) -> DateInterval? {
        for interval in intervals(onDayOf: date, calendar: calendar) {
            if date >= interval.start && date < interval.end {
                return interval
            }
        }
        return nil
    }

    /// Returns all active or upcoming coffee window intervals across the next `days` days.
    static func upcomingIntervals(from now: Date, days: Int = 7, calendar: Calendar = .current) -> [DateInterval] {
        guard days > 0 else { return [] }
        let startOfToday = calendar.startOfDay(for: now)
        var result: [DateInterval] = []
        result.reserveCapacity(days * windows.count)

        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            for interval in intervals(onDayOf: day, calendar: calendar) where interval.end > now {
                result.append(interval)
            }
        }
        return result
    }

    /// Returns the next window start or end boundary strictly after `date`.
    static func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date {
        let candidates = upcomingIntervals(from: date, days: 2, calendar: calendar)
            .flatMap { [$0.start, $0.end] }
            .filter { $0 > date }
            .sorted()
        return candidates.first ?? date.addingTimeInterval(3600)
    }

    private static func intervals(onDayOf date: Date, calendar: Calendar) -> [DateInterval] {
        let dayComps = calendar.dateComponents([.year, .month, .day], from: date)
        return windows.compactMap { w in
            var startComps = dayComps
            startComps.hour = w.startHour
            startComps.minute = w.startMinute
            startComps.second = 0

            var endComps = dayComps
            endComps.hour = w.endHour
            endComps.minute = w.endMinute
            endComps.second = 0

            guard let start = calendar.date(from: startComps),
                  let end = calendar.date(from: endComps),
                  end > start else {
                return nil
            }
            return DateInterval(start: start, end: end)
        }
    }
}
