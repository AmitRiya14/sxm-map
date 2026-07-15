import Combine
import Foundation

@MainActor
final class RESTLiveVehicleService: ObservableObject, LiveVehicleProviding {
    @Published private(set) var vehicles: [LiveVehicle] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isLoading = false
    @Published private(set) var lastSuccessfulUpdate: Date?
    @Published private(set) var errorMessage: String?
    
    var vehiclesPublisher: AnyPublisher<[LiveVehicle], Never> { $vehicles.eraseToAnyPublisher() }
    var isRunningPublisher: AnyPublisher<Bool, Never> { $isRunning.eraseToAnyPublisher() }
    var isLoadingPublisher: AnyPublisher<Bool, Never> { $isLoading.eraseToAnyPublisher() }
    var lastSuccessfulUpdatePublisher: AnyPublisher<Date?, Never> { $lastSuccessfulUpdate.eraseToAnyPublisher() }
    var errorMessagePublisher: AnyPublisher<String?, Never> { $errorMessage.eraseToAnyPublisher() }
    
    private let baseURL: URL
    private let apiClient: APIClient
    private let pollIntervalNanoseconds: UInt64
    private let staleVehicleThreshold: TimeInterval
    private let now: () -> Date
    private var pollingTask: Task<Void, Never>?
    private var isRequestInFlight = false
    private var selectedRouteIDs: [String] = []
    private var lastPublishedErrorMessage: String?
    
    init(
        baseURL: URL,
        pollingInterval: TimeInterval,
        staleVehicleThreshold: TimeInterval = 60,
        apiClient: APIClient = APIClient(),
        now: @escaping () -> Date = Date.init
    ) {
        self.baseURL = baseURL
        self.pollIntervalNanoseconds = UInt64(max(1, pollingInterval) * 1_000_000_000)
        self.staleVehicleThreshold = staleVehicleThreshold
        self.apiClient = apiClient
        self.now = now
    }
    
    deinit {
        pollingTask?.cancel()
    }
    
    func startUpdates(for routeID: String?) {
        startUpdates(for: routeID.map { [$0] } ?? [])
    }
    
    func startUpdates(for routeIDs: [String]) {
        let cleanedRouteIDs = routeIDs.filter { !$0.isEmpty }
        selectedRouteIDs = cleanedRouteIDs
        isRunning = true
        isLoading = vehicles.isEmpty
        
        guard pollingTask == nil else {
            return
        }
        
        pollingTask = Task { [weak self] in
            await self?.pollUntilCancelled()
        }
    }
    
    func stopUpdates() {
        pollingTask?.cancel()
        pollingTask = nil
        isRequestInFlight = false
        isRunning = false
        isLoading = false
    }
    
    func fetchVehiclesForTesting() async {
        await fetchVehiclesIfPossible()
    }
    
    private func pollUntilCancelled() async {
        while !Task.isCancelled {
            await fetchVehiclesIfPossible()
            
            do {
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            } catch {
                break
            }
        }
        pollingTask = nil
    }
    
    private func fetchVehiclesIfPossible() async {
        guard !isRequestInFlight else {
            return
        }
        
        guard isConfiguredBaseURL else {
            isLoading = false
            publishError(APIError.missingConfiguration.localizedDescription)
            return
        }
        
        isRequestInFlight = true
        isLoading = true
        defer {
            isRequestInFlight = false
            isLoading = false
        }
        
        do {
            let response: LiveVehiclesResponseDTO = try await apiClient.get(liveVehiclesURL)
            let mappedVehicles = Self.activeVehicles(
                from: response.vehicles,
                selectedRouteIDs: selectedRouteIDs,
                staleVehicleThreshold: staleVehicleThreshold,
                now: now()
            )
            vehicles = mappedVehicles.vehicles
            lastSuccessfulUpdate = now()
            clearError()
            AppLogger.debug("Passenger vehicles fetched: \(mappedVehicles.vehicles.count)", category: .vehicle)
            if mappedVehicles.removedStaleCount > 0 {
                AppLogger.debug("Stale vehicles removed: \(mappedVehicles.removedStaleCount)", category: .vehicle)
            }
        } catch APIError.requestCancelled {
            clearError()
        } catch let apiError as APIError {
            AppLogger.debug("Live vehicle request failed: \(apiError.localizedDescription)", category: .network)
            publishError(apiError.localizedDescription)
        } catch {
            AppLogger.debug("Live vehicle request failed: \(error.localizedDescription)", category: .network)
            publishError(APIError.networkFailed(error).localizedDescription)
        }
    }
    
