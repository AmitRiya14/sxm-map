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
    @Published private(set) var isTrackingActive = false
    @Published private(set) var isLowPowerModeEnabled: Bool
    @Published private(set) var backgroundTrackingStatusText = "Unavailable"
    @Published private(set) var permissionStatusText = "Unknown"
    @Published private(set) var trackingModeText = "Stopped"
    
    private let locationManager = CLLocationManager()
    private let configuration: DriverTrackingConfiguration
    private var shouldStartUpdatingWhenAuthorized = false
    private var shouldRequestAlwaysWhenAuthorized = false
    private var hasRequestedAlwaysInSession = false
    private var powerStateObserver: NSObjectProtocol?
    
    init(configuration: DriverTrackingConfiguration = .pilot) {
        self.configuration = configuration
        isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        authorizationStatus = locationManager.authorizationStatus
        super.init()
        locationManager.delegate = self
        locationManager.activityType = .automotiveNavigation
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.pausesLocationUpdatesAutomatically = true
        applyPowerAwareLocationSettings()
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshPowerMode()
            }
        }
        refreshLocationServicesEnabled()
        refreshGPSStatus(isUpdating: false)
        refreshTrackingStatusText()
    }
    
    deinit {
        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
        }
    }
    
    func requestWhenInUsePermission() {
        refreshLocationServicesEnabled()
        if authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }
    
    func requestBackgroundPermissionForActiveTripIfAppropriate() {
        guard isTrackingActive,
              !hasRequestedAlwaysInSession,
              authorizationStatus == .authorizedWhenInUse else {
            return
        }
        hasRequestedAlwaysInSession = true
        shouldRequestAlwaysWhenAuthorized = false
        AppLogger.debug("Requesting Driver background location authorization for active trip", category: .location)
        locationManager.requestAlwaysAuthorization()
    }

    func retryBackgroundPermissionForActiveTrip() {
        guard isTrackingActive, authorizationStatus == .authorizedWhenInUse else {
            return
        }
        AppLogger.debug("Retrying Driver background location authorization for active trip", category: .location)
        locationManager.requestAlwaysAuthorization()
    }
    
    func startUpdates() {
        refreshLocationServicesEnabled()
        guard isLocationServicesEnabled else {
            gpsStatus = .unavailable
            return
        }
        isTrackingActive = true
        applyPowerAwareLocationSettings()
        switch authorizationStatus {
        case .notDetermined:
            shouldStartUpdatingWhenAuthorized = true
            shouldRequestAlwaysWhenAuthorized = true
            requestWhenInUsePermission()
        case .authorizedWhenInUse, .authorizedAlways:
            shouldStartUpdatingWhenAuthorized = false
            configureBackgroundUpdates()
            locationManager.startUpdatingLocation()
            refreshGPSStatus(isUpdating: true)
            requestBackgroundPermissionForActiveTripIfAppropriate()
        case .denied, .restricted:
            gpsStatus = .denied
        @unknown default:
            gpsStatus = .unavailable
        }
    }
    
    func stopUpdates() {
        shouldStartUpdatingWhenAuthorized = false
        shouldRequestAlwaysWhenAuthorized = false
        hasRequestedAlwaysInSession = false
        isTrackingActive = false
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
        refreshGPSStatus(isUpdating: false)
        refreshTrackingStatusText()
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
              location.horizontalAccuracy <= configuration.maximumAcceptedHorizontalAccuracy else {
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
        refreshTrackingStatusText()
    }
    
    private func refreshPowerMode() {
        let enabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard enabled != isLowPowerModeEnabled else { return }
        isLowPowerModeEnabled = enabled
        applyPowerAwareLocationSettings()
        refreshTrackingStatusText()
        AppLogger.debug("Driver tracking power mode changed: \(enabled ? "low-power" : "normal")", category: .location)
    }
    
    private func applyPowerAwareLocationSettings() {
        if isLowPowerModeEnabled {
            locationManager.desiredAccuracy = configuration.lowPowerDesiredAccuracy
            locationManager.distanceFilter = configuration.lowPowerDistanceFilter
        } else {
            locationManager.desiredAccuracy = configuration.normalDesiredAccuracy
            locationManager.distanceFilter = configuration.normalDistanceFilter
        }
        locationManager.pausesLocationUpdatesAutomatically = true
    }
    
    private func configureBackgroundUpdates() {
        locationManager.allowsBackgroundLocationUpdates = authorizationStatus == .authorizedAlways
        refreshTrackingStatusText()
    }
    
    private func refreshTrackingStatusText() {
        permissionStatusText = Self.permissionText(for: authorizationStatus)
        trackingModeText = isTrackingActive ? (isLowPowerModeEnabled ? "Tracking active (Low Power)" : "Tracking active") : "Tracking stopped"
        if authorizationStatus == .authorizedAlways && isTrackingActive {
            backgroundTrackingStatusText = "Available"
        } else if authorizationStatus == .authorizedWhenInUse && isTrackingActive {
            backgroundTrackingStatusText = "Foreground only"
        } else {
            backgroundTrackingStatusText = "Unavailable"
        }
    }
    
    private static func permissionText(for status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "Not determined"
        case .restricted: return "Restricted"
        case .denied: return "Denied"
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "When in use"
        @unknown default: return "Unknown"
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
                configureBackgroundUpdates()
                manager.startUpdatingLocation()
                refreshGPSStatus(isUpdating: true)
                if shouldRequestAlwaysWhenAuthorized {
                    requestBackgroundPermissionForActiveTripIfAppropriate()
                }
            } else {
                configureBackgroundUpdates()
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
    let configuration: DriverTrackingConfiguration
    var now: () -> Date = Date.init
    private(set) var lastAcceptedLocation: CLLocation?
    
    init(configuration: DriverTrackingConfiguration = .pilot) {
        self.configuration = configuration
    }
    
    mutating func event(from location: CLLocation) -> DriverLocationEventDTO? {
        eventDecision(from: location).event
    }
    
    mutating func eventDecision(from location: CLLocation, notBefore earliestAcceptedTimestamp: Date? = nil) -> DriverLocationEventDecision {
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= configuration.maximumAcceptedHorizontalAccuracy else {
            AppLogger.debug("Driver location skipped: poor accuracy or invalid coordinate", category: .location)
            return .skipped(.poorAccuracy)
        }
        if let earliestAcceptedTimestamp, location.timestamp < earliestAcceptedTimestamp {
            AppLogger.debug("Driver location skipped: captured before shift start", category: .location)
            return .skipped(.invalidTimestamp)
        }
        if location.timestamp > now().addingTimeInterval(configuration.maximumFutureTimestampSkew) {
            AppLogger.debug("Driver location skipped: future timestamp", category: .location)
            return .skipped(.invalidTimestamp)
        }
        if let lastAcceptedLocation {
            guard location.timestamp > lastAcceptedLocation.timestamp else {
                AppLogger.debug("Driver location skipped: stale timestamp", category: .location)
                return .skipped(.invalidTimestamp)
            }
            let elapsed = location.timestamp.timeIntervalSince(lastAcceptedLocation.timestamp)
            let distance = location.distance(from: lastAcceptedLocation)
            let computedSpeed = distance / max(elapsed, 1)
            if computedSpeed > configuration.maximumReasonableSpeed {
                AppLogger.debug("Driver location skipped: unreasonable jump", category: .location)
                return .skipped(.unreasonableJump)
            }
            if elapsed < configuration.minimumTimeBetweenAcceptedEvents {
                AppLogger.debug("Driver location skipped: minimum interval", category: .location)
                return .skipped(.minimumInterval)
            }
            if distance < configuration.minimumMeaningfulMovementDistance,
               elapsed < configuration.maximumHeartbeatInterval {
                AppLogger.debug("Driver location skipped: insufficient movement", category: .location)
                return .skipped(.insufficientMovement)
            }
            if distance < configuration.minimumMeaningfulMovementDistance {
                return makeEvent(from: location, reason: .heartbeat)
            }
        }
        if location.speed > configuration.maximumReasonableSpeed {
            AppLogger.debug("Driver location skipped: unreasonable speed", category: .location)
            return .skipped(.unreasonableJump)
        }
        return makeEvent(from: location, reason: .movement)
    }
    
    private mutating func makeEvent(from location: CLLocation, reason: DriverLocationEventDecision.AcceptedReason) -> DriverLocationEventDecision {
        let heading = location.course >= 0 && location.course <= 360 ? location.course : nil
        let speed = location.speed >= 0 ? location.speed : nil
        lastAcceptedLocation = location
        let event = DriverLocationEventDTO(
            clientEventID: UUID().uuidString,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            horizontalAccuracy: location.horizontalAccuracy,
            speed: speed,
            heading: heading,
            recordedAt: location.timestamp
        )
        AppLogger.debug("Driver location accepted: \(reason == .heartbeat ? "heartbeat" : "movement")", category: .location)
        return .accepted(event, reason: reason)
    }
}

enum DriverLocationEventDecision: Equatable {
    enum AcceptedReason: Equatable {
        case movement
        case heartbeat
    }
    
    enum SkipReason: Equatable {
        case poorAccuracy
        case invalidTimestamp
        case minimumInterval
        case insufficientMovement
        case unreasonableJump
    }
    
    case accepted(DriverLocationEventDTO, reason: AcceptedReason)
    case skipped(SkipReason)
    
    var event: DriverLocationEventDTO? {
        if case .accepted(let event, _) = self { return event }
        return nil
    }
}
