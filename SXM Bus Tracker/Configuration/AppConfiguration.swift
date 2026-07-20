import CoreLocation
import Foundation

struct AppConfiguration {
    static let current = AppConfiguration(
        environment: Self.defaultEnvironment,
        apiBaseURL: Self.defaultAPIBaseURL(for: Self.defaultEnvironment),
        useMockVehicleService: Self.defaultUseMockVehicleService(for: Self.defaultEnvironment),
        liveVehiclePollingInterval: Self.defaultEnvironment.defaultLiveVehiclePollingInterval,
        staleVehicleThreshold: Self.defaultEnvironment.defaultStaleVehicleThreshold,
        defaultETASpeedMetresPerSecond: 8,
        longRunningTripReminderInterval: 8 * 60 * 60,
        isDemoRoleSelectionEnabled: Self.defaultDemoRoleSelectionEnabled(for: Self.defaultEnvironment),
        authenticationMode: Self.defaultAuthenticationMode(for: Self.defaultEnvironment),
        isVerboseLoggingEnabled: Self.defaultEnvironment.allowsVerboseLogging,
        areDebugDiagnosticsVisible: Self.defaultEnvironment.showsDebugDiagnostics
    )
    
    let environment: AppEnvironment
    let apiBaseURL: URL
    let useMockVehicleService: Bool
    let liveVehiclePollingInterval: TimeInterval
    let staleVehicleThreshold: TimeInterval
    let defaultETASpeedMetresPerSecond: Double
    let longRunningTripReminderInterval: TimeInterval
    let isDemoRoleSelectionEnabled: Bool
    let authenticationMode: AuthenticationMode
    let isVerboseLoggingEnabled: Bool
    let areDebugDiagnosticsVisible: Bool
    let driverTrackingConfiguration: DriverTrackingConfiguration = .pilot

    init(environment: AppEnvironment = .localDevelopment, apiBaseURL: URL, useMockVehicleService: Bool, liveVehiclePollingInterval: TimeInterval, staleVehicleThreshold: TimeInterval, defaultETASpeedMetresPerSecond: Double, longRunningTripReminderInterval: TimeInterval = 8 * 60 * 60, isDemoRoleSelectionEnabled: Bool, authenticationMode: AuthenticationMode, isVerboseLoggingEnabled: Bool = false, areDebugDiagnosticsVisible: Bool = false) {
        self.environment = environment; self.apiBaseURL = apiBaseURL; self.useMockVehicleService = useMockVehicleService
        self.liveVehiclePollingInterval = liveVehiclePollingInterval; self.staleVehicleThreshold = staleVehicleThreshold
        self.defaultETASpeedMetresPerSecond = defaultETASpeedMetresPerSecond; self.longRunningTripReminderInterval = longRunningTripReminderInterval
        self.isDemoRoleSelectionEnabled = isDemoRoleSelectionEnabled; self.authenticationMode = authenticationMode
        self.isVerboseLoggingEnabled = isVerboseLoggingEnabled; self.areDebugDiagnosticsVisible = areDebugDiagnosticsVisible
    }
    
    var shouldUseMockVehicleService: Bool {
        switch environment {
        case .localDevelopment:
            return authenticationMode == .localDemo || useMockVehicleService
        case .staging, .production:
            return false
        }
    }
    
    var validationErrorMessage: String? {
        Self.validationErrorMessage(environment: environment, apiBaseURL: apiBaseURL, authenticationMode: authenticationMode)
    }
    
    private static var defaultEnvironment: AppEnvironment {
        let rawValue = stringOverride("SXMLIVEBUS_APP_ENV") ?? infoString("SXMLIVEBUS_APP_ENV")
        #if DEBUG
        return rawValue.flatMap(AppEnvironment.init(rawValue:)) ?? .localDevelopment
        #else
        return rawValue.flatMap(AppEnvironment.init(rawValue:)) ?? .production
        #endif
    }
    
    private static func defaultAPIBaseURL(for environment: AppEnvironment) -> URL {
        if let override = stringOverride("SXMLIVEBUS_API_BASE_URL") ?? infoString("SXMLIVEBUS_API_BASE_URL"),
           let url = URL(string: override) {
            validateOrFail(environment: environment, apiBaseURL: url, authenticationMode: defaultAuthenticationMode(for: environment))
            return url
        }
        
        let fallback: String
        switch environment {
        case .localDevelopment:
            fallback = "http://localhost:8000"
        case .staging:
            fallback = "https://staging-api.sxmlivebus.example"
        case .production:
            fallback = "https://api.example.com"
        }
        
        guard let url = URL(string: fallback) else {
            preconditionFailure("Invalid bundled API base URL.")
        }
        validateOrFail(environment: environment, apiBaseURL: url, authenticationMode: defaultAuthenticationMode(for: environment))
        return url
    }
    
    private static func defaultDemoRoleSelectionEnabled(for environment: AppEnvironment) -> Bool {
        #if DEBUG
        return environment == .localDevelopment && defaultAuthenticationMode(for: environment) == .localDemo
        #else
        return false
        #endif
    }
    
    private static func defaultUseMockVehicleService(for environment: AppEnvironment) -> Bool {
        guard environment == .localDevelopment else {
            return false
        }
        #if DEBUG
        let rawValue = stringOverride("SXMLIVEBUS_USE_MOCK_VEHICLES")?.lowercased()
        return rawValue == "1" || rawValue == "true" || rawValue == "yes"
        #else
        return false
        #endif
    }
    
