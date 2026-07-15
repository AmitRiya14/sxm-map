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

enum DriverOperationalStatus: String, Codable, CaseIterable, Identifiable, Equatable {
    case inService = "in_service"
    case delayed
    case full
    case temporarilyUnavailable = "temporarily_unavailable"
    case endingService = "ending_service"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .inService:
            return "In Service"
        case .delayed:
            return "Delayed"
        case .full:
            return "Full"
        case .temporarilyUnavailable:
            return "Temporarily Unavailable"
        case .endingService:
            return "Ending Service"
        }
    }
    
    var passengerDescription: String {
        switch self {
        case .inService:
            return "In service"
        case .delayed:
            return "Delayed"
        case .full:
            return "Full - may not accept additional passengers"
        case .temporarilyUnavailable:
            return "Temporarily unavailable"
        case .endingService:
            return "Ending service"
        }
    }
    
    var isEligibleForNewBoarding: Bool {
        switch self {
        case .inService, .delayed:
            return true
        case .full, .temporarilyUnavailable, .endingService:
            return false
        }
    }
    
    var requiresDriverConfirmation: Bool {
        self == .temporarilyUnavailable || self == .endingService
    }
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
    var operationalStatus: DriverOperationalStatus = .inService
    var passengerNote: String?
    var operationalStatusUpdatedAt: Date?
}
