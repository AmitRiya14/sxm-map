import Combine
import Foundation

@MainActor
final class AdminViewModel: ObservableObject {
    @Published private(set) var routes: [BusRoute]
    @Published private(set) var pickupPoints: [PickupPoint]
    @Published private(set) var transfers: [RouteTransfer]
    @Published private(set) var destinations: [Destination] = []
    @Published private(set) var routeGroups: [RouteGroup] = []
    @Published private(set) var dataSource: TransitNetworkSource = .bundled
    @Published private(set) var dataVersion = "bundled-demo-v1"
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var isDemoOnly = true
    @Published private(set) var operationsSummary: AdminOperationsSummary?
    @Published private(set) var operationsErrorMessage: String?
    @Published private(set) var isRefreshingOperations = false
    @Published private(set) var operationTrips: [AdminTripSummary] = []
    @Published private(set) var isRefreshingTrips = false
    @Published private(set) var passengerReports: [AdminPassengerReport] = []
    @Published private(set) var isRefreshingPassengerReports = false
    @Published private(set) var passengerReportsErrorMessage: String?
    let drivers: [DriverProfile]
    let demoVehicles: [DriverVehicleAssignment]
    private var operationsService: (any AdminOperationsProviding)?
    
    init(
        routes: [BusRoute]? = nil,
        pickupPoints: [PickupPoint]? = nil,
        transfers: [RouteTransfer]? = nil,
        drivers: [DriverProfile]? = nil,
        demoVehicles: [DriverVehicleAssignment]? = nil
    ) {
        self.routes = routes ?? RouteDataLoader.loadBundledRoutes()
        self.pickupPoints = pickupPoints ?? RouteDataLoader.loadBundledPickupPoints()
        self.transfers = transfers ?? TransferCatalog.loadBundledTransfers()
        self.drivers = drivers ?? [
            DriverProfile(id: "demo-driver-1", displayName: "Demo Driver"),
            DriverProfile(id: "demo-driver-2", displayName: "Relief Demo Driver")
        ]
        self.demoVehicles = demoVehicles ?? DriverViewModel.defaultVehicles
    }

    func applyNetworkResult(_ result: TransitNetworkResult) {
        routes = result.network.routes.filter(\.isActive)
        pickupPoints = result.network.pickupPoints.filter(\.isActive)
        transfers = result.network.transfers.filter(\.isActive)
        destinations = result.network.destinations.filter(\.isAvailable)
        routeGroups = result.network.routeGroups.filter(\.isActive)
        dataSource = result.source
        dataVersion = result.network.dataVersion
        lastUpdatedAt = result.network.lastUpdatedAt
        isDemoOnly = result.network.isDemoOnly
    }
    
    func configureOperationsService(_ service: any AdminOperationsProviding) {
        guard operationsService == nil else {
            return
        }
        operationsService = service
    }
    
    func refreshOperations() async {
        guard !isRefreshingOperations else {
            return
        }
        guard let operationsService else {
            return
        }
        
        isRefreshingOperations = true
        operationsErrorMessage = nil
        defer { isRefreshingOperations = false }
        
        do {
            operationsSummary = try await operationsService.fetchSummary()
        } catch {
            operationsErrorMessage = error.localizedDescription
        }
    }
    
    func expireStaleTrip(_ tripID: String) async {
        guard let operationsService else {
            return
        }
        do {
            _ = try await operationsService.expireStaleTrip(tripID: tripID)
            await refreshOperations()
        } catch {
            operationsErrorMessage = error.localizedDescription
        }
    }
    
    func refreshTrips(filter: AdminTripFilter = .all) async {
        guard !isRefreshingTrips else {
            return
        }
        guard let operationsService else {
            return
        }
        isRefreshingTrips = true
        operationsErrorMessage = nil
        defer { isRefreshingTrips = false }
        do {
            operationTrips = try await operationsService.fetchTrips(filter: filter)
        } catch {
            operationsErrorMessage = error.localizedDescription
        }
    }
    
