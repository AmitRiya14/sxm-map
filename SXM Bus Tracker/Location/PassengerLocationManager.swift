import Foundation
import Combine
import CoreLocation

@MainActor
final class PassengerLocationManager: NSObject, ObservableObject {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var latestReliableLocation: CLLocation?
    @Published var locationErrorMessage: String?
    @Published private(set) var isLocationServicesEnabled: Bool
    
    private let locationManager = CLLocationManager()
    
    override init() {
        authorizationStatus = locationManager.authorizationStatus
        isLocationServicesEnabled = true
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        refreshLocationServicesEnabled()
    }
    
    func requestWhenInUsePermission() {
        refreshLocationServicesEnabled()
        
        switch authorizationStatus {
        case .notDetermined:
            AppLogger.debug("Requesting when-in-use location permission", category: .location)
            locationManager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.requestLocation()
        case .denied, .restricted:
            locationErrorMessage = "Location permission is denied. Allow location access in Settings to center the map on your location."
        @unknown default:
            locationErrorMessage = "Location permission is unavailable."
        }
    }
    
    func requestCurrentLocation() {
        refreshLocationServicesEnabled()
        guard isLocationServicesEnabled else {
            locationErrorMessage = "Location services are disabled. Enable Location Services in Settings to center the map on your location."
            AppLogger.debug("Location request blocked because services are disabled", category: .location)
            return
        }
        
        guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else {
            return
        }
        
        locationManager.requestLocation()
    }
    
    func refreshLocationServicesEnabled() {
        Task.detached {
            let servicesEnabled = CLLocationManager.locationServicesEnabled()
            await MainActor.run {
                self.isLocationServicesEnabled = servicesEnabled
                if !servicesEnabled {
                    self.locationErrorMessage = "Location services are disabled. Enable Location Services in Settings to center the map on your location."
                    AppLogger.debug("Location services are disabled", category: .location)
                }
            }
        }
    }
    
    private func updateReliableLocation(from locations: [CLLocation]) {
        guard let location = locations.last else {
            return
        }
        
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= 100,
              abs(location.timestamp.timeIntervalSinceNow) <= 30 else {
            return
        }
        
        latestReliableLocation = location
        locationErrorMessage = nil
    }
}

extension PassengerLocationManager: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        refreshLocationServicesEnabled()
        
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationErrorMessage = nil
            AppLogger.debug("Location authorization granted", category: .location)
            manager.requestLocation()
        case .denied, .restricted:
            locationErrorMessage = "Location permission is denied. Allow location access in Settings to center the map on your location."
            AppLogger.debug("Location authorization denied or restricted", category: .location)
        case .notDetermined:
            break
        @unknown default:
            locationErrorMessage = "Location permission is unavailable."
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        updateReliableLocation(from: locations)
    }
    
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locationErrorMessage = "Unable to get your location: \(error.localizedDescription)"
        AppLogger.debug("Location update failed: \(error.localizedDescription)", category: .location)
    }
}
