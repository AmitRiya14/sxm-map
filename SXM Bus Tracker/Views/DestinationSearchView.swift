import CoreLocation
import MapKit
import SwiftUI

struct DestinationSearchView: View {
    @ObservedObject var viewModel: MapViewModel
    let passengerLocation: CLLocation?
    @StateObject private var search = PlaceSearchViewModel()
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    private let savedStore = SavedPlaceStore()

    private let categories: [(String, String)] = [("Restaurants", "fork.knife"), ("Stores", "bag"), ("Supermarkets", "cart"), ("Pharmacies", "cross.case"), ("Hospitals", "cross.circle"), ("Schools", "graduationcap"), ("Banks", "building.columns"), ("Hotels", "bed.double"), ("Beaches", "beach.umbrella"), ("Government", "building.2")]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(categories, id: \.0) { category in
                        Button { search.query = category.0; performSearch() } label: { Label(category.0, systemImage: category.1).padding(.horizontal, 10).frame(minHeight: 44) }.buttonStyle(.bordered)
                    }}.padding(.horizontal)
                }.padding(.vertical, 8)
                resultList
            }
            .navigationTitle("Find a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { search.cancel(); viewModel.clearPlaceSearch(); dismiss() } } }
            .onChange(of: search.query) { _, _ in performSearch() }
            .onChange(of: search.results) { _, values in viewModel.placeSearchResults = values }
            .onAppear { searchFocused = true }
            .onDisappear { search.cancel() }
        }
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Where do you want to go?", text: $search.query).focused($searchFocused).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel("Place search")
            if !search.query.isEmpty { Button { search.query = ""; viewModel.placeSearchResults = [] } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Clear search") }
        }.padding(.horizontal, 12).frame(minHeight: 50).background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal)
    }

    @ViewBuilder private var resultList: some View {
        List {
            if search.query.isEmpty {
                if !search.recentPlaces.isEmpty { Section { ForEach(search.recentPlaces) { recent in resultRow(recent.result) }; Button("Clear Recent Searches", role: .destructive) { search.clearRecents() } } header: { Text("Recent") } }
                let saved = savedStore.load()
                if !saved.isEmpty { Section("Saved Places") { ForEach(saved) { resultRow($0) } } }
                Section("Verified Destinations") { ForEach(viewModel.destinationCatalog.availableDestinations) { destinationRow($0) } }
            } else {
                if !search.suggestions.isEmpty { Section("Suggestions") { ForEach(search.suggestions, id: \.self) { suggestion in Button { search.query = suggestion; searchFocused = false } label: { Label(suggestion, systemImage: "magnifyingglass") } } } }
                if search.isLoading { HStack { Spacer(); ProgressView("Searching nearby…"); Spacer() } }
                ForEach(search.results) { resultRow($0) }
                if let error = search.errorMessage { ContentUnavailableView("Search unavailable", systemImage: "wifi.exclamationmark", description: Text(error)) }
            }
            Section { Button { searchFocused = false; viewModel.beginDestinationPinSelection(); dismiss() } label: { Label("Choose location on map", systemImage: "mappin.and.ellipse") } }
        }.listStyle(.plain).scrollDismissesKeyboard(.interactively)
    }

    private func destinationRow(_ destination: Destination) -> some View {
        Button { viewModel.selectDestination(destination); dismiss() } label: {
            VStack(alignment: .leading, spacing: 4) { Text(destination.name).font(.headline); Text(destination.description ?? "Verified app destination").font(.caption).foregroundStyle(.secondary) }
        }.accessibilityHint("Plans a trip using verified route data")
    }

    private func resultRow(_ result: PlaceSearchResult) -> some View {
        Button { select(result) } label: {
            HStack(spacing: 12) {
                Image(systemName: result.source == .pickupPoint ? "mappin.circle" : "building.2").frame(width: 28).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.name).font(.headline).foregroundStyle(.primary)
                    if let category = result.category { Text(category).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    if let subtitle = result.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    if let distance = result.distanceMetres { Text(VehicleETAService.formattedDistance(distance)).font(.caption2).foregroundStyle(.secondary) }
                }
                Spacer()
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(accessibilityDescription(result)).accessibilityHint("Shows place details on the map")
    }

    private func performSearch() { search.queryChanged(internalResults: internalResults, near: passengerLocation, region: viewModel.visibleMapRegion) }
    private var internalResults: [PlaceSearchResult] {
        let q = search.query.lowercased()
        let destinations = viewModel.destinationCatalog.filteredDestinations(matching: q).compactMap { destination -> PlaceSearchResult? in
            guard let c = destination.coordinate else { return nil }; return .init(id: "destination:\(destination.id)", name: destination.name, subtitle: destination.description, latitude: c.latitude, longitude: c.longitude, category: "Verified destination", phoneNumber: nil, websiteURL: nil, distanceMetres: passengerLocation?.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)), source: .verifiedDestination)
        }
        let pickups = viewModel.pickupPoints.filter { $0.name.lowercased().contains(q) || $0.landmark.lowercased().contains(q) }.map { p in PlaceSearchResult(id: "pickup:\(p.id)", name: p.name, subtitle: p.landmark, latitude: p.latitude, longitude: p.longitude, category: "Bus pickup", phoneNumber: nil, websiteURL: nil, distanceMetres: passengerLocation?.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude)), source: .pickupPoint) }
        let recent = search.recentPlaces.map(\.result).filter { $0.name.lowercased().contains(q) || ($0.subtitle?.lowercased().contains(q) == true) }
        let saved = savedStore.load().filter { $0.name.lowercased().contains(q) || ($0.subtitle?.lowercased().contains(q) == true) }
        return PlaceSearchViewModel.deduplicated(destinations + pickups + recent + saved)
    }
    private func select(_ result: PlaceSearchResult) {
        if result.source == .verifiedDestination, let id = result.id.split(separator: ":").last, let destination = viewModel.destinationCatalog.destination(withID: String(id)) { viewModel.selectDestination(destination); dismiss(); return }
        search.select(result); viewModel.placeSearchResults = search.results; viewModel.previewPlace(result); searchFocused = false; dismiss()
    }
    private func accessibilityDescription(_ result: PlaceSearchResult) -> String { [result.name, result.category, result.subtitle, result.distanceMetres.map(VehicleETAService.formattedDistance)].compactMap { $0 }.joined(separator: ", ") }
}

