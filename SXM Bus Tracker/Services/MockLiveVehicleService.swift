import Foundation
import Combine
import CoreLocation

@MainActor
final class MockLiveVehicleService: ObservableObject, LiveVehicleProviding {
    @Published private(set) var vehicles: [LiveVehicle] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isLoading = false
    @Published private(set) var lastSuccessfulUpdate: Date?
    @Published private(set) var errorMessage: String?
    
    var vehiclesPublisher: AnyPublisher<[LiveVehicle], Never> {
        $vehicles.eraseToAnyPublisher()
    }
    
    var isRunningPublisher: AnyPublisher<Bool, Never> {
        $isRunning.eraseToAnyPublisher()
    }
    
    var isLoadingPublisher: AnyPublisher<Bool, Never> {
        $isLoading.eraseToAnyPublisher()
    }
    
    var lastSuccessfulUpdatePublisher: AnyPublisher<Date?, Never> {
        $lastSuccessfulUpdate.eraseToAnyPublisher()
    }
    
    var errorMessagePublisher: AnyPublisher<String?, Never> {
        $errorMessage.eraseToAnyPublisher()
    }
    
    private struct MockVehicleState {
        let vehicleID: String
        let publicVehicleCode: String
        let routeID: String
        var distanceAlongRoute: CLLocationDistance
    }
    
    private let routeCoordinatesByID: [String: [CLLocationCoordinate2D]]
    private var vehicleStates: [MockVehicleState]
    private var timer: Timer?
    private var selectedRouteIDs: Set<String> = []
    private var lastLoggedRunningState: Bool?
    private var lastLoggedTimerValidity: Bool?
    private let updateInterval: TimeInterval = AppConfiguration.current.liveVehiclePollingInterval
    private let mockSpeedMetresPerSecond = 8.0
    private static let westboundDemoRouteID = "demo-philipsburg-maho-westbound"
    private static let eastboundDemoRouteID = "demo-maho-philipsburg-eastbound"
    private static let northboundDemoRouteID = "demo-cole-bay-dutch-quarter-northbound"
    private static let southboundDemoRouteID = "demo-dutch-quarter-cole-bay-southbound"
    
    init() {
        let loadedGeometries = RouteGeometry.loadBundledGeometries()
        let westboundCoordinates = loadedGeometries[Self.westboundDemoRouteID]?.coordinates ?? Self.fallbackWestboundRouteCoordinates
        let eastboundCoordinates = loadedGeometries[Self.eastboundDemoRouteID]?.coordinates ?? Array(Self.fallbackWestboundRouteCoordinates.reversed())
        let northboundCoordinates = loadedGeometries[Self.northboundDemoRouteID]?.coordinates ?? Self.fallbackNorthboundRouteCoordinates
        let southboundCoordinates = loadedGeometries[Self.southboundDemoRouteID]?.coordinates ?? Array(Self.fallbackNorthboundRouteCoordinates.reversed())
        routeCoordinatesByID = [
            Self.westboundDemoRouteID: westboundCoordinates,
            Self.eastboundDemoRouteID: eastboundCoordinates,
            Self.northboundDemoRouteID: northboundCoordinates,
            Self.southboundDemoRouteID: southboundCoordinates
        ]
        let westboundLength = Self.routeLength(for: westboundCoordinates)
        let eastboundLength = Self.routeLength(for: eastboundCoordinates)
        let northboundLength = Self.routeLength(for: northboundCoordinates)
        let southboundLength = Self.routeLength(for: southboundCoordinates)
        vehicleStates = [
            MockVehicleState(vehicleID: "mock-bus-001", publicVehicleCode: "BUS 101", routeID: Self.westboundDemoRouteID, distanceAlongRoute: 0),
            MockVehicleState(vehicleID: "mock-bus-002", publicVehicleCode: "BUS 204", routeID: Self.westboundDemoRouteID, distanceAlongRoute: westboundLength * 0.45),
            MockVehicleState(vehicleID: "mock-bus-003", publicVehicleCode: "BUS 305", routeID: Self.eastboundDemoRouteID, distanceAlongRoute: 0),
            MockVehicleState(vehicleID: "mock-bus-004", publicVehicleCode: "BUS 412", routeID: Self.eastboundDemoRouteID, distanceAlongRoute: eastboundLength * 0.5),
            MockVehicleState(vehicleID: "mock-bus-005", publicVehicleCode: "BUS 518", routeID: Self.northboundDemoRouteID, distanceAlongRoute: northboundLength * 0.2),
            MockVehicleState(vehicleID: "mock-bus-006", publicVehicleCode: "BUS 619", routeID: Self.southboundDemoRouteID, distanceAlongRoute: southboundLength * 0.35)
        ]
    }
    
