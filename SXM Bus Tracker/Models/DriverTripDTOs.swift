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
    
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case originName = "origin_name"
        case destinationName = "destination_name"
        case direction
        case color
        case isActive = "is_active"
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
            destinationIDs: []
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
    let operationalStatusUpdatedAt: Date?
    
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
        case operationalStatusUpdatedAt = "operational_status_updated_at"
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
            operationalStatusUpdatedAt: operationalStatusUpdatedAt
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
    let vehicleID: String
    let routeID: String
    
    enum CodingKeys: String, CodingKey {
        case vehicleID = "vehicle_id"
        case routeID = "route_id"
    }
}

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
    let passengerNote: String?
    
    enum CodingKeys: String, CodingKey {
        case status
        case passengerNote = "passenger_note"
    }
}