struct PlaceDetailsSheet: View {
    let place: PlaceSearchResult
    let onPlanTrip: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isSaved = false
    private let savedStore = SavedPlaceStore()
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(place.name).font(.title2.bold())
                    if let category = place.category { Label(category, systemImage: "tag") }
                    if let address = place.subtitle { Label(address, systemImage: "mappin") }
                    if let distance = place.distanceMetres { Label(VehicleETAService.formattedDistance(distance), systemImage: "location") }
                }
                Section {
                    Button { onPlanTrip(); dismiss() } label: { Label("Plan Trip", systemImage: "arrow.triangle.turn.up.right.diamond.fill") }.buttonStyle(.borderedProminent)
                    Button { savedStore.toggle(place); isSaved.toggle() } label: { Label(isSaved ? "Remove Saved Place" : "Save Place", systemImage: isSaved ? "star.fill" : "star") }
                    ShareLink(item: "\(place.name) — https://maps.apple.com/?ll=\(place.latitude),\(place.longitude)") { Label("Share Place", systemImage: "square.and.arrow.up") }
                }
                if place.phoneNumber != nil || place.websiteURL != nil {
                    Section("Contact") {
                        if let phone = place.phoneNumber, let url = URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") { Link(destination: url) { Label(phone, systemImage: "phone") } }
                        if let website = place.websiteURL { Link(destination: website) { Label("Open Website", systemImage: "safari") } }
                    }
                }
            }.navigationTitle("Place Details").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                .onAppear { isSaved = savedStore.contains(place) }
        }.dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

#Preview("Place details") {
    PlaceDetailsSheet(place: PlaceSearchResult(id: "preview", name: "Sint Maarten Museum", subtitle: "Front Street, Philipsburg", latitude: 18.026, longitude: -63.046, category: "Museum", phoneNumber: "+1 721 555 0100", websiteURL: URL(string: "https://example.com"), distanceMetres: 850, source: .appleMapKit), onPlanTrip: {})
}