    func refreshPassengerReports(status: PassengerReportReviewStatus? = nil) async {
        guard !isRefreshingPassengerReports, let operationsService else {
            return
        }
        isRefreshingPassengerReports = true
        passengerReportsErrorMessage = nil
        defer { isRefreshingPassengerReports = false }
        do {
            passengerReports = try await operationsService.fetchPassengerReports(status: status)
        } catch {
            passengerReportsErrorMessage = error.localizedDescription
        }
    }
    
    func updatePassengerReport(_ reportID: String, status: PassengerReportReviewStatus, adminNote: String?) async {
        guard let operationsService else {
            return
        }
        do {
            let updated = try await operationsService.updatePassengerReport(reportID: reportID, status: status, adminNote: adminNote)
            if let index = passengerReports.firstIndex(where: { $0.id == updated.id }) {
                passengerReports[index] = updated
            }
        } catch {
            passengerReportsErrorMessage = error.localizedDescription
        }
    }
    
    var totalDemoRoutes: Int {
        routes.count
    }
    
    var activeDirectionSpecificRoutes: Int {
        routes.filter(\.isActive).count
    }
    
    var demoPickupPoints: Int {
        pickupPoints.count
    }
    
    var activeMockVehicles: Int {
        demoVehicles.count
    }
    
    var demoDrivers: Int {
        drivers.count
    }
    
    var activeTrips: Int {
        0
    }
}

@MainActor
protocol AdminOperationsProviding {
    func fetchSummary() async throws -> AdminOperationsSummary
    func fetchTrips(filter: AdminTripFilter) async throws -> [AdminTripSummary]
    func expireStaleTrip(tripID: String) async throws -> ExpireStaleTripResponse
    func fetchPassengerReports(status: PassengerReportReviewStatus?) async throws -> [AdminPassengerReport]
    func updatePassengerReport(reportID: String, status: PassengerReportReviewStatus, adminNote: String?) async throws -> AdminPassengerReport
}

struct RESTAdminOperationsService: AdminOperationsProviding {
    let baseURL: URL
    let client: AuthenticatedAPIClient
    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
    
    func fetchSummary() async throws -> AdminOperationsSummary {
        let dto: AdminOperationsSummaryDTO = try await client.send(request(path: "operations/summary"))
        return dto.summary
    }
    
    func expireStaleTrip(tripID: String) async throws -> ExpireStaleTripResponse {
        let dto: ExpireStaleTripResponseDTO = try await client.send(request(path: "operations/stale-trips/\(tripID)/expire", method: "POST"))
        return ExpireStaleTripResponse(tripID: dto.tripID, expired: dto.expired, reason: dto.reason)
    }
    
