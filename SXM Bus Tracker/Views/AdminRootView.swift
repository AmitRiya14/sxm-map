import Combine
import SwiftUI

struct AdminRootView: View {
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var networkStore: TransitNetworkStore
    @ObservedObject var serviceAlertStore: ServiceAlertStore
    @StateObject private var viewModel = AdminViewModel()
    @State private var isShowingSettings = false
    @State private var staleTripIDToExpire = ""
    @State private var isConfirmingStaleTripExpiration = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var alertSeverity: ServiceAlertSeverity = .warning
    @State private var selectedAlertRouteIDs: Set<String> = []
    @State private var alertStartsAt = Date()
    @State private var alertEndsAt = Date().addingTimeInterval(60 * 60)
    @State private var alertHasEndDate = false
    @State private var alertPendingDeactivation: ServiceAlert?
    @State private var adminTripFilter: AdminTripFilter = .active
    @State private var tripPendingExpiration: AdminTripSummary?
    @State private var isConfirmingTripExpiration = false
    @State private var isConfirmingAlertDeactivation = false
    @State private var reportStatusFilter: PassengerReportReviewStatus? = .new
    @State private var reportAdminNote = ""
    
    var body: some View {
        NavigationView {
            List {
                Section("Summary") {
                    Text(viewModel.dataSource.displayName)
                    Text("Version: \(viewModel.dataVersion)")
                    if let updated = viewModel.lastUpdatedAt { Text("Updated: \(updated.formatted())") }
                    if viewModel.isDemoOnly { Label("Demo-only network data", systemImage: "exclamationmark.triangle") }
                    summaryRow("Total demo routes", value: viewModel.totalDemoRoutes, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    summaryRow("Active direction routes", value: viewModel.activeDirectionSpecificRoutes, systemImage: "arrow.triangle.branch")
                    summaryRow("Demo pickup points", value: viewModel.demoPickupPoints, systemImage: "mappin.circle")
                    summaryRow("Active mock vehicles", value: viewModel.activeMockVehicles, systemImage: "bus")
                    summaryRow("Demo drivers", value: viewModel.demoDrivers, systemImage: "person.2")
                    summaryRow("Active trips", value: viewModel.activeTrips, systemImage: "play.circle")
                    summaryRow("Service alerts", value: serviceAlertStore.alerts.count, systemImage: "exclamationmark.bubble")
                }
                
                Section("Management") {
                    NavigationLink("Operations") {
                        operationsView
                    }
                    NavigationLink("Routes") {
                        routeList
                    }
                    NavigationLink("Pickup Points") {
                        pickupList
                    }
                    NavigationLink("Vehicles") {
                        vehicleList
                    }
                    NavigationLink("Drivers") {
                        driverList
                    }
                    NavigationLink("Transfers") {
                        transferList
                    }
                    NavigationLink("Destinations") {
                        List(viewModel.destinations) { Text($0.displayName) }.navigationTitle("Destinations")
                    }
                    NavigationLink("Service Alerts") {
                        serviceAlertList
                    }
                    NavigationLink("Passenger Reports") {
                        passengerReportInbox
                    }
                }
                
                Section {
                    Text("Admin data is local demo state. Bundled GeoJSON is read-only in this phase.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle("Admin")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Admin settings")
                }
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            AccountSettingsView()
                .environmentObject(session)
        }
        .task {
            serviceAlertStore.configureREST(
                baseURL: AppConfiguration.current.apiBaseURL,
                authenticatedClient: session.makeAuthenticatedAPIClient()
            )
            viewModel.configureOperationsService(
                RESTAdminOperationsService(
                    baseURL: AppConfiguration.current.apiBaseURL,
                    client: session.makeAuthenticatedAPIClient()
                )
            )
            await networkStore.loadIfNeeded()
            if let result = networkStore.result { viewModel.applyNetworkResult(result) }
            await viewModel.refreshOperations()
            await viewModel.refreshTrips(filter: adminTripFilter)
            await viewModel.refreshPassengerReports(status: reportStatusFilter)
            await serviceAlertStore.refreshAdminAlerts()
        }
        .onReceive(networkStore.$result.compactMap { $0 }) { result in
            viewModel.applyNetworkResult(result)
        }
    }
    
    private func summaryRow(_ title: String, value: Int, systemImage: String) -> some View {
        Label {
            HStack {
                Text(title)
                Spacer()
                Text("\(value)")
                    .font(.headline)
            }
        } icon: {
            Image(systemName: systemImage)
        }
    }
    
    private var operationsView: some View {
        List {
            if viewModel.isRefreshingOperations {
                Section {
                    ProgressView("Refreshing...")
                }
            }
            
            if let operationsErrorMessage = viewModel.operationsErrorMessage {
                Section("Status") {
                    Label(operationsErrorMessage, systemImage: "wifi.exclamationmark")
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            
            Section("Backend") {
                Text(viewModel.operationsSummary == nil && viewModel.operationsErrorMessage != nil ? "Unavailable" : "Online")
                operationsBoolRow("Database", isAvailable: viewModel.operationsSummary?.databaseReachable)
                operationsDateRow("Server time", date: viewModel.operationsSummary?.serverTime)
                operationsDateRow("Last refreshed", date: viewModel.operationsSummary?.refreshedAt)
            }
            
            Section("Fleet") {
                operationsCountRow("Active trips", value: viewModel.operationsSummary?.activeTripCount)
                operationsCountRow("Live vehicles", value: viewModel.operationsSummary?.liveVehicleCount)
                operationsCountRow("Stale trips", value: viewModel.operationsSummary?.staleTripCount)
                operationsCountRow("Vehicles missing updates", value: viewModel.operationsSummary?.vehiclesMissingRecentUpdatesCount)
                operationsCountRow("Recent location events", value: viewModel.operationsSummary?.locationEventsRecentCount)
                operationsCountRow("Active routes", value: viewModel.operationsSummary?.activeRouteCount)
                operationsCountRow("Active fleet vehicles", value: viewModel.operationsSummary?.activeVehicleCount)
                operationsDateRow("Fleet last update", date: viewModel.operationsSummary?.fleetLastLocationAt)
                NavigationLink("Active and Stale Trips") {
                    adminTripList
                }
            }
            
            Section {
                Button {
                    Task { await viewModel.refreshOperations() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isRefreshingOperations)
            }
        }
        .navigationTitle("Operations")
        .confirmationDialog(
            "Expire stale trip?",
            isPresented: $isConfirmingStaleTripExpiration,
            titleVisibility: .visible
        ) {
            Button("Expire Stale Trip", role: .destructive) {
                let tripID = staleTripIDToExpire.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    await viewModel.expireStaleTrip(tripID)
                    staleTripIDToExpire = ""
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The backend will only expire this trip if it is still stale.")
        }
        .refreshable {
            await viewModel.refreshOperations()
        }
    }
    
    private func operationsCountRow(_ title: String, value: Int?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.map(String.init) ?? "Not available")
                .foregroundColor(.secondary)
        }
    }
    
    private func operationsBoolRow(_ title: String, isAvailable: Bool?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(isAvailable == true ? "Available" : "Unavailable")
                .foregroundColor(.secondary)
        }
    }
    
    private func operationsDateRow(_ title: String, date: Date?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(date?.formatted(date: .abbreviated, time: .standard) ?? "Not available")
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
    
    private var adminTripList: some View {
        List {
            Section {
                Picker("Filter", selection: $adminTripFilter) {
                    ForEach(AdminTripFilter.allCases) { filter in
                        Text(filter.displayName).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                
                Button {
                    Task { await viewModel.refreshTrips(filter: adminTripFilter) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isRefreshingTrips)
            }
            
            if viewModel.isRefreshingTrips {
                Section {
                    ProgressView("Refreshing trips...")
                }
            } else if viewModel.operationTrips.isEmpty {
                Section {
                    ContentUnavailableView("No Trips", systemImage: "bus", description: Text("No trips match the selected filter."))
                }
            } else {
                Section("Trips") {
                    ForEach(viewModel.operationTrips) { trip in
                        NavigationLink {
                            adminTripDetails(trip)
                        } label: {
                            adminTripRow(trip)
                        }
                    }
                }
            }
        }
        .navigationTitle("Trips")
        .onChange(of: adminTripFilter) { _, filter in
            Task { await viewModel.refreshTrips(filter: filter) }
        }
        .refreshable {
            await viewModel.refreshTrips(filter: adminTripFilter)
        }
        .confirmationDialog(
            "Expire stale trip?",
            isPresented: $isConfirmingTripExpiration,
            titleVisibility: .visible
        ) {
            if let trip = tripPendingExpiration {
                Button("Expire Trip", role: .destructive) {
                    Task {
                        await viewModel.expireStaleTrip(trip.tripID)
                        await viewModel.refreshTrips(filter: adminTripFilter)
                        await viewModel.refreshOperations()
                        tripPendingExpiration = nil
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(tripPendingExpiration.map { "\($0.vehicleCode) on \($0.routeDisplayName)" } ?? "")
        }
    }
    
    private func adminTripRow(_ trip: AdminTripSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(trip.vehicleCode)
                    .font(.headline)
                Spacer()
                Text(trip.freshnessStatus.capitalized)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            Text(trip.routeDisplayName)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Text("Started \(trip.startedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundColor(.secondary)
            Text("Last update: \(trip.serverLastReceivedAt.map { JourneyPresentationFormatter.lastUpdated($0) } ?? "No accepted location")")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 3)
    }
    
    private func adminTripDetails(_ trip: AdminTripSummary) -> some View {
        List {
            Section("Trip") {
                operationsTextRow("Vehicle", value: "\(trip.vehicleCode) (\(trip.vehicleID))")
                operationsTextRow("Route", value: trip.routeDisplayName)
                operationsTextRow("Status", value: trip.status.capitalized)
                operationsTextRow("Freshness", value: trip.freshnessStatus.capitalized)
                operationsBoolRow("Visible to passengers", isAvailable: trip.visibleToPassengers)
                operationsBoolRow("Expiration allowed", isAvailable: trip.expirationAllowed)
            }
            
            Section("Timing") {
                operationsDateRow("Started", date: trip.startedAt)
                operationsDateRow("Ended", date: trip.endedAt)
                operationsDateRow("Driver timestamp", date: trip.lastLocationAt)
                operationsDateRow("Server received", date: trip.serverLastReceivedAt)
                operationsTextRow("Location age", value: trip.locationAgeSeconds.map { "\($0) sec" } ?? "No accepted location")
            }
            
            if trip.expirationAllowed {
                Section {
                    Button(role: .destructive) {
                        tripPendingExpiration = trip
                        isConfirmingTripExpiration = true
                    } label: {
                        Label("Expire Trip", systemImage: "clock.badge.xmark")
                    }
                }
            }
        }
        .navigationTitle(trip.vehicleCode)
    }
    
    private func operationsTextRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
    
    private var passengerReportInbox: some View {
        List {
            Section {
                Picker("Status", selection: reportStatusFilterBinding) {
                    Text("All").tag(PassengerReportReviewStatus?.none)
                    ForEach(PassengerReportReviewStatus.allCases) { status in
                        Text(status.displayName).tag(PassengerReportReviewStatus?.some(status))
                    }
                }
                .pickerStyle(.segmented)
                
                Button {
                    Task { await viewModel.refreshPassengerReports(status: reportStatusFilter) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isRefreshingPassengerReports)
            }
            
            if let error = viewModel.passengerReportsErrorMessage {
                Section("Status") {
                    Label(error, systemImage: "wifi.exclamationmark")
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            
            if viewModel.isRefreshingPassengerReports {
                Section {
                    ProgressView("Refreshing reports...")
                }
            } else if viewModel.passengerReports.isEmpty {
                Section {
                    ContentUnavailableView("No Reports", systemImage: "exclamationmark.bubble", description: Text("No passenger reports match the selected filter."))
                }
            } else {
                Section("Reports") {
                    ForEach(viewModel.passengerReports) { report in
                        NavigationLink {
                            passengerReportDetails(report)
                        } label: {
                            passengerReportRow(report)
                        }
                    }
                }
            }
        }
        .navigationTitle("Passenger Reports")
        .onChange(of: reportStatusFilter) { _, status in
            Task { await viewModel.refreshPassengerReports(status: status) }
        }
        .refreshable {
            await viewModel.refreshPassengerReports(status: reportStatusFilter)
        }
    }
    
    private var reportStatusFilterBinding: Binding<PassengerReportReviewStatus?> {
        Binding(
            get: { reportStatusFilter },
            set: { reportStatusFilter = $0 }
        )
    }
    
    private func passengerReportRow(_ report: AdminPassengerReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(report.category.displayName)
                    .font(.headline)
                Spacer()
                Text(report.status.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            Text(report.description)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .lineLimit(2)
            Text(reportContextSummary(report))
                .font(.caption)
                .foregroundColor(.secondary)
            Text(report.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 3)
    }
    
    private func passengerReportDetails(_ report: AdminPassengerReport) -> some View {
        List {
            Section("Report") {
                operationsTextRow("Category", value: report.category.displayName)
                operationsTextRow("Status", value: report.status.displayName)
                operationsDateRow("Submitted", date: report.createdAt)
                operationsTextRow("Description", value: report.description)
                operationsTextRow("Contact", value: report.contactEmail ?? "Not provided")
            }
            
            Section("Context") {
                operationsTextRow("Route", value: readableRouteName(report.routeID))
                operationsTextRow("Pickup", value: readablePickupName(report.pickupID))
                operationsTextRow("Vehicle", value: report.vehicleID ?? "Not provided")
                operationsTextRow("Trip", value: report.tripID ?? "Not provided")
                operationsTextRow("Service alert", value: report.serviceAlertID ?? "Not provided")
                operationsTextRow("Source", value: report.source ?? "Not provided")
                operationsTextRow("App", value: [report.appVersion, report.appEnvironment].compactMap { $0 }.joined(separator: " / "))
            }
            
            Section("Admin Note") {
                TextEditor(text: $reportAdminNote)
                    .frame(minHeight: 100)
                HStack {
                    Button("Reviewing") {
                        Task { await updateReport(report, status: .reviewing) }
                    }
                    Button("Resolved") {
                        Task { await updateReport(report, status: .resolved) }
                    }
                    Button("Dismiss", role: .destructive) {
                        Task { await updateReport(report, status: .dismissed) }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .navigationTitle(report.category.displayName)
        .onAppear {
            reportAdminNote = report.adminNote ?? ""
        }
    }
    
    private func updateReport(_ report: AdminPassengerReport, status: PassengerReportReviewStatus) async {
        await viewModel.updatePassengerReport(report.id, status: status, adminNote: reportAdminNote)
        await viewModel.refreshPassengerReports(status: reportStatusFilter)
    }
    
    private func readableRouteName(_ routeID: String?) -> String {
        guard let routeID else { return "Not provided" }
        return viewModel.routes.first { $0.routeID == routeID }.map(JourneyPresentationFormatter.routeTitle) ?? routeID
    }
    
    private func readablePickupName(_ pickupID: String?) -> String {
        guard let pickupID else { return "Not provided" }
        return viewModel.pickupPoints.first { $0.id == pickupID }?.name ?? pickupID
    }
    
    private func reportContextSummary(_ report: AdminPassengerReport) -> String {
        [readableRouteName(report.routeID), readablePickupName(report.pickupID), report.vehicleID]
            .compactMap { value in value == "Not provided" ? nil : value }
            .joined(separator: " / ")
    }
    
    private var routeList: some View {
        List(viewModel.routes) { route in
            VStack(alignment: .leading, spacing: 4) {
                Text(JourneyPresentationFormatter.routeTitle(route))
                    .font(.headline)
                Text(route.directionDisplayName)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Text(route.routeID)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Routes")
    }
    
    private var pickupList: some View {
        List(viewModel.pickupPoints) { pickupPoint in
            VStack(alignment: .leading, spacing: 4) {
                Text(pickupPoint.name)
                    .font(.headline)
                if !pickupPoint.landmark.isEmpty {
                    Text(pickupPoint.landmark)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Text(pickupPoint.routeIDs.joined(separator: ", "))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Pickup Points")
    }
    
    private var vehicleList: some View {
        List(viewModel.demoVehicles) { vehicle in
            VStack(alignment: .leading, spacing: 4) {
                Text(vehicle.displayName)
                    .font(.headline)
                Text(vehicle.id)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Vehicles")
    }
    
    private var driverList: some View {
        List(viewModel.drivers) { driver in
            Text(driver.displayName)
        }
        .navigationTitle("Drivers")
    }
    
    private var transferList: some View {
        List(viewModel.transfers) { transfer in
            VStack(alignment: .leading, spacing: 4) {
                Text(transfer.transferLocationName)
                    .font(.headline)
                Text("\(transfer.fromRouteID) to \(transfer.toRouteID)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(transfer.instructions.joined(separator: " "))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Transfers")
    }
    
    private var serviceAlertList: some View {
        List {
            Section("Create Alert") {
                TextField("Title", text: $alertTitle)
                TextField("Passenger message", text: $alertMessage, axis: .vertical)
                    .lineLimit(2...4)
                Picker("Severity", selection: $alertSeverity) {
                    ForEach(ServiceAlertSeverity.allCases) { severity in
                        Text(severity.displayName).tag(severity)
                    }
                }
                DatePicker("Starts", selection: $alertStartsAt)
                Toggle("Set end time", isOn: $alertHasEndDate)
                if alertHasEndDate {
                    DatePicker("Ends", selection: $alertEndsAt)
                }
            }
            
            Section("Affected Routes") {
                ForEach(viewModel.routes) { route in
                    Button {
                        if selectedAlertRouteIDs.contains(route.routeID) {
                            selectedAlertRouteIDs.remove(route.routeID)
                        } else {
                            selectedAlertRouteIDs.insert(route.routeID)
                        }
                    } label: {
                        HStack {
                            Text(JourneyPresentationFormatter.routeTitle(route))
                            Spacer()
                            if selectedAlertRouteIDs.contains(route.routeID) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Text(selectedAlertRouteIDs.isEmpty ? "No route selected means island-wide." : "\(selectedAlertRouteIDs.count) selected")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Section("Preview") {
                AdminServiceAlertRow(
                    alert: ServiceAlert(
                        id: UUID(),
                        title: alertTitle.isEmpty ? "Alert title" : alertTitle,
                        message: alertMessage.isEmpty ? "Passenger-facing alert message." : alertMessage,
                        severity: alertSeverity,
                        affectedRouteIDs: Array(selectedAlertRouteIDs),
                        affectedRouteGroupIDs: [],
                        startDate: alertStartsAt,
                        endDate: alertHasEndDate ? alertEndsAt : nil,
                        isActive: true,
                        isLocalDemoAlert: AppConfiguration.current.authenticationMode == .localDemo
                    )
                )
                Button {
                    Task { await createAlertFromForm() }
                } label: {
                    Label("Create Alert", systemImage: "plus.circle")
                }
                .disabled(alertTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || alertMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            
            Section("Alerts") {
                ForEach(serviceAlertStore.alerts) { alert in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(alert.title, systemImage: alert.severity.systemImageName)
                            .font(.headline)
                        Text(alert.message)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(alert.affectedRouteIDs.isEmpty ? "All routes" : alert.affectedRouteIDs.joined(separator: ", "))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        
                        HStack {
                            Button(alert.isActive ? "Deactivate" : "Activate") {
                                if alert.isActive {
                                    alertPendingDeactivation = alert
                                    isConfirmingAlertDeactivation = true
                                } else {
                                    Task { await serviceAlertStore.setAlertActive(alert, isActive: true) }
                                }
                            }
                            .buttonStyle(.bordered)
                            
                            Button("Delete", role: .destructive) {
                                serviceAlertStore.deleteAlert(alert)
                            }
                            .buttonStyle(.bordered)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Service Alerts")
        .refreshable {
            await serviceAlertStore.refreshAdminAlerts()
        }
        .confirmationDialog(
            "Deactivate alert?",
            isPresented: $isConfirmingAlertDeactivation,
            titleVisibility: .visible
        ) {
            if let alert = alertPendingDeactivation {
                Button("Deactivate", role: .destructive) {
                    Task {
                        await serviceAlertStore.setAlertActive(alert, isActive: false)
                        alertPendingDeactivation = nil
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(alertPendingDeactivation?.title ?? "")
        }
    }
    
    private func createAlertFromForm() async {
        _ = await serviceAlertStore.createAlert(
            title: alertTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            message: alertMessage.trimmingCharacters(in: .whitespacesAndNewlines),
            severity: alertSeverity,
            affectedRouteIDs: Array(selectedAlertRouteIDs),
            startsAt: alertStartsAt,
            endsAt: alertHasEndDate ? alertEndsAt : nil
        )
        alertTitle = ""
        alertMessage = ""
        selectedAlertRouteIDs = []
    }
}

private struct AdminServiceAlertRow: View {
    let alert: ServiceAlert
    
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(alert.severity.displayName): \(alert.title)")
                    .font(.headline)
                Text(alert.message)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(alert.affectedRouteIDs.isEmpty ? "All routes" : alert.affectedRouteIDs.joined(separator: ", "))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        } icon: {
            Image(systemName: alert.severity.systemImageName)
        }
    }
}
