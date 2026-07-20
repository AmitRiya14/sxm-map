import CoreLocation
import Combine
import Foundation
import MapKit

enum PlaceSearchSource: String, Codable { case verifiedDestination, pickupPoint, recent, saved, appleMapKit, droppedPin }

struct PlaceSearchResult: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let subtitle: String?
    let latitude: Double
    let longitude: Double
    let category: String?
    let phoneNumber: String?
    let websiteURL: URL?
    var distanceMetres: Double?
    let source: PlaceSearchSource
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var destination: Destination {
        Destination(id: "external:\(id)", displayName: name, aliases: [], coordinate: coordinate, supportedRouteGroupIDs: [], description: subtitle ?? category, isAvailable: true, unavailableReason: nil)
    }
}

protocol PlaceSearching {
    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [PlaceSearchResult]
}

protocol PlaceAutocompleting: AnyObject { var onSuggestions: (([String]) -> Void)? { get set }; func update(query: String, region: MKCoordinateRegion?) }

@MainActor
final class ApplePlaceAutocompleteService: NSObject, PlaceAutocompleting, MKLocalSearchCompleterDelegate {
    var onSuggestions: (([String]) -> Void)?
    private let completer = MKLocalSearchCompleter()
    override init() { super.init(); completer.delegate = self; completer.resultTypes = [.address, .pointOfInterest] }
    func update(query: String, region: MKCoordinateRegion?) {
        if let region { completer.region = region }
        let localQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "carefour" ? "Carrefour" : query
        completer.queryFragment = localQuery.isEmpty ? "" : "\(localQuery) Sint Maarten"
    }
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let local = completer.results.filter { result in
            let text = "\(result.title) \(result.subtitle)".lowercased()
            return text.contains("sint maarten") || text.contains("saint martin") || text.contains("philipsburg") || text.contains("simpson bay") || text.contains("cole bay") || text.contains("marigot")
        }
        onSuggestions?(Array(local.prefix(6)).map { [$0.title, $0.subtitle].filter { !$0.isEmpty }.joined(separator: ", ") })
    }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) { onSuggestions?([]) }
}

struct ApplePlaceSearchService: PlaceSearching {
    private static let fallback = MKCoordinateRegion(center: .init(latitude: 18.0425, longitude: -63.0548), span: .init(latitudeDelta: 0.25, longitudeDelta: 0.30))
    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [PlaceSearchResult] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "\(Self.corrected(query)), Sint Maarten"
        request.resultTypes = [.address, .pointOfInterest]
        request.region = region.flatMap(Self.localRegion) ?? coordinate.flatMap { Self.isOnIsland($0) ? MKCoordinateRegion(center: $0, latitudinalMeters: 28_000, longitudinalMeters: 28_000) : nil } ?? Self.fallback
        let response = try await MKLocalSearch(request: request).start()
        let passenger = coordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        return response.mapItems.compactMap { item in
            let coordinate = item.placemark.coordinate
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            let address = [item.placemark.subThoroughfare, item.placemark.thoroughfare, item.placemark.locality, item.placemark.country]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            let rawID = "\(item.name ?? "place")|\(String(format: "%.5f", coordinate.latitude))|\(String(format: "%.5f", coordinate.longitude))"
            return PlaceSearchResult(id: rawID, name: item.name ?? "Unnamed place", subtitle: address.isEmpty ? nil : address,
                latitude: coordinate.latitude, longitude: coordinate.longitude,
                category: item.pointOfInterestCategory.map(Self.categoryName), phoneNumber: item.phoneNumber,
                websiteURL: item.url, distanceMetres: passenger?.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)), source: .appleMapKit)
        }
        .filter { Self.isLocallyRelevant($0, preferredRegion: request.region) }
        .sorted { ($0.distanceMetres ?? .greatestFiniteMagnitude) < ($1.distanceMetres ?? .greatestFiniteMagnitude) }
    }

    private static func categoryName(_ category: MKPointOfInterestCategory) -> String { category.rawValue.replacingOccurrences(of: "MKPOICategory", with: "").replacingOccurrences(of: "_", with: " ").capitalized }
    private static func isLocallyRelevant(_ result: PlaceSearchResult, preferredRegion: MKCoordinateRegion) -> Bool {
        result.latitude >= 17.98 && result.latitude <= 18.16 && result.longitude >= -63.18 && result.longitude <= -62.96
    }
    private static func isOnIsland(_ coordinate: CLLocationCoordinate2D) -> Bool { coordinate.latitude >= 17.98 && coordinate.latitude <= 18.16 && coordinate.longitude >= -63.18 && coordinate.longitude <= -62.96 }
    private static func localRegion(_ region: MKCoordinateRegion) -> MKCoordinateRegion? { isOnIsland(region.center) ? region : nil }
    private static func corrected(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "carefour" ? "Carrefour" : query }
}

