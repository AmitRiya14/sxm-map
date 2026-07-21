import Combine
import MapKit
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
    @State private var newDriverName = ""
    @State private var newDriverEmail = ""
    @State private var newVehicleID = ""
    @State private var newVehicleCode = ""
    @State private var newVehicleName = ""
    @State private var newVehicleDriverID: String?
    private var isFullAdmin: Bool { session.authenticatedUser?.permissions.contains("admin:full") == true || session.currentRole == .admin }
    
    var body: some View {
        NavigationView {
            List {
                Section("Summary") {
                    Text(viewModel.dataSource.displayName)
                    Text("Version: \(viewModel.dataVersion)")
                    if let updated = viewModel.lastUpdatedAt { Text("Updated: \(updated.formatted())") }
                    Label("Active route is provisional", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.purple)
                    summaryRow("Active routes", value: viewModel.totalRoutes, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    summaryRow("Active direction routes", value: viewModel.activeDirectionSpecificRoutes, systemImage: "arrow.triangle.branch")
                    summaryRow("Recommended boarding areas", value: viewModel.boardingAreas, systemImage: "mappin.circle")
                    summaryRow("Available vehicles", value: viewModel.activeMockVehicles, systemImage: "bus")
                    summaryRow("Available drivers", value: viewModel.availableDrivers, systemImage: "person.2")
                    summaryRow("Active trips", value: viewModel.activeTrips, systemImage: "play.circle")
                    summaryRow("Service alerts", value: serviceAlertStore.alerts.count, systemImage: "exclamationmark.bubble")
                }
                
                Section("Management") {
                    NavigationLink("Operations") {
                        operationsView
                    }
                    NavigationLink("Fleet Map") {
                        fleetMapView
                    }
                    if isFullAdmin {
                        NavigationLink("Routes") { routeList }
                        NavigationLink("Pickup Points") { pickupList }
                        NavigationLink("Vehicles") { vehicleList }
                        NavigationLink("Drivers") { driverList }
                        NavigationLink("Transfers") { transferList }
                        NavigationLink("Destinations") { List(viewModel.destinations) { Text($0.displayName) }.navigationTitle("Destinations") }
                        NavigationLink("Audit History") { auditHistoryView }
                    }
                    NavigationLink("Service Alerts") {
                        serviceAlertList
                    }
                    NavigationLink("Passenger Reports") {
                        passengerReportInbox
                    }
                }
                
                Section {
                    Text("Boarding landmarks are provisional and are not official stops. Exact boarding availability may vary by driver.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle(isFullAdmin ? "Admin" : "Operations")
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
            if isFullAdmin { await viewModel.refreshDriverAccounts(); await viewModel.refreshAuditHistory() }
            await viewModel.refreshFleetAndVehicles()
            await serviceAlertStore.refreshAdminAlerts()
        }
        .onReceive(networkStore.$result.compactMap { $0 }) { result in
            viewModel.applyNetworkResult(result)
        }
    }

    private var auditHistoryView: some View {
        List {
            if viewModel.auditEntries.isEmpty { ContentUnavailableView("No Audit Events", systemImage: "clock.badge.checkmark", description: Text("Administrative changes will appear here.")) }
            ForEach(viewModel.auditEntries) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.action.replacingOccurrences(of: ".", with: " ").capitalized).font(.headline)
                    Text("\(entry.actorName) · \(entry.targetType) \(entry.targetID ?? "")").font(.subheadline)
                    if let details = entry.details { Text(details).font(.caption).foregroundStyle(.secondary) }
                    Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                }.padding(.vertical, 4).accessibilityElement(children: .combine)
            }
        }.navigationTitle("Audit History").refreshable { await viewModel.refreshAuditHistory() }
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
        List {
            Section("Create Vehicle") {
                TextField("Vehicle ID", text: $newVehicleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Public code", text: $newVehicleCode)
                TextField("Display name", text: $newVehicleName)
                Picker("Assigned Driver", selection: $newVehicleDriverID) {
                    Text("Unassigned").tag(String?.none)
                    ForEach(viewModel.driverAccounts) { driver in
                        Text(driver.displayName).tag(String?.some(driver.id))
                    }
                }
                Button {
                    Task {
                        if await viewModel.createVehicle(id: newVehicleID, code: newVehicleCode, displayName: newVehicleName, driverID: newVehicleDriverID) {
                            newVehicleID = ""; newVehicleCode = ""; newVehicleName = ""; newVehicleDriverID = nil
                        }
                    }
                } label: { Label("Create Vehicle", systemImage: "bus") }
                .disabled(newVehicleID.isEmpty || newVehicleCode.isEmpty || newVehicleName.isEmpty)
            }

            Section("Fleet Vehicles") {
                ForEach(viewModel.managedVehicles) { vehicle in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(vehicle.displayName).font(.headline)
                            Spacer()
                            Text(vehicle.isActive ? "Active" : "Inactive").font(.caption).foregroundColor(.secondary)
                        }
                        Text("\(vehicle.vehicleCode) • \(vehicle.id)").font(.caption).foregroundColor(.secondary)
                        Text(vehicle.assignedDriverDisplayName.map { "Assigned to \($0)" } ?? "Unassigned")
                            .font(.caption).foregroundColor(.secondary)
                        HStack {
                            if vehicle.assignedDriverUserID != nil {
                                Button("Unassign") { Task { await viewModel.updateVehicle(vehicle.id, driverID: nil, clearAssignment: true, isActive: vehicle.isActive) } }
                            }
                            Button(vehicle.isActive ? "Deactivate" : "Activate") {
                                Task { await viewModel.updateVehicle(vehicle.id, driverID: nil, clearAssignment: false, isActive: !vehicle.isActive) }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .navigationTitle("Vehicles")
        .refreshable { await viewModel.refreshFleetAndVehicles() }
    }

    private var fleetMapView: some View {
        List {
            if !fleetVehiclesWithCoordinates.isEmpty {
                Section {
                    Map {
                        ForEach(fleetVehiclesWithCoordinates) { vehicle in
                            Marker(vehicle.vehicleCode, coordinate: CLLocationCoordinate2D(latitude: vehicle.latitude!, longitude: vehicle.longitude!))
                                .tint(fleetColor(vehicle.fleetStatus))
                        }
                    }
                    .frame(height: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            Section("Fleet Status") {
                ForEach(viewModel.fleetVehicles) { vehicle in
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(fleetColor(vehicle.fleetStatus)).frame(width: 12, height: 12).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(vehicle.vehicleCode).font(.headline)
                            Text(vehicle.fleetStatus.replacingOccurrences(of: "_", with: " ").capitalized)
                            Text(vehicle.routeDisplayName ?? "No active route").font(.caption).foregroundColor(.secondary)
                            Text(vehicle.lastReceivedAt.map { JourneyPresentationFormatter.lastUpdated($0) } ?? "No recent location").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            if let statistics = viewModel.operationalStatistics {
                Section("Operating Statistics") {
                    operationsTextRow("Total trips", value: "\(statistics.totalTrips)")
                    operationsTextRow("Completed trips", value: "\(statistics.completedTrips)")
                    operationsTextRow("Location events", value: "\(statistics.totalLocationEvents)")
                    operationsTextRow("Routes with active service", value: "\(statistics.activeRoutesWithService) of \(statistics.activeRouteCount)")
                    Label("Provisional — not geographic coverage", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    operationsTextRow("Routes currently running", value: "\(statistics.routeCoveragePercent.formatted())%")
                    Text("This percentage only compares configured routes with active trips. It does not measure how much of Sint Maarten is covered and should not be used for planning until route mapping is verified.")
                        .font(.caption).foregroundColor(.secondary)
                        .accessibilityLabel("Provisional statistic. Routes currently running: \(statistics.routeCoveragePercent.formatted()) percent. Not geographic route coverage.")
                }
            }
        }
        .navigationTitle("Fleet Map")
        .refreshable { await viewModel.refreshFleetAndVehicles() }
    }

    private var fleetVehiclesWithCoordinates: [AdminFleetVehicle] {
        viewModel.fleetVehicles.filter { $0.latitude != nil && $0.longitude != nil }
    }

    private func fleetColor(_ status: String) -> Color {
        switch status {
        case "active": return .green
        case "delayed": return .orange
        case "stale": return .yellow
        case "out_of_service": return .red
        default: return .gray
        }
    }
    
    private var driverList: some View {
        List {
            Section("Create Driver") {
                TextField("Full name", text: $newDriverName)
                    .textContentType(.name)
                TextField("Email", text: $newDriverEmail)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task {
                        if await viewModel.createDriver(
                            email: newDriverEmail.trimmingCharacters(in: .whitespacesAndNewlines),
                            displayName: newDriverName.trimmingCharacters(in: .whitespacesAndNewlines)
                        ) {
                            newDriverEmail = ""
                            newDriverName = ""
                        }
                    }
                } label: {
                    Label("Create Pending Driver", systemImage: "person.badge.plus")
                }
                .disabled(newDriverName.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 || !newDriverEmail.contains("@"))
                Text("The Driver starts as Pending. After approval, ask them to use Forgot Password to securely set their first password.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if let error = viewModel.driverAccountsErrorMessage {
                Section("Status") {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundColor(.secondary)
                }
            }

            if viewModel.isRefreshingDriverAccounts {
                Section { ProgressView("Loading Drivers...") }
            } else if viewModel.driverAccounts.isEmpty {
                Section { ContentUnavailableView("No Driver Accounts", systemImage: "person.2") }
            } else {
                Section("Driver Accounts") {
                    ForEach(viewModel.driverAccounts) { driver in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(driver.displayName).font(.headline)
                                Spacer()
                                Text(driver.accountStatus.rawValue.capitalized)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                            }
                            Text(driver.email).font(.caption).foregroundColor(.secondary)
                            Text(driver.assignedVehicleIDs.isEmpty ? "No vehicle assigned" : "Vehicles: \(driver.assignedVehicleIDs.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            HStack {
                                if driver.accountStatus != .active {
                                    Button("Approve") {
                                        Task { await viewModel.updateDriverStatus(driver.id, status: .active) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                                if driver.accountStatus != .disabled {
                                    Button("Disable", role: .destructive) {
                                        Task { await viewModel.updateDriverStatus(driver.id, status: .disabled) }
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Drivers")
        .refreshable { await viewModel.refreshDriverAccounts() }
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
