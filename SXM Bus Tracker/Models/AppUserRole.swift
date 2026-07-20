import Foundation

enum AppUserRole: String, CaseIterable, Codable, Identifiable, Equatable {
    case passenger
    case driver
    case admin
    case operations
    
    var id: String {
        rawValue
    }
    
    var displayName: String {
        switch self {
        case .passenger:
            return "Passenger"
        case .driver:
            return "Driver"
        case .admin:
            return "Admin"
        case .operations:
            return "Operations"
        }
    }
    
    var systemImageName: String {
        switch self {
        case .passenger:
            return "figure.walk"
        case .driver:
            return "bus"
        case .admin:
            return "person.text.rectangle"
        case .operations:
            return "headset"
        }
    }
    
    var demoUserName: String {
        switch self {
        case .passenger:
            return "Demo Passenger"
        case .driver:
            return "Demo Driver"
        case .admin:
            return "Demo Admin"
        case .operations:
            return "Demo Operations"
        }
    }
    
    var demoDescription: String {
        switch self {
        case .passenger:
            return "Use the live map, recommendations, transfers, ETA, and journey detail tools."
        case .driver:
            return "Run a local demo trip dashboard without uploading background location."
        case .admin:
            return "Review local route, vehicle, driver, transfer, and service-alert demo data."
        case .operations:
            return "Manage daily service, reports, alerts, and stale trips without account-administration access."
        }
    }
}

struct DemoUser: Identifiable, Codable, Equatable {
    let id: String
    let displayName: String
    let role: AppUserRole
}
