import Foundation
import CoreLocation

struct VehicleETAResult {
    let vehicle: LiveVehicle
    let estimatedSeconds: TimeInterval?
    let remainingDistanceMeters: CLLocationDistance?
    let calculationMethod: String
    let vehicleProgressMetres: CLLocationDistance?
    let pickupProgressMetres: CLLocationDistance?
    let isVehiclePastPickup: Bool
    let isVehicleStale: Bool
    let status: String
    let explanation: String?
    
    var estimatedArrivalSeconds: TimeInterval {
        estimatedSeconds ?? 0
    }
    
    var distanceMetres: CLLocationDistance {
        remainingDistanceMeters ?? 0
    }
    
    var vehicleHasPassedPickupPoint: Bool {
        isVehiclePastPickup
    }
    
    var estimateLabel: String {
        calculationMethod
    }
}

struct VehicleETAService {
    static let fallbackAverageSpeedMetresPerSecond = AppConfiguration.current.defaultETASpeedMetresPerSecond
    private static let minimumSpeedMetresPerSecond = 2.0
    private static let maximumSpeedMetresPerSecond = 20.0
    private static let arrivingNowDistanceMetres: CLLocationDistance = 25
    private static let routeGeometries = RouteGeometry.loadBundledGeometries()

    static func soonestApproachingVehicle(
        from vehicles: [LiveVehicle],
        to pickupPoint: PickupPoint?,
        selectedRouteID: String?
    ) -> VehicleETAResult? {
        guard let pickupPoint,
              pickupPoint.isActive else {
            return nil
        }

        return vehicles.compactMap { vehicle in
            let result = etaResult(
                for: vehicle,
                to: pickupPoint,
                selectedRouteID: selectedRouteID
            )
            
            if result?.vehicleHasPassedPickupPoint == true {
                return nil
            }
            
            return result
        }
        .min { first, second in
            first.estimatedArrivalSeconds < second.estimatedArrivalSeconds
        }
    }

    static func etaResult(
        for vehicle: LiveVehicle,
        to pickupPoint: PickupPoint?,
        selectedRouteID: String?
    ) -> VehicleETAResult? {
        guard let pickupPoint,
              pickupPoint.isActive else {
            return nil
        }

        return etaResult(for: vehicle, to: pickupPoint, selectedRouteID: selectedRouteID)
    }

    static func formattedArrivalTime(for seconds: TimeInterval?) -> String {
        guard let seconds else {
            return "No bus available"
        }

        if seconds < 60 {
            return "Less than 1 min"
        }

        if seconds < 3_600 {
            let minutes = max(1, Int((seconds / 60).rounded()))
            return "About \(minutes) min"
        }

        return "No bus available"
    }
    
    static func formattedArrivalTime(for result: VehicleETAResult?) -> String {
        guard let result else {
            return "No bus available"
        }
        
        if result.vehicleHasPassedPickupPoint {
            return "Already passed pickup"
        }
        
        if result.distanceMetres <= arrivingNowDistanceMetres {
            return "Arriving now"
        }
        
        return formattedArrivalTime(for: result.estimatedArrivalSeconds)
    }

    static func formattedDistance(_ distanceMetres: CLLocationDistance?) -> String {
        guard let distanceMetres else {
            return "Not available"
        }

        if distanceMetres < 1_000 {
            return "\(Int(distanceMetres.rounded())) m"
        }

        return String(format: "%.1f km", distanceMetres / 1_000)
    }
    
    static func formattedRemainingDistance(for result: VehicleETAResult?) -> String {
        guard let result else {
            return "Not available"
        }
        
        if result.distanceMetres <= arrivingNowDistanceMetres,
           !result.vehicleHasPassedPickupPoint {
            return "At pickup point"
        }
        
        return formattedDistance(result.distanceMetres)
    }

    static func formattedEstimateLabel(for result: VehicleETAResult?) -> String {
        result?.estimateLabel ?? "Mock route-based estimate"
    }

