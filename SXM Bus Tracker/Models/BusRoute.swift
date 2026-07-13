import Foundation

struct BusRoute: Identifiable, Equatable {
    let id: String
    let routeID: String
    let routeGroupID: String
    let name: String
    let displayName: String
    let originName: String
    let destinationName: String
    let originDestinationID: String?
    let terminalDestinationID: String?
    let colorHex: String
    let direction: String
    let isActive: Bool
    let loops: Bool
    let reverseRouteID: String?
    let destinationIDs: [String]
    
    var directionDisplayName: String {
        guard !originName.isEmpty, !destinationName.isEmpty else {
            return direction
        }
        
        return "\(originName) -> \(destinationName)"
    }
}
