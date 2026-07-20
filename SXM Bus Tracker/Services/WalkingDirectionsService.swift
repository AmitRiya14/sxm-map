import CoreLocation
import Foundation
import MapKit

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

struct WalkingRouteProgress: Equatable {
    let projectedCoordinate: CLLocationCoordinate2D
    let segmentIndex: Int
    let progressDistanceMetres: CLLocationDistance
    let totalDistanceMetres: CLLocationDistance
    let remainingDistanceMetres: CLLocationDistance
    let distanceFromRouteMetres: CLLocationDistance
    let completedCoordinates: [CLLocationCoordinate2D]
    let remainingCoordinates: [CLLocationCoordinate2D]
    let currentStep: WalkingStep?
    let distanceToCurrentStepMetres: CLLocationDistance?
    let isNearPickup: Bool
    let updatedAt: Date

    static func == (lhs: WalkingRouteProgress, rhs: WalkingRouteProgress) -> Bool {
        lhs.segmentIndex == rhs.segmentIndex
            && lhs.progressDistanceMetres == rhs.progressDistanceMetres
            && lhs.totalDistanceMetres == rhs.totalDistanceMetres
            && lhs.remainingDistanceMetres == rhs.remainingDistanceMetres
            && lhs.distanceFromRouteMetres == rhs.distanceFromRouteMetres
            && lhs.currentStep == rhs.currentStep
            && lhs.distanceToCurrentStepMetres == rhs.distanceToCurrentStepMetres
            && lhs.isNearPickup == rhs.isNearPickup
            && lhs.projectedCoordinate.latitude == rhs.projectedCoordinate.latitude
            && lhs.projectedCoordinate.longitude == rhs.projectedCoordinate.longitude
            && lhs.completedCoordinates.map(\.latitude) == rhs.completedCoordinates.map(\.latitude)
            && lhs.completedCoordinates.map(\.longitude) == rhs.completedCoordinates.map(\.longitude)
            && lhs.remainingCoordinates.map(\.latitude) == rhs.remainingCoordinates.map(\.latitude)
            && lhs.remainingCoordinates.map(\.longitude) == rhs.remainingCoordinates.map(\.longitude)
    }
}

struct WalkingRouteProgressEngine {
    static func progress(
        for location: CLLocation,
        route: WalkingRoute,
        now: Date = Date()
    ) -> WalkingRouteProgress? {
        let validCoordinates = route.coordinates.filter(CLLocationCoordinate2DIsValid)
        guard validCoordinates.count >= 2,
              let projection = RouteDistanceCalculator.project(coordinate: location.coordinate, on: validCoordinates) else {
            return nil
        }
        let totalDistance = routeLength(validCoordinates)
        guard totalDistance > 0 else {
            return nil
        }
        let progressDistance = min(max(0, projection.progressAlongRouteMetres), totalDistance)
        let split = splitRoute(validCoordinates, at: projection.closestCoordinate, segmentIndex: projection.segmentIndex)
        let remaining = max(0, totalDistance - progressDistance)
        let stepInfo = currentStep(for: route.steps, progressDistance: progressDistance)
        return WalkingRouteProgress(
            projectedCoordinate: projection.closestCoordinate,
            segmentIndex: projection.segmentIndex,
            progressDistanceMetres: progressDistance,
            totalDistanceMetres: totalDistance,
            remainingDistanceMetres: remaining,
            distanceFromRouteMetres: projection.distanceFromRouteMetres,
            completedCoordinates: split.completed,
            remainingCoordinates: split.remaining,
            currentStep: stepInfo.step,
            distanceToCurrentStepMetres: stepInfo.distance,
            isNearPickup: remaining <= 25,
            updatedAt: now
        )
    }

    static func splitRoute(
        _ coordinates: [CLLocationCoordinate2D],
        at projectedCoordinate: CLLocationCoordinate2D,
        segmentIndex: Int
    ) -> (completed: [CLLocationCoordinate2D], remaining: [CLLocationCoordinate2D]) {
        let validCoordinates = coordinates.filter(CLLocationCoordinate2DIsValid)
        guard validCoordinates.count >= 2 else {
            return ([], [])
        }
        let clampedIndex = min(max(segmentIndex, 0), validCoordinates.count - 2)
        var completed = Array(validCoordinates.prefix(clampedIndex + 1))
        if completed.last.map({ !coordinatesEqual($0, projectedCoordinate) }) ?? true {
            completed.append(projectedCoordinate)
        }
        var remaining = [projectedCoordinate]
        remaining.append(contentsOf: validCoordinates.suffix(from: clampedIndex + 1))
        return (completed, remaining)
    }

