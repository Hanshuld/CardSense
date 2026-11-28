import SwiftUI
import VisionKit

/// Live camera text reader. Every digit is removed inside the coordinator, so card numbers,
/// expiry dates and CVVs never reach the rest of the app.
struct CardTextScanner: UIViewControllerRepresentable {
    var onText: (String) -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.text()], qualityLevel: .accurate,
                                           recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning { try? vc.startScanning() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onText: onText) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onText: (String) -> Void
        init(onText: @escaping (String) -> Void) { self.onText = onText }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            report(allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            report(allItems)
        }

        private func report(_ items: [RecognizedItem]) {
            let text = items.compactMap { item -> String? in
                if case .text(let t) = item { return t.transcript }
                return nil
            }.joined(separator: " ")
            onText(CardMatcher.redactNumbers(text))
        }
    }
}

struct CardScanView: View {
    var onPick: (CardProduct) -> Void
    @Environment(AppModel.self) private var app
    @State private var seenText = ""
    @State private var typed = ""

    private var matches: [CardMatcher.Match] {
        CardMatcher.match(text: seenText + " " + typed, catalog: app.benefits.products)
    }

    var body: some View {
        List {
            Section {
                if CardTextScanner.isAvailable {
                    CardTextScanner { seenText = $0 }
                        .frame(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .listRowInsets(EdgeInsets())
                } else {
                    Label("Camera scanning isn't available here (for example, in the Simulator). Type the name printed on the card instead.",
                          systemImage: "camera.badge.ellipsis")
                        .foregroundStyle(.secondary)
                }
                TextField("Or type what's printed on the card", text: $typed)
                    .textInputAutocapitalization(.words)
            } footer: {
                Text("Only the card's name is read. Numbers are removed on your iPhone and never saved.")
            }

            Section("Matches") {
                if matches.isEmpty {
                    Text(seenText.isEmpty && typed.isEmpty ? "Point the camera at the front of your card." : "No card recognized yet. Try the list instead.")
                        .foregroundStyle(.secondary)
                }
                ForEach(matches, id: \.product.id) { m in
                    Button { onPick(m.product) } label: {
                        HStack {
                            MiniCardView(hex: m.product.colorHex)
                            VStack(alignment: .leading) {
                                Text(m.product.name).foregroundStyle(.primary)
                                Text(m.product.issuer).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Int(m.score * 100))% match").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Scan card")
    }
}