    private static func defaultAuthenticationMode(for environment: AppEnvironment) -> AuthenticationMode {
        if let rawValue = stringOverride("SXMLIVEBUS_AUTH_MODE"),
           let mode = AuthenticationMode(rawValue: rawValue),
           environment.allows(authenticationMode: mode) {
            return mode
        }
        
        switch environment {
        case .localDevelopment:
            return .developmentREST
        case .staging:
            return .developmentREST
        case .production:
            return .productionREST
        }
    }
    
    private static func validateOrFail(environment: AppEnvironment, apiBaseURL: URL, authenticationMode: AuthenticationMode) {
        guard let message = validationErrorMessage(environment: environment, apiBaseURL: apiBaseURL, authenticationMode: authenticationMode) else {
            return
        }
        preconditionFailure(message)
    }
    
    static func validationErrorMessage(
        environment: AppEnvironment,
        apiBaseURL: URL,
        authenticationMode: AuthenticationMode
    ) -> String? {
        guard let scheme = apiBaseURL.scheme?.lowercased(),
              let host = apiBaseURL.host?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return "SXMLiveBus API base URL must be a valid HTTP or HTTPS URL."
        }
        
        if environment.requiresHTTPS && scheme != "https" {
            return "\(environment.displayName) requires an HTTPS API base URL."
        }
        
        if environment == .production && host == "api.example.com" {
            return "Production API base URL must be configured before release."
        }
        
        if scheme == "http" && !environment.allowsInsecureHTTP(host: host) {
            return "HTTP API base URLs are allowed only for local development hosts."
        }
        
        if !environment.allows(authenticationMode: authenticationMode) {
            return "\(authenticationMode.rawValue) is not allowed in \(environment.displayName)."
        }
        
        return nil
    }
    
    private static func stringOverride(_ name: String) -> String? {
        #if DEBUG
        let value = ProcessInfo.processInfo.environment[name]
        return value?.isEmpty == false ? value : nil
        #else
        return nil
        #endif
    }
    
    private static func infoString(_ key: String) -> String? {
        let value = Bundle.main.object(forInfoDictionaryKey: key) as? String
        return value?.isEmpty == false ? value : nil
    }
}

enum AppEnvironment: String, Equatable {
    case localDevelopment
    case staging
    case production
    
    var displayName: String {
        switch self {
        case .localDevelopment: return "Local development"
        case .staging: return "Staging"
        case .production: return "Production"
        }
    }
    
    var requiresHTTPS: Bool {
        self != .localDevelopment
    }
    
    var allowsVerboseLogging: Bool {
        #if DEBUG
        return self != .production
        #else
        return false
        #endif
    }
    
    var showsDebugDiagnostics: Bool {
        #if DEBUG
        return self != .production
        #else
        return false
        #endif
    }
    
    var defaultLiveVehiclePollingInterval: TimeInterval {
        switch self {
        case .localDevelopment:
            return 7
        case .staging, .production:
            return 10
        }
    }
    
    var defaultStaleVehicleThreshold: TimeInterval {
        switch self {
        case .localDevelopment:
            return 60
        case .staging, .production:
            return 90
        }
    }
    
    func allows(authenticationMode: AuthenticationMode) -> Bool {
        switch self {
        case .localDevelopment:
            return true
        case .staging:
            return authenticationMode == .developmentREST
        case .production:
            return authenticationMode == .productionREST
        }
    }
    
    func allowsInsecureHTTP(host: String) -> Bool {
        guard self == .localDevelopment else {
            return false
        }
        return host == "localhost"
            || host == "127.0.0.1"
            || host.hasSuffix(".local")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
            || Self.isPrivate172Address(host)
    }
    
    private static func isPrivate172Address(_ host: String) -> Bool {
        let parts = host.split(separator: ".")
        guard parts.count == 4,
              parts[0] == "172",
              let secondOctet = Int(parts[1]) else {
            return false
        }
        return (16...31).contains(secondOctet)
    }
}

struct DriverTrackingConfiguration: Equatable {
    let normalDesiredAccuracy: CLLocationAccuracy
    let lowPowerDesiredAccuracy: CLLocationAccuracy
    let normalDistanceFilter: CLLocationDistance
    let lowPowerDistanceFilter: CLLocationDistance
    let minimumTimeBetweenAcceptedEvents: TimeInterval
    let maximumHeartbeatInterval: TimeInterval
    let normalUploadInterval: TimeInterval
    let lowPowerUploadInterval: TimeInterval
    let maximumUploadBatchSize: Int
    let minimumMeaningfulMovementDistance: CLLocationDistance
    let maximumAcceptedHorizontalAccuracy: CLLocationAccuracy
    let maximumReasonableSpeed: CLLocationSpeed
    let maximumFutureTimestampSkew: TimeInterval
    
    nonisolated static let pilot = DriverTrackingConfiguration(
        normalDesiredAccuracy: kCLLocationAccuracyNearestTenMeters,
        lowPowerDesiredAccuracy: kCLLocationAccuracyHundredMeters,
        normalDistanceFilter: 25,
        lowPowerDistanceFilter: 75,
        minimumTimeBetweenAcceptedEvents: 10,
        maximumHeartbeatInterval: 90,
        normalUploadInterval: 8,
        lowPowerUploadInterval: 20,
        maximumUploadBatchSize: 25,
        minimumMeaningfulMovementDistance: 15,
        maximumAcceptedHorizontalAccuracy: 75,
        maximumReasonableSpeed: 70,
        maximumFutureTimestampSkew: 60
    )
}

enum AuthenticationMode: String, Equatable {
    case localDemo
    case developmentREST
    case productionREST
    
    var usesRESTAuthentication: Bool {
        switch self {
        case .localDemo:
            return false
        case .developmentREST, .productionREST:
            return true
        }
    }
}
