import CoreLocation
import Foundation

struct RouteRecommendationService {
    private let routeGeometries: [String: RouteGeometry]
    private let transferCatalog: TransferCatalog
    private let maximumDirectBoardingWalkingDistance: CLLocationDistance = 1_600
    private let maximumTransferFirstBoardingWalkingDistance: CLLocationDistance = 1_600
    private let maximumDestinationDistanceFromRoute: CLLocationDistance = 700
    
    init(
        routeGeometries: [String: RouteGeometry] = RouteGeometry.loadBundledGeometries(),
        transferCatalog: TransferCatalog = TransferCatalog()
    ) {
        self.routeGeometries = routeGeometries
        self.transferCatalog = transferCatalog
    }
    
    func recommendations(
        for destination: Destination,
        passengerLocation: CLLocation?,
        availableRoutes: [BusRoute],
        pickupPoints: [PickupPoint],
        liveVehicles: [LiveVehicle]
    ) -> RouteRecommendationResponse {
        guard destination.isAvailable else {
            return RouteRecommendationResponse(
                recommendations: [],
                emptyStateMessage: destination.unavailableReason ?? "No route is currently available for this destination."
            )
        }
        
        let directRecommendations = directRecommendations(
            for: destination,
            passengerLocation: passengerLocation,
            availableRoutes: availableRoutes,
            pickupPoints: pickupPoints,
            liveVehicles: liveVehicles
        )
        
        if !directRecommendations.isEmpty {
            return RouteRecommendationResponse(recommendations: directRecommendations.sorted(by: sortRecommendations), emptyStateMessage: nil)
        }
        
        let transferRecommendations = transferRecommendations(
            for: destination,
            passengerLocation: passengerLocation,
            availableRoutes: availableRoutes,
            pickupPoints: pickupPoints,
            liveVehicles: liveVehicles
        )
        
        guard !transferRecommendations.isEmpty else {
            return RouteRecommendationResponse(
                recommendations: [],
                emptyStateMessage: "No supported route is available in the required travel direction."
            )
        }
        
        return RouteRecommendationResponse(recommendations: transferRecommendations.sorted(by: sortRecommendations), emptyStateMessage: nil)
    }
    
    private func directRecommendations(
        for destination: Destination,
        passengerLocation: CLLocation?,
        availableRoutes: [BusRoute],
        pickupPoints: [PickupPoint],
        liveVehicles: [LiveVehicle]
    ) -> [RouteRecommendation] {
        availableRoutes.compactMap { route -> RouteRecommendation? in
            let isCoordinateDestination = destination.id.hasPrefix("external:")
            guard route.isActive,
                  destination.supportedRouteGroupIDs.contains(route.routeGroupID),
                  (isCoordinateDestination || route.destinationIDs.contains(destination.id)),
                  (!isCoordinateDestination || routeServesCoordinate(destination.coordinate, route: route)),
                  let boardingPickup = bestBoardingPickup(
                    on: route,
                    before: destination.coordinate,
                    passengerLocation: passengerLocation,
                    pickupPoints: pickupPoints,
                    maximumWalkingDistance: passengerLocation == nil ? nil : maximumDirectBoardingWalkingDistance
                  ) else {
                return nil
            }
            
            let routeVehicles = activeVehicles(on: route.routeID, liveVehicles: liveVehicles)
            let etaResult = VehicleETAService.soonestApproachingVehicle(
                from: routeVehicles,
                to: boardingPickup,
                selectedRouteID: route.routeID
            )
            let walkingDistance = distance(from: passengerLocation, to: boardingPickup)
            let status = recommendationStatus(
                passengerLocation: passengerLocation,
                routeVehicles: routeVehicles,
                etaResult: etaResult
            )
            let leg = RouteRecommendationLeg(
                id: "\(route.routeID)-leg-1",
                legIndex: 1,
                route: route,
                originDestinationID: route.originDestinationID,
                destinationDestinationID: destination.id,
                boardingPickupPoint: boardingPickup,
                exitPickupPoint: exitPoint(for: destination, on: route, after: boardingPickup),
                direction: route.directionDisplayName,
                routeGeometryID: route.routeID,
                approachingVehicles: routeVehicles,
                nearestVehicleETA: etaResult,
                walkingDistanceMetres: walkingDistance,
                status: status
            )
            
            return RouteRecommendation(
                id: "direct-\(destination.id)-\(route.routeID)-\(boardingPickup.id)",
                type: .direct,
                destination: destination,
                legs: [leg],
                transfer: nil,
                transferArrivalPickupPoint: nil,
                transferDeparturePickupPoint: nil,
                walkingDistanceMetres: walkingDistance,
                transferWalkingDistanceMetres: nil,
                totalApproximateWalkingDistanceMetres: walkingDistance,
                status: status,
                explanation: passengerLocation == nil ? "Location is required to choose the closest boarding point." : explanation(for: status),
                summary: "Direct to \(destination.name)"
            )
        }
    }
    
