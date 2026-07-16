import SwiftUI
import CoreLocation
import Combine

// 3. This builds the visual layout your users see
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var networkStore: TransitNetworkStore
    @ObservedObject private var serviceAlertStore: ServiceAlertStore
    @StateObject private var viewModel: MapViewModel
    @StateObject private var passengerLocationManager = PassengerLocationManager()
    @StateObject private var liveVehicleService = LiveVehicleServiceStore(configuration: .current)
    @StateObject private var reportStore = PassengerReportStore()
    @State private var isShowingRouteSelection = false
    @State private var isShowingJourneyDetail = false
    @State private var isShowingSettings = false
    @State private var locationAlertMessage: String?
    @State private var statusRefreshDate = Date()
    @State private var lastLoggedVehicleStatus: String?
    @State private var lastLoggedScenePhase: ScenePhase?
    @State private var isShowingServiceAlerts = false
    @State private var selectedServiceAlert: ServiceAlert?
    @State private var isShowingProblemReport = false
    @State private var isConfirmingJourneyCancel = false

    init(
        serviceAlertStore: ServiceAlertStore,
        walkingDirectionsProvider: WalkingDirectionsProviding = FallbackWalkingDirectionsProvider()
    ) {
        self.serviceAlertStore = serviceAlertStore
        _viewModel = StateObject(wrappedValue: MapViewModel(walkingDirectionsProvider: walkingDirectionsProvider))
    }

    var body: some View {
        ZStack(alignment: .top) {
            SXMMapView(viewModel: viewModel,
                       passengerLocationManager: passengerLocationManager,
                       liveVehicleService: liveVehicleService,
                       selectedRouteID: viewModel.selectedRouteID,
                       selectedRouteIDs: viewModel.selectedRouteIDs,
                       selectedVehicleID: viewModel.selectedVehicle?.id,
                       recommendedPickupPoint: viewModel.recommendedPickupPoint,
                       transferPoint: viewModel.transferPoint,
                       walkingRoute: viewModel.walkingRouteToPickup,
                       walkingRouteProgress: viewModel.walkingRouteProgress,
                       walkingRouteOriginCoordinate: viewModel.walkingRouteOriginCoordinate,
                       walkingStartDraftCoordinate: viewModel.walkingStartDraftCoordinate,
                       isAdjustingWalkingStart: viewModel.isAdjustingWalkingStart,
                       centerOnUserRequestID: viewModel.centerOnUserRequestID,
                       fitTripRequestID: viewModel.fitTripRequestID,
                       passengerLocation: passengerLocationManager.latestReliableLocation)
                .edgesIgnoringSafeArea(.all)

            HStack(spacing: 8) {
                Text("SXMLiveBus")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)

                mapControlButton(systemName: "magnifyingglass", label: "Search destination", isEnabled: true) {
                    viewModel.presentDestinationSearch()
                }

                mapControlButton(systemName: "list.bullet", label: "Show routes", isEnabled: true) {
                    isShowingRouteSelection = true
                }

                mapControlButton(systemName: "xmark.circle", label: "Clear route selection", isEnabled: viewModel.selectedRoute != nil) {
                    viewModel.clearManualRouteSelection()
                }

                mapControlButton(systemName: "arrow.up.left.and.arrow.down.right", label: "Fit active trip", isEnabled: viewModel.hasActiveTrip) {
                    viewModel.requestFitTrip()
                }

                mapControlButton(systemName: "exclamationmark.bubble", label: "Report a problem", isEnabled: true) {
                    isShowingProblemReport = true
                }

                mapControlButton(systemName: "person.crop.circle", label: "Passenger settings", isEnabled: true) {
                    isShowingSettings = true
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.95))
            .cornerRadius(10)
            .shadow(radius: 4)
            .padding(.horizontal, 12)
            .padding(.top, 12)

            VStack {
                HStack {
                    Text(networkStore.isLoading ? "Updating route data" : viewModel.networkSource.displayName)
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.thinMaterial, in: Capsule())
                    Spacer()
                    VehicleStatusIndicator(text: vehicleStatusText)
                        .allowsHitTesting(false)
                }
                .padding(.top, 78)
                .padding(.trailing, 16)

                if !liveVehicleService.usesMockVehicleService,
                   let errorMessage = liveVehicleService.errorMessage,
                   !errorMessage.isEmpty {
                    VehicleErrorBanner(message: errorMessage) {
                        liveVehicleService.startUpdates(for: viewModel.selectedRouteIDs)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }

                if !activeServiceAlerts.isEmpty {
                    Button {
                        isShowingServiceAlerts = true
                    } label: {
                        ServiceAlertBanner(alerts: activeServiceAlerts)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Service alerts, \(activeServiceAlerts.count) active")
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                Spacer()
            }

            VStack {
                Spacer()

                if let activeJourney = viewModel.activePassengerJourney {
                    PassengerJourneyGuidanceCard(
                        journey: activeJourney,
                        activeRouteTitle: viewModel.activeJourneyLeg.map { JourneyPresentationFormatter.routeTitle($0.route) } ?? "Route not available",
                        pickupName: viewModel.activeJourneyLeg?.boardingPickupPoint.name ?? "Pickup not available",
                        pickupPoint: viewModel.activeJourneyLeg?.boardingPickupPoint,
                        selectedVehicle: viewModel.selectedVehicle,
                        suggestedVehicle: viewModel.suggestedJourneyVehicle,
                        walkingRoute: viewModel.walkingRouteToPickup,
                        walkingRouteProgress: viewModel.walkingRouteProgress,
                        isRecalculatingWalkingRoute: viewModel.isRecalculatingWalkingRoute,
                        walkingRerouteWarningMessage: viewModel.walkingRerouteWarningMessage,
                        isAdjustingWalkingStart: viewModel.isAdjustingWalkingStart,
                        walkingStartAdjustmentErrorMessage: viewModel.walkingStartAdjustmentErrorMessage,
                        etaSeconds: viewModel.estimatedArrivalSeconds,
                        lastVehicleUpdateTime: viewModel.lastLiveVehicleUpdateTime,
                        onAdjustWalkingStart: {
                            viewModel.beginWalkingStartAdjustment()
                        },
                        onConfirmWalkingStart: {
                            viewModel.confirmWalkingStartAdjustment()
                        },
                        onResetWalkingStart: {
                            viewModel.resetWalkingStartToCurrentLocation()
                        },
                        onCancelWalkingStartAdjustment: {
                            viewModel.cancelWalkingStartAdjustment()
                        },
                        onPrimaryAction: {
                            viewModel.performPassengerJourneyPrimaryAction()
                        },
                        onSelectSuggestedVehicle: {
                            if let vehicle = viewModel.suggestedJourneyVehicle {
                                viewModel.selectJourneyVehicle(vehicle)
                            }
                        },
                        onCancel: {
                            isConfirmingJourneyCancel = true
                        }
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 92)
                } else if let selectedRecommendation = viewModel.selectedRecommendation {
                    ActiveTripCard(
                        recommendation: selectedRecommendation,
                        lastVehicleUpdateTime: viewModel.lastLiveVehicleUpdateTime,
                        activeLegIndex: viewModel.activeJourneyLegIndex,
                        canReverseDirection: viewModel.selectedReverseRoute != nil,
                        onViewJourney: {
                            isShowingJourneyDetail = true
                        },
                        onViewOptions: {
                            viewModel.showRouteOptionsAgain()
                        },
                        onReverseDirection: {
                            viewModel.reverseSelectedRoute()
                        },
                        onAdvanceLeg: {
                            viewModel.advanceToNextLeg()
                        },
                        onClearTrip: {
                            viewModel.clearTrip()
                        }
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 92)
                } else {
                    NearestPickupCard(
                        pickupPoint: viewModel.nearestPickupPoint,
                        distanceMetres: viewModel.nearestPickupPointDistanceMetres,
                        approachingVehicle: viewModel.approachingVehicle,
                        estimatedArrivalResult: viewModel.estimatedArrivalResult,
                        hasPassengerLocation: passengerLocationManager.latestReliableLocation != nil,
                        onViewTapped: {
                            if let pickupPoint = viewModel.nearestPickupPoint {
                                viewModel.selectedPickupPoint = pickupPoint
                            }
                        }
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 92)
                }
            }

            VStack {
                Spacer()

                HStack {
                    Spacer()

                    Button {
                        handleCenterOnMeTapped()
                    } label: {
                        Image(systemName: "location.fill")
                            .font(.title3.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(Circle())
                    .shadow(radius: 4)
                    .disabled(passengerLocationManager.authorizationStatus == .denied || passengerLocationManager.authorizationStatus == .restricted)
                    .accessibilityLabel("Center map on my location")
                    .padding(.trailing, 16)
                    .padding(.bottom, 28)
                }
            }
        }
        .sheet(item: $viewModel.selectedVehicle) { vehicle in
            VehicleDetailsView(
                vehicle: vehicle,
                destinationPickupPoint: viewModel.etaDestinationPickupPoint,
                selectedRouteID: viewModel.selectedRouteID
            )
        }
        .sheet(item: $viewModel.selectedPickupPoint) { pickupPoint in
            PickupPointDetailsView(pickupPoint: pickupPoint)
        }
        .sheet(isPresented: $isShowingRouteSelection) {
            RouteSelectionSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isDestinationSearchPresented) {
            DestinationSearchView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isRouteRecommendationsPresented) {
            RouteRecommendationView(viewModel: viewModel)
        }
        .sheet(isPresented: $isShowingJourneyDetail) {
            JourneyDetailView(viewModel: viewModel)
        }
        .sheet(isPresented: $isShowingSettings) {
            AccountSettingsView()
                .environmentObject(session)
        }
        .sheet(isPresented: $isShowingProblemReport) {
            PassengerReportForm(
                store: reportStore,
                context: passengerReportContext,
                onClose: {
                    isShowingProblemReport = false
                }
            )
        }
        .sheet(isPresented: $isShowingServiceAlerts) {
            NavigationView {
                List(activeServiceAlerts) { alert in
                    Button {
                        selectedServiceAlert = alert
                    } label: {
                        ServiceAlertRow(alert: alert)
                    }
                }
                .navigationTitle("Service Alerts")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            isShowingServiceAlerts = false
                        }
                    }
                }
            }
        }
        .sheet(item: $selectedServiceAlert) { alert in
            NavigationView {
                List {
                    Section(alert.severity.displayName) {
                        Label(alert.title, systemImage: alert.severity.systemImageName)
                            .font(.headline)
                        Text(alert.message)
                        Text(alert.affectedRouteIDs.isEmpty ? "All routes" : alert.affectedRouteIDs.joined(separator: ", "))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .navigationTitle("Alert Details")
            }
        }
        .onChange(of: viewModel.selectedRecommendation) { _, selectedRecommendation in
            if selectedRecommendation == nil {
                isShowingJourneyDetail = false
            }
        }
        .alert("Location", isPresented: locationAlertBinding) {
            Button("OK", role: .cancel) {
                locationAlertMessage = nil
            }
        } message: {
            Text(locationAlertMessage ?? "")
        }
        .confirmationDialog(
            "Cancel journey?",
            isPresented: $isConfirmingJourneyCancel,
            titleVisibility: .visible
        ) {
            Button("Cancel Journey", role: .destructive) {
                viewModel.cancelActivePassengerJourney()
            }
            Button("Keep Journey", role: .cancel) {}
        } message: {
            Text("This clears the active passenger journey on this device.")
        }
        .onReceive(passengerLocationManager.$locationErrorMessage) { message in
            if let message, !message.isEmpty {
                locationAlertMessage = message
            }
        }
        .onReceive(passengerLocationManager.$latestReliableLocation) { location in
            viewModel.updateNearestPickupPoint(passengerLocation: location)
        }
        .onReceive(liveVehicleService.$vehicles) { vehicles in
            viewModel.updateLiveVehicles(vehicles)
        }
        .onReceive(liveVehicleService.$isLoading) { isLoading in
            viewModel.updateLiveVehicleLoadingState(
                isLoading: isLoading,
                errorMessage: liveVehicleService.errorMessage,
                lastSuccessfulUpdate: liveVehicleService.lastSuccessfulUpdate
            )
        }
        .onReceive(liveVehicleService.$errorMessage) { errorMessage in
            viewModel.updateLiveVehicleLoadingState(
                isLoading: liveVehicleService.isLoading,
                errorMessage: errorMessage,
                lastSuccessfulUpdate: liveVehicleService.lastSuccessfulUpdate
            )
        }
        .task {
            serviceAlertStore.configureREST(baseURL: AppConfiguration.current.apiBaseURL)
            await networkStore.loadIfNeeded()
            if let result = networkStore.result { viewModel.applyNetworkResult(result) }
            reportStore.configure(baseURL: AppConfiguration.current.apiBaseURL)
            await serviceAlertStore.refreshPassengerAlerts(routeIDs: viewModel.selectedRouteIDs)
        }
        .onReceive(networkStore.$result.compactMap { $0 }) { result in
            viewModel.applyNetworkResult(result)
        }
        .onAppear {
            handleScenePhaseChange(scenePhase)
            logVehicleStatusIfNeeded(vehicleStatusText)
        }
        .onDisappear {
            liveVehicleService.stopUpdates()
        }
        .onChange(of: viewModel.selectedRouteIDs) { _, selectedRouteIDs in
            if scenePhase == .active {
                liveVehicleService.startUpdates(for: selectedRouteIDs)
                Task { await serviceAlertStore.refreshPassengerAlerts(routeIDs: selectedRouteIDs) }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { date in
            statusRefreshDate = date
        }
        .onChange(of: vehicleStatusText) { _, status in
            logVehicleStatusIfNeeded(status)
        }
    }

    private func mapControlButton(systemName: String, label: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.subheadline.weight(.semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private var vehicleStatusText: String {
        if liveVehicleService.usesMockVehicleService {
            if liveVehicleService.isRunning,
               !liveVehicleService.vehicles.isEmpty {
                return "Mock Live"
            }

            if liveVehicleService.isLoading {
                return "Updating…"
            }

            return "Paused"
        }

        if liveVehicleService.isLoading,
           liveVehicleService.lastSuccessfulUpdate == nil {
            return "Updating…"
        }

        guard let lastSuccessfulUpdate = liveVehicleService.lastSuccessfulUpdate else {
            return liveVehicleService.isLoading ? "Updating…" : "Offline"
        }

        let age = statusRefreshDate.timeIntervalSince(lastSuccessfulUpdate)
        if age > 120 {
            return "Offline"
        }

        if age > 30 {
            return "Delayed"
        }

        if liveVehicleService.isLoading,
           !liveVehicleService.usesMockVehicleService {
            return "Updating…"
        }

        return liveVehicleService.usesMockVehicleService ? "Mock Live" : "Live"
    }

    private var activeServiceAlerts: [ServiceAlert] {
        serviceAlertStore.activeAlerts(affecting: viewModel.selectedRouteIDs)
            .sorted { lhs, rhs in
                if lhs.severity.priority != rhs.severity.priority {
                    return lhs.severity.priority < rhs.severity.priority
                }
                return lhs.startDate > rhs.startDate
            }
    }

    private var passengerReportContext: PassengerReportContext {
        let pickupID = viewModel.selectedPickupPoint?.id ?? viewModel.recommendedPickupPoint?.id
        let vehicleID = viewModel.selectedVehicle?.vehicleID
        let tripID = viewModel.selectedVehicle?.tripID
        let serviceAlertID = selectedServiceAlert?.id.uuidString
        let source = viewModel.activePassengerJourney == nil ? "passenger_map" : "active_journey"
        return PassengerReportContext(
            routeID: viewModel.selectedRouteID,
            pickupID: pickupID,
            vehicleID: vehicleID,
            tripID: tripID,
            serviceAlertID: serviceAlertID,
            source: source
        )
    }

    private func logVehicleStatusIfNeeded(_ status: String) {
        guard status != lastLoggedVehicleStatus else {
            return
        }

        lastLoggedVehicleStatus = status
        let logStatus = status == "Updating…" ? "Updating" : status
        AppLogger.debug("Vehicle status badge: \(logStatus)", category: .vehicle)
    }

    private func handleScenePhaseChange(_ newPhase: ScenePhase) {
        logScenePhaseIfNeeded(newPhase)

        switch newPhase {
        case .active:
            liveVehicleService.startUpdates(for: viewModel.selectedRouteIDs)
            Task { await serviceAlertStore.refreshPassengerAlerts(routeIDs: viewModel.selectedRouteIDs) }
        case .inactive:
            break
        case .background:
            liveVehicleService.stopUpdates()
        @unknown default:
            break
        }
    }

    private func logScenePhaseIfNeeded(_ scenePhase: ScenePhase) {
        guard lastLoggedScenePhase != scenePhase else {
            return
        }

        lastLoggedScenePhase = scenePhase
        AppLogger.debug("Scene phase changed: \(scenePhaseLogName(for: scenePhase))", category: .vehicle)
    }

    private func scenePhaseLogName(for scenePhase: ScenePhase) -> String {
        switch scenePhase {
        case .active:
            return "active"
        case .inactive:
            return "inactive"
        case .background:
            return "background"
        @unknown default:
            return "unknown"
        }
    }

    private var locationAlertBinding: Binding<Bool> {
        Binding(
            get: { locationAlertMessage != nil },
            set: { isPresented in
                if !isPresented {
                    locationAlertMessage = nil
                }
            }
        )
    }

    private func handleCenterOnMeTapped() {
        passengerLocationManager.refreshLocationServicesEnabled()

        switch passengerLocationManager.authorizationStatus {
        case .notDetermined:
            passengerLocationManager.requestWhenInUsePermission()
        case .authorizedWhenInUse, .authorizedAlways:
            if passengerLocationManager.latestReliableLocation != nil {
                viewModel.requestCenterOnUser()
            } else {
                passengerLocationManager.requestCurrentLocation()
                locationAlertMessage = "Waiting for a reliable location. Try again in a moment."
            }
        case .denied, .restricted:
            locationAlertMessage = "Location permission is denied. Allow location access in Settings to center the map on your location."
        @unknown default:
            locationAlertMessage = "Location permission is unavailable."
        }
    }
}

private struct VehicleStatusIndicator: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.95))
            .foregroundColor(.primary)
            .cornerRadius(8)
            .shadow(radius: 2)
    }
}

private struct VehicleErrorBanner: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.caption)
                .foregroundColor(.primary)
                .lineLimit(2)

            Spacer(minLength: 8)

            Button("Retry", action: onRetry)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
        }
        .padding(10)
        .background(Color.white.opacity(0.96))
        .cornerRadius(8)
        .shadow(radius: 2)
    }
}

