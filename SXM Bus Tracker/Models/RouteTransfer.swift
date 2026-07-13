import Foundation

struct RouteTransfer: Codable, Identifiable, Equatable {
    let id: String
    let fromRouteID: String
    let toRouteID: String
    let transferPickupPointID: String
    let arrivalPickupPointID: String
    let departurePickupPointID: String
    let transferLocationName: String
    let transferLocationDestinationID: String?
    let minimumTransferWalkingDistanceMetres: Double?
    let minimumTransferMinutes: Int
    let instructions: [String]
    let isActive: Bool
    let demoNote: String?
}