    private static func etaResult(
        for vehicle: LiveVehicle,
        to pickupPoint: PickupPoint,
        selectedRouteID: String?
    ) -> VehicleETAResult? {
        guard isActive(vehicle),
              routeMatches(vehicle: vehicle, pickupPoint: pickupPoint, selectedRouteID: selectedRouteID),
              let destinationLocation = location(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude),
              let vehicleLocation = location(latitude: vehicle.latitude, longitude: vehicle.longitude) else {
            return nil
        }

        let effectiveSpeed = effectiveSpeedMetresPerSecond(for: vehicle)
        if let routeResult = routeETAResult(
            for: vehicle,
            pickupPoint: pickupPoint,
            effectiveSpeed: effectiveSpeed
        ) {
            return routeResult
        }
        
        let distanceMetres = vehicleLocation.distance(from: destinationLocation)
        let estimatedSeconds = distanceMetres / effectiveSpeed
        logFallback(
            vehicle: vehicle,
            pickupPoint: pickupPoint,
            reason: "route projection unavailable or outside snap distance"
        )

        return VehicleETAResult(
            vehicle: vehicle,
            estimatedSeconds: estimatedSeconds,
            remainingDistanceMeters: distanceMetres,
            calculationMethod: "Mock straight-line fallback",
            vehicleProgressMetres: nil,
            pickupProgressMetres: nil,
            isVehiclePastPickup: false,
            isVehicleStale: vehicle.isStale,
            status: vehicle.isStale ? "stale" : "fallback",
            explanation: "Route projection unavailable or outside snap distance."
        )
    }
    
    private static func routeETAResult(
        for vehicle: LiveVehicle,
        pickupPoint: PickupPoint,
        effectiveSpeed: Double
    ) -> VehicleETAResult? {
        guard let routeGeometry = routeGeometries[vehicle.routeID] else {
            return nil
        }
        
        let vehicleCoordinate = CLLocationCoordinate2D(latitude: vehicle.latitude, longitude: vehicle.longitude)
        let pickupCoordinate = CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
        
        guard let routeDistance = RouteDistanceCalculator.remainingDistance(
            from: vehicleCoordinate,
            to: pickupCoordinate,
            on: routeGeometry
        ) else {
            return nil
        }
        
        guard !routeDistance.vehicleHasPassedPickupPoint else {
            logRouteBased(vehicle: vehicle, pickupPoint: pickupPoint, routeDistance: routeDistance, usedRouteETA: false)
            return VehicleETAResult(
                vehicle: vehicle,
                estimatedSeconds: nil,
                remainingDistanceMeters: 0,
                calculationMethod: "Mock route-based estimate",
                vehicleProgressMetres: routeDistance.vehicleProgressMetres,
                pickupProgressMetres: routeDistance.pickupProgressMetres,
                isVehiclePastPickup: true,
                isVehicleStale: vehicle.isStale,
                status: "past pickup",
                explanation: "The vehicle has already passed this pickup point on the selected route."
            )
        }
        
        logRouteBased(vehicle: vehicle, pickupPoint: pickupPoint, routeDistance: routeDistance, usedRouteETA: true)
        
        // Mock route-based estimate only. This remains approximate because it does not yet include
        // traffic, passenger stops, congestion, historical segment travel times, or route deviations.
        return VehicleETAResult(
            vehicle: vehicle,
            estimatedSeconds: routeDistance.remainingDistanceMetres / effectiveSpeed,
            remainingDistanceMeters: routeDistance.remainingDistanceMetres,
            calculationMethod: "Mock route-based estimate",
            vehicleProgressMetres: routeDistance.vehicleProgressMetres,
            pickupProgressMetres: routeDistance.pickupProgressMetres,
            isVehiclePastPickup: false,
            isVehicleStale: vehicle.isStale,
            status: vehicle.isStale ? "stale" : "route based",
            explanation: vehicle.isStale ? "The vehicle location is older than the freshness threshold." : nil
        )
    }
    
