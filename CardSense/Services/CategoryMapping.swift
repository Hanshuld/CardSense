import Foundation
import MapKit

enum CategoryMapping {
    /// Apple Maps' place type → reward category. This is only a guess: card networks classify merchants their own way,
    /// so a category learned from a real transaction always wins over this.
    static func category(for poi: MKPointOfInterestCategory?) -> RewardCategory? {
        guard let poi else { return nil }
        switch poi {
        case .restaurant, .cafe, .bakery, .brewery, .winery, .nightlife: return .dining
        case .foodMarket: return .groceries
        case .gasStation, .evCharger: return .gas
        case .pharmacy: return .drugstore
        case .airport, .hotel, .carRental: return .travel
        case .publicTransport: return .transit
        case .movieTheater, .stadium, .amusementPark, .theater, .museum: return .entertainment
        case .store: return .other
        default: return nil
        }
    }

    static let searchedCategories: [MKPointOfInterestCategory] = [
        .restaurant, .cafe, .bakery, .foodMarket, .gasStation, .evCharger, .pharmacy,
        .hotel, .airport, .publicTransport, .movieTheater, .store,
    ]

    /// Plaid's personal_finance_category → reward category.
    static func category(plaidPrimary: String?, detailed: String?) -> RewardCategory? {
        let d = detailed ?? ""
        switch d {
        case "FOOD_AND_DRINK_GROCERIES": return .groceries
        case "TRANSPORTATION_GAS": return .gas
        case "TRANSPORTATION_TAXIS_AND_RIDE_SHARES": return .rideshare
        case "TRANSPORTATION_PUBLIC_TRANSIT": return .transit
        case "ENTERTAINMENT_TV_AND_MOVIES": return .streaming
        case "RENT_AND_UTILITIES_TELEPHONE": return .phone
        case "MEDICAL_PHARMACIES_AND_SUPPLEMENTS": return .drugstore
        default: break
        }
        switch plaidPrimary ?? "" {
        case "FOOD_AND_DRINK": return .dining
        case "TRAVEL": return .travel
        case "ENTERTAINMENT": return .entertainment
        case "TRANSPORTATION": return .transit
        case "GENERAL_MERCHANDISE", "GENERAL_SERVICES", "HOME_IMPROVEMENT", "PERSONAL_CARE": return .other
        default: return nil
        }
    }
}
