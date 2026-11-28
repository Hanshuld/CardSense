import CoreLocation
import XCTest
@testable import CardSense

final class RecommenderTests: XCTestCase {
    let cal = Calendar(identifier: .gregorian)
    var now: Date { Day.parse("2026-11-27")! }

    func product(_ id: String, rates: [RewardCategory: Double], value: Double = 1,
                 credits: [Credit]? = nil, rotating: [RotatingBonus]? = nil, merchantRates: [MerchantRate]? = nil) -> CardProduct {
        CardProduct(id: id, issuer: "Bank", name: id, network: "Visa", colorHex: "#112233", pointValueCents: value,
                    rewardUnit: "points", sourceURL: "https://example.com", lastVerified: nil, aliases: nil,
                    earnRates: rates.map { EarnRate(category: $0.key, multiplier: $0.value, note: nil) },
                    merchantRates: merchantRates, credits: credits, rotating: rotating)
    }

    func ctx(_ p: CardProduct, activated: Set<String> = [], spend: [String: Double] = [:], used: [String: Double] = [:]) -> WalletCardContext {
        WalletCardContext(userCardID: UUID(), product: p, nickname: nil, last4: nil,
                          activatedRotationIDs: activated, rotatingSpend: spend, creditUsed: used)
    }

    func test_highestCategoryRateWins() {
        let gold = ctx(product("gold", rates: [.dining: 4, .other: 1]))
        let flat = ctx(product("flat", rates: [.other: 2]))
        let ranked = Recommender.rank(cards: [flat, gold], purchase: .init(category: .dining, merchantName: "Taqueria", date: now), calendar: cal)
        XCTAssertEqual(ranked.first?.card.product.id, "gold")
        XCTAssertEqual(ranked.first?.multiplier, 4)
    }

    func test_fallsBackToOtherRate() {
        let flat = ctx(product("flat", rates: [.other: 2]))
        let r = Recommender.evaluate(flat, purchase: .init(category: .gas, merchantName: nil, date: now), calendar: cal)
        XCTAssertEqual(r.multiplier, 2)
    }

    func test_unusedCreditBeatsHigherRate() {
        let credit = Credit(id: "c", description: "dining credit", amount: 10, resetPeriod: .monthly, categories: nil, merchants: ["Five Guys"])
        let withCredit = ctx(product("credit", rates: [.dining: 2, .other: 1], credits: [credit]))
        let highRate = ctx(product("high", rates: [.dining: 5, .other: 1]))
        let ranked = Recommender.rank(cards: [highRate, withCredit], purchase: .init(category: .dining, merchantName: "Five Guys", date: now), calendar: cal)
        XCTAssertEqual(ranked.first?.card.product.id, "credit")
        XCTAssertEqual(ranked.first?.credit?.remaining, 10)
    }

    func test_usedUpCreditNoLongerCounts() {
        let credit = Credit(id: "c", description: "dining credit", amount: 10, resetPeriod: .monthly, categories: nil, merchants: ["Five Guys"])
        let spent = ctx(product("credit", rates: [.dining: 2, .other: 1], credits: [credit]), used: ["c": 10])
        let highRate = ctx(product("high", rates: [.dining: 5, .other: 1]))
        let ranked = Recommender.rank(cards: [spent, highRate], purchase: .init(category: .dining, merchantName: "Five Guys", date: now), calendar: cal)
        XCTAssertEqual(ranked.first?.card.product.id, "high")
        XCTAssertNil(ranked.last?.credit)
    }

    func test_rotatingBonusNeedsActivation() {
        let bonus = RotatingBonus(id: "q4", categories: [.groceries], merchants: nil, multiplier: 5, start: "2026-10-01",
                                  end: "2026-12-31", activationRequired: true, capAmount: 1500, verified: true, note: nil)
        let p = product("flex", rates: [.other: 1], rotating: [bonus])
        let purchase = PurchaseContext(category: .groceries, merchantName: nil, date: now)

        let notActivated = Recommender.evaluate(ctx(p), purchase: purchase, calendar: cal)
        XCTAssertEqual(notActivated.multiplier, 1)
        XCTAssertFalse(notActivated.hints.isEmpty)

        let activated = Recommender.evaluate(ctx(p, activated: ["q4"]), purchase: purchase, calendar: cal)
        XCTAssertEqual(activated.multiplier, 5)

        let capped = Recommender.evaluate(ctx(p, activated: ["q4"], spend: ["q4": 1500]), purchase: purchase, calendar: cal)
        XCTAssertEqual(capped.multiplier, 1)
    }

