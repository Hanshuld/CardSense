import Foundation

/// One thing to do so a card's benefits actually work.
struct SetupStep: Identifiable, Hashable {
    enum Kind: Hashable {
        case wallet
        case credit(creditID: String)
        /// Checking it off also tells the recommender the bonus is on.
        case activate(rotationID: String)
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String
    let actionTitle: String?
    let url: URL?
}

/// Builds each card's setup checklist from the benefits database. Pure, so it's unit tested.
enum SetupChecklist {
    static func steps(for product: CardProduct, now: Date = .now, calendar: Calendar = .current) -> [SetupStep] {
        var steps: [SetupStep] = [
            SetupStep(id: "wallet", kind: .wallet,
                      title: "Add to Apple Wallet",
                      detail: "So you can pay with this card when CardSense recommends it.",
                      actionTitle: "Open Wallet", url: nil),
        ]

        for credit in product.credits ?? [] {
            guard let setup = credit.setup else { continue }
            let amount = Recommender.money(credit.amount)
            let fallbackURL = URL(string: product.sourceURL)
            switch setup.kind {
            case .enroll:
                steps.append(SetupStep(id: "credit-\(credit.id)", kind: .credit(creditID: credit.id),
                                       title: "Enroll in the \(amount) \(credit.description)",
                                       detail: "It only works after you enroll. Log in to \(product.issuer) and enroll under your card's benefits.",
                                       actionTitle: "Open \(product.issuer)", url: setup.url.flatMap(URL.init(string:)) ?? fallbackURL))
            case .linkApp:
                let app = setup.app ?? "the app"
                steps.append(SetupStep(id: "credit-\(credit.id)", kind: .credit(creditID: credit.id),
                                       title: "Add this card in \(app)",
                                       detail: "The \(amount) \(credit.description) only works once this card is a payment method in \(app).",
                                       actionTitle: "Open \(app)", url: setup.url.flatMap(URL.init(string:)) ?? fallbackURL))
            case .activate:
                steps.append(SetupStep(id: "credit-\(credit.id)", kind: .credit(creditID: credit.id),
                                       title: "Activate the \(amount) \(credit.description)",
                                       detail: "It has to be activated once before it works.",
                                       actionTitle: "Open \(product.issuer)", url: setup.url.flatMap(URL.init(string:)) ?? fallbackURL))
            }
        }

        // Quarterly bonuses that must be activated: the current one, and the next one once it's within 30 days.
        for bonus in product.rotating ?? [] where bonus.activationRequired {
            guard let start = Day.parse(bonus.start), let end = Day.parse(bonus.end),
                  let endExclusive = calendar.date(byAdding: .day, value: 1, to: end),
                  let soon = calendar.date(byAdding: .day, value: 30, to: now),
                  now < endExclusive, start <= soon else { continue }
            let cats = bonus.categories.map(\.label).joined(separator: ", ")
            let range = "\(short(start, calendar)) to \(short(end, calendar))"
            steps.append(SetupStep(id: "activate-\(bonus.id)", kind: .activate(rotationID: bonus.id),
                                   title: "Activate the \(Recommender.fmt(bonus.multiplier))x bonus on \(cats)",
                                   detail: "\(range)\(bonus.capAmount.map { ", up to \(Recommender.money($0))" } ?? ""). Without activating you only earn the normal rate."
                                       + (bonus.verified == false ? " Categories not yet confirmed with \(product.issuer)." : ""),
                                   actionTitle: "Open \(product.issuer)", url: URL(string: product.sourceURL)))
        }
        return steps
    }

    static func isDone(_ step: SetupStep, cardID: UUID, activatedRotationIDs: [String], completed: [SetupCompletion]) -> Bool {
        if case .activate(let rotationID) = step.kind { return activatedRotationIDs.contains(rotationID) }
        return completed.contains { $0.userCardID == cardID && $0.stepID == step.id }
    }

    /// Credits that need setup and haven't been checked off, so the recommender won't count on them.
    static func pendingCreditIDs(for product: CardProduct, cardID: UUID, completed: [SetupCompletion]) -> Set<String> {
        Set((product.credits ?? []).filter { credit in
            credit.setup != nil && !completed.contains { $0.userCardID == cardID && $0.stepID == "credit-\(credit.id)" }
        }.map(\.id))
    }

    private static func short(_ d: Date, _ calendar: Calendar) -> String {
        d.formatted(.dateTime.month(.abbreviated).day())
    }
}
