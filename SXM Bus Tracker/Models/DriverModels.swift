import Foundation

struct DriverProfile: Identifiable, Equatable {
    let id: String
    let displayName: String
}

struct DriverVehicleAssignment: Identifiable, Equatable {
    let id: String
    let vehicleCode: String
    let displayName: String
}

enum DriverTripStatus: Equatable {
    case notReady
    case ready
    case active
    case ended
    
    var displayName: String {
        switch self {
        case .notReady:
            return "Select vehicle and route"
        case .ready:
            return "Ready"
        case .active:
            return "Active"
        case .ended:
            return "Ended"
        }
    }
}

enum DriverPresentationState: Equatable {
    case setup
    case activeTrip
}

enum DriverConnectionStatus: Equatable {
    case offline
    case demoConnected
    case backendConnected
    case reconnecting
    
    var displayName: String {
        switch self {
        case .offline:
            return "Offline"
        case .demoConnected:
            return "Demo connected"
        case .backendConnected:
            return "Backend connected"
        case .reconnecting:
            return "Reconnecting"
        }
    }
}

struct DriverTripSession: Identifiable, Equatable {
    let id: String
    let driver: DriverProfile
    let vehicle: DriverVehicleAssignment
    let route: BusRoute
    let startedAt: Date
    var endedAt: Date?
    var lastLocationAt: Date?
}
