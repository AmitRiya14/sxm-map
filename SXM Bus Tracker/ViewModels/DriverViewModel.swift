import Combine
import CoreLocation
import Foundation

@MainActor
final class DriverViewModel: ObservableObject {
    @Published var selectedVehicle: DriverVehicleAssignment? { didSet { refreshReadiness() } }
    @Published var selectedRoute: BusRoute? { didSet { refreshReadiness() } }
    @Published private(set) var tripStatus: DriverTripStatus = .notReady
    @Published private(set) var connectionStatus: DriverConnectionStatus = .offline
    @Published private(set) var lastSimulatedLocationUpdate: Date?
    @Published private(set) var pendingOfflineUpdateCount = 0
    @Published private(set) var activeTripSession: DriverTripSession?
    @Published private(set) var isStartingTrip = false
    @Published private(set) var isLoadingData = false
    @Published private(set) var serviceErrorMessage: String?
    @Published private(set) var gpsStatusText = "Stopped"
    @Published private(set) var gpsAccuracyText = "Not available"
    @Published private(set) var lastSuccessfulUpload: Date?
    @Published private(set) var lastUploadError: String?
    @Published private(set) var lastLocationUpdate: Date?
    @Published private(set) var trackingModeText = "Tracking stopped"
    @Published private(set) var backgroundTrackingStatusText = "Unavailable"
    @Published private(set) var permissionStatusText = "Unknown"
    @Published private(set) var needsAlwaysLocationPermission = false
    @Published private(set) var lowPowerModeText = "Off"
    @Published private(set) var uploadBackoffText = "None"
    @Published private(set) var diagnosticsSummary = ""
    @Published private(set) var longRunningTripReminderText: String?
    @Published var selectedOperationalStatus: DriverOperationalStatus = .inService
    @Published var selectedOperationalReason: DriverOperationalReason?
    @Published var passengerStatusNote = ""
    @Published private(set) var isSavingOperationalStatus = false
    @Published private(set) var operationalStatusErrorMessage: String?
    @Published private(set) var recentTrips: [DriverTripSession] = []
    @Published private(set) var shiftSummary: DriverShiftSummary = .empty
    @Published private(set) var assignments: [DriverRouteAssignment] = []
    @Published private(set) var selectedAssignment: DriverRouteAssignment?
    @Published private(set) var isUpdatingShiftPause = false
    @Published private(set) var preTripCheck: DriverPreTripCheck?
    @Published private(set) var isSavingPreTripCheck = false
    @Published var assignmentChecks: [String: Bool] = [
        "correct_vehicle": false, "correct_route": false, "correct_direction": false,
        "destination_sign": false, "starting_point": false, "notes_reviewed": false,
    ]
    @Published var preTripChecks: [String: Bool] = [
        "correct_assigned_vehicle": false, "gps_permission_available": false,
        "mobile_data_connected": false, "phone_charging": false,
        "vehicle_operational": false, "destination_sign_displayed": false,
        "emergency_contact_available": false,
    ]
    @Published private(set) var routeChangeRequests: [DriverRouteChangeRequest] = []
    @Published private(set) var isSubmittingDriverRequest = false
    @Published private(set) var currentCoordinate: CLLocationCoordinate2D?
    @Published private(set) var routeProgressPercent: Int?
    @Published private(set) var distanceToEndpointMetres: Double?
    @Published private(set) var nextMajorLandmark: String?
    @Published private(set) var appearsOffRoute = false
    @Published private(set) var routeGeometries: [String: RouteGeometry] = [:]
    @Published private(set) var routePickupPoints: [PickupPoint] = []
    @Published private(set) var requestableRoutes: [BusRoute] = []
    
    @Published private(set) var availableVehicles: [DriverVehicleAssignment]
    @Published private(set) var availableRoutes: [BusRoute]
    
