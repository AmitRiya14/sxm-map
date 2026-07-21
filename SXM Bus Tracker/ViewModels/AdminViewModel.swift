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
    @Published private(set) var dataVersion = "community-provisional-v1"
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var isDemoOnly = false
    @Published private(set) var operationsSummary: AdminOperationsSummary?
    @Published private(set) var operationsErrorMessage: String?
    @Published private(set) var isRefreshingOperations = false
    @Published private(set) var operationTrips: [AdminTripSummary] = []
    @Published private(set) var isRefreshingTrips = false
    @Published private(set) var passengerReports: [AdminPassengerReport] = []
    @Published private(set) var isRefreshingPassengerReports = false
    @Published private(set) var passengerReportsErrorMessage: String?
    @Published private(set) var driverAccounts: [AdminDriverAccount] = []
    @Published private(set) var isRefreshingDriverAccounts = false
    @Published private(set) var driverAccountsErrorMessage: String?
    @Published private(set) var fleetVehicles: [AdminFleetVehicle] = []
    @Published private(set) var managedVehicles: [AdminManagedVehicle] = []
    @Published private(set) var operationalStatistics: AdminOperationalStatistics?
    @Published private(set) var auditEntries: [AdminAuditEntry] = []
    let drivers: [DriverProfile]
    let availableVehicles: [DriverVehicleAssignment]
    private var operationsService: (any AdminOperationsProviding)?
    
    init(
        routes: [BusRoute]? = nil,
        pickupPoints: [PickupPoint]? = nil,
        transfers: [RouteTransfer]? = nil,
        drivers: [DriverProfile]? = nil,
        availableVehicles: [DriverVehicleAssignment]? = nil
    ) {
        self.routes = routes ?? RouteDataLoader.loadBundledRoutes()
        self.pickupPoints = pickupPoints ?? RouteDataLoader.loadBundledPickupPoints()
        self.transfers = transfers ?? TransferCatalog.loadBundledTransfers()
        self.drivers = drivers ?? [
            DriverProfile(id: "local-driver-1", displayName: "Local Driver"),
            DriverProfile(id: "local-driver-2", displayName: "Relief Driver")
        ]
        self.availableVehicles = availableVehicles ?? DriverViewModel.defaultVehicles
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

    func refreshDriverAccounts() async {
        guard !isRefreshingDriverAccounts, let operationsService else { return }
        isRefreshingDriverAccounts = true
        driverAccountsErrorMessage = nil
        defer { isRefreshingDriverAccounts = false }
        do {
            driverAccounts = try await operationsService.fetchDriverAccounts()
        } catch {
            driverAccountsErrorMessage = error.localizedDescription
        }
    }

    func createDriver(email: String, displayName: String) async -> Bool {
        guard let operationsService else { return false }
        driverAccountsErrorMessage = nil
        do {
            let created = try await operationsService.createDriver(email: email, displayName: displayName)
            driverAccounts.insert(created, at: 0)
            return true
        } catch {
            driverAccountsErrorMessage = error.localizedDescription
            return false
        }
    }

    func updateDriverStatus(_ driverID: String, status: AccountStatus) async {
        guard let operationsService else { return }
        do {
            let updated = try await operationsService.updateDriverStatus(driverID: driverID, status: status)
            if let index = driverAccounts.firstIndex(where: { $0.id == updated.id }) {
                driverAccounts[index] = updated
            }
            if status == .active { AppNotificationManager.shared.post(.driverApproval, title: "Driver approved", body: "\(updated.displayName) can now sign in.", identifier: "driver-approved-\(driverID)") }
        } catch {
            driverAccountsErrorMessage = error.localizedDescription
        }
    }

    func refreshFleetAndVehicles() async {
        guard let operationsService else { return }
        operationsErrorMessage = nil
        do {
            async let fleet = operationsService.fetchFleet()
            async let vehicles = operationsService.fetchVehicles()
            async let statistics = operationsService.fetchOperationalStatistics()
            fleetVehicles = try await fleet
            managedVehicles = try await vehicles
            operationalStatistics = try await statistics
        } catch {
            operationsErrorMessage = error.localizedDescription
        }
    }

    func createVehicle(id: String, code: String, displayName: String, driverID: String?) async -> Bool {
        guard let operationsService else { return false }
        do {
            let vehicle = try await operationsService.createVehicle(id: id, code: code, displayName: displayName, driverID: driverID)
            managedVehicles.append(vehicle)
            managedVehicles.sort { $0.vehicleCode < $1.vehicleCode }
            await refreshFleetAndVehicles()
            return true
        } catch {
            operationsErrorMessage = error.localizedDescription
            return false
        }
    }

    func updateVehicle(_ vehicleID: String, driverID: String?, clearAssignment: Bool, isActive: Bool) async {
        guard let operationsService else { return }
        do {
            _ = try await operationsService.updateVehicle(vehicleID: vehicleID, driverID: driverID, clearAssignment: clearAssignment, isActive: isActive)
            await refreshFleetAndVehicles()
            await refreshDriverAccounts()
        } catch {
            operationsErrorMessage = error.localizedDescription
        }
    }

    func refreshAuditHistory() async {
        guard let operationsService else { return }
        do { auditEntries = try await operationsService.fetchAuditHistory() }
        catch { operationsErrorMessage = error.localizedDescription }
    }
    
    var totalRoutes: Int {
        routes.count
    }
    
    var activeDirectionSpecificRoutes: Int {
        routes.filter(\.isActive).count
    }
    
    var boardingAreas: Int {
        pickupPoints.count
    }
    
    var activeMockVehicles: Int {
        availableVehicles.count
    }
    
    var availableDrivers: Int {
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
    func fetchDriverAccounts() async throws -> [AdminDriverAccount]
    func createDriver(email: String, displayName: String) async throws -> AdminDriverAccount
    func updateDriverStatus(driverID: String, status: AccountStatus) async throws -> AdminDriverAccount
    func fetchFleet() async throws -> [AdminFleetVehicle]
    func fetchVehicles() async throws -> [AdminManagedVehicle]
    func fetchOperationalStatistics() async throws -> AdminOperationalStatistics
    func createVehicle(id: String, code: String, displayName: String, driverID: String?) async throws -> AdminManagedVehicle
    func updateVehicle(vehicleID: String, driverID: String?, clearAssignment: Bool, isActive: Bool) async throws -> AdminManagedVehicle
    func fetchAuditHistory() async throws -> [AdminAuditEntry]
}

extension AdminOperationsProviding {
    func fetchDriverAccounts() async throws -> [AdminDriverAccount] { [] }
    func createDriver(email: String, displayName: String) async throws -> AdminDriverAccount { throw AuthenticationError.unauthorizedRoleAccess }
    func updateDriverStatus(driverID: String, status: AccountStatus) async throws -> AdminDriverAccount { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchFleet() async throws -> [AdminFleetVehicle] { [] }
    func fetchVehicles() async throws -> [AdminManagedVehicle] { [] }
    func fetchOperationalStatistics() async throws -> AdminOperationalStatistics { .empty }
    func createVehicle(id: String, code: String, displayName: String, driverID: String?) async throws -> AdminManagedVehicle { throw AuthenticationError.unauthorizedRoleAccess }
    func updateVehicle(vehicleID: String, driverID: String?, clearAssignment: Bool, isActive: Bool) async throws -> AdminManagedVehicle { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchAuditHistory() async throws -> [AdminAuditEntry] { [] }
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

    func fetchDriverAccounts() async throws -> [AdminDriverAccount] {
        let dto: AdminDriverAccountsResponseDTO = try await client.send(request(path: "drivers"))
        return dto.drivers.map(\.account)
    }

    func createDriver(email: String, displayName: String) async throws -> AdminDriverAccount {
        let body = AdminDriverCreateRequestDTO(email: email, displayName: displayName, assignedVehicleIDs: [])
        var request = request(path: "drivers", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminDriverAccountDTO = try await client.send(request)
        return dto.account
    }

    func updateDriverStatus(driverID: String, status: AccountStatus) async throws -> AdminDriverAccount {
        let body = AdminDriverStatusUpdateRequestDTO(accountStatus: status)
        var request = request(path: "drivers/\(driverID)/status", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminDriverAccountDTO = try await client.send(request)
        return dto.account
    }

    func fetchFleet() async throws -> [AdminFleetVehicle] {
        let dto: AdminFleetResponseDTO = try await client.send(request(path: "operations/fleet"))
        return dto.vehicles.map(\.vehicle)
    }

    func fetchVehicles() async throws -> [AdminManagedVehicle] {
        let dto: AdminVehiclesResponseDTO = try await client.send(request(path: "vehicles"))
        return dto.vehicles.map(\.vehicle)
    }

    func fetchOperationalStatistics() async throws -> AdminOperationalStatistics {
        let dto: AdminOperationalStatisticsDTO = try await client.send(request(path: "operations/statistics"))
        return dto.statistics
    }

    func createVehicle(id: String, code: String, displayName: String, driverID: String?) async throws -> AdminManagedVehicle {
        let body = AdminVehicleWriteRequestDTO(id: id, vehicleCode: code, displayName: displayName, assignedDriverUserID: driverID, isActive: true)
        var request = request(path: "vehicles", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminManagedVehicleDTO = try await client.send(request)
        return dto.vehicle
    }

    func updateVehicle(vehicleID: String, driverID: String?, clearAssignment: Bool, isActive: Bool) async throws -> AdminManagedVehicle {
        let body = AdminVehiclePatchRequestDTO(assignedDriverUserID: driverID, clearDriverAssignment: clearAssignment, isActive: isActive)
        var request = request(path: "vehicles/\(vehicleID)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminManagedVehicleDTO = try await client.send(request)
        return dto.vehicle
    }

    func fetchAuditHistory() async throws -> [AdminAuditEntry] {
        let dto: AdminAuditResponseDTO = try await client.send(request(path: "audit-logs"))
        return dto.entries.map(\.entry)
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

struct AdminDriverAccount: Identifiable, Equatable {
    let id: String
    let email: String
    let displayName: String
    let accountStatus: AccountStatus
    let assignedVehicleIDs: [String]
    let createdAt: Date
    let updatedAt: Date
    let lastLoginAt: Date?
}

struct AdminDriverAccountDTO: Codable, Equatable {
    let id: String
    let email: String
    let displayName: String
    let accountStatus: AccountStatus
    let assignedVehicleIDs: [String]
    let createdAt: Date
    let updatedAt: Date
    let lastLoginAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, email
        case displayName = "display_name"
        case accountStatus = "account_status"
        case assignedVehicleIDs = "assigned_vehicle_ids"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastLoginAt = "last_login_at"
    }

    var account: AdminDriverAccount {
        AdminDriverAccount(id: id, email: email, displayName: displayName, accountStatus: accountStatus, assignedVehicleIDs: assignedVehicleIDs, createdAt: createdAt, updatedAt: updatedAt, lastLoginAt: lastLoginAt)
    }
}

struct AdminDriverAccountsResponseDTO: Codable, Equatable {
    let drivers: [AdminDriverAccountDTO]
}

struct AdminDriverCreateRequestDTO: Codable, Equatable {
    let email: String
    let displayName: String
    let assignedVehicleIDs: [String]

    enum CodingKeys: String, CodingKey {
        case email
        case displayName = "display_name"
        case assignedVehicleIDs = "assigned_vehicle_ids"
    }
}

struct AdminDriverStatusUpdateRequestDTO: Codable, Equatable {
    let accountStatus: AccountStatus

    enum CodingKeys: String, CodingKey {
        case accountStatus = "account_status"
    }
}

struct AdminManagedVehicle: Identifiable, Equatable {
    let id: String
    let vehicleCode: String
    let displayName: String
    let assignedDriverUserID: String?
    let assignedDriverDisplayName: String?
    let isActive: Bool
}

struct AdminManagedVehicleDTO: Codable, Equatable {
    let id: String
    let vehicleCode: String
    let displayName: String
    let assignedDriverUserID: String?
    let assignedDriverDisplayName: String?
    let isActive: Bool
    enum CodingKeys: String, CodingKey {
        case id
        case vehicleCode = "vehicle_code"
        case displayName = "display_name"
        case assignedDriverUserID = "assigned_driver_user_id"
        case assignedDriverDisplayName = "assigned_driver_display_name"
        case isActive = "is_active"
    }
    var vehicle: AdminManagedVehicle { AdminManagedVehicle(id: id, vehicleCode: vehicleCode, displayName: displayName, assignedDriverUserID: assignedDriverUserID, assignedDriverDisplayName: assignedDriverDisplayName, isActive: isActive) }
}

struct AdminVehiclesResponseDTO: Codable { let vehicles: [AdminManagedVehicleDTO] }

struct AdminVehicleWriteRequestDTO: Codable {
    let id: String; let vehicleCode: String; let displayName: String; let assignedDriverUserID: String?; let isActive: Bool
    enum CodingKeys: String, CodingKey { case id; case vehicleCode = "vehicle_code"; case displayName = "display_name"; case assignedDriverUserID = "assigned_driver_user_id"; case isActive = "is_active" }
}

struct AdminVehiclePatchRequestDTO: Codable {
    let assignedDriverUserID: String?; let clearDriverAssignment: Bool; let isActive: Bool
    enum CodingKeys: String, CodingKey { case assignedDriverUserID = "assigned_driver_user_id"; case clearDriverAssignment = "clear_driver_assignment"; case isActive = "is_active" }
}

struct AdminFleetVehicle: Identifiable, Equatable {
    var id: String { vehicleID }
    let vehicleID: String; let vehicleCode: String; let displayName: String; let fleetStatus: String
    let operationalStatus: String?; let routeID: String?; let routeDisplayName: String?
    let latitude: Double?; let longitude: Double?; let lastReceivedAt: Date?; let assignedDriverDisplayName: String?
}

struct AdminFleetVehicleDTO: Codable {
    let vehicleID: String; let vehicleCode: String; let displayName: String; let fleetStatus: String
    let operationalStatus: String?; let routeID: String?; let routeDisplayName: String?
    let latitude: Double?; let longitude: Double?; let lastReceivedAt: Date?; let assignedDriverDisplayName: String?
    enum CodingKeys: String, CodingKey { case vehicleID = "vehicle_id"; case vehicleCode = "vehicle_code"; case displayName = "display_name"; case fleetStatus = "fleet_status"; case operationalStatus = "operational_status"; case routeID = "route_id"; case routeDisplayName = "route_display_name"; case latitude, longitude; case lastReceivedAt = "last_received_at"; case assignedDriverDisplayName = "assigned_driver_display_name" }
    var vehicle: AdminFleetVehicle { AdminFleetVehicle(vehicleID: vehicleID, vehicleCode: vehicleCode, displayName: displayName, fleetStatus: fleetStatus, operationalStatus: operationalStatus, routeID: routeID, routeDisplayName: routeDisplayName, latitude: latitude, longitude: longitude, lastReceivedAt: lastReceivedAt, assignedDriverDisplayName: assignedDriverDisplayName) }
}
struct AdminFleetResponseDTO: Codable { let vehicles: [AdminFleetVehicleDTO] }

struct AdminOperationalStatistics: Equatable {
    let generatedAt: Date; let totalTrips: Int; let completedTrips: Int; let activeTrips: Int; let totalLocationEvents: Int; let activeRoutesWithService: Int; let activeRouteCount: Int; let routeCoveragePercent: Double
    static let empty = AdminOperationalStatistics(generatedAt: .distantPast, totalTrips: 0, completedTrips: 0, activeTrips: 0, totalLocationEvents: 0, activeRoutesWithService: 0, activeRouteCount: 0, routeCoveragePercent: 0)
}
struct AdminOperationalStatisticsDTO: Codable {
    let generatedAt: Date; let totalTrips: Int; let completedTrips: Int; let activeTrips: Int; let totalLocationEvents: Int; let activeRoutesWithService: Int; let activeRouteCount: Int; let routeCoveragePercent: Double
    enum CodingKeys: String, CodingKey { case generatedAt = "generated_at"; case totalTrips = "total_trips"; case completedTrips = "completed_trips"; case activeTrips = "active_trips"; case totalLocationEvents = "total_location_events"; case activeRoutesWithService = "active_routes_with_service"; case activeRouteCount = "active_route_count"; case routeCoveragePercent = "route_coverage_percent" }
    var statistics: AdminOperationalStatistics { AdminOperationalStatistics(generatedAt: generatedAt, totalTrips: totalTrips, completedTrips: completedTrips, activeTrips: activeTrips, totalLocationEvents: totalLocationEvents, activeRoutesWithService: activeRoutesWithService, activeRouteCount: activeRouteCount, routeCoveragePercent: routeCoveragePercent) }
}

struct AdminAuditEntry: Identifiable, Equatable { let id: String; let actorName: String; let action: String; let targetType: String; let targetID: String?; let details: String?; let createdAt: Date }
private struct AdminAuditResponseDTO: Decodable { let entries: [AdminAuditEntryDTO] }
private struct AdminAuditEntryDTO: Decodable {
    let id: String; let actorName: String; let action: String; let targetType: String; let targetID: String?; let details: String?; let createdAt: Date
    enum CodingKeys: String, CodingKey { case id, action, details; case actorName = "actor_name"; case targetType = "target_type"; case targetID = "target_id"; case createdAt = "created_at" }
    var entry: AdminAuditEntry { .init(id: id, actorName: actorName, action: action, targetType: targetType, targetID: targetID, details: details, createdAt: createdAt) }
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
