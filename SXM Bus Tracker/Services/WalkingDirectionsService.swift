import CoreLocation
import Foundation

enum WalkingManeuver: String, Codable, Equatable {
    case start
    case continueStraight
    case turnLeft
    case turnRight
    case arrive
    case fallback
}

enum WalkingDirectionsSource: String, Codable, Equatable {
    case realProvider
    case straightLineFallback
    case unavailable
}

enum WalkingDirectionsAvailability: String, Codable, Equatable {
    case available
    case approximateOnly
    case unavailable
}

struct WalkingStep: Identifiable, Codable, Equatable {
    let id: UUID
    let order: Int
    let maneuver: WalkingManeuver
    let instruction: String
    let distanceMetres: CLLocationDistance?
    let streetOrLandmarkName: String?
    
    init(
        id: UUID = UUID(),
        order: Int,
        maneuver: WalkingManeuver,
        instruction: String,
        distanceMetres: CLLocationDistance?,
        streetOrLandmarkName: String? = nil
    ) {
        self.id = id
        self.order = order
        self.maneuver = maneuver
        self.instruction = instruction
        self.distanceMetres = distanceMetres
        self.streetOrLandmarkName = streetOrLandmarkName
    }
}

struct WalkingRoute: Equatable {
    let distanceMetres: CLLocationDistance
    let estimatedDurationSeconds: TimeInterval
    let coordinates: [CLLocationCoordinate2D]
    let steps: [WalkingStep]
    let source: WalkingDirectionsSource
    let availability: WalkingDirectionsAvailability
    let message: String?
    
    var isTurnByTurn: Bool {
        source == .realProvider && availability == .available && !steps.isEmpty
    }
    
    static func == (lhs: WalkingRoute, rhs: WalkingRoute) -> Bool {
        lhs.distanceMetres == rhs.distanceMetres
            && lhs.estimatedDurationSeconds == rhs.estimatedDurationSeconds
            && lhs.steps == rhs.steps
            && lhs.source == rhs.source
            && lhs.availability == rhs.availability
            && lhs.message == rhs.message
            && lhs.coordinates.map(\.latitude) == rhs.coordinates.map(\.latitude)
            && lhs.coordinates.map(\.longitude) == rhs.coordinates.map(\.longitude)
    }
}

struct WalkingDirectionsState: Equatable {
    let route: WalkingRoute?
    let isLoading: Bool
    let errorMessage: String?
    
    static let idle = WalkingDirectionsState(route: nil, isLoading: false, errorMessage: nil)
}

protocol WalkingDirectionsProviding {
    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute
}

struct WalkingDirectionsConfiguration: Equatable {
    let provider: String
    let baseURL: URL?
    let apiKey: String?
    let requestTimeoutSeconds: TimeInterval
    let cacheDurationSeconds: TimeInterval
    
    static var current: WalkingDirectionsConfiguration {
        let environment = ProcessInfo.processInfo.environment
        return WalkingDirectionsConfiguration(
            provider: environment["WALKING_DIRECTIONS_PROVIDER"] ?? "fallback",
            baseURL: environment["WALKING_DIRECTIONS_BASE_URL"].flatMap(URL.init(string:)),
            apiKey: environment["WALKING_DIRECTIONS_API_KEY"],
            requestTimeoutSeconds: TimeInterval(environment["WALKING_DIRECTIONS_TIMEOUT_SECONDS"].flatMap(Double.init) ?? 8),
            cacheDurationSeconds: TimeInterval(environment["WALKING_DIRECTIONS_CACHE_SECONDS"].flatMap(Double.init) ?? 300)
        )
    }
}

struct FallbackWalkingDirectionsProvider: WalkingDirectionsProviding {
    private let walkingSpeedMetresPerSecond: CLLocationSpeed = 1.25
    
    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute {
        WalkingDirectionsFactory.fallbackRoute(from: origin, to: pickupPoint)
    }
}

enum WalkingDirectionsFactory {
    static func provider(configuration: WalkingDirectionsConfiguration = .current) -> WalkingDirectionsProviding {
        guard configuration.baseURL != nil,
              configuration.provider.lowercased() != "fallback" else {
            return FallbackWalkingDirectionsProvider()
        }
        return FallbackWalkingDirectionsProvider()
    }
    