    deinit {
        timer?.invalidate()
    }
    
    func startUpdates(for routeID: String?) {
        selectedRouteIDs = routeID.map { [$0] } ?? []
        isLoading = false
        errorMessage = nil
        startTimerIfNeeded()
        reconcileRunningState()
        publishVehicles()
    }
    
    func startUpdates(for routeIDs: [String]) {
        selectedRouteIDs = Set(routeIDs.filter { !$0.isEmpty })
        isLoading = false
        errorMessage = nil
        startTimerIfNeeded()
        reconcileRunningState()
        publishVehicles()
    }
    
    func stopUpdates() {
        timer?.invalidate()
        timer = nil
        logTimerValidityIfNeeded()
        setRunning(false)
        isLoading = false
    }
    
    private func startTimerIfNeeded() {
        if timerIsValid {
            reconcileRunningState()
            return
        }
        
        timer?.invalidate()
        timer = nil
        timer = Timer.scheduledTimer(withTimeInterval: updateInterval, repeats: true) { [weak self] _ in
            guard let service = self else {
                return
            }
            
            Task { @MainActor in
                service.advanceVehicles()
            }
        }
        reconcileRunningState()
    }
    
    private func advanceVehicles() {
        let movementDistance = mockSpeedMetresPerSecond * updateInterval
        for index in vehicleStates.indices {
            guard let routeCoordinates = routeCoordinatesByID[vehicleStates[index].routeID] else {
                continue
            }
            
            let routeLength = Self.routeLength(for: routeCoordinates)
            guard routeLength > 0 else {
                continue
            }
            
            vehicleStates[index].distanceAlongRoute += movementDistance
            if vehicleStates[index].distanceAlongRoute > routeLength {
                vehicleStates[index].distanceAlongRoute.formTruncatingRemainder(dividingBy: routeLength)
            }
        }
        
        publishVehicles()
    }
    
    private func publishVehicles() {
        let now = Date()
        vehicles = vehicleStates.compactMap { state in
            if !selectedRouteIDs.isEmpty,
               !selectedRouteIDs.contains(state.routeID) {
                return nil
            }
            
            guard let routeCoordinates = routeCoordinatesByID[state.routeID] else {
                return nil
            }
            
            guard let placement = Self.coordinateAndHeading(at: state.distanceAlongRoute, routeCoordinates: routeCoordinates) else {
                return nil
            }
            
            return LiveVehicle(
                id: state.vehicleID,
                vehicleID: state.vehicleID,
                publicVehicleCode: state.publicVehicleCode,
                routeID: state.routeID,
                latitude: placement.coordinate.latitude,
                longitude: placement.coordinate.longitude,
                heading: placement.heading,
                speedMetresPerSecond: mockSpeedMetresPerSecond,
                status: "in_service",
                lastSeenAt: now
            )
        }
        lastSuccessfulUpdate = now
        isLoading = false
        errorMessage = nil
        reconcileRunningState()
    }
    
    private func setRunning(_ isRunning: Bool) {
        guard self.isRunning != isRunning else {
            return
        }
        
        self.isRunning = isRunning
        if lastLoggedRunningState != isRunning {
            lastLoggedRunningState = isRunning
            AppLogger.debug("Mock provider isRunning: \(isRunning)", category: .vehicle)
        }
    }
    
    private var timerIsValid: Bool {
        timer?.isValid == true
    }
    
