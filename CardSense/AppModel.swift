import BackgroundTasks
import CoreLocation
import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

struct HandoffRequest: Identifiable {
    let id = UUID()
    let merchant: Merchant?
    let recommendations: [Recommendation]
    /// A card in the database (not in the user's wallet) that would earn more here, if there is one.
    var betterCard: Recommendation? = nil
}

/// The one sheet the app shows over its tabs. Switching from one to the other swaps the sheet.
enum AppSheet: Identifiable {
    case pay(HandoffRequest)
    case restaurants([RestaurantPick])

    var id: String {
        switch self {
        case .pay(let r): "pay-\(r.id)"
        case .restaurants: "restaurants"
        }
    }
}

@MainActor @Observable final class AppModel {
    static var shared: AppModel?

    @ObservationIgnored let container: ModelContainer
    let benefits = BenefitsStore()
    let location = LocationService()
    @ObservationIgnored let liveActivities = LiveActivityService()

    enum Tab: Hashable { case wallet, nearby, ask, settings }

    var sheet: AppSheet?
    var selectedTab: Tab = .wallet
    /// Set when a credit reminder is tapped; the Wallet tab opens that card.
    var focusedCardID: UUID?
    var focusedCreditID: String?
    var lastArrival: Merchant?
    var syncMessage: String?

    init(container: ModelContainer) {
        self.container = container
        location.onEnter = { [weak self] merchant in self?.handleArrival(merchant) }
        location.onNearbyFound = { [weak self] found, loc in self?.handleNearby(found, around: loc) }
        Self.shared = self
        Task {
            await location.resume()
            await rescheduleCreditReminders()
        }
    }

    // MARK: Credit reminders

    /// Re-plans every "credit about to expire" notification from current data. Cheap; call after any change.
    func rescheduleCreditReminders() async {
        await CreditReminderScheduler.reschedule(cards: walletContexts())
    }

