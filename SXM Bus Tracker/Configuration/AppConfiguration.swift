import Foundation

struct AppConfiguration {
    static let current = AppConfiguration(
        apiBaseURL: Self.defaultAPIBaseURL,
        useMockVehicleService: true,
        liveVehiclePollingInterval: 7,
        staleVehicleThreshold: 60,
        defaultETASpeedMetresPerSecond: 8,
        isDemoRoleSelectionEnabled: Self.defaultDemoRoleSelectionEnabled,
        authenticationMode: Self.defaultAuthenticationMode
    )
    
    let apiBaseURL: URL
    let useMockVehicleService: Bool
    let liveVehiclePollingInterval: TimeInterval
    let staleVehicleThreshold: TimeInterval
    let defaultETASpeedMetresPerSecond: Double
    let isDemoRoleSelectionEnabled: Bool
    let authenticationMode: AuthenticationMode
    
    private static var defaultAPIBaseURL: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["SXMLIVEBUS_API_BASE_URL"],
           let url = URL(string: override) {
            return url
        }
        
        return URL(string: "http://localhost:8000") ?? URL(fileURLWithPath: "/")
        #else
        return URL(string: "https://api.example.com") ?? URL(fileURLWithPath: "/")
        #endif
    }
    
    private static var defaultDemoRoleSelectionEnabled: Bool {
        #if DEBUG
        return defaultAuthenticationMode == .localDemo
        #else
        return false
        #endif
    }
    
    private static var defaultAuthenticationMode: AuthenticationMode {
        #if DEBUG
        guard let rawValue = ProcessInfo.processInfo.environment["SXMLIVEBUS_AUTH_MODE"] else {
            return .developmentREST
        }
        
        return AuthenticationMode(rawValue: rawValue) ?? .developmentREST
        #else
        return .productionREST
        #endif
    }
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
