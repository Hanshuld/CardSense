import SwiftUI
import SwiftData

/// Three ways in, all without storing a card number: connect the bank (Plaid), scan the card name, or pick from the list.
struct AddCardView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path: [AddStep] = []

    enum AddStep: Hashable {
        case scan, plaid, list(prefill: Prefill)
        case confirm(CardProduct, Prefill)
    }

    struct Prefill: Hashable {
        var last4: String?
        var plaidAccountID: String?
        var source: String
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(value: AddStep.plaid) {
                        Label { VStack(alignment: .leading) { Text("Connect your bank"); Text("Finds your cards automatically (Plaid)").font(.caption).foregroundStyle(.secondary) } }
                        icon: { Image(systemName: "building.columns.fill") }
                    }
                    NavigationLink(value: AddStep.scan) {
                        Label { VStack(alignment: .leading) { Text("Scan your card"); Text("Reads the card name only").font(.caption).foregroundStyle(.secondary) } }
                        icon: { Image(systemName: "camera.viewfinder") }
                    }
                    NavigationLink(value: AddStep.list(prefill: Prefill(source: "manual"))) {
                        Label("Choose from the list", systemImage: "list.bullet")
                    }
                } footer: {
                    Text("CardSense never asks for or stores your full card number or security code.")
                }
            }
            .navigationTitle("Add a card")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: AddStep.self) { step in
                switch step {
                case .scan:
                    CardScanView { path.append(.confirm($0, Prefill(source: "scan"))) }
                case .plaid:
                    PlaidConnectView { product, prefill in
                        if let product { path.append(.confirm(product, prefill)) } else { path.append(.list(prefill: prefill)) }
                    }
                case .list(let prefill):
                    ProductPickerView { path.append(.confirm($0, prefill)) }
                case .confirm(let product, let prefill):
                    ConfirmCardView(product: product, prefill: prefill) { dismiss() }
                }
            }
        }
    }
}

struct ProductPickerView: View {
    var onPick: (CardProduct) -> Void
    @Environment(AppModel.self) private var app
    @State private var search = ""

    var body: some View {
        let items = app.benefits.products.filter {
            search.isEmpty || $0.displayName.localizedCaseInsensitiveContains(search)
        }
        let issuers = Dictionary(grouping: items, by: \.issuer).sorted { $0.key < $1.key }
        List {
            ForEach(issuers, id: \.key) { issuer, cards in
                Section(issuer) {
                    ForEach(cards) { p in
                        Button { onPick(p) } label: {
                            HStack { MiniCardView(hex: p.colorHex); Text(p.name).foregroundStyle(.primary) }
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search cards")
        .navigationTitle("Choose your card")
    }
}

struct ConfirmCardView: View {
    let product: CardProduct
    let prefill: AddCardView.Prefill
    var onDone: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @State private var nickname = ""
    @State private var last4 = ""

    var body: some View {
        Form {
            Section {
                CardArtView(product: product, nickname: nickname, last4: last4.isEmpty ? nil : last4)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section("Optional") {
                TextField("Nickname", text: $nickname)
                TextField("Last 4 digits", text: $last4)
                    .keyboardType(.numberPad)
                    .onChange(of: last4) { _, v in last4 = String(v.filter(\.isNumber).prefix(4)) }
            }
            Section("Benefits") {
                ForEach(product.earnRates, id: \.self) { r in
                    Label("\(Recommender.fmt(r.multiplier))x \(r.category.label)", systemImage: r.category.symbol)
                }
                ForEach(product.credits ?? []) { c in
                    Label("\(Recommender.money(c.amount)) \(c.description) · \(c.resetPeriod.label)", systemImage: "gift.fill")
                }
            }
            Button("Add to CardSense") {
                let card = UserCard(productID: product.id, nickname: nickname.isEmpty ? nil : nickname,
                                    last4: last4.count == 4 ? last4 : nil, source: prefill.source, plaidAccountID: prefill.plaidAccountID)
                context.insert(card)
                try? context.save()
                Task { await app.rescheduleCreditReminders() }
                onDone()
            }
            .frame(maxWidth: .infinity)
            .bold()
        }
        .navigationTitle(product.name)
        .onAppear { if last4.isEmpty, let p = prefill.last4 { last4 = p } }
    }
}

struct PlaidConnectView: View {
    /// Called with the recognized product, or nil when the account wasn't recognized (falls back to the list).
    var onChoose: (CardProduct?, AddCardView.Prefill) -> Void
    @Environment(AppModel.self) private var app
    @State private var accounts: [PlaidAccount] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button {
                    Task { await connect() }
                } label: {
                    HStack { Text(accounts.isEmpty ? "Connect Plaid sandbox bank" : "Reload accounts"); if loading { Spacer(); ProgressView() } }
                }
                .disabled(loading)
            } footer: {
                Text("Uses Plaid's sandbox (test data). Plaid sends the card's name and last 4 digits, never the full number.")
            }

            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }

            if !accounts.isEmpty {
                Section("Credit cards found") {
                    ForEach(accounts) { acct in
                        let match = CardMatcher.match(text: acct.bestName, catalog: app.benefits.products).first
                        let prefill = AddCardView.Prefill(last4: acct.mask, plaidAccountID: acct.accountID, source: "plaid")
                        Button { onChoose(match?.product, prefill) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(acct.bestName).foregroundStyle(.primary)
                                if let match {
                                    Text("Recognized as \(match.product.displayName)").font(.caption).foregroundStyle(.green)
                                } else {
                                    Text("Not recognized. Tap to choose the card yourself.").font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Connect bank")
    }

    private func connect() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let client = PlaidClient()
            try await client.connectSandbox()
            accounts = try await client.accounts().filter { $0.type == "credit" }
            if accounts.isEmpty { error = "No credit card accounts were found at this bank." }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
