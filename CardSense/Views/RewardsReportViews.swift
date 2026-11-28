import SwiftData
import SwiftUI

/// The dollar figure at the top of Wallet: earned vs. missed over the last 30 days.
struct RewardsSummaryCard: View {
    @Environment(AppModel.self) private var app
    @Query private var transactions: [TransactionRecord]
    @Query private var credits: [CreditUsage]
    @Query private var setupDone: [SetupCompletion]

    var body: some View {
        let _ = setupDone.count // recompute when a credit is set up
        let report = RewardsReport.build(transactions: transactions, cards: app.walletContexts(), credits: credits)
        if report.lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("See what your cards earn you", systemImage: "dollarsign.circle").font(.headline)
                Text("CardSense compares each purchase with the best card you have for that store. Connect your bank in Settings, or try it with sample purchases.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Try with sample purchases") { app.loadDemoTransactions() }
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        } else {
            NavigationLink {
                RewardsReportView(report: report)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Last \(report.days) days").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if report.isDemo {
                            Text("SAMPLE DATA").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.orange.opacity(0.2), in: Capsule()).foregroundStyle(.orange)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 24) {
                        figure(report.earned + report.creditsUsed, "earned", .green)
                        figure(report.missed, "missed", report.missed > 0.005 ? .orange : .secondary)
                    }
                    if let tip = report.topTip {
                        Text("Use \(tip.card) for \(tip.category.label.lowercased()) to get \(dollars(tip.missed)) more.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    } else {
                        Text("You used your best card every time.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func figure(_ value: Double, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(dollars(value)).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Every recent purchase next to the card that would have earned more.
struct RewardsReportView: View {
    let report: RewardsReport

    var body: some View {
        List {
            Section {
                LabeledContent("Spent", value: dollars(report.spent))
                LabeledContent("Rewards earned", value: dollars(report.earned))
                if report.creditsUsed > 0.005 { LabeledContent("Credits used", value: dollars(report.creditsUsed)) }
                LabeledContent("Missed by using another card") {
                    Text(dollars(report.missed)).foregroundStyle(report.missed > 0.005 ? .orange : .secondary).bold()
                }
            } footer: {
                Text("“Missed” compares each purchase with the best card you own for that type of store, using CardSense's current card data. Rewards are valued at each card's estimated point value."
                     + (report.isDemo ? " These are sample purchases, not your real spending." : ""))
            }

            if let tip = report.topTip {
                Section("Biggest change you can make") {
                    Label("Use \(tip.card) for \(tip.category.label.lowercased()): \(dollars(tip.missed)) more over \(report.days) days.",
                          systemImage: "lightbulb.fill")
                }
            }

            Section("Purchases") {
                ForEach(report.lines) { line in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: line.category.symbol).foregroundStyle(.secondary).frame(width: 20)
                            Text(line.merchant).bold()
                            Spacer()
                            Text(dollars(line.amount)).monospacedDigit()
                        }
                        Text("Paid with \(line.usedCard): \(dollars(line.earned)) back"
                             + (line.creditApplied > 0.005 ? " + \(dollars(line.creditApplied)) credit" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                        if line.usedBestCard {
                            Label("Best card used", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                        } else {
                            Label("\(line.bestCard) would have earned \(dollars(line.bestEarned)) (+\(dollars(line.missed)))",
                                  systemImage: "arrow.up.circle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("Earned and missed")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func dollars(_ x: Double) -> String { String(format: "$%.2f", x) }