    func test_rotatingBonusOutsideDatesIgnored() {
        let bonus = RotatingBonus(id: "q1", categories: [.groceries], merchants: nil, multiplier: 5, start: "2026-01-01",
                                  end: "2026-03-31", activationRequired: false, capAmount: nil, verified: true, note: nil)
        let r = Recommender.evaluate(ctx(product("flex", rates: [.other: 1], rotating: [bonus])),
                                     purchase: .init(category: .groceries, merchantName: nil, date: now), calendar: cal)
        XCTAssertEqual(r.multiplier, 1)
    }

    func test_merchantRateApplies() {
        let costco = ctx(product("costco", rates: [.other: 1], merchantRates: [MerchantRate(merchants: ["Costco"], multiplier: 2, note: nil)]))
        let r = Recommender.evaluate(costco, purchase: .init(category: .other, merchantName: "Costco Wholesale", date: now), calendar: cal)
        XCTAssertEqual(r.multiplier, 2)
    }

    func test_pointValueChangesRanking() {
        let points = ctx(product("points", rates: [.dining: 3, .other: 1], value: 1.25))   // 3.75¢
        let cash = ctx(product("cash", rates: [.dining: 3.5, .other: 1], value: 1.0))      // 3.5¢
        let ranked = Recommender.rank(cards: [cash, points], purchase: .init(category: .dining, merchantName: nil, date: now), calendar: cal)
        XCTAssertEqual(ranked.first?.card.product.id, "points")
    }
}

final class PeriodTests: XCTestCase {
    let cal = Calendar(identifier: .gregorian)

    func test_periodStarts() {
        let d = Day.parse("2026-11-27")!
        XCTAssertEqual(Day.string(PeriodMath.currentPeriodStart(.monthly, now: d, calendar: cal)), "2026-11-01")
        XCTAssertEqual(Day.string(PeriodMath.currentPeriodStart(.quarterly, now: d, calendar: cal)), "2026-10-01")
        XCTAssertEqual(Day.string(PeriodMath.currentPeriodStart(.semiannual, now: d, calendar: cal)), "2026-07-01")
        XCTAssertEqual(Day.string(PeriodMath.currentPeriodStart(.annual, now: d, calendar: cal)), "2026-01-01")
    }

    func test_nextResets() {
        let d = Day.parse("2026-11-27")!
        XCTAssertEqual(Day.string(PeriodMath.nextReset(.monthly, now: d, calendar: cal)!), "2026-12-01")
        XCTAssertEqual(Day.string(PeriodMath.nextReset(.quarterly, now: d, calendar: cal)!), "2027-01-01")
        XCTAssertEqual(Day.string(PeriodMath.nextReset(.semiannual, now: d, calendar: cal)!), "2027-01-01")
        XCTAssertNil(PeriodMath.nextReset(.none, now: d, calendar: cal))
    }

    func test_firstQuarter() {
        let d = Day.parse("2026-02-14")!
        XCTAssertEqual(Day.string(PeriodMath.currentPeriodStart(.quarterly, now: d, calendar: cal)), "2026-01-01")
        XCTAssertEqual(Day.string(PeriodMath.currentPeriodStart(.semiannual, now: d, calendar: cal)), "2026-01-01")
    }
}

final class FeedTests: XCTestCase {
    func bundledFeed() throws -> BenefitsFeed {
        let feed = BenefitsStore.loadBundled(bundle: .main)
        if !feed.cards.isEmpty { return feed }
        for bundle in Bundle.allBundles {
            let f = BenefitsStore.loadBundled(bundle: bundle)
            if !f.cards.isEmpty { return f }
        }
        throw XCTSkip("benefits.json not found in test bundles")
    }

    func test_bundledFeedIsValid() throws {
        let feed = try bundledFeed()
        XCTAssertGreaterThanOrEqual(feed.cards.count, 5)
        XCTAssertEqual(FeedValidator.validate(feed), [])
    }