    static func fallbackRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) -> WalkingRoute {
        let pickupCoordinate = CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
        let distance = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: pickupCoordinate.latitude, longitude: pickupCoordinate.longitude))
        let roundedDistance = max(0, distance.rounded())
        let duration = roundedDistance / 1.25
        let message = "Pickup is approximately \(VehicleETAService.formattedDistance(roundedDistance)) away in a straight line. Walking directions are currently unavailable."
        return WalkingRoute(
            distanceMetres: roundedDistance,
            estimatedDurationSeconds: duration,
            coordinates: [origin, pickupCoordinate].filter(CLLocationCoordinate2DIsValid),
            steps: [],
            source: .straightLineFallback,
            availability: .approximateOnly,
            message: message
        )
    }
}

enum JourneyInstructionStatus: String, Codable, Equatable {
    case upcoming
    case current
    case completed
}

struct JourneyInstruction: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let detail: String
    let status: JourneyInstructionStatus
    let distanceMetres: CLLocationDistance?
    let durationSeconds: TimeInterval?
    let landmark: String?
    
    init(
        id: UUID = UUID(),
        title: String,
        detail: String,
        status: JourneyInstructionStatus,
        distanceMetres: CLLocationDistance? = nil,
        durationSeconds: TimeInterval? = nil,
        landmark: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.distanceMetres = distanceMetres
        self.durationSeconds = durationSeconds
        self.landmark = landmark
    }
}

struct JourneyInstructionBuilder {
    static func instructions(
        for recommendation: RouteRecommendation,
        walkingRoute: WalkingRoute?,
        selectedVehicle: LiveVehicle?,
        journeyState: PassengerJourneyState?
    ) -> [JourneyInstruction] {
        guard let firstLeg = recommendation.legs.first else { return [] }
        let pickup = firstLeg.boardingPickupPoint
        let boardingDetail = selectedVehicle.map { "Look for \($0.publicVehicleCode) toward \(firstLeg.direction)." }
            ?? "Wait for an eligible bus toward \(firstLeg.direction)."
        let walkingDetail = walkingRoute?.message
            ?? "Walk to \(pickup.name). Use caution and follow local pedestrian and traffic rules."
        var result: [JourneyInstruction] = [
            JourneyInstruction(
                title: "Walk to pickup",
                detail: walkingDetail,
                status: status(for: .headingToPickup, current: journeyState),
                distanceMetres: walkingRoute?.distanceMetres,
                durationSeconds: walkingRoute?.estimatedDurationSeconds,
                landmark: pickup.boardingLandmark ?? pickup.landmark.nilIfEmpty
            ),
            JourneyInstruction(
                title: "Wait at pickup",
                detail: pickup.boardingInstructions ?? pickup.sideOfRoad.guidanceText,
                status: status(for: .waitingAtPickup, current: journeyState),
                landmark: pickup.boardingLandmark ?? pickup.landmark.nilIfEmpty
            ),
            JourneyInstruction(
                title: "Board identified vehicle",
                detail: boardingDetail,
                status: status(for: .busApproaching, current: journeyState)
            )
        ]
        if recommendation.legs.count > 1, let transfer = recommendation.transfer {
            result.append(JourneyInstruction(
                title: "Transfer",
                detail: "Get off at \(transfer.transferLocationName), then continue to the next pickup.",
                status: status(for: .transferRequired, current: journeyState),
                distanceMetres: recommendation.transferWalkingDistanceMetres,
                landmark: recommendation.transferDeparturePickupPoint?.boardingLandmark ?? recommendation.transferDeparturePickupPoint?.landmark.nilIfEmpty
            ))
        }
        result.append(JourneyInstruction(
            title: "Get off",
            detail: firstLeg.exitPickupPoint.map { "Get off at \($0.name)." } ?? "Get off near \(recommendation.destination.displayName).",
            status: status(for: .approachingDestination, current: journeyState),
            landmark: firstLeg.exitPickupPoint?.boardingLandmark ?? firstLeg.exitPickupPoint?.landmark.nilIfEmpty
        ))
        result.append(JourneyInstruction(
            title: "Walk to destination",
            detail: "Continue to \(recommendation.destination.displayName). Use caution and follow local pedestrian and traffic rules.",
            status: .upcoming,
            landmark: recommendation.destination.description
        ))
        return result
    }
    
    private static func status(for target: PassengerJourneyState, current: PassengerJourneyState?) -> JourneyInstructionStatus {
        guard let current else { return .upcoming }
        if current == target { return .current }
        return current.sortOrder > target.sortOrder ? .completed : .upcoming
    }
}

private extension PassengerJourneyState {
    var sortOrder: Int {
        switch self {
        case .headingToPickup: return 0
        case .waitingAtPickup: return 1
        case .busApproaching: return 2
        case .riding: return 3
        case .transferRequired: return 4
        case .approachingDestination: return 5
        case .completed: return 6
        case .cancelled: return 7
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