    static func routeLength(_ coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
        guard coordinates.count >= 2 else { return 0 }
        var total: CLLocationDistance = 0
        for index in 1..<coordinates.count {
            total += CLLocation(latitude: coordinates[index - 1].latitude, longitude: coordinates[index - 1].longitude)
                .distance(from: CLLocation(latitude: coordinates[index].latitude, longitude: coordinates[index].longitude))
        }
        return total
    }

    private static func currentStep(for steps: [WalkingStep], progressDistance: CLLocationDistance) -> (step: WalkingStep?, distance: CLLocationDistance?) {
        let orderedSteps = steps.sorted { $0.order < $1.order }
        guard !orderedSteps.isEmpty else {
            return (nil, nil)
        }
        var accumulated: CLLocationDistance = 0
        for step in orderedSteps {
            let stepDistance = max(0, step.distanceMetres ?? 0)
            let end = accumulated + stepDistance
            if progressDistance <= end {
                return (step, max(0, end - progressDistance))
            }
            accumulated = end
        }
        return (orderedSteps.last, 0)
    }

    private static func coordinatesEqual(_ lhs: CLLocationCoordinate2D, _ rhs: CLLocationCoordinate2D) -> Bool {
        abs(lhs.latitude - rhs.latitude) < 0.000001 && abs(lhs.longitude - rhs.longitude) < 0.000001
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

struct MapKitWalkingDirectionsProvider: WalkingDirectionsProviding {
    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute {
        let fallback = WalkingDirectionsFactory.fallbackRoute(from: origin, to: pickupPoint)
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
            latitude: pickupPoint.latitude,
            longitude: pickupPoint.longitude
        )))
        request.transportType = .walking
        request.requestsAlternateRoutes = false

        do {
            guard let route = try await MKDirections(request: request).calculate().routes.first else { return fallback }
            var coordinates = Array(repeating: CLLocationCoordinate2D(), count: route.polyline.pointCount)
            route.polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: route.polyline.pointCount))
            let steps = route.steps.enumerated().compactMap { index, step -> WalkingStep? in
                let instruction = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !instruction.isEmpty else { return nil }
                return WalkingStep(
                    order: index,
                    maneuver: Self.maneuver(for: instruction, isLast: index == route.steps.count - 1),
                    instruction: instruction,
                    distanceMetres: step.distance
                )
            }
            guard coordinates.count > 1 else { return fallback }
            return WalkingRoute(
                distanceMetres: route.distance,
                estimatedDurationSeconds: route.expectedTravelTime,
                coordinates: coordinates,
                steps: steps,
                source: .realProvider,
                availability: .available,
                message: nil
            )
        } catch {
            AppLogger.debug("MapKit walking directions unavailable: \(error.localizedDescription)", category: .network)
            return fallback
        }
    }

    private static func maneuver(for instruction: String, isLast: Bool) -> WalkingManeuver {
        let value = instruction.lowercased()
        if isLast || value.contains("destination") || value.contains("arrive") { return .arrive }
        if value.contains("left") { return .turnLeft }
        if value.contains("right") { return .turnRight }
        if value.contains("start") || value.contains("head ") { return .start }
        return .continueStraight
    }
}

enum WalkingDirectionsFactory {
    static func provider(configuration: WalkingDirectionsConfiguration = .current) -> WalkingDirectionsProviding {
        guard configuration.baseURL != nil,
              configuration.provider.lowercased() != "fallback" else {
            return MapKitWalkingDirectionsProvider()
        }
        return MapKitWalkingDirectionsProvider()
    }

