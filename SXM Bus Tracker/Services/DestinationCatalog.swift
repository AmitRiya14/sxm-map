import CoreLocation
import Foundation

struct DestinationCatalog {
    static let current = DestinationCatalog()
    
    let destinations: [Destination]
    
    var availableDestinations: [Destination] {
        destinations.filter(\.isAvailable)
    }
    
    init(destinations: [Destination] = DestinationCatalog.defaultDestinations) {
        self.destinations = destinations
    }
    
    func filteredDestinations(matching query: String) -> [Destination] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else {
            return availableDestinations
        }
        
        return destinations.filter { destination in
            normalize(destination.name).contains(normalizedQuery)
                || destination.aliases.contains { normalize($0).contains(normalizedQuery) }
        }
    }
    
    func destination(matching text: String) -> Destination? {
        let normalizedText = normalize(text)
        return destinations.first { destination in
            normalize(destination.name) == normalizedText
                || destination.aliases.contains { normalize($0) == normalizedText }
        }
    }
    
    func destination(withID id: String) -> Destination? {
        destinations.first { $0.id == id }
    }
    
    func routesServingDestination(_ destination: Destination, availableRoutes: [BusRoute]) -> [BusRoute] {
        availableRoutes.filter { route in
            route.isActive
                && destination.supportedRouteGroupIDs.contains(route.routeGroupID)
                && route.destinationIDs.contains(destination.id)
        }
    }
    
    private func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    
    private static let demoPhilipsburgMahoRouteGroupID = "demo-philipsburg-maho"
    private static let demoColeBayDutchQuarterRouteGroupID = "demo-cole-bay-dutch-quarter"
    
    private static let defaultDestinations: [Destination] = [
        Destination(
            id: "maho",
            displayName: "Maho",
            aliases: ["Airport"],
            coordinate: CLLocationCoordinate2D(latitude: 18.0391, longitude: -63.1267),
            supportedRouteGroupIDs: [demoPhilipsburgMahoRouteGroupID],
            description: "Demo destination near the airport road area.",
            isAvailable: true,
            unavailableReason: nil
        ),
        Destination(
            id: "simpson-bay",
            displayName: "Simpson Bay",
            aliases: ["Lagoon"],
            coordinate: CLLocationCoordinate2D(latitude: 18.0360, longitude: -63.0784),
            supportedRouteGroupIDs: [demoPhilipsburgMahoRouteGroupID],
            description: "Demo destination along the westbound corridor.",
            isAvailable: true,
            unavailableReason: nil
        ),
        Destination(
            id: "cole-bay",
            displayName: "Cole Bay",
            aliases: ["Causeway"],
            coordinate: CLLocationCoordinate2D(latitude: 18.0319, longitude: -63.0661),
            supportedRouteGroupIDs: [demoPhilipsburgMahoRouteGroupID, demoColeBayDutchQuarterRouteGroupID],
            description: "Demo destination near the causeway approach.",
            isAvailable: true,
            unavailableReason: nil
        ),
        Destination(
            id: "philipsburg",
            displayName: "Philipsburg",
            aliases: ["Town"],
            coordinate: CLLocationCoordinate2D(latitude: 18.0262, longitude: -63.0458),
            supportedRouteGroupIDs: [demoPhilipsburgMahoRouteGroupID],
            description: "Demo destination at the Philipsburg end of the demo corridor.",
            isAvailable: true,
            unavailableReason: nil
        ),
        Destination(
            id: "marigot",
            displayName: "Marigot",
            aliases: [],
            coordinate: nil,
            supportedRouteGroupIDs: [],
            description: nil,
            isAvailable: false,
            unavailableReason: "No Marigot route is included in the bundled demo data yet."
        ),
        Destination(
            id: "dutch-quarter",
            displayName: "Dutch Quarter",
            aliases: ["Dutch Quarter Demo"],
            coordinate: CLLocationCoordinate2D(latitude: 18.0442, longitude: -63.0485),
            supportedRouteGroupIDs: [demoColeBayDutchQuarterRouteGroupID],
            description: "Demo destination reachable through an explicit Cole Bay transfer.",
            isAvailable: true,
            unavailableReason: nil
        ),
        Destination(
            id: "french-quarter",
            displayName: "French Quarter",
            aliases: [],
            coordinate: nil,
            supportedRouteGroupIDs: [],
            description: nil,
            isAvailable: false,
            unavailableReason: "No French Quarter route is included in the bundled demo data yet."
        )
    ]
}
