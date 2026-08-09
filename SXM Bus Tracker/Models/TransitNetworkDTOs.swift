import CoreLocation
import Foundation

struct NetworkBootstrapDTO: Codable {
    let schemaVersion: Int
    let dataVersion: String
    let generatedAt: Date
    let lastUpdatedAt: Date
    let demoOnly: Bool
    let destinations: [DestinationDTO]
    let routeGroups: [RouteGroupDTO]
    let routes: [BusRouteDTO]
    let routeGeometries: [RouteGeometryDTO]
    let pickupPoints: [PickupPointDTO]
    let transfers: [RouteTransferDTO]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", dataVersion = "data_version", generatedAt = "generated_at"
        case lastUpdatedAt = "last_updated_at", demoOnly = "demo_only", destinations
        case routeGroups = "route_groups", routes, routeGeometries = "route_geometries"
        case pickupPoints = "pickup_points", transfers
    }
}

struct DestinationDTO: Codable { let id, name: String; let aliases: [String]; let latitude, longitude: Double?; let supportedRouteGroupIDs: [String]; let isActive: Bool; let demoNote: String?; enum CodingKeys: String, CodingKey { case id, name, aliases, latitude, longitude; case supportedRouteGroupIDs = "supported_route_group_ids"; case isActive = "is_active"; case demoNote = "demo_note" } }
struct RouteGroupDTO: Codable { let id, displayName, originDestinationID, destinationDestinationID: String; let isActive: Bool; let demoNote: String?; enum CodingKeys: String, CodingKey { case id; case displayName = "display_name"; case originDestinationID = "origin_destination_id"; case destinationDestinationID = "destination_destination_id"; case isActive = "is_active"; case demoNote = "demo_note" } }
struct BusRouteDTO: Codable { let id, routeGroupID, name, displayName, originName, destinationName, direction: String; let reverseRouteID: String?; let originDestinationID, destinationDestinationID: String; let destinationIDs: [String]; let color: String; let loops, isActive: Bool; let demoNote: String?; var driverNotes: String? = nil; var turnaroundInstructions: String? = nil; var serviceStatus: String? = nil; var serviceStatusReason: String? = nil; enum CodingKeys: String, CodingKey { case id, name, direction, color, loops; case routeGroupID = "route_group_id"; case displayName = "display_name"; case originName = "origin_name"; case destinationName = "destination_name"; case reverseRouteID = "reverse_route_id"; case originDestinationID = "origin_destination_id"; case destinationDestinationID = "destination_destination_id"; case destinationIDs = "destination_ids"; case isActive = "is_active"; case demoNote = "demo_note"; case driverNotes = "driver_notes"; case turnaroundInstructions = "turnaround_instructions"; case serviceStatus = "service_status"; case serviceStatusReason = "service_status_reason" } }
struct RouteGeometryDTO: Codable { let routeID: String; let coordinates: [[Double]]; let version: String; let updatedAt: Date; enum CodingKeys: String, CodingKey { case routeID = "route_id", coordinates, version; case updatedAt = "updated_at" } }
struct PickupPointDTO: Codable { let id, name, landmark, direction: String; let sideOfRoad: PickupSideOfRoad?; let boardingLandmark, boardingInstructions, safetyNote: String?; let latitude, longitude: Double; let routeIDs, routeGroupIDs: [String]; let destinationID: String?; let sequence: Int?; let isOfficialStop, isAccessible, isActive: Bool; let demoNote: String?; enum CodingKeys: String, CodingKey { case id, name, landmark, direction, latitude, longitude, sequence; case sideOfRoad = "side_of_road"; case boardingLandmark = "boarding_landmark"; case boardingInstructions = "boarding_instructions"; case safetyNote = "safety_note"; case routeIDs = "route_ids"; case routeGroupIDs = "route_group_ids"; case destinationID = "destination_id"; case isOfficialStop = "is_official_stop"; case isAccessible = "is_accessible"; case isActive = "is_active"; case demoNote = "demo_note" } }
struct RouteTransferDTO: Codable { let id, fromRouteID, toRouteID, arrivalPickupPointID, departurePickupPointID, transferDestinationID, transferLocationName: String; let walkingDistanceMeters: Double?; let minimumTransferMinutes: Int; let instructions: [String]; let isActive: Bool; let demoNote: String?; enum CodingKeys: String, CodingKey { case id, instructions; case fromRouteID = "from_route_id"; case toRouteID = "to_route_id"; case arrivalPickupPointID = "arrival_pickup_point_id"; case departurePickupPointID = "departure_pickup_point_id"; case transferDestinationID = "transfer_destination_id"; case transferLocationName = "transfer_location_name"; case walkingDistanceMeters = "walking_distance_meters"; case minimumTransferMinutes = "minimum_transfer_minutes"; case isActive = "is_active"; case demoNote = "demo_note" } }

enum TransitNetworkMappingError: Error { case invalid(String) }

