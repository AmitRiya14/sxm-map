import Combine
import Foundation

@MainActor
protocol LiveVehicleProviding: AnyObject {
    var vehicles: [LiveVehicle] { get }
    var isRunning: Bool { get }
    var isLoading: Bool { get }
    var lastSuccessfulUpdate: Date? { get }
    var errorMessage: String? { get }
    var vehiclesPublisher: AnyPublisher<[LiveVehicle], Never> { get }
    var isRunningPublisher: AnyPublisher<Bool, Never> { get }
    var isLoadingPublisher: AnyPublisher<Bool, Never> { get }
    var lastSuccessfulUpdatePublisher: AnyPublisher<Date?, Never> { get }
    var errorMessagePublisher: AnyPublisher<String?, Never> { get }
    
    func startUpdates(for routeID: String?)
    func startUpdates(for routeIDs: [String])
    func stopUpdates()
}

@MainActor
final class LiveVehicleServiceStore: ObservableObject {
    @Published private(set) var vehicles: [LiveVehicle] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isLoading = false
    @Published private(set) var lastSuccessfulUpdate: Date?
    @Published private(set) var errorMessage: String?
    
    private let provider: LiveVehicleProviding
    let usesMockVehicleService: Bool
    private var cancellables: Set<AnyCancellable> = []
    private var lastLoggedForwardedRunningState: Bool?
    
    init(configuration: AppConfiguration) {
        usesMockVehicleService = configuration.shouldUseMockVehicleService
        if configuration.shouldUseMockVehicleService {
            provider = MockLiveVehicleService()
        } else {
            provider = RESTLiveVehicleService(
                baseURL: configuration.apiBaseURL,
                pollingInterval: configuration.liveVehiclePollingInterval,
                staleVehicleThreshold: configuration.staleVehicleThreshold
            )
        }
        
        vehicles = provider.vehicles
        isRunning = provider.isRunning
        isLoading = provider.isLoading
        lastSuccessfulUpdate = provider.lastSuccessfulUpdate
        errorMessage = provider.errorMessage
        
        provider.vehiclesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] vehicles in
                self?.vehicles = vehicles
            }
            .store(in: &cancellables)
        
        provider.isRunningPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRunning in
                self?.isRunning = isRunning
                self?.logForwardedRunningStateIfNeeded(isRunning)
            }
            .store(in: &cancellables)
        
        provider.isLoadingPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isLoading in
                self?.isLoading = isLoading
            }
            .store(in: &cancellables)
        
        provider.lastSuccessfulUpdatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] date in
                self?.lastSuccessfulUpdate = date
            }
            .store(in: &cancellables)
        
        provider.errorMessagePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                self?.errorMessage = message
            }
            .store(in: &cancellables)
    }
    
    func startUpdates(for routeID: String?) {
        provider.startUpdates(for: routeID)
    }
    
    func startUpdates(for routeIDs: [String]) {
        provider.startUpdates(for: routeIDs)
    }
    
    func stopUpdates() {
        provider.stopUpdates()
    }
    
    private func logForwardedRunningStateIfNeeded(_ isRunning: Bool) {
        guard lastLoggedForwardedRunningState != isRunning else {
            return
        }
        
        lastLoggedForwardedRunningState = isRunning
        AppLogger.debug("Store forwarded isRunning: \(isRunning)", category: .vehicle)
    }
}
