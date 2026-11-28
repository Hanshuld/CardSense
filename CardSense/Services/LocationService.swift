import CoreLocation
import MapKit
import Observation

struct Merchant: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let category: RewardCategory
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// Finds nearby merchants and geofences the closest 20 (iOS allows an app at most 20 monitored regions).
/// The set is rotated every time the user moves a meaningful distance.
@MainActor @Observable final class LocationService: NSObject, CLLocationManagerDelegate {
    static let maxGeofences = 20
    static let radiusKey = "alertRadiusMeters"
    private static let indexKey = "merchantIndex"

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var monitor: CLMonitor?
    @ObservationIgnored private var lastSearchLocation: CLLocation?
    @ObservationIgnored var onEnter: ((Merchant) -> Void)?
    /// Called after each successful nearby search (on launch, and in the background when the user moves ~500 m with Always access).
    @ObservationIgnored var onNearbyFound: (([Merchant], CLLocation) -> Void)?

    var authorization: CLAuthorizationStatus = .notDetermined
    var lastLocation: CLLocation?
    var nearby: [Merchant] = []
    var searchError: String?

    /// A place the user typed in to look around without being there. Browsing never changes geofences or sends alerts.
    struct BrowseArea: Equatable {
        let name: String
        let location: CLLocation
    }
    var browseArea: BrowseArea?
    var browseResults: [Merchant] = []
    var isBrowsing: Bool { browseArea != nil }
    /// What the Nearby tab shows: the typed-in area if there is one, otherwise where the user is.
    var displayedPlaces: [Merchant] { isBrowsing ? browseResults : nearby }
    /// The point distances are measured from on the Nearby tab.
    var displayedCenter: CLLocation? { browseArea?.location ?? lastLocation }
    private(set) var merchantIndex: [String: Merchant] = [:]

    var radius: Double {
        let r = UserDefaults.standard.double(forKey: Self.radiusKey)
        return r > 0 ? r : 100
    }

    override init() {
        super.init()
        manager.delegate = self
        authorization = manager.authorizationStatus
        if let data = UserDefaults.standard.data(forKey: Self.indexKey),
           let index = try? JSONDecoder().decode([String: Merchant].self, from: data) {
            merchantIndex = index
            nearby = Array(index.values)
        }
    }

    // MARK: Permissions

    func requestWhenInUse() { manager.requestWhenInUseAuthorization() }
    func requestAlways() { manager.requestAlwaysAuthorization() }

    var isAuthorized: Bool { authorization == .authorizedAlways || authorization == .authorizedWhenInUse }

    /// Call at launch: re-attaching the monitor by name is what lets iOS deliver geofence events after a relaunch.
    func resume() async {
        _ = await ensureMonitor()
        if isAuthorized { start() }
    }

    func start() {
        guard isAuthorized else { return }
        if authorization == .authorizedAlways {
            manager.allowsBackgroundLocationUpdates = true
            manager.startMonitoringSignificantLocationChanges()
            // Visits tell us when the user has actually stopped somewhere (they're inside, not walking past).
            manager.startMonitoringVisits()
        }
        manager.requestLocation()
    }

    // MARK: Delegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            self.start()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in await self.didMove(to: loc) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        // Only arrivals: a visit with a real departure date means the user has left.
        guard visit.departureDate == .distantFuture else { return }
        let loc = CLLocation(coordinate: visit.coordinate, altitude: 0,
                             horizontalAccuracy: visit.horizontalAccuracy, verticalAccuracy: -1, timestamp: visit.arrivalDate)
        Task { @MainActor in await self.didArriveInside(at: loc) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // "Location unknown" is temporary; Core Location keeps trying, so it isn't worth showing.
        if let clError = error as? CLError, clError.code == .locationUnknown { return }
        let message = (error as? CLError)?.code == .denied
            ? "Location access is off. Turn it on in Settings, or use the sample location."
            : "Couldn't get your location right now. Pull down to try again."
        Task { @MainActor in self.searchError = message }
    }

    // MARK: Search + geofences

    static let insideDistance: CLLocationDistance = 40

