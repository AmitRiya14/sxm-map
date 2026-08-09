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
    @Published private(set) var routeAssignments: [AdminDriverRouteAssignment] = []
    @Published private(set) var routeAssignmentErrorMessage: String?
    @Published private(set) var routeRoster: [AdminRouteRoster] = []
    @Published private(set) var rosterWarnings: [AdminRosterWarning] = []
    @Published private(set) var managedBoardingAreas: [AdminBoardingArea] = []
    @Published private(set) var networkVersions: [AdminNetworkVersion] = []
    @Published private(set) var selectedDriverDetail: AdminDriverDetail?
    @Published private(set) var routeChangeRequests: [AdminRouteChange] = []
    @Published private(set) var driverRouteIssues: [AdminRouteIssue] = []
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
        } catch APIError.httpStatusCode(409) {
            await refreshDriverAccounts()
            driverAccountsErrorMessage = "A Driver account with this email already exists. It is shown in the list below."
            return false
        } catch {
            driverAccountsErrorMessage = error.localizedDescription
            return false
        }
    }

    func updateDriverStatus(_ driverID: String, status: AccountStatus) async {
        guard let operationsService else { return }
        driverAccountsErrorMessage = nil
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
        operationsErrorMessage = nil
        do {
            let vehicle = try await operationsService.createVehicle(id: id, code: code, displayName: displayName, driverID: driverID)
            managedVehicles.append(vehicle)
            managedVehicles.sort { $0.vehicleCode < $1.vehicleCode }
            await refreshFleetAndVehicles()
            return true
        } catch APIError.httpStatusCode(409) {
            operationsErrorMessage = "A vehicle with this ID or public code already exists. Assign or reassign the existing vehicle below instead of creating a duplicate."
            return false
        } catch {
            operationsErrorMessage = error.localizedDescription
            return false
        }
    }

    func updateVehicle(_ vehicleID: String, driverID: String?, clearAssignment: Bool, isActive: Bool) async {
        guard let operationsService else { return }
        operationsErrorMessage = nil
        do {
            _ = try await operationsService.updateVehicle(vehicleID: vehicleID, driverID: driverID, clearAssignment: clearAssignment, isActive: isActive)
            await refreshFleetAndVehicles()
            await refreshDriverAccounts()
        } catch APIError.httpStatusCode(409) {
            operationsErrorMessage = "This vehicle is still used by an active shift or route assignment. End the shift or cancel that assignment before changing its Driver."
        } catch {
            operationsErrorMessage = error.localizedDescription
        }
    }

    func refreshAuditHistory() async {
        guard let operationsService else { return }
        do { auditEntries = try await operationsService.fetchAuditHistory() }
        catch { operationsErrorMessage = error.localizedDescription }
    }

    func refreshRouteAssignments() async {
        guard let operationsService else { return }
        do { routeAssignments = try await operationsService.fetchDriverRouteAssignments() }
        catch { routeAssignmentErrorMessage = error.localizedDescription }
    }

    func createRouteAssignment(driverID: String, vehicleID: String, routeID: String, assignmentType: String = "regular", effectiveFrom: Date = Date().addingTimeInterval(-60), effectiveUntil: Date? = nil, notes: String?, replaceCurrent: Bool = true, queueAfterActive: Bool = false, confirmEmergencyOverride: Bool = false) async -> Bool {
        guard let operationsService else { return false }
        routeAssignmentErrorMessage = nil
        do {
            let assignment = try await operationsService.createDriverRouteAssignment(
                driverID: driverID, vehicleID: vehicleID, routeID: routeID,
                assignmentType: assignmentType, effectiveFrom: effectiveFrom, effectiveUntil: effectiveUntil,
                notes: notes, replaceCurrent: replaceCurrent, queueAfterActive: queueAfterActive,
                confirmEmergencyOverride: confirmEmergencyOverride
            )
            if replaceCurrent { routeAssignments.removeAll { $0.driverUserID == driverID || $0.vehicleID == vehicleID } }
            routeAssignments.insert(assignment, at: 0)
            return true
        } catch { routeAssignmentErrorMessage = error.localizedDescription; return false }
    }

    func cancelRouteAssignment(_ assignmentID: String) async {
        guard let operationsService else { return }
        do {
            _ = try await operationsService.closeDriverRouteAssignment(id: assignmentID, status: "cancelled")
            routeAssignments.removeAll { $0.id == assignmentID }
        } catch { routeAssignmentErrorMessage = error.localizedDescription }
    }

    func refreshRouteRoster() async {
        guard let operationsService else { return }
        do {
            let result = try await operationsService.fetchRouteRoster()
            routeRoster = result.0
            rosterWarnings = result.1
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func loadDriverDetail(_ driverID: String) async {
        guard let operationsService else { return }
        driverAccountsErrorMessage = nil
        do { selectedDriverDetail = try await operationsService.fetchDriverDetail(id: driverID) }
        catch APIError.requestCancelled { }
        catch { driverAccountsErrorMessage = error.localizedDescription }
    }

    func updateDriverContact(_ driverID: String, phone: String?, method: String?) async -> Bool {
        guard let operationsService else { return false }
        do {
            let updated = try await operationsService.updateDriverContact(id: driverID, phone: phone, method: method)
            if let index = driverAccounts.firstIndex(where: { $0.id == driverID }) { driverAccounts[index] = updated }
            await loadDriverDetail(driverID)
            return true
        } catch { driverAccountsErrorMessage = error.localizedDescription; return false }
    }

    func refreshNetworkAdministration() async {
        guard let operationsService else { return }
        do {
            async let areas = operationsService.fetchBoardingAreas()
            async let versions = operationsService.fetchNetworkVersions()
            async let managedRoutes = operationsService.fetchAdminRoutes()
            managedBoardingAreas = try await areas
            networkVersions = try await versions
            let adminRoutes = try await managedRoutes
            if !adminRoutes.isEmpty { routes = adminRoutes }
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func reviewBoardingArea(_ id: String, status: String, note: String?) async {
        guard let operationsService else { return }
        do {
            let updated = try await operationsService.reviewBoardingArea(id: id, status: status, note: note)
            if let index = managedBoardingAreas.firstIndex(where: { $0.id == id }) { managedBoardingAreas[index] = updated }
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func saveBoardingArea(
        existingID: String?, id: String, name: String, landmark: String, sideOfRoad: String,
        boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double,
        direction: String, routeIDs: [String], routeGroupIDs: [String],
        isOfficialStop: Bool, isAccessible: Bool, isActive: Bool
    ) async -> Bool {
        guard let operationsService else { return false }
        do {
            let area: AdminBoardingArea
            if let existingID {
                area = try await operationsService.updateBoardingArea(
                    id: existingID, name: name, landmark: landmark, sideOfRoad: sideOfRoad,
                    boardingInstructions: boardingInstructions, safetyNote: safetyNote,
                    latitude: latitude, longitude: longitude, direction: direction,
                    routeIDs: routeIDs, routeGroupIDs: routeGroupIDs,
                    isOfficialStop: isOfficialStop, isAccessible: isAccessible, isActive: isActive
                )
            } else {
                area = try await operationsService.createBoardingArea(
                    id: id, name: name, landmark: landmark, sideOfRoad: sideOfRoad,
                    boardingInstructions: boardingInstructions, safetyNote: safetyNote,
                    latitude: latitude, longitude: longitude, direction: direction,
                    routeIDs: routeIDs, routeGroupIDs: routeGroupIDs,
                    isOfficialStop: isOfficialStop, isAccessible: isAccessible, isActive: isActive
                )
            }
            if let index = managedBoardingAreas.firstIndex(where: { $0.id == area.id }) {
                managedBoardingAreas[index] = area
            } else {
                managedBoardingAreas.append(area)
            }
            return true
        } catch {
            operationsErrorMessage = error.localizedDescription
            return false
        }
    }

    func setRouteServiceStatus(_ routeID: String, status: String, reason: String?) async {
        guard let operationsService else { return }
        do {
            try await operationsService.updateRouteServiceStatus(id: routeID, status: status, reason: reason)
            if let index = routes.firstIndex(where: { $0.routeID == routeID }) {
                routes[index].serviceStatus = status
                routes[index].serviceStatusReason = reason
            }
            await refreshRouteRoster()
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func publishNetworkVersion(_ version: String, notes: String?) async -> Bool {
        guard let operationsService else { return false }
        do {
            let published = try await operationsService.publishNetworkVersion(version: version, notes: notes)
            networkVersions.insert(published, at: 0)
            return true
        } catch { operationsErrorMessage = error.localizedDescription; return false }
    }

    func refreshDriverRequests() async {
        guard let operationsService else { return }
        do {
            async let changes = operationsService.fetchRouteChangeRequests()
            async let issues = operationsService.fetchRouteIssues()
            routeChangeRequests = try await changes
            driverRouteIssues = try await issues
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func reviewRouteChange(_ id: String, status: String, note: String?, vehicleID: String?) async {
        guard let operationsService else { return }
        do {
            let updated = try await operationsService.reviewRouteChangeRequest(id: id, status: status, note: note, vehicleID: vehicleID)
            if let index = routeChangeRequests.firstIndex(where: { $0.id == id }) { routeChangeRequests[index] = updated }
            await refreshRouteAssignments(); await refreshRouteRoster()
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func reviewRouteIssue(_ id: String, status: String, note: String?) async {
        guard let operationsService else { return }
        do {
            let updated = try await operationsService.reviewRouteIssue(id: id, status: status, note: note)
            if let index = driverRouteIssues.firstIndex(where: { $0.id == id }) { driverRouteIssues[index] = updated }
        } catch { operationsErrorMessage = error.localizedDescription }
    }

    func saveAdminRoute(existingID: String?, id: String, groupID: String, displayName: String, originName: String, destinationName: String, direction: String, reverseRouteID: String?, originDestinationID: String, destinationDestinationID: String, color: String, isActive: Bool, driverNotes: String?, turnaround: String?, coordinates: [[Double]], geometryVersion: String) async -> Bool {
        guard let operationsService else { return false }
        do {
            let route: BusRoute
            if let existingID {
                route = try await operationsService.updateAdminRoute(id: existingID, displayName: displayName, direction: direction, reverseRouteID: reverseRouteID, isActive: isActive, driverNotes: driverNotes, turnaround: turnaround)
            } else {
                route = try await operationsService.createAdminRoute(id: id, groupID: groupID, displayName: displayName, originName: originName, destinationName: destinationName, direction: direction, reverseRouteID: reverseRouteID, originDestinationID: originDestinationID, destinationDestinationID: destinationDestinationID, color: color, driverNotes: driverNotes, turnaround: turnaround)
            }
            if coordinates.count >= 2 {
                try await operationsService.writeAdminRouteGeometry(id: route.routeID, coordinates: coordinates, version: geometryVersion)
            }
            if let index = routes.firstIndex(where: { $0.routeID == route.routeID }) { routes[index] = route } else { routes.append(route) }
            return true
        } catch { operationsErrorMessage = error.localizedDescription; return false }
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
    func fetchDriverRouteAssignments() async throws -> [AdminDriverRouteAssignment]
    func createDriverRouteAssignment(driverID: String, vehicleID: String, routeID: String, effectiveFrom: Date, effectiveUntil: Date?, notes: String?, replaceCurrent: Bool) async throws -> AdminDriverRouteAssignment
    func createDriverRouteAssignment(driverID: String, vehicleID: String, routeID: String, assignmentType: String, effectiveFrom: Date, effectiveUntil: Date?, notes: String?, replaceCurrent: Bool, queueAfterActive: Bool, confirmEmergencyOverride: Bool) async throws -> AdminDriverRouteAssignment
    func closeDriverRouteAssignment(id: String, status: String) async throws -> AdminDriverRouteAssignment
    func fetchDriverDetail(id: String) async throws -> AdminDriverDetail
    func updateDriverContact(id: String, phone: String?, method: String?) async throws -> AdminDriverAccount
    func fetchRouteRoster() async throws -> ([AdminRouteRoster], [AdminRosterWarning])
    func fetchBoardingAreas() async throws -> [AdminBoardingArea]
    func createBoardingArea(id: String, name: String, landmark: String, sideOfRoad: String, boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double, direction: String, routeIDs: [String], routeGroupIDs: [String], isOfficialStop: Bool, isAccessible: Bool, isActive: Bool) async throws -> AdminBoardingArea
    func updateBoardingArea(id: String, name: String, landmark: String, sideOfRoad: String, boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double, direction: String, routeIDs: [String], routeGroupIDs: [String], isOfficialStop: Bool, isAccessible: Bool, isActive: Bool) async throws -> AdminBoardingArea
    func reviewBoardingArea(id: String, status: String, note: String?) async throws -> AdminBoardingArea
    func updateRouteServiceStatus(id: String, status: String, reason: String?) async throws
    func fetchNetworkVersions() async throws -> [AdminNetworkVersion]
    func publishNetworkVersion(version: String, notes: String?) async throws -> AdminNetworkVersion
    func fetchRouteChangeRequests() async throws -> [AdminRouteChange]
    func reviewRouteChangeRequest(id: String, status: String, note: String?, vehicleID: String?) async throws -> AdminRouteChange
    func fetchRouteIssues() async throws -> [AdminRouteIssue]
    func reviewRouteIssue(id: String, status: String, note: String?) async throws -> AdminRouteIssue
    func fetchAdminRoutes() async throws -> [BusRoute]
    func createAdminRoute(id: String, groupID: String, displayName: String, originName: String, destinationName: String, direction: String, reverseRouteID: String?, originDestinationID: String, destinationDestinationID: String, color: String, driverNotes: String?, turnaround: String?) async throws -> BusRoute
    func updateAdminRoute(id: String, displayName: String, direction: String, reverseRouteID: String?, isActive: Bool, driverNotes: String?, turnaround: String?) async throws -> BusRoute
    func writeAdminRouteGeometry(id: String, coordinates: [[Double]], version: String) async throws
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
    func fetchDriverRouteAssignments() async throws -> [AdminDriverRouteAssignment] { [] }
    func createDriverRouteAssignment(driverID: String, vehicleID: String, routeID: String, effectiveFrom: Date, effectiveUntil: Date?, notes: String?, replaceCurrent: Bool) async throws -> AdminDriverRouteAssignment { throw AuthenticationError.unauthorizedRoleAccess }
    func createDriverRouteAssignment(driverID: String, vehicleID: String, routeID: String, assignmentType: String, effectiveFrom: Date, effectiveUntil: Date?, notes: String?, replaceCurrent: Bool, queueAfterActive: Bool, confirmEmergencyOverride: Bool) async throws -> AdminDriverRouteAssignment { try await createDriverRouteAssignment(driverID: driverID, vehicleID: vehicleID, routeID: routeID, effectiveFrom: effectiveFrom, effectiveUntil: effectiveUntil, notes: notes, replaceCurrent: replaceCurrent) }
    func closeDriverRouteAssignment(id: String, status: String) async throws -> AdminDriverRouteAssignment { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchDriverDetail(id: String) async throws -> AdminDriverDetail { throw AuthenticationError.unauthorizedRoleAccess }
    func updateDriverContact(id: String, phone: String?, method: String?) async throws -> AdminDriverAccount { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchRouteRoster() async throws -> ([AdminRouteRoster], [AdminRosterWarning]) { ([], []) }
    func fetchBoardingAreas() async throws -> [AdminBoardingArea] { [] }
    func createBoardingArea(id: String, name: String, landmark: String, sideOfRoad: String, boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double, direction: String, routeIDs: [String], routeGroupIDs: [String], isOfficialStop: Bool, isAccessible: Bool, isActive: Bool) async throws -> AdminBoardingArea { throw AuthenticationError.unauthorizedRoleAccess }
    func updateBoardingArea(id: String, name: String, landmark: String, sideOfRoad: String, boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double, direction: String, routeIDs: [String], routeGroupIDs: [String], isOfficialStop: Bool, isAccessible: Bool, isActive: Bool) async throws -> AdminBoardingArea { throw AuthenticationError.unauthorizedRoleAccess }
    func reviewBoardingArea(id: String, status: String, note: String?) async throws -> AdminBoardingArea { throw AuthenticationError.unauthorizedRoleAccess }
    func updateRouteServiceStatus(id: String, status: String, reason: String?) async throws {}
    func fetchNetworkVersions() async throws -> [AdminNetworkVersion] { [] }
    func publishNetworkVersion(version: String, notes: String?) async throws -> AdminNetworkVersion { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchRouteChangeRequests() async throws -> [AdminRouteChange] { [] }
    func reviewRouteChangeRequest(id: String, status: String, note: String?, vehicleID: String?) async throws -> AdminRouteChange { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchRouteIssues() async throws -> [AdminRouteIssue] { [] }
    func reviewRouteIssue(id: String, status: String, note: String?) async throws -> AdminRouteIssue { throw AuthenticationError.unauthorizedRoleAccess }
    func fetchAdminRoutes() async throws -> [BusRoute] { [] }
    func createAdminRoute(id: String, groupID: String, displayName: String, originName: String, destinationName: String, direction: String, reverseRouteID: String?, originDestinationID: String, destinationDestinationID: String, color: String, driverNotes: String?, turnaround: String?) async throws -> BusRoute { throw AuthenticationError.unauthorizedRoleAccess }
    func updateAdminRoute(id: String, displayName: String, direction: String, reverseRouteID: String?, isActive: Bool, driverNotes: String?, turnaround: String?) async throws -> BusRoute { throw AuthenticationError.unauthorizedRoleAccess }
    func writeAdminRouteGeometry(id: String, coordinates: [[Double]], version: String) async throws {}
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

    func fetchDriverRouteAssignments() async throws -> [AdminDriverRouteAssignment] {
        let dto: AdminDriverRouteAssignmentsResponseDTO = try await client.send(request(path: "driver-route-assignments"))
        return dto.assignments.map(\.assignment)
    }

    func createDriverRouteAssignment(driverID: String, vehicleID: String, routeID: String, effectiveFrom: Date, effectiveUntil: Date?, notes: String?, replaceCurrent: Bool) async throws -> AdminDriverRouteAssignment {
        try await createDriverRouteAssignment(driverID: driverID, vehicleID: vehicleID, routeID: routeID, assignmentType: "regular", effectiveFrom: effectiveFrom, effectiveUntil: effectiveUntil, notes: notes, replaceCurrent: replaceCurrent, queueAfterActive: false, confirmEmergencyOverride: false)
    }

    func createDriverRouteAssignment(driverID: String, vehicleID: String, routeID: String, assignmentType: String, effectiveFrom: Date, effectiveUntil: Date?, notes: String?, replaceCurrent: Bool, queueAfterActive: Bool, confirmEmergencyOverride: Bool) async throws -> AdminDriverRouteAssignment {
        let body = AdminDriverRouteAssignmentCreateRequestDTO(driverUserID: driverID, vehicleID: vehicleID, routeID: routeID, assignmentType: assignmentType, effectiveFrom: effectiveFrom, effectiveUntil: effectiveUntil, adminNotes: notes, replaceCurrent: replaceCurrent, queueAfterActive: queueAfterActive, confirmEmergencyOverride: confirmEmergencyOverride)
        var request = request(path: "driver-route-assignments", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminDriverRouteAssignmentDTO = try await client.send(request)
        return dto.assignment
    }

    func fetchDriverDetail(id: String) async throws -> AdminDriverDetail {
        let dto: AdminDriverDetailDTO = try await client.send(request(path: "drivers/\(id)/detail"))
        return dto.detail
    }

    func updateDriverContact(id: String, phone: String?, method: String?) async throws -> AdminDriverAccount {
        var request = request(path: "drivers/\(id)/contact", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminDriverContactDTO(phoneNumber: phone, preferredContactMethod: method))
        let dto: AdminDriverAccountDTO = try await client.send(request)
        return dto.account
    }

    func fetchRouteRoster() async throws -> ([AdminRouteRoster], [AdminRosterWarning]) {
        let dto: AdminRouteRosterResponseDTO = try await client.send(request(path: "route-roster"))
        return (dto.routes.map(\.roster), dto.warnings.map(\.warning))
    }

    func fetchBoardingAreas() async throws -> [AdminBoardingArea] {
        let dtos: [AdminBoardingAreaDTO] = try await client.send(request(path: "network/pickup-points"))
        return dtos.map(\.area)
    }

    func createBoardingArea(id: String, name: String, landmark: String, sideOfRoad: String, boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double, direction: String, routeIDs: [String], routeGroupIDs: [String], isOfficialStop: Bool, isAccessible: Bool, isActive: Bool) async throws -> AdminBoardingArea {
        let body = AdminBoardingAreaWriteDTO(
            id: id, name: name, landmark: landmark, sideOfRoad: sideOfRoad,
            boardingLandmark: nil, boardingInstructions: boardingInstructions, safetyNote: safetyNote,
            latitude: latitude, longitude: longitude, direction: direction,
            routeIDs: routeIDs, routeGroupIDs: routeGroupIDs, destinationID: nil, sequence: nil,
            isOfficialStop: isOfficialStop, isAccessible: isAccessible, isActive: isActive,
            approvalStatus: "provisional"
        )
        var request = request(path: "network/pickup-points", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminBoardingAreaDTO = try await client.send(request)
        return dto.area
    }

    func updateBoardingArea(id: String, name: String, landmark: String, sideOfRoad: String, boardingInstructions: String?, safetyNote: String?, latitude: Double, longitude: Double, direction: String, routeIDs: [String], routeGroupIDs: [String], isOfficialStop: Bool, isAccessible: Bool, isActive: Bool) async throws -> AdminBoardingArea {
        let body = AdminBoardingAreaPatchDTO(
            name: name, landmark: landmark, sideOfRoad: sideOfRoad,
            boardingInstructions: boardingInstructions, safetyNote: safetyNote,
            latitude: latitude, longitude: longitude, direction: direction,
            routeIDs: routeIDs, routeGroupIDs: routeGroupIDs,
            isOfficialStop: isOfficialStop, isAccessible: isAccessible, isActive: isActive
        )
        var request = request(path: "network/pickup-points/\(id)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminBoardingAreaDTO = try await client.send(request)
        return dto.area
    }

    func reviewBoardingArea(id: String, status: String, note: String?) async throws -> AdminBoardingArea {
        var request = request(path: "network/pickup-points/\(id)/review", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminBoardingReviewDTO(status: status, note: note))
        let dto: AdminBoardingAreaDTO = try await client.send(request)
        return dto.area
    }

    func updateRouteServiceStatus(id: String, status: String, reason: String?) async throws {
        var request = request(path: "network/routes/\(id)/service-status", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminRouteServiceStatusDTO(status: status, reason: reason))
        let _: AdminRouteControlDTO = try await client.send(request)
    }

    func fetchNetworkVersions() async throws -> [AdminNetworkVersion] {
        let dto: AdminNetworkVersionsDTO = try await client.send(request(path: "network/versions"))
        return dto.versions.map(\.item)
    }

    func publishNetworkVersion(version: String, notes: String?) async throws -> AdminNetworkVersion {
        var request = request(path: "network/versions/publish", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminNetworkPublishDTO(version: version, notes: notes))
        let dto: AdminNetworkVersionDTO = try await client.send(request)
        return dto.item
    }

    func fetchRouteChangeRequests() async throws -> [AdminRouteChange] {
        let dtos: [AdminRouteChangeDTO] = try await client.send(request(path: "route-change-requests"))
        return dtos.map(\.item)
    }

    func reviewRouteChangeRequest(id: String, status: String, note: String?, vehicleID: String?) async throws -> AdminRouteChange {
        var request = request(path: "route-change-requests/\(id)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminRouteChangeReviewDTO(status: status, adminNote: note, vehicleID: vehicleID))
        let dto: AdminRouteChangeDTO = try await client.send(request)
        return dto.item
    }

    func fetchRouteIssues() async throws -> [AdminRouteIssue] {
        let dtos: [AdminRouteIssueDTO] = try await client.send(request(path: "route-issues"))
        return dtos.map(\.item)
    }

    func reviewRouteIssue(id: String, status: String, note: String?) async throws -> AdminRouteIssue {
        var request = request(path: "route-issues/\(id)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminRouteIssueReviewDTO(status: status, adminNote: note))
        let dto: AdminRouteIssueDTO = try await client.send(request)
        return dto.item
    }

    func fetchAdminRoutes() async throws -> [BusRoute] {
        let dtos: [AdminRouteControlDTO] = try await client.send(request(path: "network/routes"))
        return dtos.map(\.route)
    }

    func createAdminRoute(id: String, groupID: String, displayName: String, originName: String, destinationName: String, direction: String, reverseRouteID: String?, originDestinationID: String, destinationDestinationID: String, color: String, driverNotes: String?, turnaround: String?) async throws -> BusRoute {
        let body = AdminRouteCreateDTO(id: id, routeGroupID: groupID, name: displayName, displayName: displayName, originName: originName, destinationName: destinationName, direction: direction, reverseRouteID: reverseRouteID, originDestinationID: originDestinationID, destinationDestinationID: destinationDestinationID, destinationIDs: [destinationDestinationID], color: color, loops: false, isActive: true, driverNotes: driverNotes, turnaroundInstructions: turnaround)
        var request = request(path: "network/routes", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminRouteControlDTO = try await client.send(request)
        return dto.route
    }

    func updateAdminRoute(id: String, displayName: String, direction: String, reverseRouteID: String?, isActive: Bool, driverNotes: String?, turnaround: String?) async throws -> BusRoute {
        let body = AdminRoutePatchDTO(displayName: displayName, direction: direction, reverseRouteID: reverseRouteID, isActive: isActive, driverNotes: driverNotes, turnaroundInstructions: turnaround)
        var request = request(path: "network/routes/\(id)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let dto: AdminRouteControlDTO = try await client.send(request)
        return dto.route
    }

    func writeAdminRouteGeometry(id: String, coordinates: [[Double]], version: String) async throws {
        var request = request(path: "network/routes/\(id)/geometry", method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminRouteGeometryWriteDTO(coordinates: coordinates, version: version))
        let _: AdminRouteGeometryResultDTO = try await client.send(request)
    }

    func closeDriverRouteAssignment(id: String, status: String) async throws -> AdminDriverRouteAssignment {
        var request = request(path: "driver-route-assignments/\(id)", method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AdminDriverRouteAssignmentPatchRequestDTO(status: status))
        let dto: AdminDriverRouteAssignmentDTO = try await client.send(request)
        return dto.assignment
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
    var locationSharingStatus: String = "sharing"
    var pauseReason: String? = nil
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
    var phoneNumber: String? = nil
    var preferredContactMethod: String? = nil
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
    var phoneNumber: String? = nil
    var preferredContactMethod: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, email
        case displayName = "display_name"
        case accountStatus = "account_status"
        case assignedVehicleIDs = "assigned_vehicle_ids"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastLoginAt = "last_login_at"
        case phoneNumber = "phone_number"
        case preferredContactMethod = "preferred_contact_method"
    }

    var account: AdminDriverAccount {
        AdminDriverAccount(id: id, email: email, displayName: displayName, accountStatus: accountStatus, assignedVehicleIDs: assignedVehicleIDs, createdAt: createdAt, updatedAt: updatedAt, lastLoginAt: lastLoginAt, phoneNumber: phoneNumber, preferredContactMethod: preferredContactMethod)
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
    let latitude: Double?; let longitude: Double?; let lastReceivedAt: Date?; let assignedDriverDisplayName: String?; var locationSharingStatus: String? = nil
}

struct AdminFleetVehicleDTO: Codable {
    let vehicleID: String; let vehicleCode: String; let displayName: String; let fleetStatus: String
    let operationalStatus: String?; let routeID: String?; let routeDisplayName: String?
    let latitude: Double?; let longitude: Double?; let lastReceivedAt: Date?; let assignedDriverDisplayName: String?; let locationSharingStatus: String?
    enum CodingKeys: String, CodingKey { case vehicleID = "vehicle_id"; case vehicleCode = "vehicle_code"; case displayName = "display_name"; case fleetStatus = "fleet_status"; case operationalStatus = "operational_status"; case routeID = "route_id"; case routeDisplayName = "route_display_name"; case latitude, longitude; case lastReceivedAt = "last_received_at"; case assignedDriverDisplayName = "assigned_driver_display_name"; case locationSharingStatus = "location_sharing_status" }
    var vehicle: AdminFleetVehicle { AdminFleetVehicle(vehicleID: vehicleID, vehicleCode: vehicleCode, displayName: displayName, fleetStatus: fleetStatus, operationalStatus: operationalStatus, routeID: routeID, routeDisplayName: routeDisplayName, latitude: latitude, longitude: longitude, lastReceivedAt: lastReceivedAt, assignedDriverDisplayName: assignedDriverDisplayName, locationSharingStatus: locationSharingStatus) }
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

struct AdminDriverRouteAssignment: Identifiable, Equatable {
    let id: String; let driverUserID: String; let driverDisplayName: String
    let vehicleID: String; let vehicleCode: String; let vehicleDisplayName: String
    let routeID: String; let routeDisplayName: String; let routeDirection: String
    let assignmentType: String; let status: String; let effectiveFrom: Date; let effectiveUntil: Date?
    let assignedAt: Date; let driverAcknowledgedAt: Date?; let adminNotes: String?
    var acknowledgementChecks: [String: Bool]? = nil; var replacesAssignmentID: String? = nil; var overrideConfirmedAt: Date? = nil
    var assignedByAdminUserID: String? = nil; var assignedByAdminDisplayName: String = "Admin"
}
struct AdminDriverRouteAssignmentDTO: Codable {
    let id: String; let driverUserID: String; let driverDisplayName: String; let vehicleID: String; let vehicleCode: String; let vehicleDisplayName: String; let routeID: String; let routeDisplayName: String; let routeDirection: String; let assignmentType: String; let status: String; let effectiveFrom: Date; let effectiveUntil: Date?; let assignedAt: Date; let driverAcknowledgedAt: Date?; let adminNotes: String?; var acknowledgementChecks: [String: Bool]? = nil; var replacesAssignmentID: String? = nil; var overrideConfirmedAt: Date? = nil; var assignedByAdminUserID: String? = nil; var assignedByAdminDisplayName: String? = nil
    enum CodingKeys: String, CodingKey { case id, status; case driverUserID = "driver_user_id"; case driverDisplayName = "driver_display_name"; case vehicleID = "vehicle_id"; case vehicleCode = "vehicle_code"; case vehicleDisplayName = "vehicle_display_name"; case routeID = "route_id"; case routeDisplayName = "route_display_name"; case routeDirection = "route_direction"; case assignmentType = "assignment_type"; case effectiveFrom = "effective_from"; case effectiveUntil = "effective_until"; case assignedAt = "assigned_at"; case assignedByAdminUserID = "assigned_by_admin_user_id"; case assignedByAdminDisplayName = "assigned_by_admin_display_name"; case driverAcknowledgedAt = "driver_acknowledged_at"; case adminNotes = "admin_notes"; case acknowledgementChecks = "acknowledgement_checks"; case replacesAssignmentID = "replaces_assignment_id"; case overrideConfirmedAt = "override_confirmed_at" }
    var assignment: AdminDriverRouteAssignment { .init(id: id, driverUserID: driverUserID, driverDisplayName: driverDisplayName, vehicleID: vehicleID, vehicleCode: vehicleCode, vehicleDisplayName: vehicleDisplayName, routeID: routeID, routeDisplayName: routeDisplayName, routeDirection: routeDirection, assignmentType: assignmentType, status: status, effectiveFrom: effectiveFrom, effectiveUntil: effectiveUntil, assignedAt: assignedAt, driverAcknowledgedAt: driverAcknowledgedAt, adminNotes: adminNotes, acknowledgementChecks: acknowledgementChecks, replacesAssignmentID: replacesAssignmentID, overrideConfirmedAt: overrideConfirmedAt, assignedByAdminUserID: assignedByAdminUserID, assignedByAdminDisplayName: assignedByAdminDisplayName ?? "Admin") }
}
struct AdminDriverRouteAssignmentsResponseDTO: Codable { let assignments: [AdminDriverRouteAssignmentDTO] }
struct AdminDriverRouteAssignmentCreateRequestDTO: Codable {
    let driverUserID: String; let vehicleID: String; let routeID: String; let assignmentType: String; let effectiveFrom: Date; let effectiveUntil: Date?; let adminNotes: String?; let replaceCurrent: Bool; var queueAfterActive: Bool = false; var confirmEmergencyOverride: Bool = false
    enum CodingKeys: String, CodingKey { case driverUserID = "driver_user_id"; case vehicleID = "vehicle_id"; case routeID = "route_id"; case assignmentType = "assignment_type"; case effectiveFrom = "effective_from"; case effectiveUntil = "effective_until"; case adminNotes = "admin_notes"; case replaceCurrent = "replace_current"; case queueAfterActive = "queue_after_active"; case confirmEmergencyOverride = "confirm_emergency_override" }
}
struct AdminDriverRouteAssignmentPatchRequestDTO: Codable { let status: String }

struct AdminDriverDetail: Equatable {
    let driver: AdminDriverAccount
    let assignedVehicles: [AdminManagedVehicle]
    let assignments: [AdminDriverRouteAssignment]
    let activeTrip: AdminTripSummary?
    let recentTrips: [AdminTripSummary]
    let latestPreTripCheck: AdminDriverPreTripCheck?
}

struct AdminDriverPreTripCheck: Equatable {
    let id: String; let assignmentID: String; let vehicleID: String; let checks: [String: Bool]
    let passed: Bool; let notes: String?; let completedAt: Date
}

private struct AdminDriverPreTripCheckDTO: Decodable {
    let id: String; let assignmentID: String; let vehicleID: String; let checks: [String: Bool]
    let passed: Bool; let notes: String?; let completedAt: Date
    enum CodingKeys: String, CodingKey { case id, checks, passed, notes; case assignmentID = "assignment_id"; case vehicleID = "vehicle_id"; case completedAt = "completed_at" }
    var item: AdminDriverPreTripCheck { .init(id: id, assignmentID: assignmentID, vehicleID: vehicleID, checks: checks, passed: passed, notes: notes, completedAt: completedAt) }
}

private struct AdminDriverDetailDTO: Decodable {
    let driver: AdminDriverAccountDTO
    let assignedVehicles: [AdminManagedVehicleDTO]
    let assignments: [AdminDriverRouteAssignmentDTO]
    let activeTrip: AdminTripSummaryDTO?
    let recentTrips: [AdminTripSummaryDTO]
    let latestPreTripCheck: AdminDriverPreTripCheckDTO?
    enum CodingKeys: String, CodingKey { case driver, assignments; case assignedVehicles = "assigned_vehicles"; case activeTrip = "active_trip"; case recentTrips = "recent_trips"; case latestPreTripCheck = "latest_pre_trip_check" }
    var detail: AdminDriverDetail { .init(driver: driver.account, assignedVehicles: assignedVehicles.map(\.vehicle), assignments: assignments.map(\.assignment), activeTrip: activeTrip?.summary, recentTrips: recentTrips.map(\.summary), latestPreTripCheck: latestPreTripCheck?.item) }
}

struct AdminRosterWarning: Identifiable, Equatable {
    var id: String { "\(code)-\(assignmentID ?? driverUserID ?? routeID ?? vehicleID ?? message)" }
    let code: String; let message: String; let routeID: String?; let driverUserID: String?; let vehicleID: String?; let assignmentID: String?
}
private struct AdminRosterWarningDTO: Codable {
    let code: String; let message: String; let routeID: String?; let driverUserID: String?; let vehicleID: String?; let assignmentID: String?
    enum CodingKeys: String, CodingKey { case code, message; case routeID = "route_id"; case driverUserID = "driver_user_id"; case vehicleID = "vehicle_id"; case assignmentID = "assignment_id" }
    var warning: AdminRosterWarning { .init(code: code, message: message, routeID: routeID, driverUserID: driverUserID, vehicleID: vehicleID, assignmentID: assignmentID) }
}
struct AdminRouteRoster: Identifiable, Equatable {
    var id: String { routeID }
    let routeID: String; let routeDisplayName: String; let routeDirection: String; let serviceStatus: String; let entries: [AdminRouteRosterEntry]
}
struct AdminRouteRosterEntry: Identifiable, Equatable {
    var id: String { assignment.id }
    let assignment: AdminDriverRouteAssignment; let tripStatus: String?; let lastLocationAt: Date?
}
private struct AdminRouteRosterResponseDTO: Codable {
    let routes: [AdminRouteRosterDTO]; let warnings: [AdminRosterWarningDTO]
}
private struct AdminRouteRosterDTO: Codable {
    let routeID: String; let routeDisplayName: String; let routeDirection: String; let serviceStatus: String; let entries: [AdminRouteRosterEntryDTO]
    enum CodingKeys: String, CodingKey { case entries; case routeID = "route_id"; case routeDisplayName = "route_display_name"; case routeDirection = "route_direction"; case serviceStatus = "service_status" }
    var roster: AdminRouteRoster { .init(routeID: routeID, routeDisplayName: routeDisplayName, routeDirection: routeDirection, serviceStatus: serviceStatus, entries: entries.map(\.entry)) }
}
private struct AdminRouteRosterEntryDTO: Codable {
    let assignment: AdminDriverRouteAssignmentDTO; let tripStatus: String?; let lastLocationAt: Date?
    enum CodingKeys: String, CodingKey { case assignment; case tripStatus = "trip_status"; case lastLocationAt = "last_location_at" }
    var entry: AdminRouteRosterEntry { .init(assignment: assignment.assignment, tripStatus: tripStatus, lastLocationAt: lastLocationAt) }
}

struct AdminBoardingArea: Identifiable, Equatable {
    let id: String; let name: String; let landmark: String; let sideOfRoad: String; let latitude: Double; let longitude: Double
    let boardingInstructions: String?; let safetyNote: String?; let direction: String; let routeIDs: [String]; let routeGroupIDs: [String]
    let isOfficialStop: Bool; let isAccessible: Bool; let isActive: Bool; let approvalStatus: String; let reviewedAt: Date?; let reviewNote: String?
}
private struct AdminBoardingAreaDTO: Codable {
    let id: String; let name: String; let landmark: String; let sideOfRoad: String; let latitude: Double; let longitude: Double
    let boardingInstructions: String?; let safetyNote: String?; let direction: String; let routeIDs: [String]; let routeGroupIDs: [String]
    let isOfficialStop: Bool; let isAccessible: Bool; let isActive: Bool; let approvalStatus: String; let reviewedAt: Date?; let reviewNote: String?
    enum CodingKeys: String, CodingKey { case id, name, landmark, latitude, longitude, direction; case sideOfRoad = "side_of_road"; case boardingInstructions = "boarding_instructions"; case safetyNote = "safety_note"; case routeIDs = "route_ids"; case routeGroupIDs = "route_group_ids"; case isOfficialStop = "is_official_stop"; case isAccessible = "is_accessible"; case isActive = "is_active"; case approvalStatus = "approval_status"; case reviewedAt = "reviewed_at"; case reviewNote = "review_note" }
    var area: AdminBoardingArea { .init(id: id, name: name, landmark: landmark, sideOfRoad: sideOfRoad, latitude: latitude, longitude: longitude, boardingInstructions: boardingInstructions, safetyNote: safetyNote, direction: direction, routeIDs: routeIDs, routeGroupIDs: routeGroupIDs, isOfficialStop: isOfficialStop, isAccessible: isAccessible, isActive: isActive, approvalStatus: approvalStatus, reviewedAt: reviewedAt, reviewNote: reviewNote) }
}
private struct AdminBoardingAreaWriteDTO: Codable {
    let id: String; let name: String; let landmark: String; let sideOfRoad: String; let boardingLandmark: String?
    let boardingInstructions: String?; let safetyNote: String?; let latitude: Double; let longitude: Double; let direction: String
    let routeIDs: [String]; let routeGroupIDs: [String]; let destinationID: String?; let sequence: Int?
    let isOfficialStop: Bool; let isAccessible: Bool; let isActive: Bool; let approvalStatus: String
    enum CodingKeys: String, CodingKey { case id, name, landmark, latitude, longitude, direction, sequence; case sideOfRoad = "side_of_road"; case boardingLandmark = "boarding_landmark"; case boardingInstructions = "boarding_instructions"; case safetyNote = "safety_note"; case routeIDs = "route_ids"; case routeGroupIDs = "route_group_ids"; case destinationID = "destination_id"; case isOfficialStop = "is_official_stop"; case isAccessible = "is_accessible"; case isActive = "is_active"; case approvalStatus = "approval_status" }
}
private struct AdminBoardingAreaPatchDTO: Codable {
    let name: String; let landmark: String; let sideOfRoad: String; let boardingInstructions: String?; let safetyNote: String?
    let latitude: Double; let longitude: Double; let direction: String; let routeIDs: [String]; let routeGroupIDs: [String]
    let isOfficialStop: Bool; let isAccessible: Bool; let isActive: Bool
    enum CodingKeys: String, CodingKey { case name, landmark, latitude, longitude, direction; case sideOfRoad = "side_of_road"; case boardingInstructions = "boarding_instructions"; case safetyNote = "safety_note"; case routeIDs = "route_ids"; case routeGroupIDs = "route_group_ids"; case isOfficialStop = "is_official_stop"; case isAccessible = "is_accessible"; case isActive = "is_active" }
}
private struct AdminBoardingReviewDTO: Codable { let status: String; let note: String? }
private struct AdminRouteServiceStatusDTO: Codable { let status: String; let reason: String? }
private struct AdminRouteControlDTO: Codable {
    let id: String; let routeGroupID: String; let name: String; let displayName: String; let originName: String; let destinationName: String
    let direction: String; let reverseRouteID: String?; let originDestinationID: String; let destinationDestinationID: String; let destinationIDs: [String]
    let color: String; let loops: Bool; let isActive: Bool; let driverNotes: String?; let turnaroundInstructions: String?; let serviceStatus: String; let serviceStatusReason: String?
    enum CodingKeys: String, CodingKey { case id, name, direction, color, loops; case routeGroupID = "route_group_id"; case displayName = "display_name"; case originName = "origin_name"; case destinationName = "destination_name"; case reverseRouteID = "reverse_route_id"; case originDestinationID = "origin_destination_id"; case destinationDestinationID = "destination_destination_id"; case destinationIDs = "destination_ids"; case isActive = "is_active"; case driverNotes = "driver_notes"; case turnaroundInstructions = "turnaround_instructions"; case serviceStatus = "service_status"; case serviceStatusReason = "service_status_reason" }
    var route: BusRoute { .init(id: id, routeID: id, routeGroupID: routeGroupID, name: name, displayName: displayName, originName: originName, destinationName: destinationName, originDestinationID: originDestinationID, terminalDestinationID: destinationDestinationID, colorHex: color, direction: direction, isActive: isActive, loops: loops, reverseRouteID: reverseRouteID, destinationIDs: destinationIDs, driverNotes: driverNotes, turnaroundInstructions: turnaroundInstructions, serviceStatus: serviceStatus, serviceStatusReason: serviceStatusReason) }
}
private struct AdminRouteCreateDTO: Codable {
    let id: String; let routeGroupID: String; let name: String; let displayName: String; let originName: String; let destinationName: String; let direction: String; let reverseRouteID: String?; let originDestinationID: String; let destinationDestinationID: String; let destinationIDs: [String]; let color: String; let loops: Bool; let isActive: Bool; let driverNotes: String?; let turnaroundInstructions: String?
    enum CodingKeys: String, CodingKey { case id, name, direction, color, loops; case routeGroupID = "route_group_id"; case displayName = "display_name"; case originName = "origin_name"; case destinationName = "destination_name"; case reverseRouteID = "reverse_route_id"; case originDestinationID = "origin_destination_id"; case destinationDestinationID = "destination_destination_id"; case destinationIDs = "destination_ids"; case isActive = "is_active"; case driverNotes = "driver_notes"; case turnaroundInstructions = "turnaround_instructions" }
}
private struct AdminRoutePatchDTO: Codable { let displayName: String?; let direction: String?; let reverseRouteID: String?; let isActive: Bool?; let driverNotes: String?; let turnaroundInstructions: String?; enum CodingKeys: String, CodingKey { case direction; case displayName = "display_name"; case reverseRouteID = "reverse_route_id"; case isActive = "is_active"; case driverNotes = "driver_notes"; case turnaroundInstructions = "turnaround_instructions" } }
private struct AdminRouteGeometryWriteDTO: Codable { let coordinates: [[Double]]; let version: String }
private struct AdminRouteGeometryResultDTO: Codable { let routeID: String; enum CodingKeys: String, CodingKey { case routeID = "route_id" } }
private struct AdminDriverContactDTO: Codable { let phoneNumber: String?; let preferredContactMethod: String?; enum CodingKeys: String, CodingKey { case phoneNumber = "phone_number"; case preferredContactMethod = "preferred_contact_method" } }
struct AdminNetworkVersion: Identifiable, Equatable { let id: String; let version: String; let status: String; let notes: String?; let publishedAt: Date }
private struct AdminNetworkVersionDTO: Codable { let id: String; let version: String; let status: String; let notes: String?; let publishedAt: Date; enum CodingKeys: String, CodingKey { case id, version, status, notes; case publishedAt = "published_at" }; var item: AdminNetworkVersion { .init(id: id, version: version, status: status, notes: notes, publishedAt: publishedAt) } }
private struct AdminNetworkVersionsDTO: Codable { let versions: [AdminNetworkVersionDTO] }
private struct AdminNetworkPublishDTO: Codable { let version: String; let notes: String? }
struct AdminRouteChange: Identifiable, Equatable { let id: String; let driverUserID: String; let driverDisplayName: String; let requestedRouteID: String; let requestedRouteDisplayName: String; let reason: String; let driverNote: String?; let status: String; let adminNote: String?; let createdAt: Date }
private struct AdminRouteChangeDTO: Codable {
    let id: String; let driverUserID: String; let driverDisplayName: String; let requestedRouteID: String; let requestedRouteDisplayName: String; let reason: String; let driverNote: String?; let status: String; let adminNote: String?; let createdAt: Date
    enum CodingKeys: String, CodingKey { case id, reason, status; case driverUserID = "driver_user_id"; case driverDisplayName = "driver_display_name"; case requestedRouteID = "requested_route_id"; case requestedRouteDisplayName = "requested_route_display_name"; case driverNote = "driver_note"; case adminNote = "admin_note"; case createdAt = "created_at" }
    var item: AdminRouteChange { .init(id: id, driverUserID: driverUserID, driverDisplayName: driverDisplayName, requestedRouteID: requestedRouteID, requestedRouteDisplayName: requestedRouteDisplayName, reason: reason, driverNote: driverNote, status: status, adminNote: adminNote, createdAt: createdAt) }
}
private struct AdminRouteChangeReviewDTO: Codable { let status: String; let adminNote: String?; let vehicleID: String?; enum CodingKeys: String, CodingKey { case status; case adminNote = "admin_note"; case vehicleID = "vehicle_id" } }
struct AdminRouteIssue: Identifiable, Equatable { let id: String; let driverDisplayName: String; let routeDisplayName: String; let category: String; let description: String; let status: String; let createdAt: Date; let adminNote: String? }
private struct AdminRouteIssueDTO: Codable {
    let id: String; let driverDisplayName: String; let routeDisplayName: String; let category: String; let description: String; let status: String; let createdAt: Date; let adminNote: String?
    enum CodingKeys: String, CodingKey { case id, category, description, status; case driverDisplayName = "driver_display_name"; case routeDisplayName = "route_display_name"; case createdAt = "created_at"; case adminNote = "admin_note" }
    var item: AdminRouteIssue { .init(id: id, driverDisplayName: driverDisplayName, routeDisplayName: routeDisplayName, category: category, description: description, status: status, createdAt: createdAt, adminNote: adminNote) }
}
private struct AdminRouteIssueReviewDTO: Codable { let status: String; let adminNote: String?; enum CodingKeys: String, CodingKey { case status; case adminNote = "admin_note" } }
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
    let locationSharingStatus: String?
    let pauseReason: String?
    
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
        case locationSharingStatus = "location_sharing_status"
        case pauseReason = "pause_reason"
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
            driverDisplayIdentifier: driverDisplayIdentifier,
            locationSharingStatus: locationSharingStatus ?? "sharing",
            pauseReason: pauseReason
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
