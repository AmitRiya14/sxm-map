import Combine
import Foundation

@MainActor
final class AdminViewModel: ObservableObject {
    @Published private(set) var routes: [BusRoute]
    @Published private(set) var pickupPoints: [PickupPoint]
    @Published private(set) var transfers: [RouteTransfer]
    @Published private(set) var destinations: [Destination] = []
    @Published private(set) var routeGroups: [RouteGroup] = []
    @Published private(set) var dataSource: TransitNetworkSource = .bundled
    @Published private(set) var dataVersion = "bundled-demo-v1"
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var isDemoOnly = true
    let drivers: [DriverProfile]
    let demoVehicles: [DriverVehicleAssignment]
    
    init(
        routes: [BusRoute]? = nil,
        pickupPoints: [PickupPoint]? = nil,
        transfers: [RouteTransfer]? = nil,
        drivers: [DriverProfile]? = nil,
        demoVehicles: [DriverVehicleAssignment]? = nil
    ) {
        self.routes = routes ?? RouteDataLoader.loadBundledRoutes()
        self.pickupPoints = pickupPoints ?? RouteDataLoader.loadBundledPickupPoints()
        self.transfers = transfers ?? TransferCatalog.loadBundledTransfers()
        self.drivers = drivers ?? [
            DriverProfile(id: "demo-driver-1", displayName: "Demo Driver"),
            DriverProfile(id: "demo-driver-2", displayName: "Relief Demo Driver")
        ]
        self.demoVehicles = demoVehicles ?? DriverViewModel.defaultVehicles
    }

    func applyNetworkResult(_ result: TransitNetworkResult) {
        routes = result.network.routes.filter(\.isActive)
        pickupPoints = result.network.pickupPoints.filter(\.isActive)
        transfers = result.network.transfers.filter(\.isActive)
        destinations = result.network.destinations.filter(\.isAvailable)
        routeGroups = result.network.routeGroups.filter(\.isActive)
        dataSource = result.source
        dataVersion = result.network.dataVersion
        lastUpdatedAt = result.network.lastUpdatedAt
        isDemoOnly = result.network.isDemoOnly
    }
    
    var totalDemoRoutes: Int {
        routes.count
    }
    
    var activeDirectionSpecificRoutes: Int {
        routes.filter(\.isActive).count
    }
    
    var demoPickupPoints: Int {
        pickupPoints.count
    }
    
    var activeMockVehicles: Int {
        demoVehicles.count
    }
    
    var demoDrivers: Int {
        drivers.count
    }
    
    var activeTrips: Int {
        0
    }
}
