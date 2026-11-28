import Foundation
import UserNotifications

struct CreditReminder: Equatable {
    /// Stable per card, credit, period and lead time, so rescheduling replaces instead of duplicating.
    let id: String
    let cardID: UUID
    let creditID: String
    let fireDate: Date
    let title: String
    let body: String
}

/// Decides which "your credit is about to expire" notifications to send. Pure, so it's unit tested.
enum CreditReminderPlanner {
    static let idPrefix = "credit-"
    /// iOS keeps at most 64 pending notifications per app; leave room for arrival alerts.
    static let maxScheduled = 50
    static let reminderHour = 10

    static func plan(cards: [WalletCardContext], now: Date, daysBefore: Int,
                     calendar: Calendar = .current) -> [CreditReminder] {
        var out: [CreditReminder] = []
        for card in cards {
            for credit in card.product.credits ?? [] where credit.resetPeriod != .none {
                let remaining = credit.amount - (card.creditUsed[credit.id] ?? 0)
                guard remaining > 0.009,
                      let resetsOn = PeriodMath.nextReset(credit.resetPeriod, now: now, calendar: calendar) else { continue }
                let periodStart = PeriodMath.currentPeriodStart(credit.resetPeriod, now: now, calendar: calendar)

                // A heads-up `daysBefore` days ahead, plus a last-day nudge. Times already passed are skipped,
                // so reopening the app never re-sends a reminder.
                for lead in Set([max(1, daysBefore), 1]).sorted(by: >) {
                    guard let day = calendar.date(byAdding: .day, value: -lead, to: resetsOn),
                          let fire = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: day),
                          fire > now, fire < resetsOn else { continue }
                    out.append(CreditReminder(
                        id: "\(idPrefix)\(card.userCardID.uuidString)-\(credit.id)-\(Day.string(periodStart))-\(lead)",
                        cardID: card.userCardID, creditID: credit.id, fireDate: fire,
                        title: lead == 1
                            ? "Last day: \(Recommender.money(remaining)) \(credit.description)"
                            : "\(Recommender.money(remaining)) \(credit.description) ends \(when(resetsOn, from: fire, calendar: calendar))",
                        body: body(card: card, credit: credit, resetsOn: resetsOn)))
                }
            }
        }
        return Array(out.sorted { $0.fireDate < $1.fireDate }.prefix(maxScheduled))
    }

    private static func body(card: WalletCardContext, credit: Credit, resetsOn: Date) -> String {
        let cardName = card.displayName + (card.last4.map { " ••\($0)" } ?? "")
        let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: resetsOn) ?? resetsOn
        let deadline = lastDay.formatted(.dateTime.month(.abbreviated).day())
        if let merchants = credit.merchants, !merchants.isEmpty {
            let list = merchants.count <= 2 ? merchants.joined(separator: " or ")
                : merchants.prefix(2).joined(separator: ", ") + " or another eligible merchant"
            return "\(cardName): use it at \(list) by \(deadline)."
        }
        return "\(cardName): use it by \(deadline) or it's gone."
    }

    /// The credit's last day: "Sunday" when it's within a week, otherwise "Dec 1".
    /// `resetsOn` is the first day of the next period, so the last day is the day before.
    private static func when(_ resetsOn: Date, from: Date, calendar: Calendar) -> String {
        let lastDay = calendar.date(byAdding: .day, value: -1, to: resetsOn) ?? resetsOn
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: lastDay).day ?? 99
        return days < 7 ? lastDay.formatted(.dateTime.weekday(.wide)) : lastDay.formatted(.dateTime.month(.abbreviated).day())
    }
}

enum CreditReminderScheduler {
    static let enabledKey = "creditRemindersOn"
    static let daysKey = "creditReminderDays"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var daysBefore: Int {
        let d = UserDefaults.standard.integer(forKey: daysKey)
        return d > 0 ? d : 3
    }

    /// Replaces every pending credit reminder with a fresh plan.
    static func reschedule(cards: [WalletCardContext], now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(CreditReminderPlanner.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard isEnabled else { return }

        for r in CreditReminderPlanner.plan(cards: cards, now: now, daysBefore: daysBefore) {
            let content = UNMutableNotificationContent()
            content.title = r.title
            content.body = r.body
            content.sound = .default
            content.threadIdentifier = "credit-reminders"
            content.userInfo = ["cardID": r.cardID.uuidString, "creditID": r.creditID]
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: trigger))
        }
    }
}
