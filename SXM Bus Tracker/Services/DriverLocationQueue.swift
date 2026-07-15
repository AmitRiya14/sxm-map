import Combine
import Foundation

struct QueuedDriverLocationEvent: Codable, Equatable, Identifiable {
    let tripID: String
    let event: DriverLocationEventDTO
    let enqueuedAt: Date
    
    var id: String { event.clientEventID }
}

struct DriverLocationQueueSnapshot: Equatable {
    let pendingCount: Int
    let lastSuccessfulUpload: Date?
    let lastUploadError: String?
}

final class DriverLocationQueue {
    private let fileManager: FileManager
    private let fileURL: URL
    private let maxEventCount: Int
    private let maxAge: TimeInterval
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var lastSuccessfulUpload: Date?
    private var lastUploadError: String?
    
    init(fileManager: FileManager = .default, fileURL: URL? = nil, maxEventCount: Int = 250, maxAge: TimeInterval = 60 * 60 * 6) {
        self.fileManager = fileManager
        let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        self.fileURL = fileURL ?? directory.appendingPathComponent("SXMLiveBus", isDirectory: true).appendingPathComponent("driver-location-queue-v1.json")
        self.maxEventCount = maxEventCount
        self.maxAge = maxAge
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }
    
    func enqueue(_ event: DriverLocationEventDTO, tripID: String) throws {
        var items = try loadItems()
        guard !items.contains(where: { $0.event.clientEventID == event.clientEventID }) else { return }
        items.append(QueuedDriverLocationEvent(tripID: tripID, event: event, enqueuedAt: Date()))
        items = pruned(items)
        if items.count > maxEventCount {
            items = Array(items.suffix(maxEventCount))
        }
        try saveItems(items)
        AppLogger.debug("Location queued: pending=\(items.count)", category: .location)
    }
    
    func batch(for tripID: String, limit: Int = 20) throws -> [QueuedDriverLocationEvent] {
        try loadItems()
            .filter { $0.tripID == tripID }
            .sorted { $0.enqueuedAt < $1.enqueuedAt }
            .prefix(limit)
            .map { $0 }
    }
    
    func remove(eventIDs: Set<String>) throws {
        let items = try loadItems().filter { !eventIDs.contains($0.event.clientEventID) }
        try saveItems(items)
    }
    
    func clear(tripID: String? = nil) throws {
        if let tripID {
            try saveItems(try loadItems().filter { $0.tripID != tripID })
        } else if fileManager.fileExists(atPath: fileURL.path) {
            try fileManager.removeItem(at: fileURL)
        }
    }
    
    func markUploadSuccess() {
        lastSuccessfulUpload = Date()
        lastUploadError = nil
    }
    
    func markUploadFailure(_ message: String) {
        lastUploadError = message
    }
    
    func snapshot() throws -> DriverLocationQueueSnapshot {
        DriverLocationQueueSnapshot(
            pendingCount: try loadItems().count,
            lastSuccessfulUpload: lastSuccessfulUpload,
            lastUploadError: lastUploadError
        )
    }
    
    private func loadItems() throws -> [QueuedDriverLocationEvent] {
        guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
        do {
            return pruned(try decoder.decode([QueuedDriverLocationEvent].self, from: Data(contentsOf: fileURL)))
        } catch {
            try? fileManager.removeItem(at: fileURL)
            return []
        }
    }
    
    private func saveItems(_ items: [QueuedDriverLocationEvent]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(items).write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
    
    private func pruned(_ items: [QueuedDriverLocationEvent]) -> [QueuedDriverLocationEvent] {
        let cutoff = Date().addingTimeInterval(-maxAge)
        return items.filter { $0.enqueuedAt >= cutoff }
    }
}

@MainActor
final class DriverLocationUploadCoordinator: ObservableObject {
    enum ConnectionState: Equatable {
        case idle
        case uploading
        case reconnecting
        case stopped
        
        var displayName: String {
            switch self {
            case .idle: return "Idle"
            case .uploading: return "Uploading"
            case .reconnecting: return "Reconnecting"
            case .stopped: return "Stopped"
            }
        }
    }
    
    @Published private(set) var connectionState: ConnectionState = .stopped
    @Published private(set) var pendingEventCount = 0
    @Published private(set) var lastSuccessfulUpload: Date?
    @Published private(set) var lastUploadError: String?
    @Published private(set) var currentUploadBackoff: TimeInterval = 0
    
