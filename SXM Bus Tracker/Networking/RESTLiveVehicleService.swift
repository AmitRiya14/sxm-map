import Combine
import Foundation

@MainActor
final class RESTLiveVehicleService: ObservableObject, LiveVehicleProviding {
    @Published private(set) var vehicles: [LiveVehicle] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isLoading = false
    @Published private(set) var lastSuccessfulUpdate: Date?
    @Published private(set) var errorMessage: String?
    
    var vehiclesPublisher: AnyPublisher<[LiveVehicle], Never> {
        $vehicles.eraseToAnyPublisher()
    }
    
    var isRunningPublisher: AnyPublisher<Bool, Never> {
        $isRunning.eraseToAnyPublisher()
    }
    
    var isLoadingPublisher: AnyPublisher<Bool, Never> {
        $isLoading.eraseToAnyPublisher()
    }
    
    var lastSuccessfulUpdatePublisher: AnyPublisher<Date?, Never> {
        $lastSuccessfulUpdate.eraseToAnyPublisher()
    }
    
    var errorMessagePublisher: AnyPublisher<String?, Never> {
        $errorMessage.eraseToAnyPublisher()
    }
    
    private let baseURL: URL
    private let apiClient: APIClient
    private let pollIntervalNanoseconds: UInt64
    private var pollingTask: Task<Void, Never>?
    private var isRequestInFlight = false
    private var selectedRouteIDs: [String] = []
    private var lastPublishedErrorMessage: String?
    
    init(baseURL: URL, pollingInterval: TimeInterval, apiClient: APIClient = APIClient()) {
        self.baseURL = baseURL
        self.pollIntervalNanoseconds = UInt64(max(1, pollingInterval) * 1_000_000_000)
        self.apiClient = apiClient
    }
    
    deinit {
        pollingTask?.cancel()
    }
    
    func startUpdates(for routeID: String?) {
        startUpdates(for: routeID.map { [$0] } ?? [])
    }
    
    func startUpdates(for routeIDs: [String]) {
        pollingTask?.cancel()
        isRequestInFlight = false
        selectedRouteIDs = routeIDs.filter { !$0.isEmpty }
        isRunning = true
        isLoading = vehicles.isEmpty
        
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
    
    private func pollUntilCancelled() async {
        while !Task.isCancelled {
            await fetchVehiclesIfPossible()
            
            do {
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            } catch {
                break
            }
        }
    }
    
    private func fetchVehiclesIfPossible() async {
        guard !isRequestInFlight else {
            return
        }
        
        guard !selectedRouteIDs.isEmpty else {
            isLoading = false
            clearError()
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
            var fetchedVehicles: [LiveVehicle] = []
            for routeID in selectedRouteIDs {
                let response: VehiclesResponse = try await apiClient.get(requestURL(for: routeID))
                fetchedVehicles.append(contentsOf: response.vehicles.map { $0.liveVehicle })
            }
            vehicles = fetchedVehicles
            lastSuccessfulUpdate = Date()
            clearError()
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
    
    private func requestURL(for selectedRouteID: String) -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("routes")
            .appendingPathComponent(selectedRouteID)
            .appendingPathComponent("vehicles")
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
}

private struct VehiclesResponse: Decodable {
    let routeID: String
    let vehicles: [VehicleResponse]
    
    enum CodingKeys: String, CodingKey {
        case routeID = "route_id"
        case vehicles
    }
}

private struct VehicleResponse: Decodable {
    let vehicleID: String
    let publicVehicleCode: String
    let routeID: String
    let latitude: Double
    let longitude: Double
    let heading: Double
    let speedMetresPerSecond: Double
    let status: String
    let lastSeenAt: Date
    
    enum CodingKeys: String, CodingKey {
        case vehicleID = "vehicle_id"
        case publicVehicleCode = "public_vehicle_code"
        case routeID = "route_id"
        case latitude
        case longitude
        case heading
        case speedMetresPerSecond = "speed_mps"
        case status
        case lastSeenAt = "last_seen_at"
    }
    
    var liveVehicle: LiveVehicle {
        LiveVehicle(
            id: vehicleID,
            vehicleID: vehicleID,
            publicVehicleCode: publicVehicleCode,
            routeID: routeID,
            latitude: latitude,
            longitude: longitude,
            heading: heading,
            speedMetresPerSecond: speedMetresPerSecond,
            status: status,
            lastSeenAt: lastSeenAt
        )
    }
}
