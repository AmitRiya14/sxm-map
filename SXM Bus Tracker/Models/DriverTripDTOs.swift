import Foundation

struct DriverVehicleDTO: Codable, Equatable {
    let id: String
    let vehicleCode: String
    let displayName: String
    
    enum CodingKeys: String, CodingKey {
        case id
        case vehicleCode = "vehicle_code"
        case displayName = "display_name"
    }
    
    var assignment: DriverVehicleAssignment {
        DriverVehicleAssignment(id: id, vehicleCode: vehicleCode, displayName: displayName)
    }
}

struct DriverRouteDTO: Codable, Equatable {
    let id: String
    let displayName: String
    let originName: String
    let destinationName: String
    let direction: String
    let color: String
    let isActive: Bool
    var driverNotes: String? = nil
    var turnaroundInstructions: String? = nil
    var serviceStatus: String? = nil
    var serviceStatusReason: String? = nil
    
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case originName = "origin_name"
        case destinationName = "destination_name"
        case direction
        case color
        case isActive = "is_active"
        case driverNotes = "driver_notes"
        case turnaroundInstructions = "turnaround_instructions"
        case serviceStatus = "service_status"
        case serviceStatusReason = "service_status_reason"
    }
    
    var route: BusRoute {
        BusRoute(
            id: id,
            routeID: id,
            routeGroupID: "",
            name: displayName,
            displayName: displayName,
            originName: originName,
            destinationName: destinationName,
            originDestinationID: nil,
            terminalDestinationID: nil,
            colorHex: color,
            direction: direction,
            isActive: isActive,
            loops: false,
            reverseRouteID: nil,
            destinationIDs: [],
            driverNotes: driverNotes,
            turnaroundInstructions: turnaroundInstructions,
            serviceStatus: serviceStatus ?? "active",
            serviceStatusReason: serviceStatusReason
        )
    }
}

struct DriverTripDTO: Codable, Equatable {
    let id: String
    let driverUserID: String
    let vehicle: DriverVehicleDTO
    let route: DriverRouteDTO
    let status: String
    let startedAt: Date
    let endedAt: Date?
    let lastLocationAt: Date?
    let operationalStatus: DriverOperationalStatus?
    let passengerNote: String?
    var operationalReason: String? = nil
    let operationalStatusUpdatedAt: Date?
    var assignmentID: String? = nil
    let locationSharingStatus: String?
    let pausedAt: Date?
    let pauseReason: String?
    let totalPausedSeconds: Int?
    
    enum CodingKeys: String, CodingKey {
        case id
        case driverUserID = "driver_user_id"
        case vehicle
        case route
        case status
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case lastLocationAt = "last_location_at"
        case operationalStatus = "operational_status"
        case passengerNote = "passenger_note"
        case operationalReason = "operational_reason"
        case operationalStatusUpdatedAt = "operational_status_updated_at"
        case assignmentID = "assignment_id"
        case locationSharingStatus = "location_sharing_status"
        case pausedAt = "paused_at"
        case pauseReason = "pause_reason"
        case totalPausedSeconds = "total_paused_seconds"
    }
    
    func session(driver: DriverProfile) -> DriverTripSession {
        DriverTripSession(
            id: id,
            driver: driver,
            vehicle: vehicle.assignment,
            route: route.route,
            startedAt: startedAt,
            endedAt: endedAt,
            lastLocationAt: lastLocationAt,
            operationalStatus: operationalStatus ?? .inService,
            passengerNote: passengerNote,
            operationalReason: operationalReason,
            operationalStatusUpdatedAt: operationalStatusUpdatedAt,
            assignmentID: assignmentID,
            locationSharingStatus: locationSharingStatus ?? "sharing",
            pausedAt: pausedAt,
            pauseReason: pauseReason,
            totalPausedSeconds: totalPausedSeconds ?? 0
        )
    }
}