    @Published private(set) var driverProfile: DriverProfile
    private var service: any DriverTripProviding
    private let locationManager: DriverLocationManager
    private let locationQueue: DriverLocationQueue
    private var uploadCoordinator: DriverLocationUploadCoordinator?
    private var simulationTask: Task<Void, Never>?
    private var locationFactory = DriverLocationEventFactory()
    private var cancellables: Set<AnyCancellable> = []
    private var uploadCancellables: Set<AnyCancellable> = []
    private var isConfigured = false
    
    init(
        driverProfile: DriverProfile = DriverProfile(id: "demo-driver-1", displayName: "Demo Driver"),
        service: (any DriverTripProviding)? = nil,
        locationManager: DriverLocationManager? = nil,
        locationQueue: DriverLocationQueue? = nil,
        availableRoutes: [BusRoute]? = nil,
        availableVehicles: [DriverVehicleAssignment]? = nil
    ) {
        let initialRoutes = (availableRoutes ?? RouteDataLoader.loadBundledRoutes()).filter(\.isActive)
        let initialVehicles = availableVehicles ?? DriverViewModel.defaultVehicles
        self.driverProfile = driverProfile
        self.service = service ?? LocalDemoDriverTripService(routes: initialRoutes, vehicles: initialVehicles)
        self.locationManager = locationManager ?? DriverLocationManager()
        self.locationQueue = locationQueue ?? DriverLocationQueue()
        self.availableRoutes = initialRoutes
        self.availableVehicles = initialVehicles
        bindLocationManager()
    }
    
    deinit {
        simulationTask?.cancel()
    }
    
    func configure(service: any DriverTripProviding, driverProfile: DriverProfile) async {
        guard !isConfigured else { return }
        isConfigured = true
        self.service = service
        self.driverProfile = driverProfile
        await loadDriverData()
    }
    
    func applyNetworkResult(_ result: TransitNetworkResult) {
        routeGeometries = result.network.routeGeometries
        routePickupPoints = result.network.pickupPoints
        requestableRoutes = result.network.routes.filter(\.isActive)
        if service is LocalDemoDriverTripService {
            let selectedID = selectedRoute?.routeID
            availableRoutes = result.network.routes.filter(\.isActive)
            selectedRoute = selectedID.flatMap { id in availableRoutes.first { $0.routeID == id } }
        }
        updateRouteIntelligence()
        refreshReadiness()
    }
    
    var canStartTrip: Bool {
        let hasValidAssignment = selectedAssignment.map { assignment in
            assignment.isAcknowledged && selectedVehicle?.id == assignment.vehicle.id &&
                selectedRoute?.routeID == assignment.route.routeID
        } ?? false
        let isLocalOrTestProvider = !(service is RESTDriverTripService)
        let hasPreTripClearance = preTripCheck?.passed == true || isLocalOrTestProvider
        return (hasValidAssignment || (selectedAssignment == nil && isLocalOrTestProvider)) && hasPreTripClearance &&
            selectedVehicle != nil && selectedRoute != nil && tripStatus != .active &&
            !isStartingTrip && !isLoadingData
    }
    var canEndTrip: Bool { tripStatus == .active }
    var presentationState: DriverPresentationState { tripStatus == .active ? .activeTrip : .setup }
    var canSaveOperationalStatus: Bool {
        guard let activeTripSession, !isSavingOperationalStatus else {
            return false
        }
        if !DriverOperationalReason.options(for: selectedOperationalStatus).isEmpty,
           selectedOperationalReason == nil {
            return false
        }
        return selectedOperationalStatus != activeTripSession.operationalStatus ||
            selectedOperationalReason?.rawValue != activeTripSession.operationalReason ||
            passengerStatusNote.trimmingCharacters(in: .whitespacesAndNewlines) != (activeTripSession.passengerNote ?? "")
    }
    
