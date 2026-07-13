import CoreLocation
import Foundation

struct RouteDistanceResult {
    let remainingDistanceMetres: CLLocationDistance
    let vehicleProgressMetres: CLLocationDistance
    let pickupProgressMetres: CLLocationDistance
    let vehicleDistanceFromRouteMetres: CLLocationDistance
    let pickupDistanceFromRouteMetres: CLLocationDistance
    let vehicleSegmentIndex: Int
    let pickupSegmentIndex: Int
    let vehicleHasPassedPickupPoint: Bool
}

struct RouteProjectionResult {
    let progressAlongRouteMetres: CLLocationDistance
    let distanceFromRouteMetres: CLLocationDistance
    let closestCoordinate: CLLocationCoordinate2D
    let segmentIndex: Int
}

struct RouteDistanceCalculator {
    private static let maximumSnappingDistanceMetres: CLLocationDistance = 500
    private static let passedToleranceMetres: CLLocationDistance = 15
    private static let minimumReliableRemainingDistanceMetres: CLLocationDistance = 10
    private static let closeArrivalDistanceMetres: CLLocationDistance = 25
    
    static func remainingDistance(
        from vehicleCoordinate: CLLocationCoordinate2D,
        to pickupCoordinate: CLLocationCoordinate2D,
        on routeGeometry: RouteGeometry
    ) -> RouteDistanceResult? {
        guard CLLocationCoordinate2DIsValid(vehicleCoordinate),
              CLLocationCoordinate2DIsValid(pickupCoordinate),
              routeGeometry.coordinates.count >= 2 else {
            return nil
        }
        
        guard let vehicleProjection = project(coordinate: vehicleCoordinate, on: routeGeometry.coordinates),
              let pickupProjection = project(coordinate: pickupCoordinate, on: routeGeometry.coordinates) else {
            return nil
        }
        
        guard vehicleProjection.distanceFromRouteMetres <= maximumSnappingDistanceMetres,
              pickupProjection.distanceFromRouteMetres <= maximumSnappingDistanceMetres else {
            return nil
        }
        
        let routeLength = routeLength(for: routeGeometry.coordinates)
        var remainingDistance = pickupProjection.progressAlongRouteMetres - vehicleProjection.progressAlongRouteMetres
        let hasPassedPickupPoint = vehicleProjection.progressAlongRouteMetres > pickupProjection.progressAlongRouteMetres + passedToleranceMetres
        
        if hasPassedPickupPoint {
            guard routeGeometry.loops else {
                return RouteDistanceResult(
                    remainingDistanceMetres: 0,
                    vehicleProgressMetres: vehicleProjection.progressAlongRouteMetres,
                    pickupProgressMetres: pickupProjection.progressAlongRouteMetres,
                    vehicleDistanceFromRouteMetres: vehicleProjection.distanceFromRouteMetres,
                    pickupDistanceFromRouteMetres: pickupProjection.distanceFromRouteMetres,
                    vehicleSegmentIndex: vehicleProjection.segmentIndex,
                    pickupSegmentIndex: pickupProjection.segmentIndex,
                    vehicleHasPassedPickupPoint: true
                )
            }
            
            remainingDistance += routeLength
        }
        
        remainingDistance = max(0, remainingDistance)
        if remainingDistance < minimumReliableRemainingDistanceMetres {
            let directDistance = location(for: vehicleCoordinate).distance(from: location(for: pickupCoordinate))
            guard directDistance <= closeArrivalDistanceMetres else {
                return nil
            }
        }
        
        return RouteDistanceResult(
            remainingDistanceMetres: remainingDistance,
            vehicleProgressMetres: vehicleProjection.progressAlongRouteMetres,
            pickupProgressMetres: pickupProjection.progressAlongRouteMetres,
            vehicleDistanceFromRouteMetres: vehicleProjection.distanceFromRouteMetres,
            pickupDistanceFromRouteMetres: pickupProjection.distanceFromRouteMetres,
            vehicleSegmentIndex: vehicleProjection.segmentIndex,
            pickupSegmentIndex: pickupProjection.segmentIndex,
            vehicleHasPassedPickupPoint: false
        )
    }
    
