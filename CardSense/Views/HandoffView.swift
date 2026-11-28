import SwiftUI
import UIKit

/// The "pay" screen. iOS doesn't let other apps pay in stores or pick a card inside Apple Wallet,
/// so CardSense shows the best card and hands off to Wallet.
struct HandoffView: View {
    let request: HandoffRequest
    @Environment(\.dismiss) private var dismiss
    @State private var walletUnavailable = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let merchant = request.merchant {
                        Label(merchant.name, systemImage: merchant.category.symbol).font(.headline).foregroundStyle(.secondary)
                    }

                    if let best = request.recommendations.first {
                        CardArtView(product: best.card.product, nickname: best.card.nickname, last4: best.card.last4, badge: "BEST HERE")
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(best.reasons, id: \.self) { Label($0, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                            ForEach(best.hints, id: \.self) { Label($0, systemImage: "lightbulb.fill").foregroundStyle(.orange) }
                        }
                        .font(.subheadline)

                        Button {
                            openWallet()
                        } label: {
                            Label("Pay with Apple Wallet", systemImage: "wallet.pass.fill")
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        GroupBox("How to pay with this card") {
                            VStack(alignment: .leading, spacing: 8) {
                                step(1, "Double-click the side button to open Wallet.")
                                step(2, "Swipe to **\(best.card.displayName)**\(best.card.last4.map { " ending in \($0)" } ?? "").")
                                step(3, "Hold your iPhone near the reader.")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Text("iOS doesn't let apps choose a card inside Apple Wallet, so you pick it there.")
                            .font(.caption).foregroundStyle(.secondary)

                        if let better = request.betterCard {
                            HStack(alignment: .top, spacing: 12) {
                                MiniCardView(hex: better.card.product.colorHex)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Best card for this place").font(.caption).foregroundStyle(.secondary)
                                    Text(better.card.product.displayName).font(.subheadline.bold())
                                    Text("\(better.shortReason) (\(String(format: "%.1f", better.centsPerDollar))¢ per $1 vs \(String(format: "%.1f", best.centsPerDollar))¢ with yours). You don't have this card.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }

                        if request.recommendations.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Your other cards here").font(.headline)
                                ForEach(request.recommendations.dropFirst()) { rec in
                                    HStack {
                                        MiniCardView(hex: rec.card.product.colorHex)
                                        VStack(alignment: .leading) {
                                            Text(rec.card.displayName)
                                            Text(rec.shortReason).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(String(format: "%.1f¢/$", rec.centsPerDollar)).font(.caption.monospacedDigit())
                                    }
                                }
                            }
                        }
                    } else {
                        ContentUnavailableView("No cards yet", systemImage: "creditcard",
                                               description: Text("Add a card so CardSense can recommend one."))
                    }
                }
                .padding()
            }
            .navigationTitle("Pay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Open Wallet yourself", isPresented: $walletUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Double-click the side button to open Apple Wallet.")
            }
        }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top) {
            Text("\(n)").font(.caption.bold()).frame(width: 20, height: 20).background(Circle().fill(.tint.opacity(0.2)))
            Text(text).font(.subheadline)
        }
    }

    /// The steps above are the fallback if Wallet's undocumented URL stops working.
    private func openWallet() {
        Task { if !(await WalletLauncher.open()) { walletUnavailable = true } }
    }
}