    var validationMessage: String? {
        if isLoadingData { return "Loading driver assignments." }
        if assignments.isEmpty && service is RESTDriverTripService { return "No current shift assignment. Ask Admin to assign your bus and route direction." }
        if selectedAssignment?.isAcknowledged == false { return "Review and acknowledge the Admin assignment before starting your shift." }
        if selectedAssignment?.isAcknowledged == true && preTripCheck?.passed != true && service is RESTDriverTripService {
            return "Complete the pre-trip vehicle check before starting your shift."
        }
        if selectedVehicle == nil && selectedRoute == nil { return "Select your assigned vehicle and route to start a shift." }
        if selectedVehicle == nil { return "Select a vehicle to start a trip." }
        if selectedRoute == nil { return "Select a route direction to start a trip." }
        return nil
    }
    
    func loadDriverData() async {
        isLoadingData = true
        serviceErrorMessage = nil
        defer { isLoadingData = false; refreshReadiness() }
        do {
            availableVehicles = try await service.fetchVehicles()
            availableRoutes = try await service.fetchRoutes().filter(\.isActive)
            assignments = try await service.fetchAssignments()
            routeChangeRequests = try await service.fetchRouteChangeRequests()
            let history = try await service.fetchTripHistory(driver: driverProfile)
            recentTrips = history.0
            shiftSummary = history.1
            selectAssignment(assignments.first)
            if let restoredTrip = try await service.fetchActiveTrip(driver: driverProfile) {
                activate(restoredTrip)
                AppLogger.debug("Trip restored: \(restoredTrip.id)", category: .location)
            }
        } catch {
            if error as? DriverTripServiceError == .inactiveOrExpiredTrip {
                handleExpiredActiveTrip()
                return
            }
            serviceErrorMessage = error.localizedDescription
        }
    }
    
    @discardableResult
    func startTrip() async -> Bool {
        guard !isStartingTrip, let selectedVehicle, let selectedRoute, canStartTrip else {
            refreshReadiness()
            return false
        }
        isStartingTrip = true
        serviceErrorMessage = nil
        defer { isStartingTrip = false }
        do {
            let trip = try await service.startTrip(vehicleID: selectedVehicle.id, routeID: selectedRoute.routeID, assignmentID: selectedAssignment?.id, driver: driverProfile)
            activate(trip)
            AppLogger.debug("Trip started: \(trip.id)", category: .location)
            return true
        } catch {
            serviceErrorMessage = error.localizedDescription
            refreshReadiness()
            return false
        }
    }

    func selectAssignment(_ assignment: DriverRouteAssignment?) {
        selectedAssignment = assignment
        selectedVehicle = assignment?.vehicle
        selectedRoute = assignment?.route
        assignmentChecks = assignment?.acknowledgementChecks ?? assignmentChecks.mapValues { _ in false }
        preTripCheck = nil
        if let assignment, assignment.isAcknowledged {
            Task { [weak self] in
                guard let self else { return }
                do {
                    self.preTripCheck = try await self.service.fetchPreTripCheck(assignmentID: assignment.id)
                    self.refreshReadiness()
                } catch { self.serviceErrorMessage = error.localizedDescription }
            }
        }
        updateRouteIntelligence()
        refreshReadiness()
    }

    func acknowledgeSelectedAssignment() async {
        guard let selectedAssignment, !selectedAssignment.isAcknowledged else { return }
        guard assignmentChecks.values.allSatisfy({ $0 }) else {
            serviceErrorMessage = "Confirm every assignment item first."
            return
        }
        do {
            let checks = DriverAssignmentAcknowledgementRequestDTO(
                correctVehicle: assignmentChecks["correct_vehicle"] == true,
                correctRoute: assignmentChecks["correct_route"] == true,
                correctDirection: assignmentChecks["correct_direction"] == true,
                destinationSign: assignmentChecks["destination_sign"] == true,
                startingPoint: assignmentChecks["starting_point"] == true,
                notesReviewed: assignmentChecks["notes_reviewed"] == true
            )
            let updated = try await service.acknowledgeAssignment(id: selectedAssignment.id, checks: checks)
            if let index = assignments.firstIndex(where: { $0.id == updated.id }) { assignments[index] = updated }
            selectAssignment(updated)
        } catch { serviceErrorMessage = error.localizedDescription }
    }