    private static func logRouteBased(
        vehicle: LiveVehicle,
        pickupPoint: PickupPoint,
        routeDistance: RouteDistanceResult,
        usedRouteETA: Bool
    ) {
        AppLogger.etaVerbose(
            "ETA debug vehicle=\(vehicle.vehicleID) vehicleLat=\(vehicle.latitude) vehicleLon=\(vehicle.longitude) pickupLat=\(pickupPoint.latitude) pickupLon=\(pickupPoint.longitude) vehicleSegment=\(routeDistance.vehicleSegmentIndex) pickupSegment=\(routeDistance.pickupSegmentIndex) vehicleDistanceFromRoute=\(Int(routeDistance.vehicleDistanceFromRouteMetres.rounded()))m pickupDistanceFromRoute=\(Int(routeDistance.pickupDistanceFromRouteMetres.rounded()))m vehicleProgress=\(Int(routeDistance.vehicleProgressMetres.rounded()))m pickupProgress=\(Int(routeDistance.pickupProgressMetres.rounded()))m remainingDistance=\(Int(routeDistance.remainingDistanceMetres.rounded()))m usedRouteBasedETA=\(usedRouteETA) alreadyPassed=\(routeDistance.vehicleHasPassedPickupPoint)"
        )
    }
    
    private static func logFallback(vehicle: LiveVehicle, pickupPoint: PickupPoint, reason: String) {
        let routeGeometry = routeGeometries[vehicle.routeID]
        let vehicleCoordinate = CLLocationCoordinate2D(latitude: vehicle.latitude, longitude: vehicle.longitude)
        let pickupCoordinate = CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
        let vehicleProjection = routeGeometry.flatMap {
            RouteDistanceCalculator.project(coordinate: vehicleCoordinate, on: $0.coordinates)
        }
        let pickupProjection = routeGeometry.flatMap {
            RouteDistanceCalculator.project(coordinate: pickupCoordinate, on: $0.coordinates)
        }
        
        AppLogger.etaVerbose(
            "ETA debug vehicle=\(vehicle.vehicleID) vehicleLat=\(vehicle.latitude) vehicleLon=\(vehicle.longitude) pickupLat=\(pickupPoint.latitude) pickupLon=\(pickupPoint.longitude) vehicleSegment=\(vehicleProjection?.segmentIndex.description ?? "nil") pickupSegment=\(pickupProjection?.segmentIndex.description ?? "nil") vehicleDistanceFromRoute=\(formattedDebugDistance(vehicleProjection?.distanceFromRouteMetres)) pickupDistanceFromRoute=\(formattedDebugDistance(pickupProjection?.distanceFromRouteMetres)) vehicleProgress=\(formattedDebugDistance(vehicleProjection?.progressAlongRouteMetres)) pickupProgress=\(formattedDebugDistance(pickupProjection?.progressAlongRouteMetres)) remainingDistance=nil usedRouteBasedETA=false fallback=Mock straight-line fallback reason=\(reason)"
        )
    }
    
    private static func formattedDebugDistance(_ distance: CLLocationDistance?) -> String {
        guard let distance else {
            return "nil"
        }
        
        return "\(Int(distance.rounded()))m"
    }

    private static func isActive(_ vehicle: LiveVehicle) -> Bool {
        let normalizedStatus = vehicle.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizedStatus == "in_service" || normalizedStatus == "active"
    }

    private static func routeMatches(vehicle: LiveVehicle, pickupPoint: PickupPoint, selectedRouteID: String?) -> Bool {
        guard !vehicle.routeID.isEmpty,
              pickupPoint.routeIDs.contains(vehicle.routeID) else {
            return false
        }

        if let selectedRouteID, !selectedRouteID.isEmpty {
            return vehicle.routeID == selectedRouteID
        }

        return true
    }

    private static func effectiveSpeedMetresPerSecond(for vehicle: LiveVehicle) -> Double {
        let rawSpeed = vehicle.speedMetresPerSecond
        let speed = rawSpeed > minimumSpeedMetresPerSecond ? rawSpeed : fallbackAverageSpeedMetresPerSecond
        return min(max(speed, minimumSpeedMetresPerSecond), maximumSpeedMetresPerSecond)
    }

    private static func location(latitude: Double, longitude: Double) -> CLLocation? {
        guard latitude.isFinite,
              longitude.isFinite else {
            return nil
        }

        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            return nil
        }

        return CLLocation(latitude: latitude, longitude: longitude)
    }
}
