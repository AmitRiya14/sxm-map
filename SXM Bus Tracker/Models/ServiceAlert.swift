import Foundation

enum ServiceAlertSeverity: String, CaseIterable, Codable, Identifiable {
    case info
    case delay
    case closure
    
    var id: String {
        rawValue
    }
    
    var displayName: String {
        switch self {
        case .info:
            return "Info"
        case .delay:
            return "Delay"
        case .closure:
            return "Closure"
        }
    }
    
    var systemImageName: String {
        switch self {
        case .info:
            return "info.circle"
        case .delay:
            return "clock.badge.exclamationmark"
        case .closure:
            return "exclamationmark.triangle"
        }
    }
}

struct ServiceAlert: Identifiable, Equatable, Codable {
    let id: UUID
    var title: String
    var message: String
    var severity: ServiceAlertSeverity
    var affectedRouteIDs: [String]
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
        guard !affectedRouteIDs.isEmpty else {
            return true
        }
        
        return !Set(affectedRouteIDs).isDisjoint(with: Set(routeIDs))
    }
}