    func completePreTripCheck(notes: String? = nil) async {
        guard let assignment = selectedAssignment, !isSavingPreTripCheck else { return }
        isSavingPreTripCheck = true
        defer { isSavingPreTripCheck = false }
        do {
            let request = DriverPreTripCheckRequestDTO(
                correctAssignedVehicle: preTripChecks["correct_assigned_vehicle"] == true,
                gpsPermissionAvailable: preTripChecks["gps_permission_available"] == true,
                mobileDataConnected: preTripChecks["mobile_data_connected"] == true,
                phoneCharging: preTripChecks["phone_charging"] == true,
                vehicleOperational: preTripChecks["vehicle_operational"] == true,
                destinationSignDisplayed: preTripChecks["destination_sign_displayed"] == true,
                emergencyContactAvailable: preTripChecks["emergency_contact_available"] == true,
                notes: notes
            )
            preTripCheck = try await service.completePreTripCheck(assignmentID: assignment.id, check: request)
            if preTripCheck?.passed != true { serviceErrorMessage = "Complete every pre-trip check before starting." }
            refreshReadiness()
        } catch { serviceErrorMessage = error.localizedDescription }
    }

    func pauseForLunch() async {
        guard let activeTripSession, !activeTripSession.isLocationSharingPaused, !isUpdatingShiftPause else { return }
        isUpdatingShiftPause = true
        defer { isUpdatingShiftPause = false }
        do {
            uploadCoordinator?.stop()
            locationManager.stopUpdates()
            simulationTask?.cancel()
            let updated = try await service.pauseTrip(tripID: activeTripSession.id, reason: "lunch", driver: driverProfile)
            self.activeTripSession = updated
            gpsStatusText = "Paused"
            trackingModeText = "Paused for lunch"
            connectionStatus = service is LocalDemoDriverTripService ? .demoConnected : .backendConnected
        } catch {
            serviceErrorMessage = error.localizedDescription
            startLocationWork(tripID: activeTripSession.id)
        }
    }

    func resumeShift() async {
        guard let activeTripSession, activeTripSession.isLocationSharingPaused, !isUpdatingShiftPause else { return }
        isUpdatingShiftPause = true
        defer { isUpdatingShiftPause = false }
        do {
            let updated = try await service.resumeTrip(tripID: activeTripSession.id, driver: driverProfile)
            self.activeTripSession = updated
            if service is LocalDemoDriverTripService { startSimulation() }
            startLocationWork(tripID: updated.id)
        } catch { serviceErrorMessage = error.localizedDescription }
    }
    
    func endTrip() async {
        guard let activeTripSession else { cleanup(); return }
        let isPaused = activeTripSession.isLocationSharingPaused
        let finalLocation = locationManager.latestValidLocation.flatMap { location -> DriverLocationEventDTO? in
            var factory = locationFactory
            return factory.eventDecision(from: location, notBefore: activeTripSession.startedAt).event
        }
        do {
            if let finalLocation, !isPaused { try locationQueue.enqueue(finalLocation, tripID: activeTripSession.id) }
            uploadCoordinator?.stop()
            if !isPaused { try await uploadPendingOnce(tripID: activeTripSession.id) }
            let ended = try await service.endTrip(tripID: activeTripSession.id, finalLocation: nil, driver: driverProfile)
            self.activeTripSession = ended
            stopTripWork(clearQueue: true)
            tripStatus = .ended
            connectionStatus = .offline
            recentTrips.insert(ended, at: 0)
            let history = try await service.fetchTripHistory(driver: driverProfile)
            recentTrips = history.0
            shiftSummary = history.1
            AppLogger.debug("Trip ended: \(ended.id)", category: .location)
        } catch {
            serviceErrorMessage = error.localizedDescription
        }
    }
    