struct DriverAssignmentDTO: Codable, Equatable {
    let id: String
    let driverUserID: String
    let driverDisplayName: String
    let vehicle: DriverVehicleDTO
    let route: DriverRouteDTO
    let assignmentType: String
    let status: String
    let effectiveFrom: Date
    let effectiveUntil: Date?
    let assignedAt: Date
    let driverAcknowledgedAt: Date?
    var acknowledgementChecks: [String: Bool]? = nil
    let adminNotes: String?
    var assignedByAdminUserID: String? = nil
    var assignedByAdminDisplayName: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, vehicle, route, status
        case driverUserID = "driver_user_id"
        case driverDisplayName = "driver_display_name"
        case assignmentType = "assignment_type"
        case effectiveFrom = "effective_from"
        case effectiveUntil = "effective_until"
        case assignedAt = "assigned_at"
        case driverAcknowledgedAt = "driver_acknowledged_at"
        case acknowledgementChecks = "acknowledgement_checks"
        case adminNotes = "admin_notes"
        case assignedByAdminUserID = "assigned_by_admin_user_id"
        case assignedByAdminDisplayName = "assigned_by_admin_display_name"
    }

    var assignment: DriverRouteAssignment {
        DriverRouteAssignment(
            id: id, driverUserID: driverUserID, driverDisplayName: driverDisplayName,
            vehicle: vehicle.assignment, route: route.route, assignmentType: assignmentType,
            status: status, effectiveFrom: effectiveFrom, effectiveUntil: effectiveUntil,
            assignedAt: assignedAt, acknowledgedAt: driverAcknowledgedAt,
            acknowledgementChecks: acknowledgementChecks, adminNotes: adminNotes,
            assignedByAdminUserID: assignedByAdminUserID,
            assignedByAdminDisplayName: assignedByAdminDisplayName ?? "Admin"
        )
    }
}

struct ActiveDriverTripResponseDTO: Codable, Equatable {
    let trip: DriverTripDTO?
}

struct DriverShiftSummaryDTO: Codable, Equatable {
    let tripCount: Int
    let completedTripCount: Int
    let totalServiceSeconds: Int
    let lastTripEndedAt: Date?

    enum CodingKeys: String, CodingKey {
        case tripCount = "trip_count"
        case completedTripCount = "completed_trip_count"
        case totalServiceSeconds = "total_service_seconds"
        case lastTripEndedAt = "last_trip_ended_at"
    }

    var summary: DriverShiftSummary {
        DriverShiftSummary(tripCount: tripCount, completedTripCount: completedTripCount, totalServiceSeconds: totalServiceSeconds, lastTripEndedAt: lastTripEndedAt)
    }
}

struct DriverTripHistoryResponseDTO: Codable, Equatable {
    let trips: [DriverTripDTO]
    let summary: DriverShiftSummaryDTO
}

struct StartDriverTripRequestDTO: Codable, Equatable {
    let assignmentID: String
    
    enum CodingKeys: String, CodingKey {
        case assignmentID = "assignment_id"
    }
}

struct PauseDriverTripRequestDTO: Codable, Equatable { let reason: String }

struct DriverLocationEventDTO: Codable, Equatable, Identifiable {
    var id: String { clientEventID }
    let clientEventID: String
    let latitude: Double
    let longitude: Double
    let horizontalAccuracy: Double
    let speed: Double?
    let heading: Double?
    let recordedAt: Date
    
    enum CodingKeys: String, CodingKey {
        case clientEventID = "client_event_id"
        case latitude
        case longitude
        case horizontalAccuracy = "horizontal_accuracy"
        case speed
        case heading
        case recordedAt = "recorded_at"
    }
}

struct DriverLocationUploadRequestDTO: Codable, Equatable {
    let events: [DriverLocationEventDTO]
}

struct DriverLocationUploadResponseDTO: Codable, Equatable {
    let acceptedEventIDs: [String]
    let duplicateEventIDs: [String]
    
    enum CodingKeys: String, CodingKey {
        case acceptedEventIDs = "accepted_event_ids"
        case duplicateEventIDs = "duplicate_event_ids"
    }
}

struct EndDriverTripRequestDTO: Codable, Equatable {
    let finalLocation: DriverLocationEventDTO?
    
    enum CodingKeys: String, CodingKey {
        case finalLocation = "final_location"
    }
}

struct DriverOperationalStatusUpdateRequestDTO: Codable, Equatable {
    let status: DriverOperationalStatus
    var reason: String? = nil
    let passengerNote: String?
    
    enum CodingKeys: String, CodingKey {
        case status
        case reason
        case passengerNote = "passenger_note"
    }
}

struct DriverAssignmentAcknowledgementRequestDTO: Codable, Equatable {
    let correctVehicle: Bool
    let correctRoute: Bool
    let correctDirection: Bool
    let destinationSign: Bool
    let startingPoint: Bool
    let notesReviewed: Bool

