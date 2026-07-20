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
    @Published private(set) var lowPowerModeText = "Off"
    @Published private(set) var uploadBackoffText = "None"
    @Published private(set) var diagnosticsSummary = ""
    @Published private(set) var longRunningTripReminderText: String?
    @Published var selectedOperationalStatus: DriverOperationalStatus = .inService
    @Published var passengerStatusNote = ""
    @Published private(set) var isSavingOperationalStatus = false
    @Published private(set) var operationalStatusErrorMessage: String?
    @Published private(set) var recentTrips: [DriverTripSession] = []
    @Published private(set) var shiftSummary: DriverShiftSummary = .empty
    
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
        self.driverProfile = driverProfile
        self.service = service ?? LocalDemoDriverTripService()
        self.locationManager = locationManager ?? DriverLocationManager()
        self.locationQueue = locationQueue ?? DriverLocationQueue()
        self.availableRoutes = (availableRoutes ?? RouteDataLoader.loadBundledRoutes()).filter(\.isActive)
        self.availableVehicles = availableVehicles ?? DriverViewModel.defaultVehicles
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
        guard service is LocalDemoDriverTripService else { return }
        let selectedID = selectedRoute?.routeID
        availableRoutes = result.network.routes.filter(\.isActive)
        selectedRoute = selectedID.flatMap { id in availableRoutes.first { $0.routeID == id } }
        refreshReadiness()
    }
    
    var canStartTrip: Bool { selectedVehicle != nil && selectedRoute != nil && tripStatus != .active && !isStartingTrip && !isLoadingData }
    var canEndTrip: Bool { tripStatus == .active }
    var presentationState: DriverPresentationState { tripStatus == .active ? .activeTrip : .setup }
    var canSaveOperationalStatus: Bool {
        guard let activeTripSession, !isSavingOperationalStatus else {
            return false
        }
        return selectedOperationalStatus != activeTripSession.operationalStatus ||
            passengerStatusNote.trimmingCharacters(in: .whitespacesAndNewlines) != (activeTripSession.passengerNote ?? "")
    }
    
    var validationMessage: String? {
        if isLoadingData { return "Loading driver assignments." }
        if selectedVehicle == nil && selectedRoute == nil { return "Select a vehicle and route to start a trip." }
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
            let history = try await service.fetchTripHistory(driver: driverProfile)
            recentTrips = history.0
            shiftSummary = history.1
            selectedVehicle = availableVehicles.first
            selectedRoute = availableRoutes.first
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
            let trip = try await service.startTrip(vehicleID: selectedVehicle.id, routeID: selectedRoute.routeID, driver: driverProfile)
            activate(trip)
            AppLogger.debug("Trip started: \(trip.id)", category: .location)
            return true
        } catch {
            serviceErrorMessage = error.localizedDescription
            refreshReadiness()
            return false
        }
    }
    
    func endTrip() async {
        guard let activeTripSession else { cleanup(); return }
        let finalLocation = locationManager.latestValidLocation.flatMap { location -> DriverLocationEventDTO? in
            var factory = locationFactory
            return factory.event(from: location)
        }
        do {
            if let finalLocation { try locationQueue.enqueue(finalLocation, tripID: activeTripSession.id) }
            uploadCoordinator?.stop()
            try await uploadPendingOnce(tripID: activeTripSession.id)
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
                passengerNote: cleanedNote.isEmpty ? nil : cleanedNote,
                driver: driverProfile
            )
            self.activeTripSession = updated
            selectedOperationalStatus = updated.operationalStatus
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
    
    func refreshReadiness() {
        guard tripStatus != .active else { return }
        tripStatus = canStartTrip ? .ready : .notReady
    }
    
    private func activate(_ trip: DriverTripSession) {
        activeTripSession = trip
        selectedOperationalStatus = trip.operationalStatus
        passengerStatusNote = trip.passengerNote ?? ""
        selectedVehicle = trip.vehicle
        selectedRoute = trip.route
        tripStatus = .active
        connectionStatus = service is LocalDemoDriverTripService ? .demoConnected : .backendConnected
        pendingOfflineUpdateCount = 0
        lastSimulatedLocationUpdate = Date()
        if service is LocalDemoDriverTripService { startSimulation() }
        startLocationWork(tripID: trip.id)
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
        locationManager.$isLowPowerModeEnabled
            .sink { [weak self] enabled in
                self?.lowPowerModeText = enabled ? "On" : "Off"
                self?.uploadCoordinator?.updateLowPowerMode(enabled)
                self?.refreshDiagnosticsSummary()
            }
            .store(in: &cancellables)
    }
    
    private func handleLocation(_ location: CLLocation) {
        guard let tripID = activeTripSession?.id else { return }
        var eventFactory = locationFactory
        let decision = eventFactory.eventDecision(from: location)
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
    
    static let defaultVehicles: [DriverVehicleAssignment] = [
        DriverVehicleAssignment(id: "mock-bus-001", vehicleCode: "BUS 101", displayName: "BUS 101"),
        DriverVehicleAssignment(id: "mock-bus-002", vehicleCode: "BUS 204", displayName: "BUS 204"),
        DriverVehicleAssignment(id: "mock-bus-005", vehicleCode: "BUS 518", displayName: "BUS 518")
    ]
}