    func saveOperationalStatus() async {
        guard let activeTripSession, canSaveOperationalStatus else {
            return
        }
        isSavingOperationalStatus = true
        operationalStatusErrorMessage = nil
        defer { isSavingOperationalStatus = false }
        do {
            let cleanedNote = passengerStatusNote.trimmingCharacters(in: .whitespacesAndNewlines)
            let updated = try await service.updateOperationalStatus(
                tripID: activeTripSession.id,
                status: selectedOperationalStatus,
                reason: selectedOperationalReason?.rawValue,
                passengerNote: cleanedNote.isEmpty ? nil : cleanedNote,
                driver: driverProfile
            )
            self.activeTripSession = updated
            selectedOperationalStatus = updated.operationalStatus
            selectedOperationalReason = updated.operationalReason.flatMap(DriverOperationalReason.init(rawValue:))
            passengerStatusNote = updated.passengerNote ?? ""
        } catch {
            operationalStatusErrorMessage = error.localizedDescription
        }
    }
    
    func cleanup() {
        if tripStatus == .active {
            Task { await endTrip() }
        } else {
            stopTripWork(clearQueue: false)
            isStartingTrip = false
            connectionStatus = .offline
        }
    }
    
    func stopTrackingForSignOut() {
        stopTripWork(clearQueue: false)
        tripStatus = .notReady
        connectionStatus = .offline
        refreshDiagnosticsSummary()
    }
    
    func handleScenePhase(_ phaseName: String) {
        refreshDiagnosticsSummary(scenePhaseName: phaseName)
        refreshLongRunningTripReminder()
        if phaseName == "active", let tripID = activeTripSession?.id {
            uploadCoordinator?.kick()
            Task { await refreshActiveTripIfNeeded() }
            AppLogger.debug("Driver foreground retry triggered: trip_id=\(tripID)", category: .location)
        }
    }

    func requestAlwaysLocationPermission() {
        locationManager.retryBackgroundPermissionForActiveTrip()
    }
    
    func refreshReadiness() {
        guard tripStatus != .active else { return }
        tripStatus = canStartTrip ? .ready : .notReady
    }
    
    private func activate(_ trip: DriverTripSession) {
        activeTripSession = trip
        selectedOperationalStatus = trip.operationalStatus
        selectedOperationalReason = trip.operationalReason.flatMap(DriverOperationalReason.init(rawValue:))
        passengerStatusNote = trip.passengerNote ?? ""
        selectedVehicle = trip.vehicle
        selectedRoute = trip.route
        tripStatus = .active
        connectionStatus = service is LocalDemoDriverTripService ? .demoConnected : .backendConnected
        pendingOfflineUpdateCount = 0
        lastSimulatedLocationUpdate = Date()
        if !trip.isLocationSharingPaused {
            if service is LocalDemoDriverTripService { startSimulation() }
            startLocationWork(tripID: trip.id)
        } else {
            gpsStatusText = "Paused"
            trackingModeText = "Paused for lunch"
        }
    }
    
    private func startLocationWork(tripID: String) {
        locationManager.requestWhenInUsePermission()
        locationManager.startUpdates()
        let coordinator = DriverLocationUploadCoordinator(
            queue: locationQueue,
            service: service,
            configuration: AppConfiguration.current.driverTrackingConfiguration,
            onTripBecameInactive: { [weak self] in
                self?.handleExpiredActiveTrip()
            }
        )
        uploadCoordinator = coordinator
        uploadCancellables.removeAll()
        coordinator.$pendingEventCount
            .sink { [weak self] count in self?.pendingOfflineUpdateCount = count }
            .store(in: &uploadCancellables)
        coordinator.$lastSuccessfulUpload
            .sink { [weak self] date in self?.lastSuccessfulUpload = date }
            .store(in: &uploadCancellables)
        coordinator.$lastUploadError
            .sink { [weak self] error in self?.lastUploadError = error }
            .store(in: &uploadCancellables)
        coordinator.$currentUploadBackoff
            .sink { [weak self] backoff in
                self?.uploadBackoffText = backoff > 0 ? String(format: "%.0f sec", backoff) : "None"
                self?.refreshDiagnosticsSummary()
            }
            .store(in: &uploadCancellables)
        coordinator.$connectionState
            .sink { [weak self] state in
                self?.applyUploadConnectionState(state)
            }
            .store(in: &uploadCancellables)
        coordinator.updateLowPowerMode(locationManager.isLowPowerModeEnabled)
        coordinator.start(tripID: tripID)
        refreshLongRunningTripReminder()
        refreshDiagnosticsSummary()
    }
    
