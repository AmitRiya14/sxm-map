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

struct DriverRouteAssignment: Identifiable, Equatable {
    let id: String
    let driverUserID: String
    let driverDisplayName: String
    let vehicle: DriverVehicleAssignment
    let route: BusRoute
    let assignmentType: String
    let status: String
    let effectiveFrom: Date
    let effectiveUntil: Date?
    let assignedAt: Date
    let acknowledgedAt: Date?
    var acknowledgementChecks: [String: Bool]? = nil
    let adminNotes: String?
    var assignedByAdminUserID: String? = nil
    var assignedByAdminDisplayName: String = "Admin"

    var isAcknowledged: Bool { acknowledgedAt != nil }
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
            return "Waiting for assignment"
        case .ready:
            return "Ready"
        case .active:
            return "Shift active"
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
    var operationalReason: String?
    var operationalStatusUpdatedAt: Date?
    var assignmentID: String? = nil
    var locationSharingStatus: String = "sharing"
    var pausedAt: Date?
    var pauseReason: String?
    var totalPausedSeconds: Int = 0

    var isLocationSharingPaused: Bool { locationSharingStatus == "paused" }
}

enum DriverOperationalReason: String, Codable, CaseIterable, Identifiable, Equatable {
    case traffic
    case roadClosure = "road_closure"
    case passengerLoading = "passenger_loading"
    case policeActivity = "police_activity"
    case weather
    case other
    case breakTime = "break"
    case endOfShift = "end_of_shift"
    case vehicleIssue = "vehicle_issue"
    case fuel
    case adminInstruction = "admin_instruction"
    case mechanicalIssue = "mechanical_issue"
    case tireIssue = "tire_issue"
    case overheating
    case collision

    var id: String { rawValue }
    var displayName: String { rawValue.replacingOccurrences(of: "_", with: " ").capitalized }

    static func options(for status: DriverOperationalStatus) -> [DriverOperationalReason] {
        switch status {
        case .delayed:
            return [.traffic, .roadClosure, .passengerLoading, .policeActivity, .weather, .other]
        case .outOfService:
            return [.breakTime, .endOfShift, .vehicleIssue, .fuel, .adminInstruction, .other]
        case .breakdown:
            return [.mechanicalIssue, .tireIssue, .overheating, .collision, .vehicleIssue, .other]
        default:
            return []
        }
    }
}

struct DriverPreTripCheck: Equatable {
    let id: String
    let assignmentID: String
    let vehicleID: String
    let checks: [String: Bool]
    let passed: Bool
    let notes: String?
    let completedAt: Date
}

struct DriverRouteChangeRequest: Identifiable, Equatable {
    let id: String
    let currentAssignmentID: String?
    let requestedRoute: BusRoute
    let reason: String
    let driverNote: String?
    let status: String
    let adminNote: String?
    let resultingAssignmentID: String?
    let createdAt: Date
    let reviewedAt: Date?
}

struct DriverRouteIssue: Identifiable, Equatable {
    let id: String
    let tripID: String?
    let routeID: String
    let category: String
    let description: String
    let latitude: Double?
    let longitude: Double?
    let status: String
    let adminNote: String?
    let createdAt: Date
    let reviewedAt: Date?
}

struct DriverShiftSummary: Equatable {
    let tripCount: Int
    let completedTripCount: Int
    let totalServiceSeconds: Int
    let lastTripEndedAt: Date?

    static let empty = DriverShiftSummary(tripCount: 0, completedTripCount: 0, totalServiceSeconds: 0, lastTripEndedAt: nil)
}