    func test_validatorRejectsBadNumbers() throws {
        var feed = try bundledFeed()
        feed.cards[0].earnRates[0].multiplier = 99
        feed.cards[0].sourceURL = "http://insecure.example"
        feed.cards.append(feed.cards[1]) // duplicate id
        let errors = FeedValidator.validate(feed)
        XCTAssertTrue(errors.contains { $0.contains("multiplier 99") })
        XCTAssertTrue(errors.contains { $0.contains("https") })
        XCTAssertTrue(errors.contains { $0.contains("duplicate card id") })
    }

    func test_diffDescribesChanges() throws {
        let old = try bundledFeed()
        var new = old
        new.version = "next"
        new.cards[0].earnRates[0].multiplier += 1
        new.cards.removeLast()
        let changes = FeedDiff.diff(old: old, new: new)
        XCTAssertTrue(changes.contains { $0.cardID == old.cards[0].id && $0.summary.contains("went from") })
        XCTAssertTrue(changes.contains { $0.summary.hasPrefix("Removed") })
    }
}

final class MatcherTests: XCTestCase {
    var catalog: [CardProduct] { BenefitsStore.loadBundled(bundle: .main).cards }

    func test_redactionRemovesAllDigits() {
        let text = CardMatcher.redactNumbers("CHASE 4147 2023 1234 5678 VALID THRU 12/29 CVV 123")
        XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits))
    }

    func test_scanTextMatchesProduct() throws {
        guard !catalog.isEmpty else { throw XCTSkip("no catalog") }
        let scanned = "CHASE SAPPHIRE PREFERRED 4147 0000 1111 2222 VISA SIGNATURE"
        XCTAssertEqual(CardMatcher.match(text: scanned, catalog: catalog).first?.product.id, "chase-sapphire-preferred")
    }

    func test_plaidNameMatches() throws {
        guard !catalog.isEmpty else { throw XCTSkip("no catalog") }
        XCTAssertEqual(CardMatcher.match(text: "Blue Cash Preferred® Card", catalog: catalog).first?.product.id, "amex-blue-cash-preferred")
    }

    func test_unknownCardFallsBack() throws {
        guard !catalog.isEmpty else { throw XCTSkip("no catalog") }
        XCTAssertTrue(CardMatcher.match(text: "Plaid Diamond 12.5% APR Interest Credit Card", catalog: catalog).isEmpty)
    }
}

final class NearbyRestaurantsTests: XCTestCase {
    let here = CLLocation(latitude: 37.7879, longitude: -122.4075)

    func merchant(_ name: String, _ cat: RewardCategory, metersNorth: Double) -> Merchant {
        Merchant(id: name, name: name, category: cat, latitude: here.coordinate.latitude + metersNorth / 111_000, longitude: here.coordinate.longitude)
    }

    func rec() -> Recommendation {
        let p = CardProduct(id: "gold", issuer: "B", name: "Gold", network: "Amex", colorHex: "#C9A227", pointValueCents: 1,
                            rewardUnit: "x", sourceURL: "https://e.com", lastVerified: nil, aliases: nil,
                            earnRates: [EarnRate(category: .dining, multiplier: 4, note: nil)], merchantRates: nil, credits: nil, rotating: nil)
        let c = WalletCardContext(userCardID: UUID(), product: p, nickname: nil, last4: nil, activatedRotationIDs: [], rotatingSpend: [:], creditUsed: [:])
        return Recommender.rank(cards: [c], purchase: PurchaseContext(category: .dining, merchantName: nil, date: .now))[0]
    }

    func test_onlyCloseRestaurantsClosestFirst() {
        let all = [merchant("Far Diner", .dining, metersNorth: 900), merchant("Gas", .gas, metersNorth: 50),
                   merchant("Taco", .dining, metersNorth: 300), merchant("Sushi", .dining, metersNorth: 100)]
        let r = rec()
        let picks = NearbyRestaurants.picks(from: all, around: here, category: { $0.category }, best: { _ in r })
        XCTAssertEqual(picks.map(\.merchant.name), ["Sushi", "Taco"])
    }

    func test_noCardsMeansNoPicks() {
        let picks = NearbyRestaurants.picks(from: [merchant("Sushi", .dining, metersNorth: 100)], around: here,
                                            category: { $0.category }, best: { _ in nil })
        XCTAssertTrue(picks.isEmpty)
    }