    static func project(
        coordinate: CLLocationCoordinate2D,
        on routeCoordinates: [CLLocationCoordinate2D]
    ) -> RouteProjectionResult? {
        guard CLLocationCoordinate2DIsValid(coordinate),
              routeCoordinates.count >= 2,
              let origin = routeCoordinates.first,
              CLLocationCoordinate2DIsValid(origin) else {
            return nil
        }
        
        let target = point(for: coordinate, origin: origin)
        var accumulatedDistance: CLLocationDistance = 0
        var bestProjection: RouteProjectionResult?
        
        for index in 1..<routeCoordinates.count {
            let startCoordinate = routeCoordinates[index - 1]
            let endCoordinate = routeCoordinates[index]
            guard CLLocationCoordinate2DIsValid(startCoordinate),
                  CLLocationCoordinate2DIsValid(endCoordinate) else {
                continue
            }
            
            let segmentLength = location(for: startCoordinate).distance(from: location(for: endCoordinate))
            
            guard segmentLength > 0 else {
                continue
            }
            
            let start = point(for: startCoordinate, origin: origin)
            let end = point(for: endCoordinate, origin: origin)
            let projection = projectedPoint(target, start: start, end: end)
            let closestCoordinate = CLLocationCoordinate2D(
                latitude: startCoordinate.latitude + ((endCoordinate.latitude - startCoordinate.latitude) * projection.fraction),
                longitude: startCoordinate.longitude + ((endCoordinate.longitude - startCoordinate.longitude) * projection.fraction)
            )
            let distanceFromSegment = location(for: coordinate).distance(from: location(for: closestCoordinate))
            let progress = accumulatedDistance + (segmentLength * projection.fraction)
            let candidate = RouteProjectionResult(
                progressAlongRouteMetres: progress,
                distanceFromRouteMetres: distanceFromSegment,
                closestCoordinate: closestCoordinate,
                segmentIndex: index - 1
            )
            
            if bestProjection == nil || distanceFromSegment < (bestProjection?.distanceFromRouteMetres ?? .greatestFiniteMagnitude) {
                bestProjection = candidate
            }
            
            accumulatedDistance += segmentLength
        }
        
        return bestProjection
    }
    
    private static func routeLength(for coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
        guard coordinates.count >= 2 else {
            return 0
        }
        
        var length: CLLocationDistance = 0
        for index in 1..<coordinates.count {
            length += location(for: coordinates[index - 1]).distance(from: location(for: coordinates[index]))
        }
        return length
    }
    
    private static func projectedPoint(
        _ target: PlanarPoint,
        start: PlanarPoint,
        end: PlanarPoint
    ) -> (x: Double, y: Double, fraction: Double) {
        let deltaX = end.x - start.x
        let deltaY = end.y - start.y
        let lengthSquared = (deltaX * deltaX) + (deltaY * deltaY)
        
        guard lengthSquared > 0 else {
            return (start.x, start.y, 0)
        }
        
        let rawFraction = (((target.x - start.x) * deltaX) + ((target.y - start.y) * deltaY)) / lengthSquared
        let fraction = min(max(rawFraction, 0), 1)
        
        return (
            start.x + (deltaX * fraction),
            start.y + (deltaY * fraction),
            fraction
        )
    }
    
    private static func point(for coordinate: CLLocationCoordinate2D, origin: CLLocationCoordinate2D) -> PlanarPoint {
        let latitudeRadians = origin.latitude * .pi / 180
        let metresPerDegreeLatitude = 111_320.0
        let metresPerDegreeLongitude = metresPerDegreeLatitude * cos(latitudeRadians)
        
        return PlanarPoint(
            x: (coordinate.longitude - origin.longitude) * metresPerDegreeLongitude,
            y: (coordinate.latitude - origin.latitude) * metresPerDegreeLatitude
        )
    }
    
    private static func location(for coordinate: CLLocationCoordinate2D) -> CLLocation {
        CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
    
    private struct PlanarPoint {
        let x: Double
        let y: Double
    }
}
