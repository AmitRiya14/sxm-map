import Combine
import CoreLocation
import Foundation

@MainActor
final class DriverLocationManager: NSObject, ObservableObject {
    enum GPSStatus: Equatable {
        case unavailable
        case permissionNeeded
        case denied
        case ready
        case active
        case failed(String)
        
        var displayName: String {
            switch self {
            case .unavailable: return "Unavailable"
            case .permissionNeeded: return "Permission needed"
            case .denied: return "Denied"
            case .ready: return "Ready"
            case .active: return "Active"
            case .failed: return "Error"
            }
        }
    }
    
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var latestValidLocation: CLLocation?
    @Published private(set) var horizontalAccuracy: CLLocationAccuracy?
    @Published private(set) var gpsStatus: GPSStatus = .permissionNeeded
    @Published private(set) var isLocationServicesEnabled = true
    
    private let locationManager = CLLocationManager()
    private let maxAcceptedAccuracy: CLLocationAccuracy = 75
    private var shouldStartUpdatingWhenAuthorized = false
    
    override init() {
        authorizationStatus = locationManager.authorizationStatus
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 20
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.pausesLocationUpdatesAutomatically = true
        refreshLocationServicesEnabled()
        refreshGPSStatus(isUpdating: false)
    }
    
    func requestWhenInUsePermission() {
        refreshLocationServicesEnabled()
        if authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }
    
    func startUpdates() {
        refreshLocationServicesEnabled()
        guard isLocationServicesEnabled else {
            gpsStatus = .unavailable
            return
        }
        switch authorizationStatus {
        case .notDetermined:
            shouldStartUpdatingWhenAuthorized = true
            requestWhenInUsePermission()
        case .authorizedWhenInUse, .authorizedAlways:
            shouldStartUpdatingWhenAuthorized = false
            locationManager.startUpdatingLocation()
            refreshGPSStatus(isUpdating: true)
        case .denied, .restricted:
            gpsStatus = .denied
        @unknown default:
            gpsStatus = .unavailable
        }
    }
    
    func stopUpdates() {
        shouldStartUpdatingWhenAuthorized = false
        locationManager.stopUpdatingLocation()
        refreshGPSStatus(isUpdating: false)
    }
    
    func refreshLocationServicesEnabled() {
        Task.detached {
            let enabled = CLLocationManager.locationServicesEnabled()
            await MainActor.run {
                self.isLocationServicesEnabled = enabled
                if !enabled { self.gpsStatus = .unavailable }
            }
        }
    }
    
    private func updateLocation(_ location: CLLocation) {
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= maxAcceptedAccuracy else {
            return
        }
        latestValidLocation = location
        horizontalAccuracy = location.horizontalAccuracy
    }
    
    private func refreshGPSStatus(isUpdating: Bool) {
        switch authorizationStatus {
        case .notDetermined:
            gpsStatus = .permissionNeeded
        case .denied, .restricted:
            gpsStatus = .denied
        case .authorizedWhenInUse, .authorizedAlways:
            gpsStatus = isUpdating ? .active : .ready
        @unknown default:
            gpsStatus = .unavailable
        }
    }
}

extension DriverLocationManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            authorizationStatus = manager.authorizationStatus
            if shouldStartUpdatingWhenAuthorized,
               authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways {
                shouldStartUpdatingWhenAuthorized = false
                manager.startUpdatingLocation()
                refreshGPSStatus(isUpdating: true)
            } else {
                refreshGPSStatus(isUpdating: false)
            }
        }
    }
    
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            updateLocation(location)
        }
    }
    
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            gpsStatus = .failed(error.localizedDescription)
        }
    }
}

struct DriverLocationEventFactory {
    let maxAcceptedAccuracy: CLLocationAccuracy = 75
    let maxSpeedMetresPerSecond: CLLocationSpeed = 70
    private(set) var lastAcceptedLocation: CLLocation?
    
    mutating func event(from location: CLLocation) -> DriverLocationEventDTO? {
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= maxAcceptedAccuracy else {
            return nil
        }
        if let lastAcceptedLocation {
            guard location.timestamp > lastAcceptedLocation.timestamp else { return nil }
            if location.distance(from: lastAcceptedLocation) < 3,
               abs(location.timestamp.timeIntervalSince(lastAcceptedLocation.timestamp)) < 3 {
                return nil
            }
        }
        if location.speed > maxSpeedMetresPerSecond { return nil }
        let heading = location.course >= 0 && location.course <= 360 ? location.course : nil
        let speed = location.speed >= 0 ? location.speed : nil
        lastAcceptedLocation = location
        return DriverLocationEventDTO(
            clientEventID: UUID().uuidString,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            horizontalAccuracy: location.horizontalAccuracy,
            speed: speed,
            heading: heading,
            recordedAt: location.timestamp
        )
    }
}
