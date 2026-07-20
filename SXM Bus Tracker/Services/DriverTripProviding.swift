import Foundation

private let defaultDemoDriverVehicles: [DriverVehicleAssignment] = [
    DriverVehicleAssignment(id: "mock-bus-001", vehicleCode: "BUS 101", displayName: "BUS 101"),
    DriverVehicleAssignment(id: "mock-bus-002", vehicleCode: "BUS 204", displayName: "BUS 204"),
    DriverVehicleAssignment(id: "mock-bus-005", vehicleCode: "BUS 518", displayName: "BUS 518")
]

protocol DriverTripProviding {
    func fetchVehicles() async throws -> [DriverVehicleAssignment]
    func fetchRoutes() async throws -> [BusRoute]
    func fetchActiveTrip(driver: DriverProfile) async throws -> DriverTripSession?
    func fetchTripHistory(driver: DriverProfile) async throws -> ([DriverTripSession], DriverShiftSummary)
    func startTrip(vehicleID: String, routeID: String, driver: DriverProfile) async throws -> DriverTripSession
    func uploadLocations(tripID: String, events: [DriverLocationEventDTO]) async throws -> DriverLocationUploadResponseDTO
    func updateOperationalStatus(tripID: String, status: DriverOperationalStatus, passengerNote: String?, driver: DriverProfile) async throws -> DriverTripSession
    func endTrip(tripID: String, finalLocation: DriverLocationEventDTO?, driver: DriverProfile) async throws -> DriverTripSession
}

extension DriverTripProviding {
    func fetchTripHistory(driver: DriverProfile) async throws -> ([DriverTripSession], DriverShiftSummary) {
        ([], .empty)
    }
}

enum DriverTripServiceError: Error, LocalizedError, Equatable {
    case inactiveOrExpiredTrip
    
    var errorDescription: String? {
        switch self {
        case .inactiveOrExpiredTrip:
            return "Your previous trip was ended because no location updates were received for an extended period. Start a new trip when you are ready."
        }
    }
}

struct RESTDriverTripService: DriverTripProviding {
    let baseURL: URL
    let client: AuthenticatedAPIClient
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    
    init(baseURL: URL, client: AuthenticatedAPIClient) {
        self.baseURL = baseURL
        self.client = client
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
    }
    
    func fetchVehicles() async throws -> [DriverVehicleAssignment] {
        let dtos: [DriverVehicleDTO] = try await client.send(request(path: "vehicles"))
        return dtos.map(\.assignment)
    }
    
    func fetchRoutes() async throws -> [BusRoute] {
        let dtos: [DriverRouteDTO] = try await client.send(request(path: "routes"))
        return dtos.map(\.route)
    }
    
    func fetchActiveTrip(driver: DriverProfile) async throws -> DriverTripSession? {
        let response: ActiveDriverTripResponseDTO = try await client.send(request(path: "active-trip"))
        return response.trip?.session(driver: driver)
    }

    func fetchTripHistory(driver: DriverProfile) async throws -> ([DriverTripSession], DriverShiftSummary) {
        let response: DriverTripHistoryResponseDTO = try await client.send(request(path: "trips/history"))
        return (response.trips.map { $0.session(driver: driver) }, response.summary.summary)
    }
    
    func startTrip(vehicleID: String, routeID: String, driver: DriverProfile) async throws -> DriverTripSession {
        let body = StartDriverTripRequestDTO(vehicleID: vehicleID, routeID: routeID)
        let dto: DriverTripDTO = try await client.send(request(path: "trips/start", method: "POST", body: body))
        return dto.session(driver: driver)
    }
    
    func uploadLocations(tripID: String, events: [DriverLocationEventDTO]) async throws -> DriverLocationUploadResponseDTO {
        guard !events.isEmpty else {
            return DriverLocationUploadResponseDTO(acceptedEventIDs: [], duplicateEventIDs: [])
        }
        let body = DriverLocationUploadRequestDTO(events: events)
        do {
            return try await client.send(request(path: "trips/\(tripID)/locations", method: "POST", body: body))
        } catch let apiError as APIError {
            if apiError.isInactiveTripStatus {
                throw DriverTripServiceError.inactiveOrExpiredTrip
            }
            throw apiError
        }
    }
    
    func updateOperationalStatus(tripID: String, status: DriverOperationalStatus, passengerNote: String?, driver: DriverProfile) async throws -> DriverTripSession {
        let body = DriverOperationalStatusUpdateRequestDTO(status: status, passengerNote: passengerNote)
        let dto: DriverTripDTO = try await client.send(request(path: "trips/\(tripID)/operational-status", method: "PATCH", body: body))
        return dto.session(driver: driver)
    }
    
