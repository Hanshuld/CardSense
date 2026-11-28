import SwiftData
import SwiftUI

struct CardDetailView: View {
    @Bindable var card: UserCard
    let product: CardProduct
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app

    private func saveAndReschedule() {
        try? context.save()
        Task { await app.rescheduleCreditReminders() }
    }
    @Query private var usages: [CreditUsage]

    var body: some View {
        List {
            Section {
                CardArtView(product: product, nickname: card.nickname, last4: card.last4)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }

            SetupChecklistSection(card: card, product: product)

            Section("Earn rates") {
                ForEach(product.earnRates, id: \.self) { r in
                    rateRow("\(Recommender.fmt(r.multiplier))x", r.category.label, r.note, r.category.symbol)
                }
                ForEach(product.merchantRates ?? [], id: \.self) { r in
                    rateRow("\(Recommender.fmt(r.multiplier))x", r.merchants.prefix(4).joined(separator: ", ") + (r.merchants.count > 4 ? "…" : ""), r.note, "storefront.fill")
                }
            }

            if let credits = product.credits, !credits.isEmpty {
                Section("Credits") {
                    ForEach(credits) { creditRow($0) }
                }
            }

            if let rotating = product.rotating, !rotating.isEmpty {
                Section("Rotating bonuses") {
                    ForEach(rotating) { b in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(Recommender.fmt(b.multiplier))x on \(b.categories.map(\.label).joined(separator: ", "))").bold()
                                if b.verified == false {
                                    Text("UNVERIFIED").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(.orange.opacity(0.2), in: Capsule()).foregroundStyle(.orange)
                                }
                            }
                            Text("\(b.start) to \(b.end)\(b.capAmount.map { " · up to \(Recommender.money($0))" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                            if let note = b.note { Text(note).font(.caption).foregroundStyle(.orange) }
                            if b.activationRequired {
                                Toggle("I've activated it", isOn: Binding(
                                    get: { card.activatedRotationIDs.contains(b.id) },
                                    set: { on in
                                        if on { card.activatedRotationIDs.append(b.id) } else { card.activatedRotationIDs.removeAll { $0 == b.id } }
                                        try? context.save()
                                    }))
                            }
                        }
                    }
                }
            }

            Section {
                Link("Issuer's benefits page", destination: URL(string: product.sourceURL)!)
                if let v = product.lastVerified {
                    Text("Last checked against the issuer: \(v)").font(.caption)
                } else {
                    Label("Not yet verified against the issuer's site. Check before relying on it.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: { Text("Source") }

            Section {
                TextField("Nickname", text: Binding(get: { card.nickname ?? "" }, set: { card.nickname = $0.isEmpty ? nil : $0 }))
                Button("Remove card", role: .destructive) {
                    context.delete(card)
                    saveAndReschedule()
                    dismiss()
                }
            }
        }
        .navigationTitle(product.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rateRow(_ big: String, _ title: String, _ note: String?, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Text(big).font(.title3.bold().monospacedDigit()).frame(width: 44, alignment: .leading)
            VStack(alignment: .leading) {
                Label(title, systemImage: symbol)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func creditRow(_ credit: Credit) -> some View {
        let start = PeriodMath.currentPeriodStart(credit.resetPeriod, now: .now)
        let mine = usages.filter { $0.userCardID == card.id && $0.creditID == credit.id && $0.periodStart == start }
        let used = min(credit.amount, mine.reduce(0) { $0 + $1.amount })
        let reset = PeriodMath.nextReset(credit.resetPeriod, now: .now)
        let auto = mine.contains { $0.sourceTransactionID != nil }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(Recommender.money(credit.amount)) \(credit.description)").bold()
                Spacer()
                Text(credit.resetPeriod.label).font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: used, total: credit.amount)
                .tint(used >= credit.amount ? .gray : .green)
            HStack {
                Text("\(Recommender.money(credit.amount - used)) left").font(.caption)
                if auto { Text("· tracked from transactions").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if let reset { Text("Resets \(reset.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary) }
            }
            if let merchants = credit.merchants {
                Text("At: " + merchants.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Button("Mark used") {
                    let remaining = credit.amount - used
                    guard remaining > 0 else { return }
                    context.insert(CreditUsage(userCardID: card.id, creditID: credit.id, periodStart: start, amount: remaining))
                    saveAndReschedule()
                }
                .disabled(used >= credit.amount)
                Spacer()
                Button("Undo this period", role: .destructive) {
                    mine.forEach(context.delete)
                    saveAndReschedule()
                }
                .disabled(mine.isEmpty)
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(.vertical, 4)
        .listRowBackground(app.focusedCreditID == credit.id ? Color.orange.opacity(0.15) : nil)
    }
}
