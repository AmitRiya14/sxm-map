import Foundation

struct LiveVehicle: Identifiable, Equatable, Codable {
    let id: String
    let vehicleID: String
    let publicVehicleCode: String
    let routeID: String
    let latitude: Double
    let longitude: Double
    let heading: Double
    let speedMetresPerSecond: Double
    let status: String
    let lastSeenAt: Date
    
    var isStale: Bool {
        Date().timeIntervalSince(lastSeenAt) > AppConfiguration.current.staleVehicleThreshold
    }
    
    var secondsSinceLastSeen: TimeInterval {
        max(0, Date().timeIntervalSince(lastSeenAt))
    }
}