    func test_alertRateLimit() {
        let d = UserDefaults(suiteName: "test-\(UUID())")!
        let now = Date()
        XCTAssertTrue(NearbyRestaurants.shouldAlert(at: here, now: now, defaults: d))
        NearbyRestaurants.recordAlert(at: here, now: now, defaults: d)
        XCTAssertFalse(NearbyRestaurants.shouldAlert(at: here, now: now.addingTimeInterval(600), defaults: d))
        let newArea = CLLocation(latitude: here.coordinate.latitude + 0.01, longitude: here.coordinate.longitude) // ~1.1 km
        XCTAssertTrue(NearbyRestaurants.shouldAlert(at: newArea, now: now.addingTimeInterval(600), defaults: d))
        XCTAssertTrue(NearbyRestaurants.shouldAlert(at: here, now: now.addingTimeInterval(3700), defaults: d))
    }
}

final class MerchantMatchTests: XCTestCase {
    func test_wholeWordsOnly() {
        XCTAssertTrue(MerchantName.matches("Apple Union Square", any: ["Apple"]))
        XCTAssertFalse(MerchantName.matches("Applebee's Grill + Bar", any: ["Apple"]))
        XCTAssertTrue(MerchantName.matches("UBER *TRIP", any: ["Uber"]))
        XCTAssertTrue(MerchantName.matches("Costco Wholesale", any: ["Costco"]))
        XCTAssertTrue(MerchantName.matches("Dunkin'", any: ["Dunkin"]))
        XCTAssertTrue(MerchantName.matches("The Cheesecake Factory", any: ["The Cheesecake Factory"]))
        XCTAssertFalse(MerchantName.matches("Targeted Fitness", any: ["Target"]))
    }

    func test_bundledFeedIsValidAndMostlyVerified() throws {
        let feed = BenefitsStore.loadBundled(bundle: Bundle(for: AppModel.self))
        XCTAssertTrue(FeedValidator.validate(feed).isEmpty)
        XCTAssertGreaterThanOrEqual(feed.cards.count, 50)
        XCTAssertGreaterThanOrEqual(feed.cards.filter { $0.lastVerified != nil }.count, 45)
    }
}

final class CreditReminderTests: XCTestCase {
    let cal = Calendar(identifier: .gregorian)

    func card(used: [String: Double] = [:]) -> WalletCardContext {
        let credits = [
            Credit(id: "uber", description: "Uber Cash", amount: 10, resetPeriod: .monthly, categories: nil, merchants: ["Uber", "Uber Eats"]),
            Credit(id: "resy", description: "Resy credit", amount: 50, resetPeriod: .semiannual, categories: nil, merchants: ["Resy"]),
            Credit(id: "once", description: "one-time credit", amount: 100, resetPeriod: .none, categories: [.travel], merchants: nil),
        ]
        let p = CardProduct(id: "gold", issuer: "Amex", name: "Gold Card", network: "Amex", colorHex: "#B8860B", pointValueCents: 1,
                            rewardUnit: "points", sourceURL: "https://e.com", lastVerified: nil, aliases: nil,
                            earnRates: [EarnRate(category: .other, multiplier: 1, note: nil)], merchantRates: nil, credits: credits, rotating: nil)
        return WalletCardContext(userCardID: UUID(), product: p, nickname: nil, last4: "1005",
                                 activatedRotationIDs: [], rotatingSpend: [:], creditUsed: used)
    }

    func at(_ s: String, hour: Int = 9) -> Date {
        cal.date(bySettingHour: hour, minute: 0, second: 0, of: Day.parse(s)!)!
    }

    func test_remindsBeforeMonthlyReset() {
        let plan = CreditReminderPlanner.plan(cards: [card()], now: at("2026-11-20"), daysBefore: 3, calendar: cal)
        let uber = plan.filter { $0.creditID == "uber" }
        XCTAssertEqual(uber.map { Day.string($0.fireDate) }, ["2026-11-28", "2026-11-30"])
        XCTAssertTrue(uber[0].title.contains("$10 Uber Cash"))
        XCTAssertTrue(uber[1].title.hasPrefix("Last day"))
        XCTAssertTrue(uber[0].body.contains("Uber"))
    }

    func test_usedCreditGetsNoReminder() {
        let plan = CreditReminderPlanner.plan(cards: [card(used: ["uber": 10])], now: at("2026-11-20"), daysBefore: 3, calendar: cal)
        XCTAssertFalse(plan.contains { $0.creditID == "uber" })
    }