    private func stopTripWork(clearQueue: Bool) {
        simulationTask?.cancel()
        simulationTask = nil
        locationManager.stopUpdates()
        uploadCoordinator?.stop()
        uploadCancellables.removeAll()
        if clearQueue, let tripID = activeTripSession?.id { try? locationQueue.clear(tripID: tripID) }
        activeTripSession = nil
        refreshDiagnosticsSummary()
    }
    
    private func bindLocationManager() {
        locationManager.$gpsStatus
            .map(\.displayName)
            .assign(to: &$gpsStatusText)
        locationManager.$horizontalAccuracy
            .map { accuracy in accuracy.map { String(format: "%.0f m", $0) } ?? "Not available" }
            .assign(to: &$gpsAccuracyText)
        locationManager.$latestValidLocation
            .compactMap { $0 }
            .sink { [weak self] location in self?.handleLocation(location) }
            .store(in: &cancellables)
        locationManager.$trackingModeText
            .assign(to: &$trackingModeText)
        locationManager.$backgroundTrackingStatusText
            .assign(to: &$backgroundTrackingStatusText)
        locationManager.$permissionStatusText
            .assign(to: &$permissionStatusText)
        locationManager.$authorizationStatus
            .map { $0 == .authorizedWhenInUse }
            .assign(to: &$needsAlwaysLocationPermission)
        locationManager.$isLowPowerModeEnabled
            .sink { [weak self] enabled in
                self?.lowPowerModeText = enabled ? "On" : "Off"
                self?.uploadCoordinator?.updateLowPowerMode(enabled)
                self?.refreshDiagnosticsSummary()
            }
            .store(in: &cancellables)
    }
    
    private func handleLocation(_ location: CLLocation) {
        guard let session = activeTripSession, !session.isLocationSharingPaused else { return }
        currentCoordinate = location.coordinate
        updateRouteIntelligence()
        let tripID = session.id
        var eventFactory = locationFactory
        let decision = eventFactory.eventDecision(from: location, notBefore: session.startedAt)
        guard let event = decision.event else { return }
        locationFactory = eventFactory
        do {
            try locationQueue.enqueue(event, tripID: tripID)
            lastLocationUpdate = event.recordedAt
            pendingOfflineUpdateCount = (try? locationQueue.snapshot().pendingCount) ?? pendingOfflineUpdateCount
            uploadCoordinator?.kick()
        } catch {
            lastUploadError = error.localizedDescription
        }
    }
    
    private func uploadPendingOnce(tripID: String) async throws {
        let batch = try locationQueue.batch(for: tripID, limit: AppConfiguration.current.driverTrackingConfiguration.maximumUploadBatchSize)
        guard !batch.isEmpty else { return }
        let response = try await service.uploadLocations(tripID: tripID, events: batch.map(\.event))
        try locationQueue.remove(eventIDs: Set(response.acceptedEventIDs + response.duplicateEventIDs))
        locationQueue.markUploadSuccess()
        AppLogger.debug("Accepted event count: \(response.acceptedEventIDs.count)", category: .location)
        AppLogger.debug("Duplicate event count: \(response.duplicateEventIDs.count)", category: .location)
        AppLogger.debug("Queue remaining count: \((try? locationQueue.snapshot().pendingCount) ?? 0)", category: .location)
    }
    
