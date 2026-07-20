import Combine
import SwiftUI

struct DriverRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var networkStore: TransitNetworkStore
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
            "End trip?",
            isPresented: $isShowingEndTripConfirmation,
            titleVisibility: .visible
        ) {
            Button("End Trip", role: .destructive) {
                Task { await viewModel.endTrip() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stops driver location updates and returns to setup after the backend confirms the trip ended.")
        }
        .task {
            await configureDriverService()
            await networkStore.loadIfNeeded()
            if let result = networkStore.result { viewModel.applyNetworkResult(result) }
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
                detailRow("GPS", value: "Stopped until trip starts")
                detailRow("Connection", value: viewModel.connectionStatus.displayName)
                detailRow("Trip", value: viewModel.tripStatus.displayName)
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
            
            Section("Vehicle") {
                if viewModel.availableVehicles.isEmpty {
                    Label("No vehicle is assigned to this Driver account. Ask an Admin to assign a real vehicle before starting service.", systemImage: "bus")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                ForEach(viewModel.availableVehicles) { vehicle in
                    Button {
                        viewModel.selectedVehicle = vehicle
                    } label: {
                        selectionRow(
                            title: vehicle.displayName,
                            subtitle: "Assigned vehicle • (vehicle.vehicleCode)",
                            isSelected: viewModel.selectedVehicle == vehicle
                        )
                    }
                }
            }
            
            Section("Route") {
                if viewModel.availableRoutes.isEmpty {
                    Label("No active route directions are available. Route assignments will appear here after an Admin configures them.", systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                ForEach(viewModel.availableRoutes) { route in
                    Button {
                        viewModel.selectedRoute = route
                    } label: {
                        selectionRow(
                            title: JourneyPresentationFormatter.routeTitle(route),
                            subtitle: "Direction: \(route.directionDisplayName)",
                            isSelected: viewModel.selectedRoute?.routeID == route.routeID
                        )
                    }
                }
            }
            
            Section("Trip Controls") {
                if let validationMessage = viewModel.validationMessage {
                    Label(validationMessage, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Button {
                    Task { _ = await viewModel.startTrip() }
                } label: {
                    Label(viewModel.isStartingTrip ? "Starting..." : "Start Trip", systemImage: "play.circle")
                }
                .disabled(!viewModel.canStartTrip)
                
                Text("Driver location starts only during an active trip.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
    @ObservedObject var viewModel: DriverViewModel
    let onOpenSettings: () -> Void
    let onRequestEndTrip: () -> Void
    @State private var statusPendingConfirmation: DriverOperationalStatus?
    
    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            List {
                Section {
                    Label("Backend Trip Active", systemImage: "checkmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .accessibilityLabel("Backend trip active")
                    Text(viewModel.backgroundTrackingStatusText == "Available" ? "Background tracking is available for this trip." : "Foreground tracking is active. Enable Always location permission for locked-screen tracking.")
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
                        if status.requiresDriverConfirmation {
                            statusPendingConfirmation = status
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
                
                Section("Trip") {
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
                        Label("End Trip", systemImage: "stop.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("End active trip")
                }
            }
        .navigationTitle("Active Trip")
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
