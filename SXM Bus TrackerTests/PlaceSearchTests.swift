import Foundation
import CoreLocation
import Testing
@testable import SXM_Bus_Tracker

@MainActor struct PlaceSearchTests {
    @Test func deduplicationKeepsFirstPrioritizedResult() {
        let verified = result(id: "verified", name: "Market", latitude: 18.03, longitude: -63.06, source: .verifiedDestination)
        let external = result(id: "external", name: "Market", latitude: 18.03001, longitude: -63.06001, source: .appleMapKit)
        let values = PlaceSearchViewModel.deduplicated([verified, external])
        #expect(values.count == 1)
        #expect(values.first?.source == .verifiedDestination)
    }

    @Test func deduplicationKeepsDistinctNearbyPlaces() {
        let first = result(id: "one", name: "Market", latitude: 18.03, longitude: -63.06, source: .appleMapKit)
        let second = result(id: "two", name: "Pharmacy", latitude: 18.031, longitude: -63.061, source: .appleMapKit)
        #expect(PlaceSearchViewModel.deduplicated([first, second]).count == 2)
    }

    @Test func recentPlaceStorePersistsNewestFirstAndCapsAtTen() throws {
        let suite = try #require(UserDefaults(suiteName: "PlaceSearchTests-\(UUID().uuidString)"))
        let store = RecentPlaceStore(defaults: suite)
        for index in 0..<12 { store.save(result(id: "\(index)", name: "Place \(index)", latitude: 18.0, longitude: -63.0, source: .appleMapKit)) }
        #expect(store.load().count == 10)
        #expect(store.load().first?.result.id == "11")
        store.clear()
        #expect(store.load().isEmpty)
    }

    @Test func externalResultConvertsToSafeDestination() {
        let place = result(id: "cafe", name: "Island Cafe", latitude: 18.04, longitude: -63.08, source: .appleMapKit)
        #expect(place.destination.id.hasPrefix("external:"))
        #expect(place.destination.coordinate?.latitude == 18.04)
        #expect(place.destination.isAvailable)
    }

    private func result(id: String, name: String, latitude: Double, longitude: Double, source: PlaceSearchSource) -> PlaceSearchResult {
        .init(id: id, name: name, subtitle: "Sint Maarten", latitude: latitude, longitude: longitude, category: nil, phoneNumber: nil, websiteURL: nil, distanceMetres: nil, source: source)
    }
}