    func fetchTrips(filter: AdminTripFilter) async throws -> [AdminTripSummary] {
        var request = request(path: "operations/trips")
        if let statusValue = filter.statusQueryValue,
           var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false) {
            components.queryItems = [URLQueryItem(name: "status", value: statusValue)]
            request.url = components.url
        }
        let dto: AdminTripsResponseDTO = try await client.send(request)
        return dto.trips.map(\.summary)
    }
    
    func fetchPassengerReports(status: PassengerReportReviewStatus?) async throws -> [AdminPassengerReport] {
        var request = request(path: "passenger-reports")
        if let status,
           var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false) {
            components.queryItems = [URLQueryItem(name: "status", value: status.rawValue)]
            request.url = components.url
        }
        let dto: AdminPassengerReportsResponseDTO = try await client.send(request)
        return dto.reports.map(\.report)
    }
    
    func updatePassengerReport(reportID: String, status: PassengerReportReviewStatus, adminNote: String?) async throws -> AdminPassengerReport {
        let body = AdminPassengerReportUpdateDTO(status: status, adminNote: adminNote)
        var request = request(path: "passenger-reports/\(reportID)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminPassengerReportDTO = try await client.send(request)
        return dto.report
    }
    
    private func request(path: String, method: String = "GET") -> URLRequest {
        let url = path.split(separator: "/").reduce(
            baseURL
                .appendingPathComponent("api")
                .appendingPathComponent("v1")
                .appendingPathComponent("admin")
        ) { url, component in
            url.appendingPathComponent(String(component))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

enum AdminTripFilter: String, CaseIterable, Identifiable {
    case all
    case active
    case stale
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .all: return "All"
        case .active: return "Active"
        case .stale: return "Stale"
        }
    }
    
    var statusQueryValue: String? {
        switch self {
        case .all: return nil
        case .active: return "active"
        case .stale: return "stale"
        }
    }
}

struct AdminOperationsSummary: Equatable {
    let serverTime: Date
    let databaseReachable: Bool
    let activeTripCount: Int
    let liveVehicleCount: Int
    let staleTripCount: Int
    let vehiclesMissingRecentUpdatesCount: Int
    let locationEventsRecentCount: Int
    let fleetLastLocationAt: Date?
    let activeRouteCount: Int
    let activeVehicleCount: Int
    let refreshedAt: Date
}

struct ExpireStaleTripResponse: Equatable {
    let tripID: String
    let expired: Bool
    let reason: String
}

struct AdminTripSummary: Identifiable, Equatable {
    var id: String { tripID }
    let tripID: String
    let vehicleID: String
    let vehicleCode: String
    let routeID: String
    let routeDisplayName: String
    let status: String
    let freshnessStatus: String
    let startedAt: Date
    let endedAt: Date?
    let lastLocationAt: Date?
    let serverLastReceivedAt: Date?
    let locationAgeSeconds: Int?
    let visibleToPassengers: Bool
    let expirationAllowed: Bool
    let driverDisplayIdentifier: String?
}

enum PassengerReportReviewStatus: String, Codable, CaseIterable, Identifiable {
    case new
    case reviewing
    case resolved
    case dismissed
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .new: return "New"
        case .reviewing: return "Reviewing"
        case .resolved: return "Resolved"
        case .dismissed: return "Dismissed"
        }
    }
}

struct AdminPassengerReport: Identifiable, Equatable {
    let id: String
    let category: PassengerReportCategory
    let description: String
    let contactEmail: String?
    let routeID: String?
    let pickupID: String?
    let vehicleID: String?
    let tripID: String?
    let serviceAlertID: String?
    let source: String?
    let appVersion: String?
    let appEnvironment: String?
    let status: PassengerReportReviewStatus
    let createdAt: Date
    let reviewedAt: Date?
    let resolvedAt: Date?
    let adminNote: String?
}

struct AdminPassengerReportsResponseDTO: Decodable, Equatable {
    let reports: [AdminPassengerReportDTO]
}

struct AdminPassengerReportDTO: Decodable, Equatable {
    let id: String
    let category: PassengerReportCategory
    let description: String
    let contactEmail: String?
    let routeID: String?
    let pickupID: String?
    let vehicleID: String?
    let tripID: String?
    let serviceAlertID: String?
    let source: String?
    let appVersion: String?
    let appEnvironment: String?
    let status: PassengerReportReviewStatus
    let createdAt: Date
    let reviewedAt: Date?
    let resolvedAt: Date?
    let adminNote: String?
    
    enum CodingKeys: String, CodingKey {
        case id
        case category
        case description
        case contactEmail = "contact_email"
        case routeID = "route_id"
        case pickupID = "pickup_id"
        case vehicleID = "vehicle_id"
        case tripID = "trip_id"
        case serviceAlertID = "service_alert_id"
        case source
        case appVersion = "app_version"
        case appEnvironment = "app_environment"
        case status
        case createdAt = "created_at"
        case reviewedAt = "reviewed_at"
        case resolvedAt = "resolved_at"
        case adminNote = "admin_note"
    }
    
    var report: AdminPassengerReport {
        AdminPassengerReport(
            id: id,
            category: category,
            description: description,
            contactEmail: contactEmail,
            routeID: routeID,
            pickupID: pickupID,
            vehicleID: vehicleID,
            tripID: tripID,
            serviceAlertID: serviceAlertID,
            source: source,
            appVersion: appVersion,
            appEnvironment: appEnvironment,
            status: status,
            createdAt: createdAt,
            reviewedAt: reviewedAt,
            resolvedAt: resolvedAt,
            adminNote: adminNote
        )
    }
}