    private func transferRecommendations(
        for destination: Destination,
        passengerLocation: CLLocation?,
        availableRoutes: [BusRoute],
        pickupPoints: [PickupPoint],
        liveVehicles: [LiveVehicle]
    ) -> [RouteRecommendation] {
        let routesByID = Dictionary(uniqueKeysWithValues: availableRoutes.map { ($0.routeID, $0) })
        let pickupsByID = Dictionary(uniqueKeysWithValues: pickupPoints.map { ($0.id, $0) })
        
        return transferCatalog.activeTransfers.compactMap { transfer -> RouteRecommendation? in
            let isCoordinateDestination = destination.id.hasPrefix("external:")
            guard let firstRoute = routesByID[transfer.fromRouteID],
                  let secondRoute = routesByID[transfer.toRouteID],
                  firstRoute.isActive,
                  secondRoute.isActive,
                  firstRoute.routeID != secondRoute.routeID,
                  firstRoute.routeGroupID != secondRoute.routeGroupID,
                  destination.supportedRouteGroupIDs.contains(secondRoute.routeGroupID),
                  (isCoordinateDestination || secondRoute.destinationIDs.contains(destination.id)),
                  (!isCoordinateDestination || routeServesCoordinate(destination.coordinate, route: secondRoute)),
                  let transferArrivalPickup = pickupsByID[transfer.arrivalPickupPointID],
                  let transferDeparturePickup = pickupsByID[transfer.departurePickupPointID],
                  transferArrivalPickup.routeIDs.contains(firstRoute.routeID),
                  transferDeparturePickup.routeIDs.contains(secondRoute.routeID),
                  let firstBoardingPickup = bestBoardingPickup(
                    on: firstRoute,
                    before: coordinate(for: transferArrivalPickup),
                    passengerLocation: passengerLocation,
                    pickupPoints: pickupPoints,
                    maximumWalkingDistance: passengerLocation == nil ? nil : maximumTransferFirstBoardingWalkingDistance
                  ),
                  routePoint(transferArrivalPickup, occursAfter: firstBoardingPickup, on: firstRoute),
                  routePoint(transferDeparturePickup, occursBefore: destination.coordinate, on: secondRoute) else {
                return nil
            }
            
            let firstRouteVehicles = activeVehicles(on: firstRoute.routeID, liveVehicles: liveVehicles)
            let secondRouteVehicles = activeVehicles(on: secondRoute.routeID, liveVehicles: liveVehicles)
            let firstETA = VehicleETAService.soonestApproachingVehicle(
                from: firstRouteVehicles,
                to: firstBoardingPickup,
                selectedRouteID: firstRoute.routeID
            )
            let secondETA = VehicleETAService.soonestApproachingVehicle(
                from: secondRouteVehicles,
                to: transferDeparturePickup,
                selectedRouteID: secondRoute.routeID
            )
            let firstWalkingDistance = distance(from: passengerLocation, to: firstBoardingPickup)
            let transferWalkingDistance = transfer.minimumTransferWalkingDistanceMetres
            let firstStatus = recommendationStatus(
                passengerLocation: passengerLocation,
                routeVehicles: firstRouteVehicles,
                etaResult: firstETA
            )
            let secondStatus = recommendationStatus(
                passengerLocation: CLLocation(latitude: transferDeparturePickup.latitude, longitude: transferDeparturePickup.longitude),
                routeVehicles: secondRouteVehicles,
                etaResult: secondETA
            )
            let firstLeg = RouteRecommendationLeg(
                id: "\(firstRoute.routeID)-leg-1",
                legIndex: 1,
                route: firstRoute,
                originDestinationID: firstRoute.originDestinationID,
                destinationDestinationID: transfer.transferLocationDestinationID ?? transferArrivalPickup.id,
                boardingPickupPoint: firstBoardingPickup,
                exitPickupPoint: transferArrivalPickup,
                direction: firstRoute.directionDisplayName,
                routeGeometryID: firstRoute.routeID,
                approachingVehicles: firstRouteVehicles,
                nearestVehicleETA: firstETA,
                walkingDistanceMetres: firstWalkingDistance,
                status: firstStatus
            )
            let secondLeg = RouteRecommendationLeg(
                id: "\(secondRoute.routeID)-leg-2",
                legIndex: 2,
                route: secondRoute,
                originDestinationID: secondRoute.originDestinationID,
                destinationDestinationID: destination.id,
                boardingPickupPoint: transferDeparturePickup,
                exitPickupPoint: exitPoint(for: destination, on: secondRoute, after: transferDeparturePickup),
                direction: secondRoute.directionDisplayName,
                routeGeometryID: secondRoute.routeID,
                approachingVehicles: secondRouteVehicles,
                nearestVehicleETA: secondETA,
                walkingDistanceMetres: transferWalkingDistance,
                status: secondStatus
            )
            let totalWalking = (firstWalkingDistance ?? 0) + (transferWalkingDistance ?? 0)
            
            return RouteRecommendation(
                id: "transfer-\(destination.id)-\(transfer.id)-\(firstBoardingPickup.id)",
                type: .oneTransfer(transfer),
                destination: destination,
                legs: [firstLeg, secondLeg],
                transfer: transfer,
                transferArrivalPickupPoint: transferArrivalPickup,
                transferDeparturePickupPoint: transferDeparturePickup,
                walkingDistanceMetres: firstWalkingDistance,
                transferWalkingDistanceMetres: transferWalkingDistance,
                totalApproximateWalkingDistanceMetres: totalWalking > 0 ? totalWalking : nil,
                status: firstStatus,
                explanation: transfer.instructions.joined(separator: " "),
                summary: "1 transfer at \(transfer.transferLocationName)"
            )
        }
    }
    