    /// Sends the next real reminder 5 seconds from now, so it can be seen without waiting days. For demos and testing.
    func sendTestCreditReminder() async -> String {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return "Notifications are off for CardSense. Turn them on in iPhone Settings."
        }
        let plan = CreditReminderPlanner.plan(cards: walletContexts(), now: .now, daysBefore: CreditReminderScheduler.daysBefore)
        guard let next = plan.first ?? CreditReminderPlanner.plan(cards: walletContexts(), now: .now, daysBefore: 1).first else {
            return "No credits with money left, so there's nothing to remind you about."
        }
        let content = UNMutableNotificationContent()
        content.title = next.title
        content.body = next.body
        content.sound = .default
        content.userInfo = ["cardID": next.cardID.uuidString, "creditID": next.creditID]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "test-credit-reminder-\(UUID().uuidString)", content: content, trigger: trigger))
        return "Sent. Lock your phone or switch apps: it arrives in 5 seconds. The real one is set for \(next.fireDate.formatted(date: .abbreviated, time: .shortened))."
    }

    func openCard(id: UUID, creditID: String?) {
        sheet = nil
        selectedTab = .wallet
        focusedCreditID = creditID
        focusedCardID = id
    }

    private var context: ModelContext { container.mainContext }

    // MARK: Recommendations

    func walletContexts(now: Date = .now) -> [WalletCardContext] {
        WalletContextBuilder.build(userCards: (try? context.fetch(FetchDescriptor<UserCard>())) ?? [],
                                   feed: benefits.feed,
                                   usages: (try? context.fetch(FetchDescriptor<CreditUsage>())) ?? [],
                                   transactions: (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? [],
                                   setupDone: (try? context.fetch(FetchDescriptor<SetupCompletion>())) ?? [],
                                   now: now)
    }

    /// A category learned from a real transaction at this merchant beats the map's guess.
    func category(for merchant: Merchant) -> RewardCategory {
        let key = MerchantName.normalize(merchant.name)
        if let learned = try? context.fetch(FetchDescriptor<LearnedMerchant>(predicate: #Predicate { $0.key == key })).first,
           let cat = RewardCategory(rawValue: learned.categoryRaw) {
            return cat
        }
        return merchant.category
    }

    func recommendations(for merchant: Merchant, now: Date = .now) -> [Recommendation] {
        Recommender.rank(cards: walletContexts(now: now),
                         purchase: PurchaseContext(category: category(for: merchant), merchantName: merchant.name, date: now))
    }

    func recommendations(category: RewardCategory, merchantName: String?, now: Date = .now) -> [Recommendation] {
        Recommender.rank(cards: walletContexts(now: now),
                         purchase: PurchaseContext(category: category, merchantName: merchantName, date: now))
    }

    /// The best card in the whole database for this place, if it earns more than the user's best card.
    /// Compares earning rate only: credits on cards you don't have aren't counted.
    func betterCardNotOwned(for merchant: Merchant, now: Date = .now) -> Recommendation? {
        let owned = walletContexts(now: now)
        let ownedIDs = Set(owned.map(\.product.id))
        let purchase = PurchaseContext(category: category(for: merchant), merchantName: merchant.name, date: now)
        let yourBest = owned.map { Recommender.evaluate($0, purchase: purchase).centsPerDollar }.max() ?? 0
        let candidates = benefits.feed.cards.filter { !ownedIDs.contains($0.id) }.map {
            WalletCardContext(userCardID: UUID(), product: $0, nickname: nil, last4: nil,
                              activatedRotationIDs: Set(($0.rotating ?? []).map(\.id)), rotatingSpend: [:], creditUsed: [:])
        }
        guard let top = candidates.map({ Recommender.evaluate($0, purchase: purchase) })
            .max(by: { $0.centsPerDollar < $1.centsPerDollar }) else { return nil }
        // Only worth mentioning if it's clearly better (at least 0.5¢ more per dollar).
        return top.centsPerDollar >= yourBest + 0.5 ? top : nil
    }

    // MARK: Arrivals

    /// Called by a geofence (or the "simulate arrival" button).
    func handleArrival(_ merchant: Merchant) {
        lastArrival = merchant
        guard let best = recommendations(for: merchant).first else { return }
        NotificationService.postSuggestion(merchant: merchant, recommendation: best,
                                           betterCard: betterCardNotOwned(for: merchant))
        if UIApplication.shared.applicationState == .active {
            Task { await liveActivities.show(merchant: merchant, recommendation: best) }
        }
    }

    func presentHandoff(for merchant: Merchant?) {
        let recs = merchant.map { recommendations(for: $0) } ?? []
        sheet = .pay(HandoffRequest(merchant: merchant, recommendations: recs,
                                    betterCard: merchant.flatMap { betterCardNotOwned(for: $0) }))
        if let merchant, let best = recs.first {
            Task { await liveActivities.show(merchant: merchant, recommendation: best) }
        }
    }

    // MARK: Restaurants near you

    func restaurantPicks(around loc: CLLocation? = nil) -> [RestaurantPick] {
        guard let loc = loc ?? location.lastLocation else { return [] }
        return NearbyRestaurants.picks(from: location.nearby, around: loc,
                                       category: { self.category(for: $0) },
                                       best: { self.recommendations(for: $0).first })
    }

    /// After every nearby search: if there are restaurants within walking distance, alert with the card for each.
    func handleNearby(_ found: [Merchant], around loc: CLLocation) {
        let picks = restaurantPicks(around: loc)
        guard !picks.isEmpty, NearbyRestaurants.shouldAlert(at: loc) else { return }
        NearbyRestaurants.recordAlert(at: loc)
        NotificationService.postNearbyRestaurants(picks)
    }

    func showRestaurants() {
        sheet = .restaurants(restaurantPicks())
    }

    // MARK: Opening from alerts

    func openFromNotification(merchantID: String?, kind: String? = nil) {
        if kind == "restaurants" { showRestaurants(); return }
        let merchant = merchantID.flatMap(location.merchant(id:))
        lastArrival = merchant ?? lastArrival
        presentHandoff(for: merchant)
    }

    /// "Open Wallet" on an alert: show the best card in the Dynamic Island, then jump straight to Apple Wallet.
    /// If Wallet can't be opened, fall back to the Pay screen with the steps.
    func openWalletFromNotification(merchantID: String?) async {
        guard let merchant = merchantID.flatMap(location.merchant(id:)) else {
            openFromNotification(merchantID: merchantID); return
        }
        try? await Task.sleep(for: .milliseconds(400)) // let the app finish coming to the front
        await openWallet(for: merchant)
    }

    /// Shows the merchant's best card in the Dynamic Island, then switches to Apple Wallet.
    func openWallet(for merchant: Merchant) async {
        guard let best = recommendations(for: merchant).first else { presentHandoff(for: merchant); return }
        lastArrival = merchant
        await liveActivities.show(merchant: merchant, recommendation: best)
        if await WalletLauncher.open() { sheet = nil } else { presentHandoff(for: merchant) }
    }

    func handle(url: URL) {
        if url.scheme == "cardsense", url.host == "restaurants" { showRestaurants(); return }
        if let id = HandoffLink.merchantID(from: url) { openFromNotification(merchantID: id) }
    }

    // MARK: Transactions

    func syncPlaidTransactions() async {
        do {
            let txns = try await PlaidClient().transactions()
            let r = TransactionIngest.ingest(txns, isDemo: false, context: context, feed: benefits.feed)
            syncMessage = "Added \(r.added) transactions, applied \(r.creditsApplied) credits automatically."
            await rescheduleCreditReminders()
        } catch {
            syncMessage = error.localizedDescription
        }
    }

    func loadDemoTransactions() {
        let cards = (try? context.fetch(FetchDescriptor<UserCard>())) ?? []
        let txns = TransactionIngest.demoTransactions(for: cards, feed: benefits.feed)
        let r = TransactionIngest.ingest(txns, isDemo: true, context: context, feed: benefits.feed)
        syncMessage = "Demo data: added \(r.added) sample transactions, applied \(r.creditsApplied) credits."
        Task { await rescheduleCreditReminders() }
    }

    // MARK: Benefits refresh

    func refreshBenefits() async {
        switch await benefits.refreshFromRemote() {
        case .success(let changes):
            for c in changes { context.insert(BenefitChange(cardID: c.cardID, summary: c.summary)) }
            try? context.save()
            await rescheduleCreditReminders()
        case .failure:
            break // silent: the current database stays in use; error kept in benefits.lastError for debugging
        }
        scheduleBackgroundRefresh()
    }

    func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: BenefitsStore.refreshTaskID)
        request.earliestBeginDate = Date().addingTimeInterval(6 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
