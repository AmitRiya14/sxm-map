import Foundation

struct BusRoute: Identifiable, Equatable {
    static let provisionalRouteID = "provisional-philipsburg-maho-outbound"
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
    var driverNotes: String? = nil
    var turnaroundInstructions: String? = nil
    var serviceStatus: String = "active"
    var serviceStatusReason: String? = nil

    var isProvisional: Bool {
        routeID == Self.provisionalRouteID
    }
    
    var directionDisplayName: String {
        guard !originName.isEmpty, !destinationName.isEmpty else {
            return direction
        }
        
        return "\(originName) -> \(destinationName)"
    }
}
