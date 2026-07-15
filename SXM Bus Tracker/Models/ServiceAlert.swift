import Foundation

enum ServiceAlertSeverity: String, CaseIterable, Codable, Identifiable {
    case info
    case warning
    case severe
    
    static var delay: ServiceAlertSeverity { .warning }
    static var closure: ServiceAlertSeverity { .severe }
    
    var id: String {
        rawValue
    }
    
    var displayName: String {
        switch self {
        case .info:
            return "Info"
        case .warning:
            return "Warning"
        case .severe:
            return "Severe"
        }
    }
    
    var systemImageName: String {
        switch self {
        case .info:
            return "info.circle"
        case .warning:
            return "clock.badge.exclamationmark"
        case .severe:
            return "exclamationmark.triangle"
        }
    }
    
    var priority: Int {
        switch self {
        case .severe: return 0
        case .warning: return 1
        case .info: return 2
        }
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        switch rawValue {
        case "delay":
            self = .warning
        case "closure":
            self = .severe
        default:
            self = ServiceAlertSeverity(rawValue: rawValue) ?? .info
        }
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct ServiceAlert: Identifiable, Equatable, Codable {
    let id: UUID
    var title: String
    var message: String
    var severity: ServiceAlertSeverity
    var affectedRouteIDs: [String]
    var affectedRouteGroupIDs: [String]
    var startDate: Date
    var endDate: Date?
    var isActive: Bool
    var isLocalDemoAlert: Bool
    
    func isCurrentlyActive(at date: Date = Date()) -> Bool {
        guard isActive, startDate <= date else {
            return false
        }
        
        if let endDate {
            return endDate >= date
        }
        
        return true
    }
    
    func affects(routeIDs: [String]) -> Bool {
        guard !affectedRouteIDs.isEmpty || !affectedRouteGroupIDs.isEmpty else {
            return true
        }
        
        return !Set(affectedRouteIDs).isDisjoint(with: Set(routeIDs))
    }
}
