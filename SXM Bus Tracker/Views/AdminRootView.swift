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
    private var isFullAdmin: Bool { session.currentRole == .admin }
    
    var body: some View {
        NavigationStack {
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
                        NavigationLink("Driver Route Assignments") {
                            AdminDriverRouteAssignmentView(viewModel: viewModel)
                        }
                        NavigationLink("Route Roster & Warnings") {
                            AdminRouteRosterView(viewModel: viewModel)
                        }
                        NavigationLink("Network Publishing") {
                            AdminNetworkPublishingView(viewModel: viewModel)
                        }
                        NavigationLink("Driver Requests & Route Issues") {
                            AdminDriverRequestsView(viewModel: viewModel)
                        }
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
            if isFullAdmin {
                await viewModel.refreshDriverAccounts()
                await viewModel.refreshRouteAssignments()
                await viewModel.refreshRouteRoster()
                await viewModel.refreshNetworkAdministration()
                await viewModel.refreshDriverRequests()
                await viewModel.refreshAuditHistory()
            }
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
        List {
            Section {
                NavigationLink("Create Directional Route") {
                    AdminRouteEditorView(viewModel: viewModel, route: nil)
                }
            }
            ForEach(viewModel.routes) { route in
                NavigationLink {
                    AdminRouteEditorView(viewModel: viewModel, route: route)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(JourneyPresentationFormatter.routeTitle(route)).font(.headline)
                        Text(route.directionDisplayName).font(.subheadline).foregroundColor(.secondary)
                        Text("\(route.serviceStatus.capitalized) • \(route.routeID)")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Routes")
    }
    
    private var pickupList: some View {
        List {
            Section {
                NavigationLink("Create Pickup Area") {
                    AdminBoardingAreaEditorView(viewModel: viewModel, area: nil)
                }
            }
            ForEach(viewModel.managedBoardingAreas) { pickupPoint in
                VStack(alignment: .leading, spacing: 6) {
                    NavigationLink {
                        AdminBoardingAreaEditorView(viewModel: viewModel, area: pickupPoint)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(pickupPoint.name).font(.headline)
                                Spacer()
                                Text(pickupPoint.approvalStatus.capitalized).font(.caption.weight(.semibold))
                            }
                            if !pickupPoint.landmark.isEmpty { Text(pickupPoint.landmark).font(.subheadline).foregroundColor(.secondary) }
                            Text("\(pickupPoint.direction) • \(pickupPoint.sideOfRoad.replacingOccurrences(of: "_", with: " "))")
                                .font(.caption).foregroundColor(.secondary)
                            Text(pickupPoint.routeIDs.joined(separator: ", ")).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    if pickupPoint.approvalStatus != "approved" {
                        HStack {
                            Button("Approve") { Task { await viewModel.reviewBoardingArea(pickupPoint.id, status: "approved", note: nil) } }
                                .buttonStyle(.borderedProminent)
                            Button("Reject", role: .destructive) { Task { await viewModel.reviewBoardingArea(pickupPoint.id, status: "rejected", note: nil) } }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .navigationTitle("Pickup Points")
        .task { await viewModel.refreshNetworkAdministration() }
    }
    
    private var vehicleList: some View {
        List {
            if let error = viewModel.operationsErrorMessage {
                Section("Status") {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Create Vehicle") {
                TextField("Vehicle ID", text: $newVehicleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Public code", text: $newVehicleCode)
                TextField("Display name", text: $newVehicleName)
                Picker("Assigned Driver", selection: $newVehicleDriverID) {
                    Text("Unassigned").tag(String?.none)
                    ForEach(viewModel.driverAccounts.filter { $0.accountStatus == .active }) { driver in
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
                            let eligibleDrivers = viewModel.driverAccounts.filter {
                                $0.accountStatus == .active && $0.id != vehicle.assignedDriverUserID
                            }
                            Menu {
                                ForEach(eligibleDrivers) { driver in
                                    Button("Assign to \(driver.displayName)") {
                                        Task {
                                            await viewModel.updateVehicle(
                                                vehicle.id,
                                                driverID: driver.id,
                                                clearAssignment: false,
                                                isActive: vehicle.isActive
                                            )
                                        }
                                    }
                                }
                            } label: {
                                Label(
                                    vehicle.assignedDriverUserID == nil ? "Assign Driver" : "Reassign",
                                    systemImage: "person.crop.circle.badge.checkmark"
                                )
                            }
                            .disabled(!vehicle.isActive || eligibleDrivers.isEmpty)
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
                            if let operationalStatus = vehicle.operationalStatus {
                                Text("Driver report: \(operationalStatus.replacingOccurrences(of: "_", with: " ").capitalized)")
                                    .font(.caption.weight(.semibold))
                            }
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
                            NavigationLink("Open Driver Control") {
                                AdminDriverDetailView(viewModel: viewModel, driverID: driver.id)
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

private struct AdminDriverRouteAssignmentView: View {
    @ObservedObject var viewModel: AdminViewModel
    @State private var driverID = ""
    @State private var vehicleID = ""
    @State private var routeID = ""
    @State private var notes = ""
    @State private var assignmentType = "regular"
    @State private var effectiveFrom = Date()
    @State private var hasEndTime = false
    @State private var effectiveUntil = Date().addingTimeInterval(8 * 60 * 60)
    @State private var replaceCurrent = false
    @State private var queueAfterActive = true
    @State private var confirmEmergencyOverride = false

    private var activeDrivers: [AdminDriverAccount] { viewModel.driverAccounts.filter { $0.accountStatus == .active } }
    private var eligibleVehicles: [AdminManagedVehicle] {
        viewModel.managedVehicles.filter { vehicle in
            vehicle.isActive && (driverID.isEmpty || vehicle.assignedDriverUserID == driverID)
        }
    }

    var body: some View {
        List {
            Section("Set Driver Shift Route") {
                Picker("Driver", selection: $driverID) {
                    Text("Choose Driver").tag("")
                    ForEach(activeDrivers) { Text($0.displayName).tag($0.id) }
                }
                .onChange(of: driverID) { _, _ in vehicleID = eligibleVehicles.first?.id ?? "" }

                Picker("Assigned bus", selection: $vehicleID) {
                    Text("Choose bus").tag("")
                    ForEach(eligibleVehicles) { Text("\($0.vehicleCode) — \($0.displayName)").tag($0.id) }
                }

                Picker("Directional route", selection: $routeID) {
                    Text("Choose route direction").tag("")
                    ForEach(viewModel.routes.filter(\.isActive)) { route in
                        Text("\(JourneyPresentationFormatter.routeTitle(route)) — \(route.directionDisplayName)").tag(route.routeID)
                    }
                }

                Picker("Assignment type", selection: $assignmentType) {
                    Text("Regular").tag("regular")
                    Text("Temporary").tag("temporary")
                    Text("Relief").tag("relief")
                    Text("Emergency").tag("emergency")
                }
                DatePicker("Effective from", selection: $effectiveFrom)
                Toggle("Set end time", isOn: $hasEndTime)
                if hasEndTime { DatePicker("Effective until", selection: $effectiveUntil) }
                Toggle("Queue after active shift", isOn: $queueAfterActive)
                Toggle("Replace overlapping assignment", isOn: $replaceCurrent)
                if assignmentType == "emergency" {
                    Toggle("Confirm emergency override", isOn: $confirmEmergencyOverride)
                }

                TextField("Admin note (optional)", text: $notes, axis: .vertical)
                Button {
                    Task {
                        if await viewModel.createRouteAssignment(
                            driverID: driverID, vehicleID: vehicleID, routeID: routeID,
                            assignmentType: assignmentType,
                            effectiveFrom: effectiveFrom,
                            effectiveUntil: hasEndTime ? effectiveUntil : nil,
                            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes,
                            replaceCurrent: replaceCurrent,
                            queueAfterActive: queueAfterActive,
                            confirmEmergencyOverride: confirmEmergencyOverride
                        ) { notes = "" }
                    }
                } label: {
                    Label("Assign Bus and Route", systemImage: "arrow.triangle.branch")
                }
                .disabled(driverID.isEmpty || vehicleID.isEmpty || routeID.isEmpty || (assignmentType == "emergency" && !confirmEmergencyOverride))

                Text("Normal changes can be queued as the Driver's next assignment. Active trips keep their original route. Emergency overrides require explicit confirmation and every change is audited.")
                    .font(.caption).foregroundColor(.secondary)
            }

            if let error = viewModel.routeAssignmentErrorMessage {
                Section("Status") { Label(error, systemImage: "exclamationmark.triangle").foregroundColor(.secondary) }
            }

            Section("Current Assignments") {
                if viewModel.routeAssignments.isEmpty {
                    ContentUnavailableView("No Current Assignments", systemImage: "person.crop.circle.badge.questionmark")
                }
                ForEach(viewModel.routeAssignments) { assignment in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(assignment.driverDisplayName).font(.headline)
                            Spacer()
                            Text(assignment.status.capitalized).font(.caption.weight(.semibold)).foregroundColor(.secondary)
                        }
                        Text("\(assignment.vehicleCode) • \(assignment.routeDisplayName)")
                        Text("Direction: \(assignment.routeDirection) • Driver acknowledgment: \(assignment.driverAcknowledgedAt == nil ? "Pending" : "Received")")
                            .font(.caption).foregroundColor(.secondary)
                        if let adminNotes = assignment.adminNotes { Text(adminNotes).font(.caption).foregroundColor(.secondary) }
                        Button("Cancel Assignment", role: .destructive) {
                            Task { await viewModel.cancelRouteAssignment(assignment.id) }
                        }.buttonStyle(.bordered)
                    }.padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Route Assignments")
        .task {
            await viewModel.refreshDriverAccounts()
            await viewModel.refreshFleetAndVehicles()
            await viewModel.refreshRouteAssignments()
            if driverID.isEmpty { driverID = activeDrivers.first?.id ?? "" }
            if vehicleID.isEmpty { vehicleID = eligibleVehicles.first?.id ?? "" }
            if routeID.isEmpty { routeID = viewModel.routes.first(where: \.isActive)?.routeID ?? "" }
        }
        .refreshable { await viewModel.refreshRouteAssignments() }
    }
}

private struct AdminRouteRosterView: View {
    @ObservedObject var viewModel: AdminViewModel

    var body: some View {
        List {
            if !viewModel.rosterWarnings.isEmpty {
                Section("Warnings") {
                    ForEach(viewModel.rosterWarnings) { warning in
                        Label(warning.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            ForEach(viewModel.routeRoster) { roster in
                Section("\(roster.routeDisplayName) — \(roster.routeDirection)") {
                    if roster.entries.isEmpty {
                        Label("No Driver assigned", systemImage: "person.crop.circle.badge.questionmark")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(roster.entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.assignment.driverDisplayName).font(.headline)
                            Text("\(entry.assignment.vehicleCode) • \(entry.tripStatus?.capitalized ?? "Scheduled")")
                            Text(entry.assignment.driverAcknowledgedAt == nil ? "Acknowledgment pending" : "Acknowledged")
                                .font(.caption).foregroundStyle(entry.assignment.driverAcknowledgedAt == nil ? .orange : .secondary)
                            if let last = entry.lastLocationAt { Text("GPS: \(JourneyPresentationFormatter.lastUpdated(last))").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Route Roster")
        .task { await viewModel.refreshRouteRoster() }
        .refreshable { await viewModel.refreshRouteRoster() }
    }
}

private struct AdminNetworkPublishingView: View {
    @ObservedObject var viewModel: AdminViewModel
    @State private var version = ""
    @State private var notes = ""

    var body: some View {
        List {
            Section("Publish Network Data") {
                TextField("Version, for example 2026.08.1", text: $version)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Release notes", text: $notes, axis: .vertical)
                Button("Publish Approved Network") {
                    Task {
                        if await viewModel.publishNetworkVersion(version, notes: notes.isEmpty ? nil : notes) {
                            version = ""; notes = ""
                        }
                    }
                }
                .disabled(version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text("Publishing stores a complete route, geometry, and boarding-area snapshot. Only approved active boarding areas are sent to passengers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Version History") {
                ForEach(viewModel.networkVersions) { version in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(version.version).font(.headline)
                        Text("\(version.status.capitalized) • \(version.publishedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        if let notes = version.notes { Text(notes).font(.caption) }
                    }
                }
            }
        }
        .navigationTitle("Network Publishing")
        .task { await viewModel.refreshNetworkAdministration() }
    }
}

private struct AdminRouteServiceControlView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: AdminViewModel
    let route: BusRoute
    @State private var serviceStatus: String
    @State private var reason: String

    init(viewModel: AdminViewModel, route: BusRoute) {
        self.viewModel = viewModel
        self.route = route
        _serviceStatus = State(initialValue: route.serviceStatus)
        _reason = State(initialValue: route.serviceStatusReason ?? "")
    }

    var body: some View {
        Form {
            Section("Directional Route") {
                Text(JourneyPresentationFormatter.routeTitle(route)).font(.headline)
                Text(route.directionDisplayName)
                Text(route.routeID).font(.caption2).foregroundStyle(.secondary)
            }
            Section("Service Control") {
                Picker("Status", selection: $serviceStatus) {
                    Text("Active").tag("active")
                    Text("Delayed").tag("delayed")
                    Text("Suspended").tag("suspended")
                    Text("Temporary detour").tag("detour")
                }
                TextField("Driver and passenger reason", text: $reason, axis: .vertical)
                Button("Save Route Status") {
                    Task {
                        await viewModel.setRouteServiceStatus(route.routeID, status: serviceStatus, reason: reason.isEmpty ? nil : reason)
                        dismiss()
                    }
                }
            }
            if let notes = route.driverNotes { Section("Driver Notes") { Text(notes) } }
            if let turnaround = route.turnaroundInstructions { Section("Turnaround") { Text(turnaround) } }
        }
        .navigationTitle("Route Control")
    }
}

private struct AdminBoardingAreaEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: AdminViewModel
    let area: AdminBoardingArea?
    @State private var areaID: String
    @State private var name: String
    @State private var landmark: String
    @State private var sideOfRoad: String
    @State private var boardingInstructions: String
    @State private var safetyNote: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var direction: String
    @State private var selectedRouteIDs: Set<String>
    @State private var isOfficialStop: Bool
    @State private var isAccessible: Bool
    @State private var isActive: Bool

    init(viewModel: AdminViewModel, area: AdminBoardingArea?) {
        self.viewModel = viewModel
        self.area = area
        _areaID = State(initialValue: area?.id ?? "")
        _name = State(initialValue: area?.name ?? "")
        _landmark = State(initialValue: area?.landmark ?? "")
        _sideOfRoad = State(initialValue: area?.sideOfRoad ?? "unknown")
        _boardingInstructions = State(initialValue: area?.boardingInstructions ?? "")
        _safetyNote = State(initialValue: area?.safetyNote ?? "")
        _latitude = State(initialValue: area.map { String($0.latitude) } ?? "")
        _longitude = State(initialValue: area.map { String($0.longitude) } ?? "")
        _direction = State(initialValue: area?.direction ?? "outbound")
        _selectedRouteIDs = State(initialValue: Set(area?.routeIDs ?? []))
        _isOfficialStop = State(initialValue: area?.isOfficialStop ?? false)
        _isAccessible = State(initialValue: area?.isAccessible ?? false)
        _isActive = State(initialValue: area?.isActive ?? true)
    }

    var body: some View {
        Form {
            Section("Pickup Identity") {
                TextField("Pickup ID", text: $areaID)
                    .disabled(area != nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Public name", text: $name)
                TextField("Nearby landmark", text: $landmark)
                Picker("Side of road", selection: $sideOfRoad) {
                    Text("Unknown").tag("unknown")
                    Text("Left side").tag("left")
                    Text("Right side").tag("right")
                    Text("Northbound side").tag("northbound")
                    Text("Southbound side").tag("southbound")
                    Text("Eastbound side").tag("eastbound")
                    Text("Westbound side").tag("westbound")
                }
                TextField("Travel direction", text: $direction)
                Toggle("Active", isOn: $isActive)
                Toggle("Official stop", isOn: $isOfficialStop)
                Toggle("Accessible", isOn: $isAccessible)
            }
            Section("Location") {
                TextField("Latitude", text: $latitude).keyboardType(.numbersAndPunctuation)
                TextField("Longitude", text: $longitude).keyboardType(.numbersAndPunctuation)
                TextField("Walking / boarding instructions", text: $boardingInstructions, axis: .vertical)
                TextField("Safety note", text: $safetyNote, axis: .vertical)
            }
            Section("Directional Routes") {
                if viewModel.routes.isEmpty {
                    Text("Create a route before assigning a pickup area.").foregroundStyle(.secondary)
                }
                ForEach(viewModel.routes) { route in
                    Toggle(isOn: routeSelection(for: route.routeID)) {
                        VStack(alignment: .leading) {
                            Text(JourneyPresentationFormatter.routeTitle(route))
                            Text(route.directionDisplayName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button("Save Pickup Area") {
                    Task {
                        guard let latitudeValue = Double(latitude), let longitudeValue = Double(longitude) else { return }
                        let routeIDs = viewModel.routes.map(\.routeID).filter(selectedRouteIDs.contains)
                        let groupIDs = Array(Set(viewModel.routes.filter { selectedRouteIDs.contains($0.routeID) }.map(\.routeGroupID))).sorted()
                        if await viewModel.saveBoardingArea(
                            existingID: area?.id, id: areaID, name: name, landmark: landmark,
                            sideOfRoad: sideOfRoad,
                            boardingInstructions: boardingInstructions.isEmpty ? nil : boardingInstructions,
                            safetyNote: safetyNote.isEmpty ? nil : safetyNote,
                            latitude: latitudeValue, longitude: longitudeValue, direction: direction,
                            routeIDs: routeIDs, routeGroupIDs: groupIDs,
                            isOfficialStop: isOfficialStop, isAccessible: isAccessible, isActive: isActive
                        ) { dismiss() }
                    }
                }
                .disabled(!canSave)
            }
            if let message = viewModel.operationsErrorMessage {
                Section { Text(message).foregroundStyle(.red) }
            }
        }
        .navigationTitle(area == nil ? "Create Pickup" : "Edit Pickup")
    }

    private var canSave: Bool {
        !areaID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && Double(latitude) != nil && Double(longitude) != nil
            && !selectedRouteIDs.isEmpty
    }

    private func routeSelection(for routeID: String) -> Binding<Bool> {
        Binding(
            get: { selectedRouteIDs.contains(routeID) },
            set: { selected in
                if selected { selectedRouteIDs.insert(routeID) }
                else { selectedRouteIDs.remove(routeID) }
            }
        )
    }
}

private struct AdminRouteEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: AdminViewModel
    let route: BusRoute?
    @State private var routeID: String
    @State private var groupID: String
    @State private var displayName: String
    @State private var originName: String
    @State private var destinationName: String
    @State private var direction: String
    @State private var reverseRouteID: String?
    @State private var originDestinationID: String
    @State private var destinationDestinationID: String
    @State private var color: String
    @State private var isActive: Bool
    @State private var driverNotes: String
    @State private var turnaround: String
    @State private var coordinateText = ""
    @State private var geometryVersion = "admin-v1"

    init(viewModel: AdminViewModel, route: BusRoute?) {
        self.viewModel = viewModel; self.route = route
        _routeID = State(initialValue: route?.routeID ?? "")
        _groupID = State(initialValue: route?.routeGroupID ?? viewModel.routeGroups.first?.id ?? "")
        _displayName = State(initialValue: route?.displayName ?? "")
        _originName = State(initialValue: route?.originName ?? "")
        _destinationName = State(initialValue: route?.destinationName ?? "")
        _direction = State(initialValue: route?.direction ?? "outbound")
        _reverseRouteID = State(initialValue: route?.reverseRouteID)
        _originDestinationID = State(initialValue: route?.originDestinationID ?? viewModel.destinations.first?.id ?? "")
        _destinationDestinationID = State(initialValue: route?.terminalDestinationID ?? viewModel.destinations.dropFirst().first?.id ?? "")
        _color = State(initialValue: route?.colorHex ?? "#5B5FEF")
        _isActive = State(initialValue: route?.isActive ?? true)
        _driverNotes = State(initialValue: route?.driverNotes ?? "")
        _turnaround = State(initialValue: route?.turnaroundInstructions ?? "")
    }

    var body: some View {
        Form {
            Section("Route Identity") {
                TextField("Route ID", text: $routeID).disabled(route != nil).textInputAutocapitalization(.never)
                Picker("Route group", selection: $groupID) { ForEach(viewModel.routeGroups) { Text($0.displayName).tag($0.id) } }
                TextField("Display name", text: $displayName)
                TextField("Origin", text: $originName)
                TextField("Destination", text: $destinationName)
                Picker("Origin destination", selection: $originDestinationID) { ForEach(viewModel.destinations) { Text($0.displayName).tag($0.id) } }
                Picker("Endpoint destination", selection: $destinationDestinationID) { ForEach(viewModel.destinations) { Text($0.displayName).tag($0.id) } }
                TextField("Direction", text: $direction)
                Picker("Reverse direction", selection: $reverseRouteID) {
                    Text("Not linked").tag(String?.none)
                    ForEach(viewModel.routes.filter { $0.routeID != route?.routeID }) { candidate in
                        Text(JourneyPresentationFormatter.routeTitle(candidate)).tag(String?.some(candidate.routeID))
                    }
                }
                TextField("Color hex", text: $color)
                Toggle("Route active", isOn: $isActive)
            }
            Section("Driver Instructions") {
                TextField("Route and road notes", text: $driverNotes, axis: .vertical)
                TextField("Turnaround instructions", text: $turnaround, axis: .vertical)
            }
            Section("Route Geometry Upload") {
                TextEditor(text: $coordinateText).frame(minHeight: 120)
                Text("Optional: one longitude,latitude coordinate per line. At least two points are required. Leave blank when editing to keep the current route line.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Geometry version", text: $geometryVersion)
            }
            if let route {
                Section { NavigationLink("Service Status and Detour Controls") { AdminRouteServiceControlView(viewModel: viewModel, route: route) } }
            }
            Button("Save Route") {
                Task {
                    if await viewModel.saveAdminRoute(
                        existingID: route?.routeID, id: routeID, groupID: groupID,
                        displayName: displayName, originName: originName, destinationName: destinationName,
                        direction: direction, reverseRouteID: reverseRouteID, originDestinationID: originDestinationID,
                        destinationDestinationID: destinationDestinationID, color: color,
                        isActive: isActive, driverNotes: driverNotes.isEmpty ? nil : driverNotes,
                        turnaround: turnaround.isEmpty ? nil : turnaround,
                        coordinates: parsedCoordinates, geometryVersion: geometryVersion
                    ) { dismiss() }
                }
            }
            .disabled(routeID.isEmpty || groupID.isEmpty || displayName.isEmpty || originDestinationID.isEmpty || destinationDestinationID.isEmpty)
        }
        .navigationTitle(route == nil ? "Create Route" : "Edit Route")
    }

    private var parsedCoordinates: [[Double]] {
        coordinateText.split(whereSeparator: { $0.isNewline }).compactMap { line in
            let values = line.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return values.count == 2 ? values : nil
        }
    }
}

private struct AdminDriverDetailView: View {
    @ObservedObject var viewModel: AdminViewModel
    let driverID: String
    @State private var phone = ""
    @State private var contactMethod = "sms"

    var body: some View {
        List {
            if let detail = viewModel.selectedDriverDetail, detail.driver.id == driverID {
                Section("Driver") {
                    detailRow("Name", detail.driver.displayName)
                    detailRow("Account", detail.driver.accountStatus.rawValue.capitalized)
                    detailRow("Email", detail.driver.email)
                    detailRow("Last login", detail.driver.lastLoginAt.map { JourneyPresentationFormatter.lastUpdated($0) } ?? "Never")
                }
                Section("Approved Contact") {
                    TextField("Phone or radio identifier", text: $phone)
                    Picker("Channel", selection: $contactMethod) {
                        Text("SMS").tag("sms"); Text("WhatsApp").tag("whatsapp"); Text("Phone").tag("phone"); Text("Radio").tag("radio"); Text("Email").tag("email")
                    }
                    Button("Save Contact") { Task { _ = await viewModel.updateDriverContact(driverID, phone: phone.isEmpty ? nil : phone, method: contactMethod) } }
                }
                Section("Vehicle") {
                    if detail.assignedVehicles.isEmpty { Text("No vehicle assigned").foregroundStyle(.orange) }
                    ForEach(detail.assignedVehicles) { Text("\($0.vehicleCode) — \($0.displayName)") }
                }
                Section("Current Shift") {
                    if let trip = detail.activeTrip {
                        detailRow("Status", trip.freshnessStatus.capitalized)
                        detailRow("Route", trip.routeDisplayName)
                        detailRow("Last GPS", trip.serverLastReceivedAt.map { JourneyPresentationFormatter.lastUpdated($0) } ?? "No update")
                        detailRow("Passenger visible", trip.visibleToPassengers ? "Yes" : "No")
                    } else { Text("No active shift").foregroundStyle(.secondary) }
                }
                if let liveVehicle = liveVehicle(for: detail) {
                    Section("Live Bus Location") {
                        Map {
                            Marker(liveVehicle.vehicleCode, coordinate: CLLocationCoordinate2D(
                                latitude: liveVehicle.latitude!, longitude: liveVehicle.longitude!
                            ))
                        }
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        Text(liveVehicle.lastReceivedAt.map { JourneyPresentationFormatter.lastUpdated($0) } ?? "No recent update")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let preTrip = detail.latestPreTripCheck {
                    Section("Latest Pre-Trip / Device Check") {
                        Label(preTrip.passed ? "All checks passed" : "Attention required", systemImage: preTrip.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(preTrip.passed ? .green : .orange)
                        detailRow("Completed", preTrip.completedAt.formatted(date: .abbreviated, time: .shortened))
                        ForEach(preTrip.checks.keys.sorted(), id: \.self) { key in
                            Label(
                                key.replacingOccurrences(of: "_", with: " ").capitalized,
                                systemImage: preTrip.checks[key] == true ? "checkmark.circle.fill" : "xmark.circle.fill"
                            )
                        }
                        if let notes = preTrip.notes { Text(notes).font(.caption) }
                    }
                }
                Section("Assignments") {
                    ForEach(detail.assignments) { assignment in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(assignment.routeDisplayName).font(.headline)
                            Text("\(assignment.vehicleCode) • \(assignment.assignmentType.capitalized) • \(assignment.status.capitalized)")
                            Text("\(assignment.effectiveFrom.formatted(date: .abbreviated, time: .shortened)) • by \(assignment.assignedByAdminDisplayName)")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(assignment.driverAcknowledgedAt == nil ? "Acknowledgment pending" : "Acknowledged")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Recent Trips") {
                    ForEach(detail.recentTrips.prefix(10)) { trip in
                        VStack(alignment: .leading) {
                            Text(trip.routeDisplayName)
                            Text("\(trip.vehicleCode) • \(trip.startedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                ProgressView("Loading Driver...")
            }
        }
        .navigationTitle("Driver Control")
        .task {
            await viewModel.loadDriverDetail(driverID)
            await viewModel.refreshFleetAndVehicles()
            if let driver = viewModel.selectedDriverDetail?.driver {
                phone = driver.phoneNumber ?? ""
                contactMethod = driver.preferredContactMethod ?? "sms"
            }
        }
        .refreshable { await viewModel.loadDriverDetail(driverID) }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) { Text(title); Spacer(); Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }

    private func liveVehicle(for detail: AdminDriverDetail) -> AdminFleetVehicle? {
        let vehicleIDs = Set(detail.assignedVehicles.map(\.id))
        return viewModel.fleetVehicles.first {
            vehicleIDs.contains($0.vehicleID) && $0.latitude != nil && $0.longitude != nil
        }
    }
}

private struct AdminDriverRequestsView: View {
    @ObservedObject var viewModel: AdminViewModel

    var body: some View {
        List {
            Section("Route-Change Requests") {
                if viewModel.routeChangeRequests.isEmpty { Text("No Driver route-change requests.").foregroundStyle(.secondary) }
                ForEach(viewModel.routeChangeRequests) { request in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(request.driverDisplayName).font(.headline); Spacer(); Text(request.status.capitalized).font(.caption) }
                        Text(request.requestedRouteDisplayName)
                        Text(request.reason.replacingOccurrences(of: "_", with: " ").capitalized).font(.caption).foregroundStyle(.secondary)
                        if let note = request.driverNote { Text(note).font(.caption) }
                        if request.status == "pending" {
                            let vehicleID = viewModel.managedVehicles.first { $0.assignedDriverUserID == request.driverUserID && $0.isActive }?.id
                            HStack {
                                Button("Approve Next Assignment") {
                                    Task { await viewModel.reviewRouteChange(request.id, status: "approved", note: "Approved by Admin", vehicleID: vehicleID) }
                                }
                                .buttonStyle(.borderedProminent).disabled(vehicleID == nil)
                                Button("Reject", role: .destructive) {
                                    Task { await viewModel.reviewRouteChange(request.id, status: "rejected", note: "Rejected by Admin", vehicleID: nil) }
                                }.buttonStyle(.bordered)
                            }
                        }
                    }.padding(.vertical, 3)
                }
            }
            Section("Driver Route Problems") {
                if viewModel.driverRouteIssues.isEmpty { Text("No Driver route problems.").foregroundStyle(.secondary) }
                ForEach(viewModel.driverRouteIssues) { issue in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(issue.routeDisplayName).font(.headline); Spacer(); Text(issue.status.capitalized).font(.caption) }
                        Text("\(issue.driverDisplayName) • \(issue.category.replacingOccurrences(of: "_", with: " ").capitalized)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(issue.description)
                        if issue.status != "resolved" && issue.status != "dismissed" {
                            HStack {
                                Button("Reviewing") { Task { await viewModel.reviewRouteIssue(issue.id, status: "reviewing", note: "Admin is reviewing") } }.buttonStyle(.bordered)
                                Button("Resolve") { Task { await viewModel.reviewRouteIssue(issue.id, status: "resolved", note: "Resolved by Admin") } }.buttonStyle(.borderedProminent)
                            }
                        }
                    }.padding(.vertical, 3)
                }
            }
        }
        .navigationTitle("Driver Requests")
        .task { await viewModel.refreshDriverRequests() }
        .refreshable { await viewModel.refreshDriverRequests() }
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
