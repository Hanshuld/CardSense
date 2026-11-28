import ActivityKit
import Foundation
import UserNotifications

enum NotificationService {
    static let suggestionCategory = "CARD_SUGGESTION"
    static let restaurantsCategory = "NEARBY_RESTAURANTS"
    static let openWalletAction = "OPEN_WALLET"

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Adds an "Open Wallet" button to CardSense alerts (long-press or swipe down on the alert to see it).
    static func registerCategories() {
        let openWallet = UNNotificationAction(identifier: openWalletAction, title: "Open Wallet",
                                              options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "wallet.pass.fill"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: suggestionCategory, actions: [openWallet], intentIdentifiers: []),
            UNNotificationCategory(identifier: restaurantsCategory, actions: [openWallet], intentIdentifiers: []),
        ])
    }

    /// "Restaurants near you": the closest few, each with the card to use. Tapping opens the list.
    static func postNearbyRestaurants(_ picks: [RestaurantPick]) {
        guard let first = picks.first else { return }
        let content = UNMutableNotificationContent()
        content.title = picks.count == 1 ? "Restaurant near you" : "\(picks.count) restaurants near you"
        content.body = picks.prefix(3).map { "\($0.merchant.name): \($0.best.card.displayName), \($0.best.shortReason)" }
            .joined(separator: "\n")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.threadIdentifier = "nearby-restaurants"
        content.categoryIdentifier = restaurantsCategory
        // "Open Wallet" from this alert uses the closest restaurant's card.
        content.userInfo = ["kind": "restaurants", "merchantID": first.merchant.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "nearby-restaurants", content: content, trigger: nil))
    }

    /// Sends a "use this card" alert, at most once per merchant every 2 hours.
    static func postSuggestion(merchant: Merchant, recommendation rec: Recommendation,
                               betterCard: Recommendation? = nil, now: Date = .now) {
        let key = "lastAlert.\(merchant.id)"
        if let last = UserDefaults.standard.object(forKey: key) as? Date, now.timeIntervalSince(last) < 2 * 3600 { return }
        UserDefaults.standard.set(now, forKey: key)

        let content = UNMutableNotificationContent()
        content.title = "You're at \(merchant.name). Use \(rec.card.displayName)"
        var body = rec.reasons.joined(separator: " · ")
        if let better = betterCard {
            body += "\nTip: \(better.card.product.displayName) would earn \(better.shortReason) here."
        }
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.threadIdentifier = "card-suggestions"
        content.categoryIdentifier = suggestionCategory
        content.userInfo = ["merchantID": merchant.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "arrive-\(merchant.id)", content: content, trigger: nil))
    }
}

/// Shows the recommended card in the Dynamic Island and on the Lock Screen.
/// iOS only lets an app start a Live Activity while it's open (or from a server push), so a background
/// arrival sends a notification first and the Live Activity starts once the user opens it.
@MainActor final class LiveActivityService {
    func show(merchant: Merchant, recommendation rec: Recommendation) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        for activity in Activity<CardSuggestionAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let attributes = CardSuggestionAttributes(merchantID: merchant.id, merchantName: merchant.name, categorySymbol: merchant.category.symbol)
        let state = CardSuggestionAttributes.ContentState(cardName: rec.card.displayName, last4: rec.card.last4,
                                                          reason: rec.shortReason, colorHex: rec.card.product.colorHex)
        _ = try? Activity.request(attributes: attributes,
                                  content: .init(state: state, staleDate: Date().addingTimeInterval(20 * 60)),
                                  pushType: nil)
    }

    func endAll() async {
        for activity in Activity<CardSuggestionAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
