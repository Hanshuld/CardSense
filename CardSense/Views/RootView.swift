import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.selectedTab) {
            WalletHomeView().tabItem { Label("Wallet", systemImage: "creditcard.fill") }.tag(AppModel.Tab.wallet)
            NearbyView().tabItem { Label("Nearby", systemImage: "map.fill") }.tag(AppModel.Tab.nearby)
            AssistantView().tabItem { Label("Ask", systemImage: "bubble.left.and.text.bubble.right.fill") }.tag(AppModel.Tab.ask)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(AppModel.Tab.settings)
        }
        .sheet(item: $app.sheet) { sheet in
            switch sheet {
            case .pay(let request): HandoffView(request: request)
            case .restaurants(let picks): NearbyRestaurantsView(picks: picks)
            }
        }
    }
}

struct WalletHomeView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \UserCard.addedAt) private var cards: [UserCard]
    @Query private var usages: [CreditUsage]
    @State private var showingAdd = false

    var body: some View {
        let _ = usages.count // refresh the "best right now" banner when credits are used
        @Bindable var app = app
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if !cards.isEmpty { RewardsSummaryCard() }

                    if let merchant = app.lastArrival, let best = app.recommendations(for: merchant).first {
                        Button { app.presentHandoff(for: merchant) } label: {
                            HStack {
                                Image(systemName: merchant.category.symbol).font(.title2)
                                VStack(alignment: .leading) {
                                    Text("At \(merchant.name)").font(.caption).foregroundStyle(.secondary)
                                    Text("Use \(best.card.displayName)").font(.headline)
                                    Text(best.shortReason).font(.caption)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .padding()
                            .background(.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }

                    if cards.isEmpty {
                        ContentUnavailableView {
                            Label("No cards yet", systemImage: "creditcard")
                        } description: {
                            Text("Add your cards and CardSense will tell you which one to use wherever you are.")
                        } actions: {
                            Button("Add a card") { showingAdd = true }.buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 60)
                    }

                    ForEach(cards) { card in
                        if let product = app.benefits.product(card.productID) {
                            NavigationLink {
                                CardDetailView(card: card, product: product)
                            } label: {
                                CardArtView(product: product, nickname: card.nickname, last4: card.last4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("CardSense")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add card")
                }
            }
            .sheet(isPresented: $showingAdd) { AddCardView() }
            // Opened by tapping a credit reminder.
            .navigationDestination(item: $app.focusedCardID) { id in
                if let card = cards.first(where: { $0.id == id }), let product = app.benefits.product(card.productID) {
                    CardDetailView(card: card, product: product)
                        .onDisappear { app.focusedCreditID = nil }
                } else {
                    ContentUnavailableView("Card not found", systemImage: "creditcard",
                                           description: Text("This card was removed from CardSense."))
                }
            }
        }
    }
}