    func test_partlyUsedCreditShowsAmountLeft() {
        let plan = CreditReminderPlanner.plan(cards: [card(used: ["uber": 6.5])], now: at("2026-11-20"), daysBefore: 3, calendar: cal)
        XCTAssertTrue(plan.first { $0.creditID == "uber" }!.title.contains("$3.50"))
    }

    func test_pastReminderTimesAreSkipped() {
        // Nov 29: the 3-day reminder (Nov 28) already passed; only the last-day one remains.
        let plan = CreditReminderPlanner.plan(cards: [card()], now: at("2026-11-29"), daysBefore: 3, calendar: cal)
        XCTAssertEqual(plan.filter { $0.creditID == "uber" }.map { Day.string($0.fireDate) }, ["2026-11-30"])
        // After 10 am on the last day, nothing is left to schedule for this period.
        let late = CreditReminderPlanner.plan(cards: [card()], now: at("2026-11-30", hour: 11), daysBefore: 3, calendar: cal)
        XCTAssertFalse(late.contains { $0.creditID == "uber" })
    }

    func test_oneTimeCreditsAreIgnoredAndIDsAreStable() {
        let c = card()
        let a = CreditReminderPlanner.plan(cards: [c], now: at("2026-11-20"), daysBefore: 3, calendar: cal)
        let b = CreditReminderPlanner.plan(cards: [c], now: at("2026-11-21"), daysBefore: 3, calendar: cal)
        XCTAssertFalse(a.contains { $0.creditID == "once" })
        XCTAssertEqual(a.map(\.id), b.map(\.id))  // rescheduling replaces, never duplicates
        XCTAssertTrue(a.contains { $0.creditID == "resy" && Day.string($0.fireDate) == "2026-12-29" })
    }
}

final class SetupChecklistTests: XCTestCase {
    let cal = Calendar(identifier: .gregorian)

    func product(credits: [Credit] = [], rotating: [RotatingBonus] = []) -> CardProduct {
        CardProduct(id: "p", issuer: "American Express", name: "Gold Card", network: "Amex", colorHex: "#000000", pointValueCents: 1,
                    rewardUnit: "points", sourceURL: "https://example.com/card", lastVerified: nil, aliases: nil,
                    earnRates: [EarnRate(category: .dining, multiplier: 4, note: nil), EarnRate(category: .other, multiplier: 1, note: nil)],
                    merchantRates: nil, credits: credits, rotating: rotating)
    }

    func test_stepsCoverWalletEnrollAppAndActivation() {
        let p = product(credits: [
            Credit(id: "dining", description: "dining credit", amount: 10, resetPeriod: .monthly, categories: nil, merchants: ["Grubhub"],
                   setup: CreditSetup(kind: .enroll)),
            Credit(id: "uber", description: "Uber Cash", amount: 10, resetPeriod: .monthly, categories: nil, merchants: ["Uber"],
                   setup: CreditSetup(kind: .linkApp, app: "Uber", url: "https://www.uber.com")),
            Credit(id: "auto", description: "hotel credit", amount: 50, resetPeriod: .annual, categories: [.travel], merchants: nil, setup: nil),
        ], rotating: [
            RotatingBonus(id: "q4", categories: [.groceries], merchants: nil, multiplier: 5, start: "2026-10-01", end: "2026-12-31",
                          activationRequired: true, capAmount: 1500, verified: true, note: nil),
            RotatingBonus(id: "q2", categories: [.gas], merchants: nil, multiplier: 5, start: "2027-04-01", end: "2027-06-30",
                          activationRequired: true, capAmount: 1500, verified: true, note: nil),
        ])
        let steps = SetupChecklist.steps(for: p, now: Day.parse("2026-11-28")!, calendar: cal)
        XCTAssertEqual(steps.map(\.id), ["wallet", "credit-dining", "credit-uber", "activate-q4"]) // q2 is too far off; "auto" needs nothing
        XCTAssertEqual(steps[2].url?.host, "www.uber.com")
        XCTAssertEqual(steps[1].url?.absoluteString, "https://example.com/card")
    }