    private var liveVehiclesURL: URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("live-vehicles")
    }
    
    private var isConfiguredBaseURL: Bool {
        guard let scheme = baseURL.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }
    
    private func publishError(_ message: String) {
        guard message != lastPublishedErrorMessage else {
            return
        }
        lastPublishedErrorMessage = message
        errorMessage = message
    }
    
    private func clearError() {
        lastPublishedErrorMessage = nil
        errorMessage = nil
    }
    
    static func activeVehicles(
        from dtos: [LiveVehicleDTO],
        selectedRouteIDs: [String],
        staleVehicleThreshold: TimeInterval,
        now: Date
    ) -> (vehicles: [LiveVehicle], removedStaleCount: Int) {
        let selectedRouteIDSet = Set(selectedRouteIDs.filter { !$0.isEmpty })
        var vehiclesByID: [String: LiveVehicle] = [:]
        var removedStaleCount = 0
        
        for dto in dtos {
            guard let vehicle = dto.liveVehicle(now: now),
                  vehicle.hasValidCoordinate,
                  selectedRouteIDSet.isEmpty || selectedRouteIDSet.contains(vehicle.routeID) else {
                continue
            }
            
            if vehicle.isStale(relativeTo: now, threshold: staleVehicleThreshold) {
                removedStaleCount += 1
                continue
            }
            
            if let existing = vehiclesByID[vehicle.id],
               existing.lastSeenAt >= vehicle.lastSeenAt {
                continue
            }
            
            vehiclesByID[vehicle.id] = vehicle
        }
        
        return (
            vehicles: vehiclesByID.values.sorted { $0.publicVehicleCode < $1.publicVehicleCode },
            removedStaleCount: removedStaleCount
        )
    }
}

struct LiveVehiclesResponseDTO: Decodable, Equatable {
    let vehicles: [LiveVehicleDTO]
    
    enum CodingKeys: String, CodingKey {
        case vehicles
    }
    
    init(vehicles: [LiveVehicleDTO]) {
        self.vehicles = vehicles
    }
    
    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            vehicles = try container.decode([LiveVehicleDTO].self, forKey: .vehicles)
            return
        }
        
        vehicles = try [LiveVehicleDTO](from: decoder)
    }
}

struct LiveVehicleDTO: Decodable, Equatable {
    let vehicleID: String
    let publicVehicleCode: String?
    let routeID: String
    let latitude: Double
    let longitude: Double
    let heading: Double?
    let speedMetresPerSecond: Double?
    let status: String?
    let locationTimestamp: Date?
    let serverReceivedAt: Date?
    let tripID: String?
    let freshness: String?
    let operationalStatus: DriverOperationalStatus?
    let passengerNote: String?
    let operationalStatusUpdatedAt: Date?
    