    /// The closest known place within `maxDistance`, if any.
    func closestMerchant(to location: CLLocation, within maxDistance: CLLocationDistance) -> Merchant? {
        let all = Set(nearby).union(merchantIndex.values)
        return all
            .map { ($0, CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: location)) }
            .filter { $0.1 <= maxDistance }
            .min { $0.1 < $1.1 }?.0
    }

    /// The user has stopped at this spot. Find the place they're in (searching again if needed) and alert.
    func didArriveInside(at location: CLLocation) async {
        let reach = max(Self.insideDistance, min(location.horizontalAccuracy, 75))
        if closestMerchant(to: location, within: reach) == nil {
            await didMove(to: location, force: true)
        }
        if let merchant = closestMerchant(to: location, within: reach) { onEnter?(merchant) }
    }

    func didMove(to location: CLLocation, force: Bool = false) async {
        lastLocation = location
        defer {
            // With the app open, being within a few metres of a place counts as being inside it.
            if location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 30,
               let merchant = closestMerchant(to: location, within: Self.insideDistance) {
                onEnter?(merchant)
            }
        }
        if !force, let last = lastSearchLocation, last.distance(from: location) < 300 { return }
        lastSearchLocation = location
        do {
            let found = try await searchMerchants(around: location)
            searchError = nil
            nearby = found
            await updateGeofences(Array(found.prefix(Self.maxGeofences)))
            onNearbyFound?(found, location)
        } catch {
            searchError = "Couldn't search nearby places: \(error.localizedDescription)"
        }
    }

    func searchMerchants(around location: CLLocation) async throws -> [Merchant] {
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: 1500)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: CategoryMapping.searchedCategories)
        let items = try await MKLocalSearch(request: request).start().mapItems
        var seen = Set<String>()
        return items.compactMap { item -> Merchant? in
            guard let name = item.name, let category = CategoryMapping.category(for: item.pointOfInterestCategory) else { return nil }
            let c = item.placemark.coordinate
            let id = "\(name)@\(String(format: "%.4f,%.4f", c.latitude, c.longitude))"
            guard seen.insert(id).inserted else { return nil }
            return Merchant(id: id, name: name, category: category, latitude: c.latitude, longitude: c.longitude)
        }
        .sorted {
            CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: location) <
            CLLocation(latitude: $1.latitude, longitude: $1.longitude).distance(from: location)
        }
    }

    private func ensureMonitor() async -> CLMonitor {
        if let monitor { return monitor }
        let m = await CLMonitor("CardSenseMerchants")
        monitor = m
        Task { [weak self] in
            do {
                for try await event in await m.events where event.state == .satisfied {
                    self?.entered(event.identifier)
                }
            } catch {}
        }
        return m
    }

    private func updateGeofences(_ merchants: [Merchant]) async {
        let m = await ensureMonitor()
        var wanted: [String: Merchant] = [:]
        for merchant in merchants { wanted[merchant.id] = merchant }

        let existing = await m.identifiers
        for id in existing where wanted[id] == nil { await m.remove(id) }
        for (id, merchant) in wanted where !existing.contains(id) {
            let condition = CLMonitor.CircularGeographicCondition(center: merchant.coordinate, radius: radius)
            await m.add(condition, identifier: id, assuming: .unsatisfied)
        }
        merchantIndex = wanted
        if let data = try? JSONEncoder().encode(wanted) { UserDefaults.standard.set(data, forKey: Self.indexKey) }
    }

    private func entered(_ identifier: String) {
        guard let merchant = merchantIndex[identifier] else { return }
        onEnter?(merchant)
    }

    func merchant(id: String) -> Merchant? {
        merchantIndex[id] ?? nearby.first { $0.id == id } ?? browseResults.first { $0.id == id }
    }

    // MARK: Browse somewhere else

    /// Looks up a typed place (address, city, neighborhood or landmark), then finds the places around it.
    func browse(query: String) async {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.address, .pointOfInterest]
        await browse(request: request)
    }

    /// Same, for a suggestion picked from the autocomplete list.
    func browse(completion: MKLocalSearchCompletion) async {
        await browse(request: MKLocalSearch.Request(completion: completion))
    }

    private func browse(request: MKLocalSearch.Request) async {
        do {
            guard let item = try await MKLocalSearch(request: request).start().mapItems.first else {
                searchError = "Couldn't find that place. Try a city, neighborhood or full address."
                return
            }
            let c = item.placemark.coordinate
            let center = CLLocation(latitude: c.latitude, longitude: c.longitude)
            let name = item.name ?? item.placemark.locality ?? "Searched area"
            let found = try await searchMerchants(around: center)
            searchError = nil
            browseArea = BrowseArea(name: name, location: center)
            browseResults = found
        } catch {
            searchError = "Couldn't search that area: \(error.localizedDescription)"
        }
    }

    func stopBrowsing() {
        browseArea = nil
        browseResults = []
    }
}