    func test_unenrolledCreditIsNotRecommendedUntilCheckedOff() {
        let p = product(credits: [Credit(id: "dining", description: "dining credit", amount: 10, resetPeriod: .monthly,
                                         categories: nil, merchants: ["Five Guys"], setup: CreditSetup(kind: .enroll))])
        let id = UUID()
        let purchase = PurchaseContext(category: .dining, merchantName: "Five Guys", date: .now)
        func ctx(_ done: [SetupCompletion]) -> WalletCardContext {
            WalletCardContext(userCardID: id, product: p, nickname: nil, last4: nil, activatedRotationIDs: [], rotatingSpend: [:],
                              creditUsed: [:], pendingSetupCreditIDs: SetupChecklist.pendingCreditIDs(for: p, cardID: id, completed: done))
        }
        let before = Recommender.evaluate(ctx([]), purchase: purchase)
        XCTAssertNil(before.credit)
        XCTAssertTrue(before.hints.contains { $0.contains("Set up the dining credit") })

        let after = Recommender.evaluate(ctx([SetupCompletion(userCardID: id, stepID: "credit-dining")]), purchase: purchase)
        XCTAssertEqual(after.credit?.remaining, 10)
    }

    func test_bundledDataMarksKnownEnrollmentCredits() throws {
        let feed = BenefitsStore.loadBundled(bundle: .main)
        guard let gold = feed.cards.first(where: { $0.id == "amex-gold" }) else { throw XCTSkip("no Gold Card in data") }
        XCTAssertEqual(gold.credits?.first { $0.id == "gold-uber" }?.setup?.kind, .linkApp)
        XCTAssertEqual(gold.credits?.first { $0.id == "gold-dining" }?.setup?.kind, .enroll)
    }
}

final class RewardsReportTests: XCTestCase {
    func card(_ name: String, dining: Double, groceries: Double) -> WalletCardContext {
        let p = CardProduct(id: name, issuer: "Bank", name: name, network: "Visa", colorHex: "#000000", pointValueCents: 1,
                            rewardUnit: "x", sourceURL: "https://e.com", lastVerified: nil, aliases: nil,
                            earnRates: [EarnRate(category: .dining, multiplier: dining, note: nil),
                                        EarnRate(category: .groceries, multiplier: groceries, note: nil),
                                        EarnRate(category: .other, multiplier: 1, note: nil)],
                            merchantRates: nil, credits: nil, rotating: nil)
        return WalletCardContext(userCardID: UUID(), product: p, nickname: nil, last4: nil,
                                 activatedRotationIDs: [], rotatingSpend: [:], creditUsed: [:])
    }

    func test_earnedMissedAndTip() {
        let gold = card("Gold", dining: 4, groceries: 4)
        let flat = card("Flat", dining: 1.5, groceries: 1.5)
        let now = Date()
        let txns = [
            TransactionRecord(transactionID: "a", userCardID: flat.userCardID, amount: 100, date: now, merchant: "Safeway", category: .groceries, isDemo: false),
            TransactionRecord(transactionID: "b", userCardID: gold.userCardID, amount: 50, date: now, merchant: "Diner", category: .dining, isDemo: false),
            TransactionRecord(transactionID: "old", userCardID: flat.userCardID, amount: 500, date: now.addingTimeInterval(-60*86400), merchant: "Old", category: .dining, isDemo: false),
        ]
        let r = RewardsReport.build(transactions: txns, cards: [gold, flat], credits: [], now: now)
        XCTAssertEqual(r.lines.count, 2, "purchases older than 30 days are left out")
        XCTAssertEqual(r.earned, 1.5 + 2.0, accuracy: 0.001)   // $100 × 1.5% + $50 × 4%
        XCTAssertEqual(r.missed, 2.5, accuracy: 0.001)         // groceries: 4% − 1.5% of $100
        XCTAssertEqual(r.lines.first?.id, "a", "biggest miss first")
        XCTAssertTrue(r.lines.last?.usedBestCard ?? false)
        XCTAssertEqual(r.topTip?.card, "Gold")
        XCTAssertEqual(r.topTip?.category, .groceries)
        XCTAssertFalse(r.isDemo)
    }

    func test_tieIsNotAMiss() {
        let a = card("A", dining: 3, groceries: 1), b = card("B", dining: 3, groceries: 1)
        let t = TransactionRecord(transactionID: "t", userCardID: a.userCardID, amount: 40, date: .now, merchant: "Cafe", category: .dining, isDemo: true)
        let r = RewardsReport.build(transactions: [t], cards: [a, b], credits: [])
        XCTAssertEqual(r.missed, 0, accuracy: 0.0001)
        XCTAssertNil(r.topTip)
        XCTAssertTrue(r.isDemo)
    }
}
