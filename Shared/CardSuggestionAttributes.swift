import ActivityKit
import Foundation
import SwiftUI

/// Shared between the app and the widget extension: what the Dynamic Island shows.
struct CardSuggestionAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var cardName: String
        var last4: String?
        var reason: String
        var colorHex: String
    }

    var merchantID: String
    var merchantName: String
    var categorySymbol: String
}

enum HandoffLink {
    /// Deep link the Live Activity opens: straight to the pay hand-off screen for this merchant.
    static func url(merchantID: String) -> URL {
        var c = URLComponents()
        c.scheme = "cardsense"
        c.host = "handoff"
        c.queryItems = [URLQueryItem(name: "merchant", value: merchantID)]
        return c.url ?? URL(string: "cardsense://handoff")!
    }

    static func merchantID(from url: URL) -> String? {
        guard url.scheme == "cardsense", url.host == "handoff" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "merchant" }?.value
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// True for light card colors (e.g. a white card), so text on it should be dark.
    static func isLight(hex: String) -> Bool {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF), g = Double((v >> 8) & 0xFF), b = Double(v & 0xFF)
        return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.7
    }
}