    enum CodingKeys: String, CodingKey {
        case correctVehicle = "correct_vehicle"
        case correctRoute = "correct_route"
        case correctDirection = "correct_direction"
        case destinationSign = "destination_sign"
        case startingPoint = "starting_point"
        case notesReviewed = "notes_reviewed"
    }
}

struct DriverPreTripCheckRequestDTO: Codable, Equatable {
    let correctAssignedVehicle: Bool
    let gpsPermissionAvailable: Bool
    let mobileDataConnected: Bool
    let phoneCharging: Bool
    let vehicleOperational: Bool
    let destinationSignDisplayed: Bool
    let emergencyContactAvailable: Bool
    let notes: String?

    enum CodingKeys: String, CodingKey {
        case correctAssignedVehicle = "correct_assigned_vehicle"
        case gpsPermissionAvailable = "gps_permission_available"
        case mobileDataConnected = "mobile_data_connected"
        case phoneCharging = "phone_charging"
        case vehicleOperational = "vehicle_operational"
        case destinationSignDisplayed = "destination_sign_displayed"
        case emergencyContactAvailable = "emergency_contact_available"
        case notes
    }
}

struct DriverPreTripCheckDTO: Codable, Equatable {
    let id: String
    let assignmentID: String
    let vehicleID: String
    let checks: [String: Bool]
    let passed: Bool
    let notes: String?
    let completedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, checks, passed, notes
        case assignmentID = "assignment_id"
        case vehicleID = "vehicle_id"
        case completedAt = "completed_at"
    }

    var check: DriverPreTripCheck {
        DriverPreTripCheck(id: id, assignmentID: assignmentID, vehicleID: vehicleID,
                           checks: checks, passed: passed, notes: notes, completedAt: completedAt)
    }
}

struct DriverRouteChangeCreateDTO: Codable, Equatable {
    let requestedRouteID: String
    let reason: String
    let driverNote: String?
    enum CodingKeys: String, CodingKey {
        case requestedRouteID = "requested_route_id"
        case reason
        case driverNote = "driver_note"
    }
}

struct DriverRouteChangeDTO: Codable, Equatable {
    let id: String
    let currentAssignmentID: String?
    let requestedRoute: DriverRouteDTO
    let reason: String
    let driverNote: String?
    let status: String
    let adminNote: String?
    let resultingAssignmentID: String?
    let createdAt: Date
    let reviewedAt: Date?
    enum CodingKeys: String, CodingKey {
        case id, reason, status
        case currentAssignmentID = "current_assignment_id"
        case requestedRoute = "requested_route"
        case driverNote = "driver_note"
        case adminNote = "admin_note"
        case resultingAssignmentID = "resulting_assignment_id"
        case createdAt = "created_at"
        case reviewedAt = "reviewed_at"
    }
    var request: DriverRouteChangeRequest {
        DriverRouteChangeRequest(id: id, currentAssignmentID: currentAssignmentID,
                                 requestedRoute: requestedRoute.route, reason: reason,
                                 driverNote: driverNote, status: status, adminNote: adminNote,
                                 resultingAssignmentID: resultingAssignmentID,
                                 createdAt: createdAt, reviewedAt: reviewedAt)
    }
}

struct DriverRouteIssueCreateDTO: Codable, Equatable {
    let tripID: String?
    let routeID: String
    let category: String
    let description: String
    let latitude: Double?
    let longitude: Double?
    enum CodingKeys: String, CodingKey {
        case tripID = "trip_id"
        case routeID = "route_id"
        case category, description, latitude, longitude
    }
}

struct DriverRouteIssueDTO: Codable, Equatable {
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
    enum CodingKeys: String, CodingKey {
        case id, category, description, latitude, longitude, status
        case tripID = "trip_id"
        case routeID = "route_id"
        case adminNote = "admin_note"
        case createdAt = "created_at"
        case reviewedAt = "reviewed_at"
    }
    var issue: DriverRouteIssue {
        DriverRouteIssue(id: id, tripID: tripID, routeID: routeID, category: category,
                         description: description, latitude: latitude, longitude: longitude,
                         status: status, adminNote: adminNote, createdAt: createdAt, reviewedAt: reviewedAt)
    }
}
