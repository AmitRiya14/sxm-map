import Combine
import MapKit
import SwiftUI
import UIKit

struct DriverRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var networkStore: TransitNetworkStore
    @EnvironmentObject private var serviceAlertStore: ServiceAlertStore
    @StateObject private var viewModel = DriverViewModel()
    @State private var isShowingSettings = false
    @State private var isShowingEndTripConfirmation = false
    
    var body: some View {
        NavigationView {
            Group {
                switch viewModel.presentationState {
                case .setup:
                    DriverTripSetupView(
                        viewModel: viewModel,
                        onOpenSettings: {
                            isShowingSettings = true
                        }
                    )
                case .activeTrip:
                    ActiveDriverTripView(
                        viewModel: viewModel,
                        onOpenSettings: {
                            isShowingSettings = true
                        },
                        onRequestEndTrip: {
                            isShowingEndTripConfirmation = true
                        }
                    )
                }
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            AccountSettingsView(
                roleChangeNote: viewModel.canEndTrip ? "Changing role or signing out will end the active trip." : nil,
                requiresLeaveConfirmation: viewModel.canEndTrip,
                onPrepareToLeaveRole: {
                    await viewModel.endTrip()
                }
            )
            .environmentObject(session)
        }
        .confirmationDialog(
            "End shift?",
            isPresented: $isShowingEndTripConfirmation,
            titleVisibility: .visible
        ) {
            Button("End Shift", role: .destructive) {
                Task { await viewModel.endTrip() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stops all Driver location sharing and data uploads until the next shift starts.")
        }
        .task {
            await configureDriverService()
            serviceAlertStore.configureREST(baseURL: AppConfiguration.current.apiBaseURL)
            await networkStore.loadIfNeeded()
            if let result = networkStore.result { viewModel.applyNetworkResult(result) }
            await serviceAlertStore.refreshPassengerAlerts()
        }
        .onChange(of: scenePhase) { _, newPhase in
            viewModel.handleScenePhase(scenePhaseLogName(for: newPhase))
        }
        .onReceive(networkStore.$result.compactMap { $0 }) { result in
            viewModel.applyNetworkResult(result)
        }
    }
    
    private func configureDriverService() async {
        guard let user = session.authenticatedUser else { return }
        let profile = DriverProfile(id: user.assignedDriverID ?? user.id, displayName: user.displayName)
        let service: any DriverTripProviding
        if AppConfiguration.current.authenticationMode == .localDemo {
            service = LocalDemoDriverTripService()
        } else {
            service = RESTDriverTripService(baseURL: AppConfiguration.current.apiBaseURL, client: session.makeAuthenticatedAPIClient())
        }
        await viewModel.configure(service: service, driverProfile: profile)
    }
    
    private func scenePhaseLogName(for scenePhase: ScenePhase) -> String {
        switch scenePhase {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }
}

private struct DriverTripSetupView: View {
    @ObservedObject var viewModel: DriverViewModel
    let onOpenSettings: () -> Void
    
    var body: some View {
        List {
            Section("Driver") {
                detailRow("Name", value: viewModel.driverProfile.displayName)
                detailRow("GPS", value: "Stopped until shift starts")
                detailRow("Connection", value: viewModel.connectionStatus.displayName)
                detailRow("Shift", value: viewModel.tripStatus.displayName)
            }
            
            if viewModel.isLoadingData {
                Section {
                    ProgressView("Loading driver data...")
                }
            }
            
            if let serviceErrorMessage = viewModel.serviceErrorMessage {
                Section("Service") {
                    Label(serviceErrorMessage, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            
            Section("Admin Assignment") {
                if viewModel.assignments.isEmpty {
                    Label("Admin has not assigned a bus and directional route yet.", systemImage: "person.badge.shield.checkmark")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                ForEach(viewModel.assignments) { assignment in
                    Button { viewModel.selectAssignment(assignment) } label: {
                        selectionRow(
                            title: JourneyPresentationFormatter.routeTitle(assignment.route),
                            subtitle: "\(assignment.vehicle.displayName) • \(assignment.route.directionDisplayName)",
                            isSelected: viewModel.selectedAssignment?.id == assignment.id
                        )
                    }
                }
                if let assignment = viewModel.selectedAssignment {
                    detailRow("Type", value: assignment.assignmentType.capitalized)
                    detailRow("Assigned by", value: assignment.assignedByAdminDisplayName)
                    detailRow("Starts", value: assignment.effectiveFrom.formatted(date: .abbreviated, time: .shortened))
                    if let end = assignment.effectiveUntil {
                        detailRow("Ends", value: end.formatted(date: .abbreviated, time: .shortened))
                    }
                    detailRow("Acknowledged", value: assignment.isAcknowledged ? "Yes" : "Required")
                    if let notes = assignment.adminNotes, !notes.isEmpty {
                        Text(notes).font(.caption).foregroundColor(.secondary)
                    }
                    if !assignment.isAcknowledged {
                        assignmentToggle("Correct bus", key: "correct_vehicle")
                        assignmentToggle("Correct route", key: "correct_route")
                        assignmentToggle("Correct direction", key: "correct_direction")
                        assignmentToggle("Destination sign ready", key: "destination_sign")
                        assignmentToggle("Starting point confirmed", key: "starting_point")
                        assignmentToggle("Assignment notes reviewed", key: "notes_reviewed")
                        Button("Acknowledge Assignment") { Task { await viewModel.acknowledgeSelectedAssignment() } }
                            .disabled(!viewModel.assignmentChecks.values.allSatisfy { $0 })
                    }
                    NavigationLink("Review Route") {
                        DriverRoutePreviewView(viewModel: viewModel, route: assignment.route)
                    }
                }
            }

            Section("Assigned Vehicle") {
                if viewModel.availableVehicles.isEmpty {
                    Label("No vehicle is assigned to this Driver account. Ask an Admin to assign a real vehicle before starting service.", systemImage: "bus")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                ForEach(viewModel.availableVehicles) { vehicle in
                    Button { } label: {
                        selectionRow(
                            title: vehicle.displayName,
                            subtitle: "Assigned vehicle • \(vehicle.vehicleCode)",
                            isSelected: viewModel.selectedVehicle == vehicle
                        )
                    }
                    .disabled(true)
                }
            }
            
            Section("Assigned Route") {
                if viewModel.availableRoutes.isEmpty {
                    Label("No active route directions are available. Route assignments will appear here after an Admin configures them.", systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                ForEach(viewModel.availableRoutes) { route in
                    Button { } label: {
                        selectionRow(
                            title: JourneyPresentationFormatter.routeTitle(route),
                            subtitle: "Direction: \(route.directionDisplayName)",
                            isSelected: viewModel.selectedRoute?.routeID == route.routeID
                        )
                    }
                    .disabled(true)
                }
            }
            
            Section("Shift Controls") {
                if let validationMessage = viewModel.validationMessage {
                    Label(validationMessage, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Button {
                    Task { _ = await viewModel.startTrip() }
                } label: {
                    Label(viewModel.isStartingTrip ? "Starting..." : "Start Shift", systemImage: "play.circle")
                }
                .disabled(!viewModel.canStartTrip)
                
                Text("Location sharing and mobile data begin only after Start Shift. They stop during lunch pause and after End Shift.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if viewModel.selectedAssignment?.isAcknowledged == true {
                Section("Pre-Trip Vehicle Check") {
                    preTripToggle("Correct assigned vehicle", key: "correct_assigned_vehicle")
                    preTripToggle("GPS permission available", key: "gps_permission_available")
                    preTripToggle("Mobile data connected", key: "mobile_data_connected")
                    preTripToggle("Phone charging", key: "phone_charging")
                    preTripToggle("Vehicle operational", key: "vehicle_operational")
                    preTripToggle("Destination sign displayed", key: "destination_sign_displayed")
                    preTripToggle("Emergency contact available", key: "emergency_contact_available")
                    if viewModel.preTripCheck?.passed == true {
                        Label("Pre-trip check passed", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        Button(viewModel.isSavingPreTripCheck ? "Saving Check..." : "Complete Pre-Trip Check") {
                            Task { await viewModel.completePreTripCheck() }
                        }
                        .disabled(viewModel.isSavingPreTripCheck || !viewModel.preTripChecks.values.allSatisfy { $0 })
                    }
                }
            }

            Section("Route Requests") {
                NavigationLink("Request Temporary Route Change") {
                    DriverRouteChangeRequestView(viewModel: viewModel)
                }
                ForEach(viewModel.routeChangeRequests.prefix(3)) { request in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(JourneyPresentationFormatter.routeTitle(request.requestedRoute))
                        Text("\(request.reason.replacingOccurrences(of: "_", with: " ").capitalized) • \(request.status.capitalized)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Shift Summary") {
                detailRow("Completed trips", value: "\(viewModel.shiftSummary.completedTripCount)")
                detailRow("Service time", value: formattedServiceTime(viewModel.shiftSummary.totalServiceSeconds))
                detailRow("Last trip", value: JourneyPresentationFormatter.lastUpdated(viewModel.shiftSummary.lastTripEndedAt))
            }

            if !viewModel.recentTrips.isEmpty {
                Section("Recent Trips") {
                    ForEach(viewModel.recentTrips.prefix(5)) { trip in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(JourneyPresentationFormatter.routeTitle(trip.route))
                                .font(.headline)
                            Text("\(trip.vehicle.displayName) • \(trip.startedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Driver Setup")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: onOpenSettings) {
                    Image(systemName: "person.crop.circle")
                }
                .accessibilityLabel("Driver settings")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
    
    private func detailRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func formattedServiceTime(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        return hours > 0 ? "\(hours) hr \(minutes) min" : "\(minutes) min"
    }

    private func assignmentToggle(_ title: String, key: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { viewModel.assignmentChecks[key] == true },
            set: { viewModel.assignmentChecks[key] = $0 }
        ))
    }

    private func preTripToggle(_ title: String, key: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { viewModel.preTripChecks[key] == true },
            set: { viewModel.preTripChecks[key] = $0 }
        ))
    }
    
    private func selectionRow(title: String, subtitle: String, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundColor(isSelected ? .accentColor : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(subtitle)\(isSelected ? ", selected" : "")")
    }
}

private struct ActiveDriverTripView: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var serviceAlertStore: ServiceAlertStore
    @ObservedObject var viewModel: DriverViewModel
    let onOpenSettings: () -> Void
    let onRequestEndTrip: () -> Void
    @State private var statusPendingConfirmation: DriverOperationalStatus?
    
    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            List {
                Section {
                    Label(viewModel.activeTripSession?.isLocationSharingPaused == true ? "Shift Paused" : "Shift Active", systemImage: viewModel.activeTripSession?.isLocationSharingPaused == true ? "pause.circle.fill" : "checkmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .accessibilityLabel("Backend trip active")
                    Text(viewModel.activeTripSession?.isLocationSharingPaused == true ? "Location sharing and data uploads are stopped for lunch." : (viewModel.backgroundTrackingStatusText == "Available" ? "Background tracking is available for this shift." : "Foreground tracking is active. Enable Always location permission for locked-screen tracking."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Section("Assignment") {
                    detailRow("Vehicle", value: viewModel.activeTripSession?.vehicle.displayName ?? "Not available")
                    detailRow("Route", value: viewModel.activeTripSession.map { JourneyPresentationFormatter.routeTitle($0.route) } ?? "Not available")
                    detailRow("Direction", value: viewModel.activeTripSession?.route.directionDisplayName ?? "Not available")
                }
                
                Section("Passenger Status") {
                    Picker("Status", selection: $viewModel.selectedOperationalStatus) {
                        ForEach(DriverOperationalStatus.allCases) { status in
                            Text(status.displayName).tag(status)
                        }
                    }
                    .onChange(of: viewModel.selectedOperationalStatus) { _, status in
                        viewModel.selectedOperationalReason = nil
                        if status.requiresDriverConfirmation {
                            statusPendingConfirmation = status
                        }
                    }

                    let reasonOptions = DriverOperationalReason.options(for: viewModel.selectedOperationalStatus)
                    if !reasonOptions.isEmpty {
                        Picker("Reason", selection: $viewModel.selectedOperationalReason) {
                            Text("Choose reason").tag(DriverOperationalReason?.none)
                            ForEach(reasonOptions) { reason in
                                Text(reason.displayName).tag(Optional(reason))
                            }
                        }
                    }
                    
                    TextField("Optional passenger note", text: $viewModel.passengerStatusNote)
                        .textInputAutocapitalization(.sentences)
                        .disableAutocorrection(false)
                    
                    if let activeStatus = viewModel.activeTripSession?.operationalStatus {
                        detailRow("Confirmed", value: activeStatus.displayName)
                    }
                    if let updatedAt = viewModel.activeTripSession?.operationalStatusUpdatedAt {
                        detailRow("Updated", value: JourneyPresentationFormatter.lastUpdated(updatedAt, relativeTo: context.date))
                    }
                    if let error = viewModel.operationalStatusErrorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    Button {
                        Task { await viewModel.saveOperationalStatus() }
                    } label: {
                        Label(viewModel.isSavingOperationalStatus ? "Saving..." : "Save Status", systemImage: "arrow.up.circle")
                    }
                    .disabled(!viewModel.canSaveOperationalStatus)
                }
                
                Section("Shift") {
                    detailRow("Started", value: formattedStartTime)
                    detailRow("Elapsed", value: elapsedText(at: context.date))
                    detailRow("GPS", value: viewModel.gpsStatusText)
                    detailRow("Accuracy", value: viewModel.gpsAccuracyText)
                    detailRow("Tracking", value: viewModel.trackingModeText)
                    detailRow("Background", value: viewModel.backgroundTrackingStatusText)
                    detailRow("Permission", value: viewModel.permissionStatusText)
                    detailRow("Low Power", value: viewModel.lowPowerModeText)
                    detailRow("Connection", value: viewModel.connectionStatus.displayName)
                    detailRow("Last location", value: JourneyPresentationFormatter.lastUpdated(viewModel.lastLocationUpdate ?? viewModel.activeTripSession?.lastLocationAt, relativeTo: context.date))
                    detailRow("Last upload", value: JourneyPresentationFormatter.lastUpdated(viewModel.lastSuccessfulUpload, relativeTo: context.date))
                    detailRow("Last upload error", value: viewModel.lastUploadError ?? "None")
                    detailRow("Retry backoff", value: viewModel.uploadBackoffText)
                    detailRow("Pending queue", value: "\(viewModel.pendingOfflineUpdateCount)")
                }

                if viewModel.needsAlwaysLocationPermission,
                   viewModel.activeTripSession?.isLocationSharingPaused != true {
                    Section("Background Location Permission") {
                        Label(
                            "Location is currently available only while the app is in use. Choose Always to keep the bus visible when the phone is locked or the app is in the background.",
                            systemImage: "location.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)

                        Button {
                            viewModel.requestAlwaysLocationPermission()
                        } label: {
                            Label("Enable Always Access", systemImage: "location.fill")
                        }

                        Button {
                            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                                openURL(settingsURL)
                            }
                        } label: {
                            Label("Open iPhone Settings", systemImage: "gear")
                        }

                        Text("In Settings, tap Location, select Always, and keep Precise Location enabled. Tracking still runs only from Start Shift until Pause or End Shift.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("Route Progress") {
                    detailRow("Assignment", value: viewModel.activeTripSession?.assignmentID == nil ? "Missing" : "Active")
                    detailRow("Next landmark", value: viewModel.nextMajorLandmark ?? "Waiting for GPS")
                    detailRow("Progress", value: viewModel.routeProgressPercent.map { "\($0)%" } ?? "Waiting for GPS")
                    detailRow("To endpoint", value: distanceText(viewModel.distanceToEndpointMetres))
                    detailRow("On route", value: viewModel.appearsOffRoute ? "Check route — possible deviation" : "Yes")
                    if let instructions = viewModel.activeTripSession?.route.turnaroundInstructions, !instructions.isEmpty {
                        detailRow("Turnaround", value: instructions)
                    }
                    if let route = viewModel.activeTripSession?.route {
                        let alerts = serviceAlertStore.activeAlerts(affecting: [route.routeID])
                        if let alert = alerts.first {
                            Label("\(alert.title): \(alert.message)", systemImage: "exclamationmark.bubble")
                                .font(.caption).foregroundStyle(alert.severity == .severe ? .red : .orange)
                        }
                    }
                    NavigationLink("Review Route Map") {
                        if let route = viewModel.activeTripSession?.route {
                            DriverRoutePreviewView(viewModel: viewModel, route: route)
                        }
                    }
                    NavigationLink("Report Route Problem") {
                        DriverRouteProblemReportView(viewModel: viewModel)
                    }
                }

                Section("Location Sharing") {
                    detailRow("Status", value: viewModel.activeTripSession?.isLocationSharingPaused == true ? "Paused" : "Sharing")
                    if viewModel.activeTripSession?.isLocationSharingPaused == true {
                        Button { Task { await viewModel.resumeShift() } } label: {
                            Label(viewModel.isUpdatingShiftPause ? "Resuming..." : "Resume Shift", systemImage: "play.circle")
                        }.disabled(viewModel.isUpdatingShiftPause)
                    } else {
                        Button { Task { await viewModel.pauseForLunch() } } label: {
                            Label(viewModel.isUpdatingShiftPause ? "Pausing..." : "Pause for Lunch", systemImage: "pause.circle")
                        }.disabled(viewModel.isUpdatingShiftPause)
                    }
                    Text("Lunch pause stops GPS collection, queued uploads, and passenger visibility. Resume Shift starts sharing again.")
                        .font(.caption).foregroundColor(.secondary)
                }
                
                if let reminder = viewModel.longRunningTripReminderText {
                    Section("Reminder") {
                        Label(reminder, systemImage: "clock.badge.exclamationmark")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                
                if AppConfiguration.current.areDebugDiagnosticsVisible {
                    Section("Diagnostics") {
                        Text(viewModel.diagnosticsSummary)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                
                Section {
                    Button(role: .destructive, action: onRequestEndTrip) {
                        Label("End Shift", systemImage: "stop.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("End active trip")
                }
            }
        .navigationTitle("Active Shift")
        .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Driver settings")
                }
        }
        .confirmationDialog(
            "Update passenger status?",
            isPresented: Binding(
                get: { statusPendingConfirmation != nil },
                set: { isPresented in
                    if !isPresented {
                        statusPendingConfirmation = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let status = statusPendingConfirmation {
                Button("Use \(status.displayName)") {
                    statusPendingConfirmation = nil
                }
            }
            Button("Cancel", role: .cancel) {
                viewModel.selectedOperationalStatus = viewModel.activeTripSession?.operationalStatus ?? .inService
                statusPendingConfirmation = nil
            }
        } message: {
            Text("Passengers will see this status, but GPS tracking and the active trip continue until you end the trip.")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
    }
    
    private var formattedStartTime: String {
        guard let startedAt = viewModel.activeTripSession?.startedAt else {
            return "Not available"
        }
        
        return startedAt.formatted(date: .omitted, time: .shortened)
    }
    
    private func elapsedText(at date: Date) -> String {
        guard let startedAt = viewModel.activeTripSession?.startedAt else {
            return "Not available"
        }
        
        let seconds = max(0, Int(date.timeIntervalSince(startedAt)))
        let minutes = seconds / 60
        let remainingSeconds = seconds % 60
        if minutes == 0 {
            return "\(remainingSeconds) sec"
        }
        
        return "\(minutes) min \(remainingSeconds) sec"
    }

    private func distanceText(_ metres: Double?) -> String {
        guard let metres else { return "Waiting for GPS" }
        return metres >= 1_000 ? String(format: "%.1f km", metres / 1_000) : "\(Int(metres.rounded())) m"
    }
    
    private func detailRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DriverRoutePreviewView: View {
    @EnvironmentObject private var serviceAlertStore: ServiceAlertStore
    @ObservedObject var viewModel: DriverViewModel
    let route: BusRoute
    @State private var cameraPosition: MapCameraPosition

    init(viewModel: DriverViewModel, route: BusRoute) {
        self.viewModel = viewModel
        self.route = route
        let coordinates = viewModel.routeGeometries[route.routeID]?.coordinates ?? []
        _cameraPosition = State(initialValue: .region(Self.region(for: coordinates)))
    }

    var body: some View {
        List {
            Section {
                Map(position: $cameraPosition) {
                    if let geometry = viewModel.routeGeometries[route.routeID] {
                        MapPolyline(coordinates: geometry.coordinates)
                            .stroke(.blue, lineWidth: 5)
                    }
                    ForEach(viewModel.routePickupPoints.filter { $0.routeIDs.contains(route.routeID) }) { pickup in
                        Marker(pickup.name, coordinate: CLLocationCoordinate2D(latitude: pickup.latitude, longitude: pickup.longitude))
                    }
                }
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            Section("Route") {
                detailRow("Direction", value: route.directionDisplayName)
                detailRow("Origin", value: route.originName)
                detailRow("Endpoint", value: route.destinationName)
                detailRow("Service", value: route.serviceStatus.capitalized)
                if let reason = route.serviceStatusReason { Text(reason) }
                if let turnaround = route.turnaroundInstructions { detailRow("Turnaround", value: turnaround) }
                if let notes = route.driverNotes { Text(notes).font(.caption).foregroundStyle(.secondary) }
            }
            Section("Approved Boarding Areas") {
                ForEach(viewModel.routePickupPoints.filter { $0.routeIDs.contains(route.routeID) }) { pickup in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pickup.name)
                        Text(pickup.boardingInstructions ?? pickup.landmark).font(.caption).foregroundStyle(.secondary)
                        if let safety = pickup.safetyNote { Text(safety).font(.caption2).foregroundStyle(.orange) }
                    }
                }
            }
            let alerts = serviceAlertStore.activeAlerts(affecting: [route.routeID])
            if !alerts.isEmpty {
                Section("Service Alerts") {
                    ForEach(alerts) { alert in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(alert.title).font(.headline)
                            Text(alert.message).font(.caption)
                        }
                    }
                }
            }
        }
        .navigationTitle("Route Preview")
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top) { Text(title); Spacer(); Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }

    private static func region(for coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        guard !coordinates.isEmpty else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 18.04, longitude: -63.07),
                                      span: MKCoordinateSpan(latitudeDelta: 0.16, longitudeDelta: 0.16))
        }
        let minLat = coordinates.map(\.latitude).min() ?? 18.04
        let maxLat = coordinates.map(\.latitude).max() ?? 18.04
        let minLon = coordinates.map(\.longitude).min() ?? -63.07
        let maxLon = coordinates.map(\.longitude).max() ?? -63.07
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.02, (maxLat - minLat) * 1.35),
                                   longitudeDelta: max(0.02, (maxLon - minLon) * 1.35))
        )
    }
}

private struct DriverRouteChangeRequestView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: DriverViewModel
    @State private var routeID = ""
    @State private var reason = "road_closure"
    @State private var note = ""

    var body: some View {
        Form {
            Picker("Requested route", selection: $routeID) {
                ForEach(viewModel.requestableRoutes) { route in
                    Text(JourneyPresentationFormatter.routeTitle(route)).tag(route.routeID)
                }
            }
            Picker("Reason", selection: $reason) {
                Text("Admin instruction").tag("admin_instruction")
                Text("Road closure").tag("road_closure")
                Text("Relief coverage").tag("relief_coverage")
                Text("Route unavailable").tag("route_unavailable")
                Text("Other").tag("other")
            }
            TextField("Optional note", text: $note, axis: .vertical)
            Button(viewModel.isSubmittingDriverRequest ? "Submitting..." : "Send Request to Admin") {
                Task {
                    if await viewModel.requestRouteChange(routeID: routeID, reason: reason, note: note.isEmpty ? nil : note) {
                        dismiss()
                    }
                }
            }
            .disabled(routeID.isEmpty || viewModel.isSubmittingDriverRequest)
        }
        .navigationTitle("Route Change")
        .onAppear { if routeID.isEmpty { routeID = viewModel.requestableRoutes.first?.routeID ?? "" } }
    }
}

private struct DriverRouteProblemReportView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: DriverViewModel
    @State private var category = "road_closure"
    @State private var description = ""

    var body: some View {
        Form {
            Picker("Problem", selection: $category) {
                Text("Road closure").tag("road_closure")
                Text("Detour").tag("detour")
                Text("Unsafe boarding area").tag("unsafe_boarding_area")
                Text("Route map issue").tag("route_geometry")
                Text("Traffic").tag("traffic")
                Text("Other").tag("other")
            }
            TextField("Describe the problem", text: $description, axis: .vertical)
                .lineLimit(4...8)
            Button(viewModel.isSubmittingDriverRequest ? "Sending..." : "Send to Admin") {
                Task {
                    if await viewModel.reportRouteProblem(category: category, description: description) { dismiss() }
                }
            }
            .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || viewModel.isSubmittingDriverRequest)
        }
        .navigationTitle("Route Problem")
    }
}
