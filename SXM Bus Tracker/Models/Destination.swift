import CoreLocation
import Foundation

struct Destination: Identifiable, Equatable {
    let id: String
    let displayName: String
    let aliases: [String]
    let coordinate: CLLocationCoordinate2D?
    let supportedRouteGroupIDs: [String]
    let description: String?
    let isAvailable: Bool
    let unavailableReason: String?
    
    var name: String {
        displayName
    }
    
    static func == (lhs: Destination, rhs: Destination) -> Bool {
        lhs.id == rhs.id
    }
}

enum TripSelectionState: Equatable {
    case none
    case browsingDestinations
    case reviewingRecommendations
    case activeTrip
}