private struct ServiceAlertBanner: View {
    let alerts: [ServiceAlert]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let alert = alerts.first {
                ServiceAlertRow(alert: alert)
            }

            if alerts.count > 1 {
                Text("\(alerts.count) active alerts")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.96))
        .cornerRadius(8)
        .shadow(radius: 2)
    }
}

private struct ServiceAlertRow: View {
    let alert: ServiceAlert

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(alert.severity.displayName): \(alert.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
                Text(alert.message)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: alert.severity.systemImageName)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PassengerJourneyGuidanceCard: View {
    let journey: PassengerJourney
    let activeRouteTitle: String
    let pickupName: String
    let pickupPoint: PickupPoint?
    let selectedVehicle: LiveVehicle?
    let suggestedVehicle: LiveVehicle?
    let walkingRoute: WalkingRoute?
    let walkingRouteProgress: WalkingRouteProgress?
    let isRecalculatingWalkingRoute: Bool
    let walkingRerouteWarningMessage: String?
    let isAdjustingWalkingStart: Bool
    let walkingStartAdjustmentErrorMessage: String?
    let etaSeconds: TimeInterval?
    let lastVehicleUpdateTime: Date?
    let onAdjustWalkingStart: () -> Void
    let onConfirmWalkingStart: () -> Void
    let onResetWalkingStart: () -> Void
    let onCancelWalkingStartAdjustment: () -> Void
    let onPrimaryAction: () -> Void
    let onSelectSuggestedVehicle: () -> Void
    let onCancel: () -> Void
    @State private var isShowingWalkingSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(journey.destinationDisplayName)
                        .font(.subheadline.weight(.semibold))
                    Text(journey.state.displayName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if journey.totalLegCount > 1 {
                    Text("Leg \(journey.currentLegIndex) of \(journey.totalLegCount)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }

            Text(activeRouteTitle)
                .font(.footnote.weight(.semibold))
            Text("Pickup: \(pickupName)")
                .font(.caption)
                .foregroundColor(.secondary)
            Text(pickupGuidanceText)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Use caution and follow local pedestrian and traffic rules.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if journey.state == .headingToPickup, let walkingRoute {
                walkingRouteSummary(walkingRoute)
                if isRecalculatingWalkingRoute {
                    Label("Recalculating walking route...", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                if let walkingRerouteWarningMessage {
                    Text(walkingRerouteWarningMessage)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                walkingStartControls
            }
            Text(vehicleText)
                .font(.caption)
                .foregroundColor(.secondary)
            Text("ETA: \(etaText)")
                .font(.caption)
                .foregroundColor(.secondary)
            Text(JourneyPresentationFormatter.lastUpdated(lastVehicleUpdateTime))
                .font(.caption2)
                .foregroundColor(.secondary)

            HStack {
                Button(journey.state.primaryActionTitle, action: onPrimaryAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(journey.state.isTerminal || (journey.state == .waitingAtPickup && suggestedVehicle == nil))
                if journey.state == .waitingAtPickup, suggestedVehicle != nil {
                    Button("Use Suggested Bus", action: onSelectSuggestedVehicle)
                        .buttonStyle(.bordered)
                }
                Button("Cancel", role: .destructive, action: onCancel)
                    .buttonStyle(.bordered)
                    .disabled(journey.state.isTerminal)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.white.opacity(0.96))
        .cornerRadius(8)
        .shadow(radius: 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var vehicleText: String {
        if let selectedVehicle {
            return "\(selectedVehicle.publicVehicleCode): \(selectedVehicle.operationalStatus.passengerDescription)"
        }
        if let suggestedVehicle {
            return "Suggested: \(suggestedVehicle.publicVehicleCode)"
        }
        return "No eligible bus selected"
    }

    private var pickupGuidanceText: String {
        guard let pickupPoint else {
            return "Confirm the correct travel direction and wait in a safe, legal boarding area."
        }
        if let instructions = pickupPoint.boardingInstructions, !instructions.isEmpty {
            return instructions
        }
        if let landmark = pickupPoint.boardingLandmark, !landmark.isEmpty {
            return "Board at \(landmark). \(pickupPoint.sideOfRoad.guidanceText)"
        }
        if !pickupPoint.landmark.isEmpty {
            return "Board near \(pickupPoint.landmark). \(pickupPoint.sideOfRoad.guidanceText)"
        }
        return pickupPoint.sideOfRoad.guidanceText
    }

    private var etaText: String {
        guard let etaSeconds else {
            return "Not available"
        }
        let minutes = max(1, Int((etaSeconds / 60).rounded()))
        return "\(minutes) min"
    }

    @ViewBuilder
    private func walkingRouteSummary(_ route: WalkingRoute) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(walkingRouteHeader(route), systemImage: "figure.walk")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(route.availability == .available ? "Route available" : "Approximate")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            Text(walkingRouteProgress?.currentStep?.instruction ?? route.steps.first?.instruction ?? route.message ?? walkingRouteSafetyText(route))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let walkingRouteProgress {
                Text(progressText(walkingRouteProgress, route: route))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            Text(walkingRouteSafetyText(route))
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !route.steps.isEmpty {
                DisclosureGroup(isExpanded: $isShowingWalkingSteps) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(route.steps.sorted { $0.order < $1.order }) { step in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(step.order). \(step.instruction)")
                                    .font(.caption)
                                    .foregroundColor(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    if let distance = step.distanceMetres {
                                        Text(VehicleETAService.formattedDistance(distance))
                                    }
                                    if let name = step.streetOrLandmarkName, !name.isEmpty, name != "-" {
                                        Text(name)
                                    }
                                }
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Walking steps")
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .padding(8)
        .background(Color.blue.opacity(0.08))
        .cornerRadius(8)
    }

    private func walkingRouteHeader(_ route: WalkingRoute) -> String {
        let remainingDistance = walkingRouteProgress?.remainingDistanceMetres ?? route.distanceMetres
        let remainingDuration = estimatedRemainingDuration(route: route, remainingDistance: remainingDistance)
        let minutes = max(1, Int((remainingDuration / 60).rounded()))
        return "Walk \(minutes) min · \(VehicleETAService.formattedDistance(remainingDistance))"
    }

    private func walkingRouteSafetyText(_ route: WalkingRoute) -> String {
        if route.availability == .available && route.source == .realProvider {
            return "Suggested walking route. Conditions may differ. Follow local signs and use caution."
        }
        return "Approximate direction only. A verified walking route is unavailable."
    }

    private func progressText(_ progress: WalkingRouteProgress, route: WalkingRoute) -> String {
        if progress.isNearPickup {
            return "You are near the pickup area. Check the boarding landmark and side of road."
        }
        if let step = progress.currentStep,
           let distance = progress.distanceToCurrentStepMetres {
            return "Next: \(step.instruction) · \(VehicleETAService.formattedDistance(distance))"
        }
        return "Remaining: \(VehicleETAService.formattedDistance(progress.remainingDistanceMetres))"
    }

    private func estimatedRemainingDuration(route: WalkingRoute, remainingDistance: CLLocationDistance) -> TimeInterval {
        guard route.distanceMetres > 0 else { return route.estimatedDurationSeconds }
        return max(0, route.estimatedDurationSeconds * (remainingDistance / route.distanceMetres))
    }

    @ViewBuilder
    private var walkingStartControls: some View {
        if isAdjustingWalkingStart {
            VStack(alignment: .leading, spacing: 6) {
                Label("Walking start", systemImage: "mappin.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.orange)
                Text("Move the pin to the road or entrance where you will begin walking.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your location remains the blue dot. Walking start is the orange pin.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Choose an entrance or road you can safely access. The app may not know about gates, fences, private property, or temporary conditions.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let walkingStartAdjustmentErrorMessage {
                    Text(walkingStartAdjustmentErrorMessage)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Use this starting point", action: onConfirmWalkingStart)
                        .buttonStyle(.borderedProminent)
                    Button("Reset to my location", action: onResetWalkingStart)
                        .buttonStyle(.bordered)
                    Button("Cancel", action: onCancelWalkingStartAdjustment)
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
            .padding(8)
            .background(Color.orange.opacity(0.10))
            .cornerRadius(8)
        } else {
            Button("Wrong starting road? Adjust starting point", action: onAdjustWalkingStart)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

private struct PassengerReportForm: View {
    @ObservedObject var store: PassengerReportStore
    let context: PassengerReportContext
    let onClose: () -> Void
    @State private var category: PassengerReportCategory = .appProblem
    @State private var description = ""
    @State private var contactEmail = ""
    @State private var contactConsent = false

    var body: some View {
        NavigationView {
            Form {
                if let draft = store.failedDraft {
                    Section("Saved Draft") {
                        Text(draft.description)
                            .font(.caption)
                            .lineLimit(3)
                        HStack {
                            Button("Retry") {
                                Task { await store.submit(draft) }
                            }
                            Button("Discard", role: .destructive) {
                                store.discardDraft()
                            }
                        }
                    }
                }

                Section("Problem") {
                    Picker("Category", selection: $category) {
                        ForEach(PassengerReportCategory.allCases) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                    TextEditor(text: $description)
                        .frame(minHeight: 120)
                    Text("Do not include private information or precise location history.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("Optional Contact") {
                    TextField("Email", text: $contactEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("I agree Admin may use this email to follow up", isOn: $contactConsent)
                        .disabled(contactEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let confirmation = store.confirmationMessage {
                    Section {
                        Label(confirmation, systemImage: "checkmark.circle")
                            .foregroundColor(.secondary)
                    }
                }

                if let error = store.errorMessage {
                    Section {
                        Label(error, systemImage: "wifi.exclamationmark")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Report a Problem")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onClose)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.isSubmitting ? "Sending..." : "Submit") {
                        let draft = PassengerReportDraft(
                            category: category,
                            description: description,
                            contactEmail: contactEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : contactEmail,
                            contactConsent: contactConsent,
                            context: context,
                            clientTimestamp: Date()
                        )
                        Task {
                            if await store.submit(draft) {
                                description = ""
                                contactEmail = ""
                                contactConsent = false
                            }
                        }
                    }
                    .disabled(store.isSubmitting || description.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                }
            }
        }
    }
}

enum PassengerReportCategory: String, Codable, CaseIterable, Identifiable {
    case wrongRoute = "wrong_route"
    case wrongPickupLocation = "wrong_pickup_location"
    case unsafePickupArea = "unsafe_pickup_area"
    case missingBus = "missing_bus"
    case incorrectVehicleLocation = "incorrect_vehicle_location"
    case incorrectETA = "incorrect_eta"
    case serviceAlertIssue = "service_alert_issue"
    case appProblem = "app_problem"
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wrongRoute: return "Wrong route"
        case .wrongPickupLocation: return "Wrong pickup location"
        case .unsafePickupArea: return "Unsafe pickup area"
        case .missingBus: return "Missing bus"
        case .incorrectVehicleLocation: return "Incorrect vehicle location"
        case .incorrectETA: return "Incorrect ETA"
        case .serviceAlertIssue: return "Service alert issue"
        case .appProblem: return "App problem"
        case .other: return "Other"
        }
    }
}

struct PassengerReportContext: Codable, Equatable {
    var routeID: String?
    var pickupID: String?
    var vehicleID: String?
    var tripID: String?
    var serviceAlertID: String?
    var source: String
}

struct PassengerReportDraft: Codable, Equatable {
    var category: PassengerReportCategory
    var description: String
    var contactEmail: String?
    var contactConsent: Bool
    var context: PassengerReportContext
    var clientTimestamp: Date
}

private struct PassengerReportRequestDTO: Encodable {
    let category: PassengerReportCategory
    let description: String
    let contactEmail: String?
    let contactConsent: Bool
    let routeID: String?
    let pickupID: String?
    let vehicleID: String?
    let tripID: String?
    let serviceAlertID: String?
    let source: String
    let appVersion: String?
    let appEnvironment: String
    let clientTimestamp: Date

    enum CodingKeys: String, CodingKey {
        case category
        case description
        case contactEmail = "contact_email"
        case contactConsent = "contact_consent"
        case routeID = "route_id"
        case pickupID = "pickup_id"
        case vehicleID = "vehicle_id"
        case tripID = "trip_id"
        case serviceAlertID = "service_alert_id"
        case source
        case appVersion = "app_version"
        case appEnvironment = "app_environment"
        case clientTimestamp = "client_timestamp"
    }
}

private struct PassengerReportResponseDTO: Decodable {
    let id: String
    let status: String
}

@MainActor
final class PassengerReportStore: ObservableObject {
    @Published private(set) var failedDraft: PassengerReportDraft?
    @Published private(set) var isSubmitting = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var confirmationMessage: String?

    private let apiClient: APIClient
    private let defaults: UserDefaults
    private let draftKey = "SXMLiveBus.FailedPassengerReportDraft.v1"
    private var baseURL: URL?

    init(apiClient: APIClient = APIClient(), defaults: UserDefaults = .standard) {
        self.apiClient = apiClient
        self.defaults = defaults
        failedDraft = Self.loadDraft(from: defaults, key: draftKey)
    }

    func configure(baseURL: URL) {
        self.baseURL = baseURL
    }

    func submit(_ draft: PassengerReportDraft) async -> Bool {
        guard !isSubmitting else {
            return false
        }
        guard let baseURL else {
            errorMessage = APIError.missingConfiguration.localizedDescription
            saveDraft(draft)
            return false
        }

        isSubmitting = true
        errorMessage = nil
        confirmationMessage = nil
        defer { isSubmitting = false }

        do {
            let response: PassengerReportResponseDTO = try await apiClient.post(requestDTO(from: draft), to: endpoint(baseURL))
            confirmationMessage = "Report received: \(response.id)"
            if failedDraft == draft {
                discardDraft()
            }
            return response.status == "received"
        } catch {
            errorMessage = error.localizedDescription
            saveDraft(draft)
            return false
        }
    }

    func discardDraft() {
        failedDraft = nil
        defaults.removeObject(forKey: draftKey)
    }

    private func saveDraft(_ draft: PassengerReportDraft) {
        failedDraft = draft
        guard let data = try? JSONEncoder().encode(draft) else {
            return
        }
        defaults.set(data, forKey: draftKey)
    }

    private func requestDTO(from draft: PassengerReportDraft) -> PassengerReportRequestDTO {
        PassengerReportRequestDTO(
            category: draft.category,
            description: draft.description,
            contactEmail: draft.contactEmail,
            contactConsent: draft.contactConsent,
            routeID: draft.context.routeID,
            pickupID: draft.context.pickupID,
            vehicleID: draft.context.vehicleID,
            tripID: draft.context.tripID,
            serviceAlertID: draft.context.serviceAlertID,
            source: draft.context.source,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            appEnvironment: AppConfiguration.current.environment.rawValue,
            clientTimestamp: draft.clientTimestamp
        )
    }

    private func endpoint(_ baseURL: URL) -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("passenger-reports")
    }

    private static func loadDraft(from defaults: UserDefaults, key: String) -> PassengerReportDraft? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(PassengerReportDraft.self, from: data)
    }
}
