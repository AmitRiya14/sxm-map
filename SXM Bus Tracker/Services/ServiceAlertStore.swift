import Combine
import Foundation

@MainActor
final class ServiceAlertStore: ObservableObject {
    @Published private(set) var alerts: [ServiceAlert]
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    private let apiClient: APIClient
    private var baseURL: URL?
    private var authenticatedClient: AuthenticatedAPIClient?
    
    init(alerts: [ServiceAlert]? = nil, apiClient: APIClient = APIClient()) {
        self.alerts = alerts ?? ServiceAlertStore.defaultDemoAlerts()
        self.apiClient = apiClient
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
            affectedRouteGroupIDs: [],
            startDate: Date(),
            endDate: nil,
            isActive: true,
            isLocalDemoAlert: true
        )
        alerts.insert(alert, at: 0)
        return alert
    }
    
    func configureREST(baseURL: URL, authenticatedClient: AuthenticatedAPIClient? = nil) {
        self.baseURL = baseURL
        self.authenticatedClient = authenticatedClient
        if AppConfiguration.current.authenticationMode != .localDemo {
            alerts = []
        }
    }
    
    func refreshPassengerAlerts(routeIDs: [String] = []) async {
        guard AppConfiguration.current.authenticationMode != .localDemo,
              let baseURL else {
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let response: ServiceAlertsResponseDTO = try await apiClient.get(serviceAlertsURL(baseURL: baseURL, routeID: routeIDs.first))
            alerts = response.alerts.map(\.serviceAlert).filter { $0.isCurrentlyActive() }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    func refreshAdminAlerts() async {
        guard AppConfiguration.current.authenticationMode != .localDemo,
              let baseURL,
              let authenticatedClient else {
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let response: ServiceAlertsResponseDTO = try await authenticatedClient.send(adminRequest(baseURL: baseURL, path: "service-alerts"))
            alerts = response.alerts.map(\.serviceAlert)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @discardableResult
    func createAlert(title: String, message: String, severity: ServiceAlertSeverity, affectedRouteIDs: [String], startsAt: Date, endsAt: Date?) async -> ServiceAlert? {
        guard AppConfiguration.current.authenticationMode != .localDemo,
              let baseURL,
              let authenticatedClient else {
            return createDemoAlert(title: title, message: message, severity: severity, affectedRouteIDs: affectedRouteIDs)
        }
        do {
            let body = ServiceAlertWriteDTO(
                title: title,
                message: message,
                severity: severity,
                affectedRouteIDs: affectedRouteIDs,
                affectedRouteGroupIDs: [],
                startsAt: startsAt,
                endsAt: endsAt,
                isActive: true
            )
            let dto: ServiceAlertDTO = try await authenticatedClient.send(try adminRequest(baseURL: baseURL, path: "service-alerts", method: "POST", body: body))
            await refreshAdminAlerts()
            return dto.serviceAlert
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
    
    func updateAlert(_ alert: ServiceAlert) async {
        guard AppConfiguration.current.authenticationMode != .localDemo,
              let baseURL,
              let authenticatedClient else {
            setAlert(alert, isActive: alert.isActive)
            return
        }
        do {
            let body = ServiceAlertWriteDTO(
                title: alert.title,
                message: alert.message,
                severity: alert.severity,
                affectedRouteIDs: alert.affectedRouteIDs,
                affectedRouteGroupIDs: alert.affectedRouteGroupIDs,
                startsAt: alert.startDate,
                endsAt: alert.endDate,
                isActive: alert.isActive
            )
            let _: ServiceAlertDTO = try await authenticatedClient.send(try adminRequest(baseURL: baseURL, path: "service-alerts/\(alert.id.uuidString)", method: "PATCH", body: body))
            await refreshAdminAlerts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    func setAlertActive(_ alert: ServiceAlert, isActive: Bool) async {
        guard AppConfiguration.current.authenticationMode != .localDemo,
              let baseURL,
              let authenticatedClient else {
            setAlert(alert, isActive: isActive)
            return
        }
        do {
            let action = isActive ? "activate" : "deactivate"
            let _: ServiceAlertDTO = try await authenticatedClient.send(adminRequest(baseURL: baseURL, path: "service-alerts/\(alert.id.uuidString)/\(action)", method: "POST"))
            await refreshAdminAlerts()
        } catch {
            errorMessage = error.localizedDescription
        }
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
                affectedRouteGroupIDs: [],
                startDate: now,
                endDate: nil,
                isActive: false,
                isLocalDemoAlert: true
            )
        ]
    }
    
    private func serviceAlertsURL(baseURL: URL, routeID: String?) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("api").appendingPathComponent("v1").appendingPathComponent("service-alerts"), resolvingAgainstBaseURL: false)
        if let routeID, !routeID.isEmpty {
            components?.queryItems = [URLQueryItem(name: "route_id", value: routeID)]
        }
        return components?.url ?? baseURL
    }
    
    private func adminRequest(baseURL: URL, path: String, method: String = "GET") -> URLRequest {
        let url = path.split(separator: "/").reduce(baseURL.appendingPathComponent("api").appendingPathComponent("v1").appendingPathComponent("admin")) { url, component in
            url.appendingPathComponent(String(component))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
    
    private func adminRequest<Body: Encodable>(baseURL: URL, path: String, method: String, body: Body) throws -> URLRequest {
        var request = adminRequest(baseURL: baseURL, path: path, method: method)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(body)
        return request
    }
}

struct ServiceAlertsResponseDTO: Decodable, Equatable {
    let alerts: [ServiceAlertDTO]
}

struct ServiceAlertDTO: Codable, Equatable {
    let id: String
    let title: String
    let message: String
    let severity: ServiceAlertSeverity
    let affectedRouteIDs: [String]
    let affectedRouteGroupIDs: [String]
    let startsAt: Date
    let endsAt: Date?
    let isActive: Bool
    let createdAt: Date?
    let updatedAt: Date?
    
    enum CodingKeys: String, CodingKey {
        case id, title, message, severity
        case affectedRouteIDs = "affected_route_ids"
        case affectedRouteGroupIDs = "affected_route_group_ids"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case isActive = "is_active"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    
    var serviceAlert: ServiceAlert {
        ServiceAlert(
            id: UUID(uuidString: id) ?? UUID(),
            title: title,
            message: message,
            severity: severity,
            affectedRouteIDs: affectedRouteIDs,
            affectedRouteGroupIDs: affectedRouteGroupIDs,
            startDate: startsAt,
            endDate: endsAt,
            isActive: isActive,
            isLocalDemoAlert: false
        )
    }
}

struct ServiceAlertWriteDTO: Encodable, Equatable {
    let title: String
    let message: String
    let severity: ServiceAlertSeverity
    let affectedRouteIDs: [String]
    let affectedRouteGroupIDs: [String]
    let startsAt: Date
    let endsAt: Date?
    let isActive: Bool
    
    enum CodingKeys: String, CodingKey {
        case title, message, severity
        case affectedRouteIDs = "affected_route_ids"
        case affectedRouteGroupIDs = "affected_route_group_ids"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case isActive = "is_active"
    }
}
