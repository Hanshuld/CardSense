import CoreLocation
import Foundation
import UIKit

/// One restaurant near the user and the card that earns the most there.
struct RestaurantPick: Identifiable {
    let merchant: Merchant
    let distance: CLLocationDistance
    let best: Recommendation
    var id: String { merchant.id }
}

enum NearbyRestaurants {
    static let maxDistance: CLLocationDistance = 500
    static let maxPicks = 5

    /// Restaurants within walking distance, closest first, each with its best card.
    /// Places where none of the user's cards has a recommendation are left out.
    static func picks(from merchants: [Merchant], around location: CLLocation,
                      category: (Merchant) -> RewardCategory,
                      best: (Merchant) -> Recommendation?) -> [RestaurantPick] {
        merchants
            .filter { category($0) == .dining }
            .map { ($0, CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: location)) }
            .filter { $0.1 <= maxDistance }
            .sorted { $0.1 < $1.1 }
            .compactMap { m, d in best(m).map { RestaurantPick(merchant: m, distance: d, best: $0) } }
            .prefix(maxPicks)
            .map { $0 }
    }

    /// Alert at most once an hour, unless the user has moved to a new area (over 800 m from the last alert).
    static func shouldAlert(at location: CLLocation, now: Date = .now, defaults: UserDefaults = .standard) -> Bool {
        guard let last = defaults.object(forKey: "restaurantsAlert.date") as? Date else { return true }
        let lat = defaults.double(forKey: "restaurantsAlert.lat"), lon = defaults.double(forKey: "restaurantsAlert.lon")
        let moved = CLLocation(latitude: lat, longitude: lon).distance(from: location)
        return now.timeIntervalSince(last) >= 3600 || moved > 800
    }

    static func recordAlert(at location: CLLocation, now: Date = .now, defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: "restaurantsAlert.date")
        defaults.set(location.coordinate.latitude, forKey: "restaurantsAlert.lat")
        defaults.set(location.coordinate.longitude, forKey: "restaurantsAlert.lon")
    }
}

/// Opens Apple Wallet. iOS has no public way for an app to open Wallet on a specific card
/// (only a card's own issuer app can), so the Live Activity shows which card to swipe to while Wallet is open.
enum WalletLauncher {
    /// "shoebox://" is Wallet's URL scheme. Apple doesn't document it, so it can stop working.
    static let url = URL(string: "shoebox://")!

    @MainActor static func open() async -> Bool {
        guard UIApplication.shared.canOpenURL(url) else { return false }
        return await UIApplication.shared.open(url)
    }
}