struct RecentPlace: Codable, Identifiable, Equatable { let result: PlaceSearchResult; let selectedAt: Date; var id: String { result.id } }

struct RecentPlaceStore {
    private let defaults: UserDefaults; private let key = "SXMLiveBus.RecentPlaces.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> [RecentPlace] { guard let data = defaults.data(forKey: key) else { return [] }; return (try? JSONDecoder().decode([RecentPlace].self, from: data)) ?? [] }
    func save(_ result: PlaceSearchResult) { var values = load().filter { $0.id != result.id }; values.insert(.init(result: result, selectedAt: Date()), at: 0); defaults.set(try? JSONEncoder().encode(Array(values.prefix(10))), forKey: key) }
    func clear() { defaults.removeObject(forKey: key) }
}

struct SavedPlaceStore {
    private let defaults: UserDefaults; private let key = "SXMLiveBus.SavedExternalPlaces.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> [PlaceSearchResult] { guard let data = defaults.data(forKey: key) else { return [] }; return (try? JSONDecoder().decode([PlaceSearchResult].self, from: data)) ?? [] }
    func toggle(_ result: PlaceSearchResult) { var values = load(); if values.contains(where: { $0.id == result.id }) { values.removeAll { $0.id == result.id } } else { values.insert(result, at: 0) }; defaults.set(try? JSONEncoder().encode(values), forKey: key) }
    func contains(_ result: PlaceSearchResult) -> Bool { load().contains { $0.id == result.id } }
}

@MainActor
final class PlaceSearchViewModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var results: [PlaceSearchResult] = []
    @Published private(set) var recentPlaces: [RecentPlace] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var suggestions: [String] = []
    private let provider: PlaceSearching; private let recentStore: RecentPlaceStore; private let autocomplete: PlaceAutocompleting; private var task: Task<Void, Never>?
    init(provider: PlaceSearching? = nil, recentStore: RecentPlaceStore? = nil, autocomplete: PlaceAutocompleting? = nil) {
        let resolvedProvider = provider ?? ApplePlaceSearchService()
        let resolvedStore = recentStore ?? RecentPlaceStore()
        let resolvedAutocomplete = autocomplete ?? ApplePlaceAutocompleteService()
        self.provider = resolvedProvider; self.recentStore = resolvedStore; self.autocomplete = resolvedAutocomplete
        recentPlaces = resolvedStore.load(); resolvedAutocomplete.onSuggestions = { [weak self] in self?.suggestions = $0 }
    }
    func queryChanged(internalResults: [PlaceSearchResult], near location: CLLocation?, region: MKCoordinateRegion?) {
        task?.cancel(); errorMessage = nil
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        autocomplete.update(query: clean, region: region)
        guard !clean.isEmpty else { isLoading = false; results = []; suggestions = []; return }
        task = Task { [provider] in
            try? await Task.sleep(for: .milliseconds(350)); guard !Task.isCancelled else { return }
            isLoading = true; defer { isLoading = false }
            do {
                let external = try await provider.search(query: clean, near: location?.coordinate, region: region)
                guard !Task.isCancelled else { return }
                results = Self.deduplicated(internalResults + external)
                errorMessage = results.isEmpty ? "No useful places found nearby." : nil
            } catch is CancellationError { } catch { results = Self.deduplicated(internalResults); errorMessage = "Place search is unavailable. Verified destinations are still available." }
        }
    }
    func select(_ result: PlaceSearchResult) { recentStore.save(result); recentPlaces = recentStore.load() }
    func clearRecents() { recentStore.clear(); recentPlaces = [] }
    func cancel() { task?.cancel(); isLoading = false }
    static func deduplicated(_ input: [PlaceSearchResult]) -> [PlaceSearchResult] {
        var output: [PlaceSearchResult] = []
        for candidate in input {
            let duplicate = output.contains { existing in
                existing.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) == candidate.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) ||
                CLLocation(latitude: existing.latitude, longitude: existing.longitude).distance(from: CLLocation(latitude: candidate.latitude, longitude: candidate.longitude)) < 35
            }
            if !duplicate { output.append(candidate) }
        }
        return output
    }
}