    private let queue: DriverLocationQueue
    private let service: any DriverTripProviding
    private let configuration: DriverTrackingConfiguration
    private let onTripBecameInactive: (() -> Void)?
    private var uploadTask: Task<Void, Never>?
    private var activeTripID: String?
    private var isDraining = false
    private var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    
    init(
        queue: DriverLocationQueue,
        service: any DriverTripProviding,
        configuration: DriverTrackingConfiguration = .pilot,
        onTripBecameInactive: (() -> Void)? = nil
    ) {
        self.queue = queue
        self.service = service
        self.configuration = configuration
        self.onTripBecameInactive = onTripBecameInactive
        refreshSnapshot()
    }
    
    func start(tripID: String) {
        guard uploadTask == nil else { return }
        activeTripID = tripID
        connectionState = .idle
        uploadTask = Task { [weak self] in
            await self?.uploadLoop(tripID: tripID)
        }
    }
    
    func stop() {
        uploadTask?.cancel()
        uploadTask = nil
        activeTripID = nil
        isDraining = false
        currentUploadBackoff = 0
        connectionState = .stopped
    }
    
    func kick() {
        refreshSnapshot()
        guard let activeTripID, uploadTask == nil else { return }
        start(tripID: activeTripID)
    }
    
    func updateLowPowerMode(_ isEnabled: Bool) {
        isLowPowerModeEnabled = isEnabled
    }
    
    @discardableResult
    func uploadPendingOnce(tripID: String, limit: Int = 20) async -> Bool {
        do {
            return try await uploadPendingBatch(tripID: tripID, limit: limit)
        } catch is CancellationError {
            connectionState = .stopped
            return false
        } catch DriverTripServiceError.inactiveOrExpiredTrip {
            stop()
            onTripBecameInactive?()
            return false
        } catch {
            queue.markUploadFailure(error.localizedDescription)
            refreshSnapshot()
            connectionState = .reconnecting
            return false
        }
    }
    
    private func uploadLoop(tripID: String) async {
        var retryDelay: TimeInterval = 1
        while !Task.isCancelled {
            do {
                guard try queue.batch(for: tripID, limit: configuration.maximumUploadBatchSize).isEmpty == false else {
                    refreshSnapshot()
                    connectionState = .idle
                    currentUploadBackoff = 0
                    try await Task.sleep(for: .seconds(uploadInterval))
                    retryDelay = 1
                    continue
                }
                try await uploadPendingBatch(tripID: tripID, limit: configuration.maximumUploadBatchSize)
                retryDelay = 1
                currentUploadBackoff = 0
            } catch is CancellationError {
                break
            } catch DriverTripServiceError.inactiveOrExpiredTrip {
                stop()
                onTripBecameInactive?()
                break
            } catch {
                queue.markUploadFailure(error.localizedDescription)
                refreshSnapshot()
                connectionState = .reconnecting
                currentUploadBackoff = retryDelay
                try? await Task.sleep(for: .seconds(retryDelay))
                retryDelay = min(retryDelay * 2, 30)
            }
        }
        connectionState = .stopped
    }
    
    @discardableResult
    private func uploadPendingBatch(tripID: String, limit: Int = 20) async throws -> Bool {
        guard !isDraining else {
            return false
        }
        isDraining = true
        defer {
            isDraining = false
        }
        
        let queued = try queue.batch(for: tripID, limit: limit)
        refreshSnapshot()
        guard !queued.isEmpty else {
            connectionState = .idle
            return false
        }
        connectionState = .uploading
        AppLogger.debug("Upload attempted: events=\(queued.count)", category: .location)
        let response = try await service.uploadLocations(tripID: tripID, events: queued.map(\.event))
        try queue.remove(eventIDs: Set(response.acceptedEventIDs + response.duplicateEventIDs))
        queue.markUploadSuccess()
        refreshSnapshot()
        currentUploadBackoff = 0
        AppLogger.debug("Accepted event count: \(response.acceptedEventIDs.count)", category: .location)
        AppLogger.debug("Duplicate event count: \(response.duplicateEventIDs.count)", category: .location)
        AppLogger.debug("Queue remaining count: \(pendingEventCount)", category: .location)
        connectionState = .idle
        return true
    }
    
    private func refreshSnapshot() {
        let snapshot = (try? queue.snapshot()) ?? DriverLocationQueueSnapshot(pendingCount: 0, lastSuccessfulUpload: nil, lastUploadError: nil)
        pendingEventCount = snapshot.pendingCount
        lastSuccessfulUpload = snapshot.lastSuccessfulUpload
        lastUploadError = snapshot.lastUploadError
    }
    
    private var uploadInterval: TimeInterval {
        isLowPowerModeEnabled ? configuration.lowPowerUploadInterval : configuration.normalUploadInterval
    }
}