struct TransitNetworkDTOMapper {
    func map(_ dto: NetworkBootstrapDTO) throws -> TransitNetwork {
        guard dto.schemaVersion == 1 else { throw TransitNetworkMappingError.invalid("Unsupported schema version.") }
        let routeIDs = Set(dto.routes.map(\.id)); guard routeIDs.count == dto.routes.count else { throw TransitNetworkMappingError.invalid("Duplicate route ID.") }
        let groupIDs = Set(dto.routeGroups.map(\.id)); let destinationIDs = Set(dto.destinations.map(\.id)); let pickupIDs = Set(dto.pickupPoints.map(\.id))
        guard !routeIDs.contains("") && !groupIDs.contains("") && !destinationIDs.contains("") && !pickupIDs.contains("") else { throw TransitNetworkMappingError.invalid("Missing required ID.") }
        let groups = try dto.routeGroups.map { item -> RouteGroup in
            guard destinationIDs.contains(item.originDestinationID), destinationIDs.contains(item.destinationDestinationID) else { throw TransitNetworkMappingError.invalid("Unknown route-group destination.") }
            return RouteGroup(id: item.id, displayName: item.displayName, originDestinationID: item.originDestinationID, destinationDestinationID: item.destinationDestinationID, isActive: item.isActive, demoNote: item.demoNote)
        }
        let routes = try dto.routes.map { item -> BusRoute in
            guard groupIDs.contains(item.routeGroupID), destinationIDs.contains(item.originDestinationID), destinationIDs.contains(item.destinationDestinationID), Set(item.destinationIDs).isSubset(of: destinationIDs), item.reverseRouteID.map(routeIDs.contains) ?? true else { throw TransitNetworkMappingError.invalid("Unknown route reference.") }
            return BusRoute(id: item.id, routeID: item.id, routeGroupID: item.routeGroupID, name: item.name, displayName: item.displayName, originName: item.originName, destinationName: item.destinationName, originDestinationID: item.originDestinationID, terminalDestinationID: item.destinationDestinationID, colorHex: item.color, direction: item.direction, isActive: item.isActive, loops: item.loops, reverseRouteID: item.reverseRouteID, destinationIDs: item.destinationIDs, driverNotes: item.driverNotes, turnaroundInstructions: item.turnaroundInstructions, serviceStatus: item.serviceStatus ?? "active", serviceStatusReason: item.serviceStatusReason)
        }
        let geometries = try dto.routeGeometries.map { item -> RouteGeometry in
            guard routeIDs.contains(item.routeID), item.coordinates.count >= 2 else { throw TransitNetworkMappingError.invalid("Invalid geometry reference or length.") }
            let coordinates = try item.coordinates.map { pair -> CLLocationCoordinate2D in
                guard pair.count >= 2 else { throw TransitNetworkMappingError.invalid("Invalid coordinate pair.") }
                let coordinate = CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0]); guard CLLocationCoordinate2DIsValid(coordinate) else { throw TransitNetworkMappingError.invalid("Invalid coordinate.") }; return coordinate
            }
            return RouteGeometry(routeID: item.routeID, coordinates: coordinates, direction: dto.routes.first { $0.id == item.routeID }?.direction ?? "", loops: dto.routes.first { $0.id == item.routeID }?.loops ?? false)
        }
        guard Set(geometries.map(\.routeID)) == routeIDs else { throw TransitNetworkMappingError.invalid("Missing route geometry.") }
        let pickups = try dto.pickupPoints.map { item -> PickupPoint in
            let coordinate = CLLocationCoordinate2D(latitude: item.latitude, longitude: item.longitude)
            guard CLLocationCoordinate2DIsValid(coordinate), Set(item.routeIDs).isSubset(of: routeIDs), Set(item.routeGroupIDs).isSubset(of: groupIDs) else { throw TransitNetworkMappingError.invalid("Invalid pickup reference.") }
            return PickupPoint(id: item.id, pickupPointID: item.id, name: item.name, landmark: item.landmark, sideOfRoad: item.sideOfRoad ?? .unknown, boardingLandmark: item.boardingLandmark, boardingInstructions: item.boardingInstructions, safetyNote: item.safetyNote, routeIDs: item.routeIDs, routeGroupIDs: item.routeGroupIDs, direction: item.direction, isOfficialStop: item.isOfficialStop, isAccessible: item.isAccessible, isActive: item.isActive, latitude: item.latitude, longitude: item.longitude)
        }
        let transfers = try dto.transfers.map { item -> RouteTransfer in
            guard routeIDs.contains(item.fromRouteID), routeIDs.contains(item.toRouteID), pickupIDs.contains(item.arrivalPickupPointID), pickupIDs.contains(item.departurePickupPointID), destinationIDs.contains(item.transferDestinationID) else { throw TransitNetworkMappingError.invalid("Invalid transfer reference.") }
            return RouteTransfer(id: item.id, fromRouteID: item.fromRouteID, toRouteID: item.toRouteID, transferPickupPointID: item.arrivalPickupPointID, arrivalPickupPointID: item.arrivalPickupPointID, departurePickupPointID: item.departurePickupPointID, transferLocationName: item.transferLocationName, transferLocationDestinationID: item.transferDestinationID, minimumTransferWalkingDistanceMetres: item.walkingDistanceMeters, minimumTransferMinutes: item.minimumTransferMinutes, instructions: item.instructions, isActive: item.isActive, demoNote: item.demoNote)
        }
        let destinations = try dto.destinations.map { item -> Destination in
            let coordinate: CLLocationCoordinate2D?; if let latitude = item.latitude, let longitude = item.longitude { let value = CLLocationCoordinate2D(latitude: latitude, longitude: longitude); guard CLLocationCoordinate2DIsValid(value) else { throw TransitNetworkMappingError.invalid("Invalid destination coordinate.") }; coordinate = value } else { coordinate = nil }
            return Destination(id: item.id, displayName: item.name, aliases: item.aliases, coordinate: coordinate, supportedRouteGroupIDs: item.supportedRouteGroupIDs, description: item.demoNote, isAvailable: item.isActive, unavailableReason: nil)
        }
        return TransitNetwork(schemaVersion: dto.schemaVersion, dataVersion: dto.dataVersion, generatedAt: dto.generatedAt, lastUpdatedAt: dto.lastUpdatedAt, isDemoOnly: dto.demoOnly, destinations: destinations, routeGroups: groups, routes: routes, routeGeometries: Dictionary(uniqueKeysWithValues: geometries.map { ($0.routeID, $0) }), pickupPoints: pickups, transfers: transfers)
    }
}
