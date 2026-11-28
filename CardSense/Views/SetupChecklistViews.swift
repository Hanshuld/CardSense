import PassKit
import SwiftData
import SwiftUI

/// "Set up this card" on the card screen: each step can be opened and checked off.
struct SetupChecklistSection: View {
    @Bindable var card: UserCard
    let product: CardProduct
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var app
    @Query private var completions: [SetupCompletion]

    var body: some View {
        let steps = SetupChecklist.steps(for: product)
        let done = steps.filter { isDone($0) }.count
        Section {
            ForEach(steps) { step in
                let finished = isDone(step)
                HStack(alignment: .top, spacing: 12) {
                    Button { toggle(step) } label: {
                        Image(systemName: finished ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(finished ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(finished ? "Done: \(step.title). Tap to undo" : "Mark done: \(step.title)")

                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.title)
                            .strikethrough(finished, color: .secondary)
                            .foregroundStyle(finished ? .secondary : .primary)
                        if !finished {
                            Text(step.detail).font(.caption).foregroundStyle(.secondary)
                            if let action = step.actionTitle {
                                Button(action) { open(step) }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
        } header: {
            HStack {
                Text("Set up this card")
                Spacer()
                Text("\(done) of \(steps.count) done").foregroundStyle(done == steps.count ? .green : .secondary)
            }
        } footer: {
            Text(done == steps.count
                 ? "All set. Every benefit on this card is turned on."
                 : "Some benefits only work after you turn them on. Tap the circle once you've done a step.")
        }
    }

    private func isDone(_ step: SetupStep) -> Bool {
        SetupChecklist.isDone(step, cardID: card.id, activatedRotationIDs: card.activatedRotationIDs, completed: completions)
    }

    private func toggle(_ step: SetupStep) {
        if case .activate(let rotationID) = step.kind {
            // Same switch as "I've activated it" on the bonus, so the recommender knows the bonus is on.
            if card.activatedRotationIDs.contains(rotationID) { card.activatedRotationIDs.removeAll { $0 == rotationID } }
            else { card.activatedRotationIDs.append(rotationID) }
        } else if let existing = completions.first(where: { $0.userCardID == card.id && $0.stepID == step.id }) {
            context.delete(existing)
        } else {
            context.insert(SetupCompletion(userCardID: card.id, stepID: step.id))
        }
        try? context.save()
        Task { await app.rescheduleCreditReminders() }
    }

    private func open(_ step: SetupStep) {
        if case .wallet = step.kind {
            PKPassLibrary().openPaymentSetup()
        } else if let url = step.url {
            openURL(url)
        }
    }
}