    static func provider(
        appConfiguration: AppConfiguration,
        authenticatedClient: AuthenticatedAPIClient?
    ) -> WalkingDirectionsProviding {
        // MapKit supplies road-following pedestrian geometry directly on the passenger's
        // device. The REST provider remains available for deployments that choose to
        // configure a third-party directions service later.
        return MapKitWalkingDirectionsProvider()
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

struct RESTWalkingDirectionsProvider: WalkingDirectionsProviding {
    let baseURL: URL
    let client: AuthenticatedAPIClient

    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute {
        let fallback = WalkingDirectionsFactory.fallbackRoute(from: origin, to: pickupPoint)
        guard let request = Self.request(baseURL: baseURL, origin: origin, pickupPoint: pickupPoint) else {
            return fallback
        }

        do {
            let response: WalkingDirectionsResponseDTO = try await client.send(request)
            guard response.availability == .available else {
                return fallbackRoute(from: fallback, message: response.message)
            }
            return response.walkingRoute(fallback: fallback)
        } catch APIError.requestCancelled {
            return fallback
        } catch let apiError as APIError {
            AppLogger.debug("Walking directions request failed: \(Self.safeMessage(for: apiError))", category: .network)
            return fallback
        } catch {
            AppLogger.debug("Walking directions request failed", category: .network)
            return fallback
        }
    }

    static func request(baseURL: URL, origin: CLLocationCoordinate2D, pickupPoint: PickupPoint) -> URLRequest? {
        var components = URLComponents(
            url: baseURL
                .appendingPathComponent("api")
                .appendingPathComponent("v1")
                .appendingPathComponent("walking-directions"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "origin_latitude", value: coordinateValue(origin.latitude)),
            URLQueryItem(name: "origin_longitude", value: coordinateValue(origin.longitude)),
            URLQueryItem(name: "destination_latitude", value: coordinateValue(pickupPoint.latitude)),
            URLQueryItem(name: "destination_longitude", value: coordinateValue(pickupPoint.longitude)),
            URLQueryItem(name: "pickup_point_id", value: pickupPoint.id)
        ]
        guard let url = components?.url else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func coordinateValue(_ value: Double) -> String {
        String(format: "%.7f", value)
    }

    private static func safeMessage(for error: APIError) -> String {
        switch error {
        case .httpStatusCode(let statusCode):
            switch statusCode {
            case 401, 403:
                return "authentication failed"
            case 404, 422:
                return "route unavailable"
            case 429:
                return "rate limited"
            case 502, 503, 504:
                return "provider unavailable"
            default:
                return "HTTP \(statusCode)"
            }
        case .decodingFailed:
            return "decoding failed"
        case .networkFailed:
            return "network failed"
        case .invalidURL:
            return "invalid URL"
        case .invalidResponse:
            return "invalid response"
        case .requestCancelled:
            return "cancelled"
        case .missingConfiguration:
            return "missing configuration"
        }
    }

    private func fallbackRoute(from fallback: WalkingRoute, message: String?) -> WalkingRoute {
        WalkingRoute(
            distanceMetres: fallback.distanceMetres,
            estimatedDurationSeconds: fallback.estimatedDurationSeconds,
            coordinates: fallback.coordinates,
            steps: fallback.steps,
            source: .straightLineFallback,
            availability: .approximateOnly,
            message: message ?? fallback.message
        )
    }
}

struct WalkingDirectionsResponseDTO: Decodable, Equatable {
    let distanceMetres: Double
    let durationSeconds: Double
    let coordinates: [WalkingCoordinateDTO]
    let steps: [WalkingStepDTO]
    let source: String
    let availability: WalkingDirectionsAvailability
    let message: String?

    enum CodingKeys: String, CodingKey {
        case distanceMetres = "distance_metres"
        case durationSeconds = "duration_seconds"
        case coordinates
        case steps
        case source
        case availability
        case message
    }

    func walkingRoute(fallback: WalkingRoute) -> WalkingRoute {
        let mappedCoordinates = coordinates
            .map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            .filter(CLLocationCoordinate2DIsValid)
        guard mappedCoordinates.count >= 2,
              distanceMetres.isFinite,
              distanceMetres > 0,
              durationSeconds.isFinite,
              durationSeconds > 0 else {
            return fallback
        }
        return WalkingRoute(
            distanceMetres: distanceMetres,
            estimatedDurationSeconds: durationSeconds,
            coordinates: mappedCoordinates,
            steps: steps.map(\.walkingStep).sorted { $0.order < $1.order },
            source: .realProvider,
            availability: availability,
            message: message ?? "Suggested walking route. Conditions may differ. Follow local signs and use caution."
        )
    }
}

struct WalkingCoordinateDTO: Decodable, Equatable {
    let latitude: Double
    let longitude: Double
}

struct WalkingStepDTO: Decodable, Equatable {
    let order: Int
    let maneuver: WalkingManeuver
    let instruction: String
    let distanceMetres: Double?
    let streetOrLandmarkName: String?

    enum CodingKeys: String, CodingKey {
        case order
        case maneuver
        case instruction
        case distanceMetres = "distance_metres"
        case streetOrLandmarkName = "street_or_landmark_name"
    }

    var walkingStep: WalkingStep {
        WalkingStep(
            order: order,
            maneuver: maneuver,
            instruction: instruction,
            distanceMetres: distanceMetres,
            streetOrLandmarkName: streetOrLandmarkName
        )
    }
}

extension WalkingManeuver {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = WalkingManeuver(rawValue: rawValue) ?? .fallback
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
