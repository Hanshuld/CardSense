import Foundation

/// Works out which reset period a date falls in. Calendar-based: card-anniversary periods aren't modeled yet.
enum PeriodMath {
    static func currentPeriodStart(_ period: ResetPeriod, now: Date, calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: now)
        let year = comps.year ?? 2000
        let month = comps.month ?? 1
        func start(_ m: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: m, day: 1)) ?? now
        }
        switch period {
        case .weekly:
            return calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        case .monthly:
            return start(month)
        case .quarterly:
            return start(((month - 1) / 3) * 3 + 1)
        case .semiannual:
            return start(month <= 6 ? 1 : 7)
        case .annual:
            return start(1)
        case .none:
            return .distantPast
        }
    }

    static func nextReset(_ period: ResetPeriod, now: Date, calendar: Calendar = .current) -> Date? {
        let s = currentPeriodStart(period, now: now, calendar: calendar)
        switch period {
        case .weekly: return calendar.date(byAdding: .day, value: 7, to: s)
        case .monthly: return calendar.date(byAdding: .month, value: 1, to: s)
        case .quarterly: return calendar.date(byAdding: .month, value: 3, to: s)
        case .semiannual: return calendar.date(byAdding: .month, value: 6, to: s)
        case .annual: return calendar.date(byAdding: .year, value: 1, to: s)
        case .none: return nil
        }
    }

    static func isActive(_ bonus: RotatingBonus, on date: Date, calendar: Calendar = .current) -> Bool {
        guard let start = Day.parse(bonus.start), let end = Day.parse(bonus.end),
              let endExclusive = calendar.date(byAdding: .day, value: 1, to: end) else { return false }
        return date >= start && date < endExclusive
    }
}