    private func refreshActiveTripIfNeeded() async {
        do {
            if let restored = try await service.fetchActiveTrip(driver: driverProfile) {
                if activeTripSession?.id != restored.id {
                    activate(restored)
                } else {
                    activeTripSession = restored
                    selectedOperationalStatus = restored.operationalStatus
                    passengerStatusNote = restored.passengerNote ?? ""
                }
            } else if tripStatus == .active {
                handleExpiredActiveTrip()
            }
        } catch {
            serviceErrorMessage = error.localizedDescription
        }
    }
    
    private func applyUploadConnectionState(_ state: DriverLocationUploadCoordinator.ConnectionState) {
        guard !(service is LocalDemoDriverTripService) else {
            connectionStatus = .demoConnected
            return
        }
        switch state {
        case .idle, .uploading:
            connectionStatus = .backendConnected
        case .reconnecting:
            connectionStatus = .reconnecting
        case .stopped:
            connectionStatus = .offline
        }
    }
    
    private func startSimulation() {
        simulationTask?.cancel()
        simulationTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.lastSimulatedLocationUpdate = Date()
                }
            }
        }
    }
    
    private func refreshDiagnosticsSummary(scenePhaseName: String = "foreground") {
        diagnosticsSummary = "role=driver trip=\(activeTripSession?.id ?? "none") tracking=\(trackingModeText) scene=\(scenePhaseName) permission=\(permissionStatusText) lowPower=\(lowPowerModeText) queue=\(pendingOfflineUpdateCount) backoff=\(uploadBackoffText) lastUpload=\(lastSuccessfulUpload.map { JourneyPresentationFormatter.lastUpdated($0) } ?? "none") error=\(lastUploadError ?? "none")"
        AppLogger.debug("Driver diagnostics: \(diagnosticsSummary)", category: .location)
    }
    
    private func handleExpiredActiveTrip() {
        let message = DriverTripServiceError.inactiveOrExpiredTrip.localizedDescription
        stopTripWork(clearQueue: false)
        tripStatus = selectedVehicle != nil && selectedRoute != nil ? .ready : .notReady
        connectionStatus = .offline
        serviceErrorMessage = message
        longRunningTripReminderText = nil
        refreshReadiness()
    }
    
    private func refreshLongRunningTripReminder(now: Date = Date()) {
        guard let activeTripSession,
              now.timeIntervalSince(activeTripSession.startedAt) > AppConfiguration.current.longRunningTripReminderInterval else {
            longRunningTripReminderText = nil
            return
        }
        longRunningTripReminderText = "Is this trip still active?"
    }

    func requestRouteChange(routeID: String, reason: String, note: String?) async -> Bool {
        guard !isSubmittingDriverRequest else { return false }
        isSubmittingDriverRequest = true
        defer { isSubmittingDriverRequest = false }
        do {
            let request = try await service.requestRouteChange(routeID: routeID, reason: reason, note: note)
            routeChangeRequests.insert(request, at: 0)
            return true
        } catch {
            serviceErrorMessage = error.localizedDescription
            return false
        }
    }

    func reportRouteProblem(category: String, description: String) async -> Bool {
        guard !isSubmittingDriverRequest,
              let routeID = activeTripSession?.route.routeID ?? selectedRoute?.routeID else { return false }
        isSubmittingDriverRequest = true
        defer { isSubmittingDriverRequest = false }
        do {
            _ = try await service.reportRouteIssue(
                tripID: activeTripSession?.id,
                routeID: routeID,
                category: category,
                description: description,
                latitude: currentCoordinate?.latitude,
                longitude: currentCoordinate?.longitude
            )
            return true
        } catch {
            serviceErrorMessage = error.localizedDescription
            return false
        }
    }

    var selectedRouteGeometry: RouteGeometry? {
        guard let routeID = (activeTripSession?.route ?? selectedRoute)?.routeID else { return nil }
        return routeGeometries[routeID]
    }

    var selectedRoutePickupPoints: [PickupPoint] {
        guard let routeID = (activeTripSession?.route ?? selectedRoute)?.routeID else { return [] }
        return routePickupPoints.filter { $0.isActive && $0.routeIDs.contains(routeID) }
    }

    private func updateRouteIntelligence() {
        guard let coordinate = currentCoordinate,
              let geometry = selectedRouteGeometry,
              let projection = routeProjection(of: coordinate, on: geometry.coordinates) else {
            routeProgressPercent = nil
            distanceToEndpointMetres = nil
            nextMajorLandmark = selectedRoutePickupPoints.first?.landmark
            appearsOffRoute = false
            return
        }
        routeProgressPercent = Int((projection.progress * 100).rounded())
        distanceToEndpointMetres = projection.remainingDistance
        appearsOffRoute = projection.distanceFromRoute > 150
        let projectedPickups = selectedRoutePickupPoints.compactMap { pickup -> (PickupPoint, Double)? in
            guard let item = routeProjection(
                of: CLLocationCoordinate2D(latitude: pickup.latitude, longitude: pickup.longitude),
                on: geometry.coordinates
            ) else { return nil }
            return (pickup, item.progress)
        }
        nextMajorLandmark = projectedPickups
            .filter { $0.1 > projection.progress + 0.005 }
            .min(by: { $0.1 < $1.1 })?.0.landmark ?? selectedRoute?.destinationName
    }

    private func routeProjection(
        of coordinate: CLLocationCoordinate2D,
        on coordinates: [CLLocationCoordinate2D]
    ) -> (progress: Double, remainingDistance: Double, distanceFromRoute: Double)? {
        guard coordinates.count >= 2 else { return nil }
        let segmentLengths = zip(coordinates, coordinates.dropFirst()).map {
            CLLocation(latitude: $0.0.latitude, longitude: $0.0.longitude)
                .distance(from: CLLocation(latitude: $0.1.latitude, longitude: $0.1.longitude))
        }
        let total = segmentLengths.reduce(0, +)
        guard total > 0 else { return nil }
        let latitudeScale = 111_320.0
        let longitudeScale = cos(coordinate.latitude * .pi / 180) * 111_320.0
        var bestDistance = Double.greatestFiniteMagnitude
        var bestTravelled = 0.0
        var travelled = 0.0
        for index in 0..<(coordinates.count - 1) {
            let start = coordinates[index]
            let end = coordinates[index + 1]
            let ax = (start.longitude - coordinate.longitude) * longitudeScale
            let ay = (start.latitude - coordinate.latitude) * latitudeScale
            let bx = (end.longitude - coordinate.longitude) * longitudeScale
            let by = (end.latitude - coordinate.latitude) * latitudeScale
            let dx = bx - ax
            let dy = by - ay
            let denominator = dx * dx + dy * dy
            let t = denominator > 0 ? max(0, min(1, -(ax * dx + ay * dy) / denominator)) : 0
            let px = ax + t * dx
            let py = ay + t * dy
            let distance = hypot(px, py)
            if distance < bestDistance {
                bestDistance = distance
                bestTravelled = travelled + segmentLengths[index] * t
            }
            travelled += segmentLengths[index]
        }
        let progress = max(0, min(1, bestTravelled / total))
        return (progress, max(0, total - bestTravelled), bestDistance)
    }
    
    static let defaultVehicles: [DriverVehicleAssignment] = [
        DriverVehicleAssignment(id: "mock-bus-001", vehicleCode: "BUS 101", displayName: "BUS 101"),
        DriverVehicleAssignment(id: "mock-bus-002", vehicleCode: "BUS 204", displayName: "BUS 204"),
        DriverVehicleAssignment(id: "mock-bus-005", vehicleCode: "BUS 518", displayName: "BUS 518")
    ]
}