    private enum CodingKeys: String, CodingKey {
        case id
        case vehicleID = "vehicle_id"
        case vehicleCode = "vehicle_code"
        case publicVehicleCode = "public_vehicle_code"
        case displayName = "display_name"
        case routeID = "route_id"
        case latitude
        case longitude
        case heading
        case speedMetresPerSecond = "speed_mps"
        case speedMetresPerSecondLong = "speed_metres_per_second"
        case status
        case lastSeenAt = "last_seen_at"
        case locationTimestamp = "location_timestamp"
        case recordedAt = "recorded_at"
        case serverReceivedAt = "server_received_at"
        case tripID = "trip_id"
        case freshness
        case operationalStatus = "operational_status"
        case passengerNote = "passenger_note"
        case operationalStatusUpdatedAt = "operational_status_updated_at"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        vehicleID = try container.decodeFirstString(for: [.vehicleID, .id])
        publicVehicleCode = try container.decodeFirstStringIfPresent(for: [.publicVehicleCode, .vehicleCode, .displayName])
        routeID = try container.decode(String.self, forKey: .routeID)
        latitude = try container.decode(Double.self, forKey: .latitude)
        longitude = try container.decode(Double.self, forKey: .longitude)
        heading = try container.decodeIfPresent(Double.self, forKey: .heading)
        speedMetresPerSecond = try container.decodeFirstDoubleIfPresent(for: [.speedMetresPerSecond, .speedMetresPerSecondLong])
        status = try container.decodeIfPresent(String.self, forKey: .status)
        locationTimestamp = try container.decodeFirstDateIfPresent(for: [.locationTimestamp, .lastSeenAt, .recordedAt])
        serverReceivedAt = try container.decodeIfPresent(Date.self, forKey: .serverReceivedAt)
        tripID = try container.decodeIfPresent(String.self, forKey: .tripID)
        freshness = try container.decodeIfPresent(String.self, forKey: .freshness)
        operationalStatus = try container.decodeIfPresent(DriverOperationalStatus.self, forKey: .operationalStatus)
        passengerNote = try container.decodeIfPresent(String.self, forKey: .passengerNote)
        operationalStatusUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .operationalStatusUpdatedAt)
    }
    
    init(
        vehicleID: String,
        publicVehicleCode: String?,
        routeID: String,
        latitude: Double,
        longitude: Double,
        heading: Double?,
        speedMetresPerSecond: Double?,
        status: String?,
        locationTimestamp: Date?,
        serverReceivedAt: Date?,
        tripID: String?,
        freshness: String?,
        operationalStatus: DriverOperationalStatus? = nil,
        passengerNote: String? = nil,
        operationalStatusUpdatedAt: Date? = nil
    ) {
        self.vehicleID = vehicleID
        self.publicVehicleCode = publicVehicleCode
        self.routeID = routeID
        self.latitude = latitude
        self.longitude = longitude
        self.heading = heading
        self.speedMetresPerSecond = speedMetresPerSecond
        self.status = status
        self.locationTimestamp = locationTimestamp
        self.serverReceivedAt = serverReceivedAt
        self.tripID = tripID
        self.freshness = freshness
        self.operationalStatus = operationalStatus
        self.passengerNote = passengerNote
        self.operationalStatusUpdatedAt = operationalStatusUpdatedAt
    }
    
    func liveVehicle(now: Date) -> LiveVehicle? {
        let timestamp = locationTimestamp ?? serverReceivedAt ?? now
        let safeTimestamp = timestamp > now ? now : timestamp
        let displayCode = publicVehicleCode?.isEmpty == false ? publicVehicleCode! : vehicleID
        
        return LiveVehicle(
            id: vehicleID,
            vehicleID: vehicleID,
            publicVehicleCode: displayCode,
            routeID: routeID,
            latitude: latitude,
            longitude: longitude,
            heading: heading ?? 0,
            speedMetresPerSecond: max(0, speedMetresPerSecond ?? 0),
            status: freshness ?? status ?? "active",
            lastSeenAt: safeTimestamp,
            serverReceivedAt: serverReceivedAt,
            tripID: tripID,
            operationalStatus: operationalStatus ?? .inService,
            passengerNote: passengerNote,
            operationalStatusUpdatedAt: operationalStatusUpdatedAt
        )
    }
}

private extension KeyedDecodingContainer {
    func decodeFirstString(for keys: [Key]) throws -> String {
        for key in keys {
            if let value = try decodeIfPresent(String.self, forKey: key), !value.isEmpty {
                return value
            }
        }
        throw DecodingError.keyNotFound(
            keys.first!,
            DecodingError.Context(codingPath: codingPath, debugDescription: "Expected one of \(keys.map(\.stringValue).joined(separator: ", ")).")
        )
    }
    
    func decodeFirstStringIfPresent(for keys: [Key]) throws -> String? {
        for key in keys {
            if let value = try decodeIfPresent(String.self, forKey: key), !value.isEmpty {
                return value
            }
        }
        return nil
    }
    
    func decodeFirstDoubleIfPresent(for keys: [Key]) throws -> Double? {
        for key in keys {
            if let value = try decodeIfPresent(Double.self, forKey: key) {
                return value
            }
        }
        return nil
    }
    
    func decodeFirstDateIfPresent(for keys: [Key]) throws -> Date? {
        for key in keys {
            if let value = try decodeIfPresent(Date.self, forKey: key) {
                return value
            }
        }
        return nil
    }
}
