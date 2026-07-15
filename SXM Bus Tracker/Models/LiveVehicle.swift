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
    let serverReceivedAt: Date?
    let tripID: String?
    let operationalStatus: DriverOperationalStatus
    let passengerNote: String?
    let operationalStatusUpdatedAt: Date?
    
    init(
        id: String,
        vehicleID: String,
        publicVehicleCode: String,
        routeID: String,
        latitude: Double,
        longitude: Double,
        heading: Double,
        speedMetresPerSecond: Double,
        status: String,
        lastSeenAt: Date,
        serverReceivedAt: Date? = nil,
        tripID: String? = nil,
        operationalStatus: DriverOperationalStatus = .inService,
        passengerNote: String? = nil,
        operationalStatusUpdatedAt: Date? = nil
    ) {
        self.id = id
        self.vehicleID = vehicleID
        self.publicVehicleCode = publicVehicleCode
        self.routeID = routeID
        self.latitude = latitude
        self.longitude = longitude
        self.heading = heading
        self.speedMetresPerSecond = speedMetresPerSecond
        self.status = status
        self.lastSeenAt = lastSeenAt
        self.serverReceivedAt = serverReceivedAt
        self.tripID = tripID
        self.operationalStatus = operationalStatus
        self.passengerNote = passengerNote
        self.operationalStatusUpdatedAt = operationalStatusUpdatedAt
    }
    
    var isStale: Bool {
        isStale(relativeTo: Date(), threshold: AppConfiguration.current.staleVehicleThreshold)
    }
    
    var secondsSinceLastSeen: TimeInterval {
        age(relativeTo: Date())
    }
    
    var hasValidCoordinate: Bool {
        latitude.isFinite
            && longitude.isFinite
            && (-90...90).contains(latitude)
            && (-180...180).contains(longitude)
    }
    
    func age(relativeTo date: Date) -> TimeInterval {
        max(0, date.timeIntervalSince(lastSeenAt))
    }
    
    func isStale(relativeTo date: Date, threshold: TimeInterval) -> Bool {
        age(relativeTo: date) > threshold
    }
    
    var isEligibleForNewBoarding: Bool {
        operationalStatus.isEligibleForNewBoarding && !isStale
    }
}
