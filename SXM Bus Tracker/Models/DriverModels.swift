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
    case breakdown
    case outOfService = "out_of_service"
    case emergency
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .inService:
            return "In Service"
        case .delayed:
            return "Delayed"
        case .full:
            return "Full"
        case .breakdown:
            return "Breakdown"
        case .outOfService:
            return "Out of Service"
        case .emergency:
            return "Emergency"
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
        case .breakdown:
            return "Breakdown - service interrupted"
        case .outOfService:
            return "Out of service"
        case .emergency:
            return "Emergency - service interrupted"
        }
    }
    
    var isEligibleForNewBoarding: Bool {
        switch self {
        case .inService, .delayed:
            return true
        case .full, .breakdown, .outOfService, .emergency:
            return false
        }
    }
    
    var requiresDriverConfirmation: Bool {
        self == .breakdown || self == .outOfService || self == .emergency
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

struct DriverShiftSummary: Equatable {
    let tripCount: Int
    let completedTripCount: Int
    let totalServiceSeconds: Int
    let lastTripEndedAt: Date?

    static let empty = DriverShiftSummary(tripCount: 0, completedTripCount: 0, totalServiceSeconds: 0, lastTripEndedAt: nil)
}