    private func bestBoardingPickup(
        on route: BusRoute,
        before destinationCoordinate: CLLocationCoordinate2D?,
        passengerLocation: CLLocation?,
        pickupPoints: [PickupPoint],
        maximumWalkingDistance: CLLocationDistance?
    ) -> PickupPoint? {
        let candidates = pickupPoints.filter { pickupPoint in
            pickupPoint.isActive
                && pickupPoint.routeIDs.contains(route.routeID)
                && pickupPoint.routeGroupIDs.contains(route.routeGroupID)
                && routePoint(pickupPoint, occursBefore: destinationCoordinate, on: route)
        }
        
        guard !candidates.isEmpty else {
            return nil
        }
        
        if let passengerLocation {
            return candidates
                .filter { pickupPoint in
                    guard let maximumWalkingDistance else {
                        return true
                    }
                    
                    return (distance(from: passengerLocation, to: pickupPoint) ?? .greatestFiniteMagnitude) <= maximumWalkingDistance
                }
                .min { first, second in
                    distance(from: passengerLocation, to: first) ?? .greatestFiniteMagnitude
                        < distance(from: passengerLocation, to: second) ?? .greatestFiniteMagnitude
                }
        }
        
        return candidates.min { first, second in
            (progress(of: first, on: route) ?? .greatestFiniteMagnitude) < (progress(of: second, on: route) ?? .greatestFiniteMagnitude)
        }
    }
    
    private func routePoint(_ pickupPoint: PickupPoint, occursBefore destinationCoordinate: CLLocationCoordinate2D?, on route: BusRoute) -> Bool {
        guard let destinationCoordinate,
              let pickupProgress = progress(of: pickupPoint, on: route),
              let destinationProgress = progress(of: destinationCoordinate, on: route) else {
            return false
        }
        
        return pickupProgress < destinationProgress
    }
    
    private func routePoint(_ laterPickupPoint: PickupPoint, occursAfter earlierPickupPoint: PickupPoint, on route: BusRoute) -> Bool {
        guard let laterProgress = progress(of: laterPickupPoint, on: route),
              let earlierProgress = progress(of: earlierPickupPoint, on: route) else {
            return false
        }
        
        return earlierProgress < laterProgress
    }
    
