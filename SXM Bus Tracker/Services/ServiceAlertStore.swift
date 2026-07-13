import Combine
import Foundation

@MainActor
final class ServiceAlertStore: ObservableObject {
    @Published private(set) var alerts: [ServiceAlert]
    
    init(alerts: [ServiceAlert]? = nil) {
        self.alerts = alerts ?? ServiceAlertStore.defaultDemoAlerts()
    }
    
    var activeAlerts: [ServiceAlert] {
        alerts.filter { $0.isCurrentlyActive() }
    }
    
    func activeAlerts(affecting routeIDs: [String]) -> [ServiceAlert] {
        activeAlerts.filter { $0.affects(routeIDs: routeIDs) }
    }
    
    @discardableResult
    func createDemoAlert(
        title: String,
        message: String,
        severity: ServiceAlertSeverity,
        affectedRouteIDs: [String]
    ) -> ServiceAlert {
        let alert = ServiceAlert(
            id: UUID(),
            title: title,
            message: message,
            severity: severity,
            affectedRouteIDs: affectedRouteIDs,
            startDate: Date(),
            endDate: nil,
            isActive: true,
            isLocalDemoAlert: true
        )
        alerts.insert(alert, at: 0)
        return alert
    }
    
    func setAlert(_ alert: ServiceAlert, isActive: Bool) {
        guard let index = alerts.firstIndex(where: { $0.id == alert.id }) else {
            return
        }
        
        alerts[index].isActive = isActive
    }
    
    func deleteAlert(_ alert: ServiceAlert) {
        alerts.removeAll { $0.id == alert.id && $0.isLocalDemoAlert }
    }
    
    static func defaultDemoAlerts(now: Date = Date()) -> [ServiceAlert] {
        [
            ServiceAlert(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID(),
                title: "Demo advisory",
                message: "Local demo alert only. Production alerts will require authenticated admin access.",
                severity: .info,
                affectedRouteIDs: [],
                startDate: now,
                endDate: nil,
                isActive: false,
                isLocalDemoAlert: true
            )
        ]
    }
}