    private func reconcileRunningState() {
        let validTimer = timerIsValid
        logTimerValidityIfNeeded()
        
        if isRunning != validTimer {
            AppLogger.debug("Mock provider consistency warning: timer valid \(validTimer) but isRunning \(isRunning)", category: .vehicle)
        }
        
        setRunning(validTimer)
    }
    
    private func logTimerValidityIfNeeded() {
        let validTimer = timerIsValid
        guard lastLoggedTimerValidity != validTimer else {
            return
        }
        
        lastLoggedTimerValidity = validTimer
        AppLogger.debug("Mock timer valid: \(validTimer)", category: .vehicle)
    }
    
    private static let fallbackWestboundRouteCoordinates: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: 18.0262, longitude: -63.0458),
        CLLocationCoordinate2D(latitude: 18.0276, longitude: -63.0548),
        CLLocationCoordinate2D(latitude: 18.0319, longitude: -63.0661),
        CLLocationCoordinate2D(latitude: 18.0360, longitude: -63.0784),
        CLLocationCoordinate2D(latitude: 18.0399, longitude: -63.0922),
        CLLocationCoordinate2D(latitude: 18.0416, longitude: -63.1055),
        CLLocationCoordinate2D(latitude: 18.0402, longitude: -63.1169),
        CLLocationCoordinate2D(latitude: 18.0391, longitude: -63.1267)
    ]
    
    private static let fallbackNorthboundRouteCoordinates: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: 18.0360, longitude: -63.0784),
        CLLocationCoordinate2D(latitude: 18.0384, longitude: -63.0705),
        CLLocationCoordinate2D(latitude: 18.0410, longitude: -63.0618),
        CLLocationCoordinate2D(latitude: 18.0430, longitude: -63.0548),
        CLLocationCoordinate2D(latitude: 18.0442, longitude: -63.0485)
    ]
    
    private static func routeLength(for coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
        guard coordinates.count >= 2 else {
            return 0
        }
        
        var length: CLLocationDistance = 0
        for index in 1..<coordinates.count {
            length += location(for: coordinates[index - 1]).distance(from: location(for: coordinates[index]))
        }
        return length
    }
    
    private static func coordinateAndHeading(at distance: CLLocationDistance, routeCoordinates: [CLLocationCoordinate2D]) -> (coordinate: CLLocationCoordinate2D, heading: Double)? {
        guard routeCoordinates.count >= 2 else {
            return nil
        }
        
        var remainingDistance = distance
        for index in 1..<routeCoordinates.count {
            let start = routeCoordinates[index - 1]
            let end = routeCoordinates[index]
            let segmentLength = location(for: start).distance(from: location(for: end))
            
            guard segmentLength > 0 else {
                continue
            }
            
            if remainingDistance <= segmentLength {
                let fraction = remainingDistance / segmentLength
                let coordinate = CLLocationCoordinate2D(
                    latitude: start.latitude + ((end.latitude - start.latitude) * fraction),
                    longitude: start.longitude + ((end.longitude - start.longitude) * fraction)
                )
                return (coordinate, bearing(from: start, to: end))
            }
            
            remainingDistance -= segmentLength
        }
        
        let start = routeCoordinates[routeCoordinates.count - 2]
        let end = routeCoordinates[routeCoordinates.count - 1]
        return (end, bearing(from: start, to: end))
    }
    
    private static func location(for coordinate: CLLocationCoordinate2D) -> CLLocation {
        CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
    
    private static func bearing(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let startLatitude = start.latitude * .pi / 180
        let startLongitude = start.longitude * .pi / 180
        let endLatitude = end.latitude * .pi / 180
        let endLongitude = end.longitude * .pi / 180
        let longitudeDelta = endLongitude - startLongitude
        
        let y = sin(longitudeDelta) * cos(endLatitude)
        let x = (cos(startLatitude) * sin(endLatitude)) - (sin(startLatitude) * cos(endLatitude) * cos(longitudeDelta))
        let bearing = atan2(y, x) * 180 / .pi
        return bearing < 0 ? bearing + 360 : bearing
    }
}