    private func exitPoint(for destination: Destination, on route: BusRoute, after boardingPickup: PickupPoint) -> PickupPoint? {
        guard let destinationCoordinate = destination.coordinate,
              let geometry = routeGeometries[route.routeID],
              let destinationProjection = RouteDistanceCalculator.project(coordinate: destinationCoordinate, on: geometry.coordinates),
              let boardingProgress = progress(of: boardingPickup, on: route),
              destinationProjection.progressAlongRouteMetres > boardingProgress else {
            return nil
        }

        let coordinate = destinationProjection.closestCoordinate
        return PickupPoint(
            id: "route-exit-\(route.routeID)-\(destination.id)",
            pickupPointID: "route-exit",
            name: "Closest route point near \(destination.name)",
            landmark: destination.name,
            routeIDs: [route.routeID],
            routeGroupIDs: [route.routeGroupID],
            direction: route.direction,
            isOfficialStop: false,
            isAccessible: false,
            isActive: true,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }
    
    private func progress(of pickupPoint: PickupPoint, on route: BusRoute) -> CLLocationDistance? {
        progress(of: coordinate(for: pickupPoint), on: route)
    }
    
    private func progress(of coordinate: CLLocationCoordinate2D, on route: BusRoute) -> CLLocationDistance? {
        guard let routeGeometry = routeGeometries[route.routeID],
              let projection = RouteDistanceCalculator.project(coordinate: coordinate, on: routeGeometry.coordinates) else {
            return nil
        }
        
        return projection.progressAlongRouteMetres
    }

    private func routeServesCoordinate(_ coordinate: CLLocationCoordinate2D?, route: BusRoute) -> Bool {
        guard let coordinate, let geometry = routeGeometries[route.routeID],
              let projection = RouteDistanceCalculator.project(coordinate: coordinate, on: geometry.coordinates) else { return false }
        return projection.distanceFromRouteMetres <= maximumDestinationDistanceFromRoute
    }
    
    private func coordinate(for pickupPoint: PickupPoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
    }
    
    private func activeVehicles(on routeID: String, liveVehicles: [LiveVehicle]) -> [LiveVehicle] {
        liveVehicles
            .filter { $0.routeID == routeID && isActiveVehicle($0) }
            .sorted { first, second in
                first.lastSeenAt > second.lastSeenAt
            }
    }
    
    private func recommendationStatus(
        passengerLocation: CLLocation?,
        routeVehicles: [LiveVehicle],
        etaResult: VehicleETAResult?
    ) -> RouteRecommendationStatus {
        if passengerLocation == nil {
            return .locationUnavailable
        }
        
        if routeVehicles.isEmpty {
            return .liveVehiclesUnavailable
        }
        
        if !routeVehicles.contains(where: { !$0.isStale }) {
            return .staleVehicleData
        }
        
        if etaResult == nil {
            return .etaUnavailable
        }
        
        return .ready
    }
    
    private func explanation(for status: RouteRecommendationStatus) -> String? {
        switch status {
        case .ready:
            return "Distance is approximate."
        case .locationUnavailable:
            return "Location is required to choose the closest boarding point."
        case .liveVehiclesUnavailable:
            return "No live bus information is available. You can still view the route and pickup point."
        case .staleVehicleData:
            return "Live bus locations may be stale."
        case .etaUnavailable:
            return "ETA is unavailable, but this route serves the destination."
        }
    }
    
    private func sortRecommendations(_ first: RouteRecommendation, _ second: RouteRecommendation) -> Bool {
        if first.legs.count != second.legs.count {
            return first.legs.count < second.legs.count
        }
        
        let firstDistance = first.walkingDistanceMetres ?? .greatestFiniteMagnitude
        let secondDistance = second.walkingDistanceMetres ?? .greatestFiniteMagnitude
        if abs(firstDistance - secondDistance) > 1 {
            return firstDistance < secondDistance
        }
        
        let firstTransferDistance = first.transferWalkingDistanceMetres ?? 0
        let secondTransferDistance = second.transferWalkingDistanceMetres ?? 0
        if abs(firstTransferDistance - secondTransferDistance) > 1 {
            return firstTransferDistance < secondTransferDistance
        }
        
        let firstVehicleCount = first.legs.reduce(0) { $0 + $1.approachingVehicles.count }
        let secondVehicleCount = second.legs.reduce(0) { $0 + $1.approachingVehicles.count }
        if firstVehicleCount != secondVehicleCount {
            return firstVehicleCount > secondVehicleCount
        }
        
        let firstETA = first.nearestVehicleETA?.estimatedArrivalSeconds ?? .greatestFiniteMagnitude
        let secondETA = second.nearestVehicleETA?.estimatedArrivalSeconds ?? .greatestFiniteMagnitude
        if firstETA != secondETA {
            return firstETA < secondETA
        }
        
        return first.summary < second.summary
    }
    
    private func distance(from passengerLocation: CLLocation?, to pickupPoint: PickupPoint) -> CLLocationDistance? {
        guard let passengerLocation else {
            return nil
        }
        
        let pickupLocation = CLLocation(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
        return passengerLocation.distance(from: pickupLocation)
    }
    
    private func isActiveVehicle(_ vehicle: LiveVehicle) -> Bool {
        let normalizedStatus = vehicle.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (normalizedStatus == "in_service" || normalizedStatus == "active") && vehicle.operationalStatus.isEligibleForNewBoarding
    }
}
