import SwiftUI

/// Opened from the "restaurants near you" alert: each nearby restaurant with the card to use there.
struct NearbyRestaurantsView: View {
    let picks: [RestaurantPick]
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(picks) { pick in
                        Button { Task { await app.openWallet(for: pick.merchant) } } label: {
                            HStack(spacing: 12) {
                                MiniCardView(hex: pick.best.card.product.colorHex)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pick.merchant.name).font(.headline).foregroundStyle(.primary)
                                    Text("Use \(pick.best.card.displayName) · \(pick.best.shortReason)")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(distanceText(pick.distance)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Image(systemName: "wallet.pass").foregroundStyle(.tint)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("See details", systemImage: "info.circle") { app.presentHandoff(for: pick.merchant) }
                        }
                    }
                } footer: {
                    Text("Tap a restaurant to open Apple Wallet. The card to use stays in the Dynamic Island so you know which one to swipe to. Touch and hold for details.")
                }
            }
            .overlay {
                if picks.isEmpty {
                    ContentUnavailableView("No restaurants nearby", systemImage: "fork.knife",
                                           description: Text("CardSense will alert you when you're near restaurants."))
                }
            }
            .navigationTitle("Restaurants near you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func distanceText(_ d: Double) -> String {
        Measurement(value: d, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}
