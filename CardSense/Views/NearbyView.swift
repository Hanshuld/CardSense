import CoreLocation
import MapKit
import SwiftData
import SwiftUI

struct NearbyView: View {
    @Environment(AppModel.self) private var app
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var query = ""
    @State private var searching = false
    @State private var searchActive = false
    @State private var completer = PlaceCompleter()
    // Observed so recommendations refresh when cards, credits or transactions change.
    @Query private var cards: [UserCard]
    @Query private var usages: [CreditUsage]
    @Query private var transactions: [TransactionRecord]

    var body: some View {
        let _ = (cards.count, usages.count, transactions.count)
        let places = app.location.displayedPlaces
        NavigationStack {
            VStack(spacing: 0) {
                Map(position: $position) {
                    UserAnnotation()
                    if let area = app.location.browseArea {
                        Marker(area.name, systemImage: "mappin", coordinate: area.location.coordinate).tint(.red)
                    }
                    ForEach(places) { m in
                        Annotation(m.name, coordinate: m.coordinate) {
                            let hex = app.recommendations(for: m).first?.card.product.colorHex ?? "#888888"
                            Image(systemName: m.category.symbol)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color(hex: hex)))
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                }
                .frame(height: 280)

                List {
                    if let area = app.location.browseArea {
                        Section {
                            HStack {
                                Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
                                VStack(alignment: .leading) {
                                    Text("Showing places near").font(.caption).foregroundStyle(.secondary)
                                    Text(area.name).font(.headline)
                                }
                                Spacer()
                                Button("Use my location") { backToMyLocation() }
                                    .font(.subheadline).buttonStyle(.bordered)
                            }
                        } footer: {
                            Text("You're looking at another area, so CardSense won't send alerts for these places.")
                        }
                    } else if !app.location.isAuthorized {
                        Section {
                            Button("Turn on location") { app.location.requestWhenInUse() }
                        } footer: {
                            Text("Or search for any city, neighborhood or address above to see the best card at each place there.")
                        }
                    }

                    if let err = app.location.searchError {
                        Section { Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    }

                    Section(app.location.isBrowsing ? "Best card at each place there" : "Best card at each place") {
                        if places.isEmpty {
                            Text(searching ? "Searching…" : "No places found yet.").foregroundStyle(.secondary)
                        }
                        ForEach(places.prefix(40)) { m in
                            let best = app.recommendations(for: m).first
                            Button { app.presentHandoff(for: m) } label: {
                                HStack {
                                    Image(systemName: m.category.symbol).frame(width: 24).foregroundStyle(.secondary)
                                    VStack(alignment: .leading) {
                                        Text(m.name).foregroundStyle(.primary)
                                        if let best {
                                            Text("\(best.card.displayName) · \(best.shortReason)")
                                                .font(.caption).foregroundStyle(.secondary)
                                        } else if let top = app.betterCardNotOwned(for: m) {
                                            Text("Best card: \(top.card.product.displayName) · \(top.shortReason)")
                                                .font(.caption).foregroundStyle(.secondary)
                                        } else {
                                            Text(app.category(for: m).label).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if let d = distance(to: m) {
                                        Text(d).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    if let best { MiniCardView(hex: best.card.product.colorHex) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                if !app.location.isBrowsing {
                                    Button("Arrive") { app.handleArrival(m) }.tint(.green)
                                }
                            }
                        }
                    }
                }
                .refreshable { await refresh() }
            }
            .navigationTitle("Nearby")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .searchable(text: $query, isPresented: $searchActive, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search a city, neighborhood or address")
            .searchSuggestions {
                ForEach(completer.results, id: \.self) { result in
                    Button { Task { await pick(result) } } label: {
                        VStack(alignment: .leading) {
                            Text(result.title).foregroundStyle(.primary)
                            if !result.subtitle.isEmpty {
                                Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .onChange(of: query) { _, new in completer.update(new) }
            .onSubmit(of: .search) {
                let text = query // read now: closing the search box can clear it
                Task { await search(text) }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Search again")
                }
            }
        }
    }

    private func distance(to m: Merchant) -> String? {
        guard let center = app.location.displayedCenter else { return nil }
        let d = CLLocation(latitude: m.latitude, longitude: m.longitude).distance(from: center)
        return Measurement(value: d, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private func search(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        searching = true
        await app.location.browse(query: trimmed)
        searching = false
        searchActive = false
        showBrowseArea()
    }

    private func pick(_ completion: MKLocalSearchCompletion) async {
        query = completion.title
        searching = true
        searchActive = false // closes the keyboard so the results are visible
        await app.location.browse(completion: completion)
        searching = false
        showBrowseArea()
    }

    private func showBrowseArea() {
        guard let area = app.location.browseArea else { return }
        withAnimation {
            position = .region(MKCoordinateRegion(center: area.location.coordinate, latitudinalMeters: 2500, longitudinalMeters: 2500))
        }
    }

    private func backToMyLocation() {
        query = ""
        app.location.stopBrowsing()
        withAnimation { position = .userLocation(fallback: .automatic) }
    }

    private func refresh() async {
        if let area = app.location.browseArea {
            searching = true
            await app.location.browse(query: area.name)
            searching = false
        } else if let loc = app.location.lastLocation {
            await app.location.didMove(to: loc, force: true)
        } else if app.location.isAuthorized {
            app.location.start()
        }
    }
}

/// Address and place suggestions as the user types, from Apple Maps.
@MainActor @Observable final class PlaceCompleter: NSObject, MKLocalSearchCompleterDelegate {
    var results: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(_ text: String) {
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            results = []
            completer.cancel()
        } else {
            completer.queryFragment = text
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let found = Array(completer.results.prefix(6))
        Task { @MainActor in self.results = found }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.results = [] }
    }
}
