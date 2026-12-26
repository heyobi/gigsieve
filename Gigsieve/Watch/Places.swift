import CoreLocation
import Foundation
import MapKit
import OfferKit

/// Off unless the driver switches it on: asks Apple Maps where an order ends and how far a station is.
/// Apple receives the address and, for the way to a station, the place of the phone. Nothing goes to us or anyone else.
actor Places {
    static let shared = Places()

    /// Two-letter state, so that "Main St" is looked for in the right part of the country.
    private var state: String?
    private var jobs: [Date: Task<Offer.Facts?, Never>] = [:]
    private var found: [String: CLLocationCoordinate2D] = [:]
    private var food: [String: Int] = [:]
    /// Station addresses read on the pages of blocks, by station code.
    private var stations = UserDefaults.standard.dictionary(forKey: "stations") as? [String: String] ?? [:]

    func setState(_ s: String?) { state = s }

    /// The voice and the panel ask for the same offer: one search serves both.
    func facts(_ o: Offer, _ t: Shared.OfferText) async -> Offer.Facts? {
        if let j = jobs[t.at] { return await j.value }
        let j = Task { o.platform == .amazonFlex ? await self.station(o, t) : await self.dropOff(t.lines) }
        jobs = jobs.filter { t.at.timeIntervalSince($0.key) < 120 }
        jobs[t.at] = j
        return await j.value
    }

    /// Whatever is known after `seconds`; a slow network must not hold an answer back.
    nonisolated func facts(_ o: Offer, _ t: Shared.OfferText, within seconds: Double) async -> Offer.Facts? {
        await withCheckedContinuation { (c: CheckedContinuation<Offer.Facts?, Never>) in
            let once = Once(c)
            Task { once.finish(await self.facts(o, t)) }
            Task { try? await Task.sleep(for: .seconds(seconds)); once.finish(nil) }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var c: CheckedContinuation<Offer.Facts?, Never>?
        init(_ c: CheckedContinuation<Offer.Facts?, Never>) { self.c = c }
        func finish(_ f: Offer.Facts?) {
            lock.lock()
            let waiting = c
            c = nil
            lock.unlock()
            waiting?.resume(returning: f)
        }
    }

    // MARK: where an order ends

    private func dropOff(_ lines: [String]) async -> Offer.Facts? {
        guard let address = Areas.dropOff(lines) else { return nil }
        if let n = food[address] { return .init(foodNearby: n) }
        guard let at = await locate(address) else { return nil }
        let r = MKLocalPointsOfInterestRequest(center: at, radius: 1000)
        r.pointOfInterestFilter = MKPointOfInterestFilter(including: [.restaurant, .cafe, .bakery, .foodMarket])
        do {
            let n = try await MKLocalSearch(request: r).start().mapItems.count
            food[address] = n
            return .init(foodNearby: n)
        } catch {
            // An empty area is reported as an error too.
            guard (error as? MKError)?.code == .placemarkNotFound else { return nil }
            food[address] = 0
            return .init(foodNearby: 0)
        }
    }

    private func locate(_ address: String) async -> CLLocationCoordinate2D? {
        if let c = found[address] { return c }
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = state.map { "\(address), \($0)" } ?? address
        r.resultTypes = .address
        let here = await Whereabouts.shared.last
        if let here { r.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000) }
        guard let item = try? await MKLocalSearch(request: r).start().mapItems.first else { return nil }
        let c = item.placemark.coordinate, town = item.placemark.locality?.lowercased()
        // The same street names exist in many towns: better no answer than one about another place.
        let near = here.map { $0.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) < 40_000 }
        guard near != false, town.map({ address.lowercased().contains($0) }) ?? false || (near == true && !address.contains(",")) else { return nil }
        found[address] = c
        return c
    }

    // MARK: the way to a station

    private func station(_ o: Offer, _ t: Shared.OfferText) async -> Offer.Facts? {
        let code = BlockReader.stationCode(o.store)
        if let code, let a = t.station, stations[code] != a {
            stations[code] = a
            UserDefaults.standard.set(stations, forKey: "stations")
        }
        guard let here = await Whereabouts.shared.last, abs(here.timestamp.timeIntervalSinceNow) < 1200 else { return nil }
        let r = MKLocalSearch.Request()
        r.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 100_000, longitudinalMeters: 100_000)
        let known = t.station ?? code.flatMap { stations[$0] }
        guard let query = known ?? code.map({ "Amazon \($0)" }) else { return nil }
        r.naturalLanguageQuery = query
        guard let items = try? await MKLocalSearch(request: r).start().mapItems,
              // Without an address only a place that carries the station's code will do.
              let item = known != nil ? items.first : items.first(where: { $0.name?.uppercased().contains(code ?? "?") ?? false }) else { return nil }
        let d = MKDirections.Request()
        d.source = MKMapItem(placemark: MKPlacemark(coordinate: here.coordinate))
        d.destination = item
        d.transportType = .automobile
        // A block hours or days away: what counts is the traffic when it starts.
        let later = t.start.flatMap { $0.timeIntervalSinceNow > 7200 ? $0 : nil }
        if let later { d.arrivalDate = later }
        guard let eta = try? await MKDirections(request: d).calculateETA() else { return nil }
        let minutes = eta.expectedTravelTime / 60
        guard minutes < 240 else { return nil }
        if later != nil { return .init(travel: minutes, atStart: true) }
        return .init(travel: minutes, lateBy: t.start.map { (Date().timeIntervalSince($0)) / 60 + minutes })
    }
}

/// Where the phone is, roughly and only while watching with Apple Maps switched on.
@MainActor
final class Whereabouts: NSObject, CLLocationManagerDelegate {
    static let shared = Whereabouts()
    private let manager = CLLocationManager()
    private(set) var last: CLLocation?
    private var wanted = false

    override init() {
        super.init()
        manager.delegate = self
        // Cell towers and Wi-Fi are enough and cost little.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 300
        manager.activityType = .automotiveNavigation
    }

    func ask() { if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } }

    func start() {
        wanted = true
        ask()
        guard [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) else { return }
        // The driver app is in front while offers come in.
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.startUpdatingLocation()
    }

    func stop() {
        wanted = false
        manager.stopUpdatingLocation()
        last = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if self.wanted { self.start() } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.last = l }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
