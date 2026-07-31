import CoreLocation
import Foundation

struct RouteRecommendation: Identifiable, Equatable {
    let id: String
    let type: RouteRecommendationType
    let destination: Destination
    let legs: [RouteRecommendationLeg]
    let transfer: RouteTransfer?
    let transferArrivalPickupPoint: PickupPoint?
    let transferDeparturePickupPoint: PickupPoint?
    let walkingDistanceMetres: CLLocationDistance?
    let transferWalkingDistanceMetres: CLLocationDistance?
    let totalApproximateWalkingDistanceMetres: CLLocationDistance?
    let status: RouteRecommendationStatus
    let explanation: String?
    let summary: String
    
    var route: BusRoute {
        legs[0].route
    }
    
    var recommendedBoardingPickupPoint: PickupPoint {
        legs[0].boardingPickupPoint
    }
    
    var transferPickupPoint: PickupPoint? {
        transferArrivalPickupPoint
    }
    
    var secondRoute: BusRoute? {
        legs.dropFirst().first?.route
    }
    
    var routeDirection: String {
        legs[0].direction
    }
    
    var approachingVehicles: [LiveVehicle] {
        legs[0].approachingVehicles
    }
    
    var nearestVehicleETA: VehicleETAResult? {
        legs[0].nearestVehicleETA
    }
    
    var nearestVehicle: LiveVehicle? {
        nearestVehicleETA?.vehicle ?? approachingVehicles.first
    }
    
    static func == (lhs: RouteRecommendation, rhs: RouteRecommendation) -> Bool {
        lhs.id == rhs.id
            && lhs.status == rhs.status
            && lhs.walkingDistanceMetres == rhs.walkingDistanceMetres
    }
}

enum RouteRecommendationType: Equatable {
    case direct
    case oneTransfer(RouteTransfer)
}

struct RouteRecommendationLeg: Identifiable, Equatable {
    let id: String
    let legIndex: Int
    let route: BusRoute
    let originDestinationID: String?
    let destinationDestinationID: String
    let boardingPickupPoint: PickupPoint
    let exitPickupPoint: PickupPoint?
    let direction: String
    let routeGeometryID: String
    let approachingVehicles: [LiveVehicle]
    let nearestVehicleETA: VehicleETAResult?
    let walkingDistanceMetres: CLLocationDistance?
    let status: RouteRecommendationStatus
    
    var routeID: String {
        route.routeID
    }
    
    var routeGroupID: String {
        route.routeGroupID
    }
    
    static func == (lhs: RouteRecommendationLeg, rhs: RouteRecommendationLeg) -> Bool {
        lhs.id == rhs.id
            && lhs.legIndex == rhs.legIndex
            && lhs.routeID == rhs.routeID
            && lhs.boardingPickupPoint.id == rhs.boardingPickupPoint.id
            && lhs.exitPickupPoint?.id == rhs.exitPickupPoint?.id
            && lhs.walkingDistanceMetres == rhs.walkingDistanceMetres
            && lhs.status == rhs.status
    }
}

enum RouteRecommendationStatus: Equatable {
    case ready
    case locationUnavailable
    case liveVehiclesUnavailable
    case staleVehicleData
    case etaUnavailable
}

struct RouteRecommendationResponse: Equatable {
    let recommendations: [RouteRecommendation]
    let emptyStateMessage: String?
}

struct TransitRouteOptionSummary: Equatable {
    let totalDurationSeconds: TimeInterval
    let accessWalkingDurationSeconds: TimeInterval
    let transferWalkingDurationSeconds: TimeInterval
    let egressWalkingDurationSeconds: TimeInterval
    let waitingDurationSeconds: TimeInterval?
    let ridingDurationSeconds: TimeInterval
    let totalWalkingDistanceMetres: CLLocationDistance
    let departureDate: Date
    let arrivalDate: Date
    let isApproximate: Bool
}
