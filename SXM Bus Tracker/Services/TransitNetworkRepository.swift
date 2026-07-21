import Combine
import Foundation

struct TransitNetworkCache {
    private let fileManager: FileManager
    let fileURL: URL

    init(fileManager: FileManager = .default, fileURL: URL? = nil) {
        self.fileManager = fileManager
        let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        self.fileURL = fileURL ?? directory.appendingPathComponent("SXMLiveBus", isDirectory: true).appendingPathComponent("transit-network-v1.json")
    }

    func load() throws -> NetworkBootstrapDTO? {
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NetworkBootstrapDTO.self, from: Data(contentsOf: fileURL))
    }

    func save(_ dto: NetworkBootstrapDTO) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(dto).write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    func clear() throws {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }
}

actor TransitNetworkRepository {
    private let remote: RESTTransitNetworkService
    private let bundled: BundledTransitNetworkService
    private let cache: TransitNetworkCache
    private let mapper = TransitNetworkDTOMapper()

    init(remote: RESTTransitNetworkService, bundled: BundledTransitNetworkService = BundledTransitNetworkService(), cache: TransitNetworkCache = TransitNetworkCache()) {
        self.remote = remote; self.bundled = bundled; self.cache = cache
    }

    func load() async -> TransitNetworkResult {
        do {
            let dto = try await remote.fetchDTO(); let network = try mapper.map(dto); try cache.save(dto)
            return TransitNetworkResult(network: network, source: .remote, statusMessage: TransitNetworkSource.remote.displayName)
        } catch {
            if let dto = try? cache.load(), let network = try? mapper.map(dto) {
                return TransitNetworkResult(network: network, source: .cached, statusMessage: TransitNetworkSource.cached.displayName)
            }
            do {
                let network = try await bundled.fetchNetwork()
                return TransitNetworkResult(network: network, source: .bundled, statusMessage: TransitNetworkSource.bundled.displayName)
            } catch {
                return TransitNetworkResult(network: TransitNetwork(schemaVersion: 1, dataVersion: "unavailable", generatedAt: Date(), lastUpdatedAt: Date(), isDemoOnly: false, destinations: [], routeGroups: [], routes: [], routeGeometries: [:], pickupPoints: [], transfers: []), source: .bundled, statusMessage: "Route data unavailable")
            }
        }
    }

    func clearCache() throws { try cache.clear() }
}

@MainActor
final class TransitNetworkStore: ObservableObject {
    @Published private(set) var result: TransitNetworkResult?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    private let repository: TransitNetworkRepository
    private var loadTask: Task<Void, Never>?

    init(repository: TransitNetworkRepository) { self.repository = repository }

    func loadIfNeeded() async {
        guard result == nil else { return }
        await refresh()
    }

    func refresh() async {
        if let loadTask { await loadTask.value; return }
        isLoading = true
        let task = Task { [weak self] in
            guard let self else { return }
            let loaded = await repository.load()
            result = loaded
            errorMessage = loaded.statusMessage == "Route data unavailable" ? loaded.statusMessage : nil
            isLoading = false
            loadTask = nil
        }
        loadTask = task
        await task.value
    }
}
