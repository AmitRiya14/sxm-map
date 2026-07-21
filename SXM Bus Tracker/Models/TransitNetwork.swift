import Foundation

struct RouteGroup: Identifiable, Equatable {
    let id: String
    let displayName: String
    let originDestinationID: String
    let destinationDestinationID: String
    let isActive: Bool
    let demoNote: String?
}

struct TransitNetwork {
    let schemaVersion: Int
    let dataVersion: String
    let generatedAt: Date
    let lastUpdatedAt: Date
    let isDemoOnly: Bool
    let destinations: [Destination]
    let routeGroups: [RouteGroup]
    let routes: [BusRoute]
    let routeGeometries: [String: RouteGeometry]
    let pickupPoints: [PickupPoint]
    let transfers: [RouteTransfer]
}

enum TransitNetworkSource: String, Codable {
    case remote
    case cached
    case bundled

    var displayName: String {
        switch self {
        case .remote: return "Updated route data"
        case .cached: return "Cached route data"
        case .bundled: return "Built-in route data"
        }
    }
}

struct TransitNetworkResult {
    let network: TransitNetwork
    let source: TransitNetworkSource
    let statusMessage: String
}
