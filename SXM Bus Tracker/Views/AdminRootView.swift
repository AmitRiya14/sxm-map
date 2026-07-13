import Combine
import SwiftUI

struct AdminRootView: View {
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var networkStore: TransitNetworkStore
    @ObservedObject var serviceAlertStore: ServiceAlertStore
    @StateObject private var viewModel = AdminViewModel()
    @State private var isShowingSettings = false
    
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
            await networkStore.loadIfNeeded()
            if let result = networkStore.result { viewModel.applyNetworkResult(result) }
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
            #if DEBUG
            Section {
                Button {
                    serviceAlertStore.createDemoAlert(
                        title: "Demo route delay",
                        message: "Local demo alert created in Admin mode.",
                        severity: .delay,
                        affectedRouteIDs: firstActiveRouteID.map { [$0] } ?? []
                    )
                } label: {
                    Label("Create Local Demo Alert", systemImage: "plus.circle")
                }
            }
            #endif
            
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
                                serviceAlertStore.setAlert(alert, isActive: !alert.isActive)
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
    }
    
    private var firstActiveRouteID: String? {
        viewModel.routes.first(where: \.isActive)?.routeID
    }
}
