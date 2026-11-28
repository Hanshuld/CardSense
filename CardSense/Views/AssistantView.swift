import SwiftData
import SwiftUI

struct AssistantView: View {
    @Environment(AppModel.self) private var app
    @Query private var cards: [UserCard]
    @State private var messages: [Message] = []
    @State private var input = ""
    @State private var thinking = false
    @FocusState private var typing: Bool

    struct Message: Identifiable, Equatable {
        let id = UUID()
        let fromUser: Bool
        let text: String
        var cardHex: String? = nil
        var note: String? = nil
    }

    private let suggestions = [
        "I'm at a clothing store buying shoes",
        "Grabbing dinner, about $60",
        "Filling up gas at Costco",
        "Ordering an Uber",
    ]

    var body: some View {
        content
            // Start loading Apple's model as soon as the Ask tab opens, while the user is still typing.
            .task { if #available(iOS 26.0, *) { OnDeviceIntentParser.prewarm() } }
    }

    private var content: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if messages.isEmpty { intro }
                            ForEach(messages) { bubble($0).id($0.id) }
                            if thinking {
                                HStack { ProgressView(); Text("Thinking on your iPhone…").font(.caption).foregroundStyle(.secondary) }
                                    .id("thinking")
                            }
                        }
                        .padding()
                    }
                    .onChange(of: messages) { _, m in withAnimation { proxy.scrollTo(m.last?.id, anchor: .bottom) } }
                    // Dragging the chat or tapping it puts the keyboard away, so the tab bar is reachable again.
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture { typing = false }
                }

                HStack(spacing: 8) {
                    TextField("Where are you paying?", text: $input, axis: .vertical)
                        .lineLimit(1...3)
                        .padding(10)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                        .focused($typing)
                        .onSubmit { send(input) }
                    Button { send(input) } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                        .accessibilityLabel("Send")
                }
                .padding(.horizontal).padding(.vertical, 8)
            }
            .navigationTitle("Ask")
            .toolbar {
                if !messages.isEmpty {
                    ToolbarItem(placement: .primaryAction) { Button("Clear") { messages = [] } }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = false }
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Works offline. Your question never leaves your iPhone.", systemImage: "lock.iphone")
                .font(.footnote).foregroundStyle(.secondary)
            Text("Tell me where you're paying and I'll pick the best card.").font(.headline)
            ForEach(suggestions, id: \.self) { s in
                Button(s) { send(s) }.buttonStyle(.bordered)
            }
        }
    }

    private func bubble(_ m: Message) -> some View {
        HStack(alignment: .bottom) {
            if m.fromUser { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 6) {
                if let hex = m.cardHex { MiniCardView(hex: hex) }
                Text(m.text)
                if let note = m.note { Text(note).font(.caption2).foregroundStyle(m.fromUser ? .white.opacity(0.8) : .secondary) }
            }
            .padding(12)
            .foregroundStyle(m.fromUser ? .white : .primary)
            .background(m.fromUser ? Color.accentColor : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            if !m.fromUser { Spacer(minLength: 40) }
        }
    }

    private var knownMerchants: [String] {
        var all = Set<String>()
        for p in app.benefits.feed.cards {
            (p.credits ?? []).forEach { all.formUnion($0.merchants ?? []) }
            (p.merchantRates ?? []).forEach { all.formUnion($0.merchants) }
            (p.rotating ?? []).forEach { all.formUnion($0.merchants ?? []) }
        }
        return Array(all)
    }

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !thinking else { return }
        input = ""
        typing = false
        messages.append(Message(fromUser: true, text: text))
        thinking = true
        Task {
            let (intent, source, note) = await IntentReader.read(text, knownMerchants: knownMerchants)
            let ranked = intent.understood
                ? app.recommendations(category: intent.category ?? .other, merchantName: intent.merchant) : []
            let answer = AnswerBuilder.build(intent: intent, ranked: ranked)
            let what = intent.understood
                ? "Read as: \((intent.category ?? .other).label.lowercased())\(intent.merchant.map { " at \($0)" } ?? "") · \(source.rawValue)"
                : source.rawValue
            messages.append(Message(fromUser: false, text: answer.text,
                                    cardHex: ranked.first.map { $0.card.product.colorHex },
                                    note: [what, note].compactMap { $0 }.joined(separator: "\n")))
            thinking = false
        }
    }
}
