import SwiftUI
import CoreLocation
import Combine

// 3. This builds the visual layout your users see
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var networkStore: TransitNetworkStore
    @ObservedObject private var serviceAlertStore: ServiceAlertStore
    @StateObject private var viewModel = MapViewModel()
    @StateObject private var passengerLocationManager = PassengerLocationManager()
    @StateObject private var liveVehicleService = LiveVehicleServiceStore(configuration: .current)
    @State private var isShowingRouteSelection = false
    @State private var isShowingJourneyDetail = false
    @State private var isShowingSettings = false
    @State private var locationAlertMessage: String?
    @State private var statusRefreshDate = Date()
    @State private var lastLoggedVehicleStatus: String?
    @State private var lastLoggedScenePhase: ScenePhase?
    
    init(serviceAlertStore: ServiceAlertStore) {
        self.serviceAlertStore = serviceAlertStore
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
                    ServiceAlertBanner(alerts: activeServiceAlerts)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                
                Spacer()
            }
            
            VStack {
                Spacer()
                
                if let selectedRecommendation = viewModel.selectedRecommendation {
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
            await networkStore.loadIfNeeded()
            if let result = networkStore.result { viewModel.applyNetworkResult(result) }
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
            ForEach(alerts.prefix(2)) { alert in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.title)
                            .font(.caption.weight(.semibold))
                        Text(alert.message)
                            .font(.caption2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: alert.severity.systemImageName)
                }
                .accessibilityElement(children: .combine)
            }
            
            if alerts.count > 2 {
                Text("\(alerts.count - 2) more local demo alerts")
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
