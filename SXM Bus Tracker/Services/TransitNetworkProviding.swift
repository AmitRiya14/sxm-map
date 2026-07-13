import Foundation

protocol TransitNetworkProviding {
    func fetchNetwork() async throws -> TransitNetwork
    func cachedNetwork() throws -> TransitNetwork?
    func refreshNetwork() async throws -> TransitNetwork
    func clearCache() throws
}

struct RESTTransitNetworkService: TransitNetworkProviding {
    let baseURL: URL
    let client: AuthenticatedAPIClient
    private let mapper = TransitNetworkDTOMapper()

    func fetchDTO() async throws -> NetworkBootstrapDTO {
        let url = baseURL.appendingPathComponent("api/v1/network")
        return try await client.send(URLRequest(url: url))
    }

    func fetchNetwork() async throws -> TransitNetwork { try mapper.map(await fetchDTO()) }
    func refreshNetwork() async throws -> TransitNetwork { try await fetchNetwork() }
    func cachedNetwork() throws -> TransitNetwork? { nil }
    func clearCache() throws {}
}

struct BundledTransitNetworkService: TransitNetworkProviding {
    func fetchNetwork() async throws -> TransitNetwork { try bundledNetwork() }
    func refreshNetwork() async throws -> TransitNetwork { try bundledNetwork() }
    func cachedNetwork() throws -> TransitNetwork? { try bundledNetwork() }
    func clearCache() throws {}

    private func bundledNetwork() throws -> TransitNetwork {
        let routes = RouteDataLoader.loadBundledRoutes().filter(\.isActive)
        let pickups = RouteDataLoader.loadBundledPickupPoints().filter(\.isActive)
        let geometries = RouteGeometry.loadBundledGeometries()
        guard !routes.isEmpty, !pickups.isEmpty, geometries.count == routes.count else { throw TransitNetworkMappingError.invalid("Bundled network is incomplete.") }
        let destinations = DestinationCatalog.current.availableDestinations
        let groups = Dictionary(grouping: routes, by: \.routeGroupID).compactMap { identifier, groupedRoutes -> RouteGroup? in
            guard let first = groupedRoutes.first, let origin = first.originDestinationID, let destination = first.terminalDestinationID else { return nil }
            return RouteGroup(id: identifier, displayName: first.displayName, originDestinationID: origin, destinationDestinationID: destination, isActive: true, demoNote: "Bundled demo data")
        }
        let now = Date()
        return TransitNetwork(schemaVersion: 1, dataVersion: "bundled-demo-v1", generatedAt: now, lastUpdatedAt: now, isDemoOnly: true, destinations: destinations, routeGroups: groups, routes: routes, routeGeometries: geometries, pickupPoints: pickups, transfers: TransferCatalog.loadBundledTransfers().filter(\.isActive))
    }
}
