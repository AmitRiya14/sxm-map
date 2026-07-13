import Foundation

struct PickupPoint: Identifiable, Equatable {
    let id: String
    let pickupPointID: String
    let name: String
    let landmark: String
    let routeIDs: [String]
    let routeGroupIDs: [String]
    let direction: String
    let isOfficialStop: Bool
    let isAccessible: Bool
    let isActive: Bool
    let latitude: Double
    let longitude: Double
}