    func endTrip(tripID: String, finalLocation: DriverLocationEventDTO?, driver: DriverProfile) async throws -> DriverTripSession {
        let body = EndDriverTripRequestDTO(finalLocation: finalLocation)
        do {
            let dto: DriverTripDTO = try await client.send(request(path: "trips/\(tripID)/end", method: "POST", body: body))
            return dto.session(driver: driver)
        } catch let apiError as APIError {
            if apiError.isInactiveTripStatus {
                throw DriverTripServiceError.inactiveOrExpiredTrip
            }
            throw apiError
        }
    }
    
    private func request(path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: endpoint(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
    
    private func request<Body: Encodable>(path: String, method: String, body: Body) throws -> URLRequest {
        var request = request(path: path, method: method)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return request
    }
    
    private func endpoint(_ path: String) -> URL {
        path.split(separator: "/").reduce(
            baseURL
                .appendingPathComponent("api")
                .appendingPathComponent("v1")
                .appendingPathComponent("driver")
        ) { url, component in
            url.appendingPathComponent(String(component))
        }
    }
}

private extension APIError {
    var isInactiveTripStatus: Bool {
        switch self {
        case .httpStatusCode(let statusCode):
            return statusCode == 400 || statusCode == 404 || statusCode == 409
        default:
            return false
        }
    }
}

@MainActor
final class LocalDemoDriverTripService: DriverTripProviding {
    private var activeTrip: DriverTripSession?
    private var tripHistory: [DriverTripSession] = []
    private let routes: [BusRoute]
    private let vehicles: [DriverVehicleAssignment]
    
    init(routes: [BusRoute] = RouteDataLoader.loadBundledRoutes().filter(\.isActive), vehicles: [DriverVehicleAssignment]? = nil) {
        self.routes = routes
        self.vehicles = vehicles ?? defaultDemoDriverVehicles
    }
    
    func fetchVehicles() async throws -> [DriverVehicleAssignment] { vehicles }
    func fetchRoutes() async throws -> [BusRoute] { routes }
    func fetchActiveTrip(driver: DriverProfile) async throws -> DriverTripSession? { activeTrip }
    func fetchTripHistory(driver: DriverProfile) async throws -> ([DriverTripSession], DriverShiftSummary) {
        let completed = tripHistory.filter { $0.endedAt != nil }
        let seconds = completed.reduce(0) { total, trip in
            total + Int(max(0, (trip.endedAt ?? trip.startedAt).timeIntervalSince(trip.startedAt)))
        }
        return (tripHistory, DriverShiftSummary(tripCount: tripHistory.count, completedTripCount: completed.count, totalServiceSeconds: seconds, lastTripEndedAt: completed.compactMap(\.endedAt).max()))
    }
    
    func startTrip(vehicleID: String, routeID: String, driver: DriverProfile) async throws -> DriverTripSession {
        guard activeTrip == nil,
              let vehicle = vehicles.first(where: { $0.id == vehicleID }),
              let route = routes.first(where: { $0.routeID == routeID }) else {
            throw AuthenticationError.unauthorizedRoleAccess
        }
        let session = DriverTripSession(
            id: UUID().uuidString,
            driver: driver,
            vehicle: vehicle,
            route: route,
            startedAt: Date(),
            endedAt: nil,
            lastLocationAt: nil
        )
        activeTrip = session
        return session
    }
    
    func uploadLocations(tripID: String, events: [DriverLocationEventDTO]) async throws -> DriverLocationUploadResponseDTO {
        activeTrip?.lastLocationAt = events.last?.recordedAt ?? activeTrip?.lastLocationAt
        return DriverLocationUploadResponseDTO(acceptedEventIDs: events.map(\.clientEventID), duplicateEventIDs: [])
    }
    
    func updateOperationalStatus(tripID: String, status: DriverOperationalStatus, passengerNote: String?, driver: DriverProfile) async throws -> DriverTripSession {
        guard var trip = activeTrip else {
            throw AuthenticationError.sessionRestorationFailed
        }
        trip.operationalStatus = status
        trip.passengerNote = passengerNote
        trip.operationalStatusUpdatedAt = Date()
        activeTrip = trip
        return trip
    }
    
    func endTrip(tripID: String, finalLocation: DriverLocationEventDTO?, driver: DriverProfile) async throws -> DriverTripSession {
        guard var trip = activeTrip else {
            throw AuthenticationError.sessionRestorationFailed
        }
        trip.endedAt = Date()
        trip.lastLocationAt = finalLocation?.recordedAt ?? trip.lastLocationAt
        tripHistory.insert(trip, at: 0)
        activeTrip = nil
        return trip
    }
}