struct AdminPassengerReportUpdateDTO: Encodable, Equatable {
    let status: PassengerReportReviewStatus
    let adminNote: String?
    
    enum CodingKeys: String, CodingKey {
        case status
        case adminNote = "admin_note"
    }
}

struct AdminTripsResponseDTO: Decodable, Equatable {
    let trips: [AdminTripSummaryDTO]
}

struct AdminTripSummaryDTO: Decodable, Equatable {
    let tripID: String
    let vehicleID: String
    let vehicleCode: String
    let routeID: String
    let routeDisplayName: String
    let status: String
    let freshnessStatus: String
    let startedAt: Date
    let endedAt: Date?
    let lastLocationAt: Date?
    let serverLastReceivedAt: Date?
    let locationAgeSeconds: Int?
    let visibleToPassengers: Bool
    let expirationAllowed: Bool
    let driverDisplayIdentifier: String?
    
    enum CodingKeys: String, CodingKey {
        case tripID = "trip_id"
        case vehicleID = "vehicle_id"
        case vehicleCode = "vehicle_code"
        case routeID = "route_id"
        case routeDisplayName = "route_display_name"
        case status
        case freshnessStatus = "freshness_status"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case lastLocationAt = "last_location_at"
        case serverLastReceivedAt = "server_last_received_at"
        case locationAgeSeconds = "location_age_seconds"
        case visibleToPassengers = "visible_to_passengers"
        case expirationAllowed = "expiration_allowed"
        case driverDisplayIdentifier = "driver_display_identifier"
    }
    
    var summary: AdminTripSummary {
        AdminTripSummary(
            tripID: tripID,
            vehicleID: vehicleID,
            vehicleCode: vehicleCode,
            routeID: routeID,
            routeDisplayName: routeDisplayName,
            status: status,
            freshnessStatus: freshnessStatus,
            startedAt: startedAt,
            endedAt: endedAt,
            lastLocationAt: lastLocationAt,
            serverLastReceivedAt: serverLastReceivedAt,
            locationAgeSeconds: locationAgeSeconds,
            visibleToPassengers: visibleToPassengers,
            expirationAllowed: expirationAllowed,
            driverDisplayIdentifier: driverDisplayIdentifier
        )
    }
}

struct AdminOperationsSummaryDTO: Decodable, Equatable {
    let serverTime: Date
    let databaseReachable: Bool
    let activeTripCount: Int
    let liveVehicleCount: Int
    let staleTripCount: Int
    let vehiclesMissingRecentUpdatesCount: Int
    let locationEventsRecentCount: Int
    let fleetLastLocationAt: Date?
    let activeRouteCount: Int
    let activeVehicleCount: Int
    
    enum CodingKeys: String, CodingKey {
        case serverTime = "server_time"
        case databaseReachable = "database_reachable"
        case activeTripCount = "active_trip_count"
        case liveVehicleCount = "live_vehicle_count"
        case staleTripCount = "stale_trip_count"
        case vehiclesMissingRecentUpdatesCount = "vehicles_missing_recent_updates_count"
        case locationEventsRecentCount = "location_events_recent_count"
        case fleetLastLocationAt = "fleet_last_location_at"
        case activeRouteCount = "active_route_count"
        case activeVehicleCount = "active_vehicle_count"
    }
    
    var summary: AdminOperationsSummary {
        AdminOperationsSummary(
            serverTime: serverTime,
            databaseReachable: databaseReachable,
            activeTripCount: activeTripCount,
            liveVehicleCount: liveVehicleCount,
            staleTripCount: staleTripCount,
            vehiclesMissingRecentUpdatesCount: vehiclesMissingRecentUpdatesCount,
            locationEventsRecentCount: locationEventsRecentCount,
            fleetLastLocationAt: fleetLastLocationAt,
            activeRouteCount: activeRouteCount,
            activeVehicleCount: activeVehicleCount,
            refreshedAt: Date()
        )
    }
}

struct ExpireStaleTripResponseDTO: Decodable, Equatable {
    let tripID: String
    let expired: Bool
    let reason: String
    
    enum CodingKeys: String, CodingKey {
        case tripID = "trip_id"
        case expired
        case reason
    }
}
