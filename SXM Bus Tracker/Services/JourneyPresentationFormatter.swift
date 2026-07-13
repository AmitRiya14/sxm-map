import Foundation

enum JourneyLegProgressStatus: Equatable {
    case completed
    case active
    case upcoming
    
    var title: String {
        switch self {
        case .completed:
            return "Completed"
        case .active:
            return "Active"
        case .upcoming:
            return "Upcoming"
        }
    }
    
    var systemImageName: String {
        switch self {
        case .completed:
            return "checkmark.circle.fill"
        case .active:
            return "location.circle.fill"
        case .upcoming:
            return "circle"
        }
    }
}

struct JourneyPresentationFormatter {
    static func routeTitle(_ route: BusRoute) -> String {
        route.displayName.isEmpty ? route.name : route.displayName
    }
    
    static func recommendationType(_ recommendation: RouteRecommendation) -> String {
        switch recommendation.type {
        case .direct:
            return "Direct"
        case .oneTransfer:
            return "1 transfer"
        }
    }
    
    static func distance(_ distanceMetres: Double?) -> String {
        VehicleETAService.formattedDistance(distanceMetres)
    }
    
    static func walkingDistance(_ distanceMetres: Double?) -> String {
        "Walk \(distance(distanceMetres))"
    }
    
    static func eta(_ result: VehicleETAResult?) -> String {
        VehicleETAService.formattedArrivalTime(for: result)
    }
    
    static func liveVehicleSummary(for leg: RouteRecommendationLeg) -> String {
        let count = leg.approachingVehicles.count
        switch count {
        case 0:
            return "No live buses available"
        case 1:
            return "1 approaching bus"
        default:
            return "\(count) approaching buses"
        }
    }
    
    static func lastUpdated(_ date: Date?, relativeTo now: Date = Date()) -> String {
        guard let date else {
            return "No live update yet"
        }
        
        let seconds = max(0, Int(now.timeIntervalSince(date).rounded()))
        if seconds < 60 {
            return "Updated \(seconds) sec ago"
        }
        
        let minutes = seconds / 60
        if minutes < 60 {
            return "Updated \(minutes) min ago"
        }
        
        return "Updated \(minutes / 60) hr ago"
    }
    
    static func vehicleDataStatus(for leg: RouteRecommendationLeg, lastUpdatedAt: Date?) -> String {
        if leg.nearestVehicleETA?.isVehicleStale == true || leg.status == .staleVehicleData {
            return "Live vehicle data may be stale"
        }
        
        if leg.approachingVehicles.isEmpty || leg.status == .liveVehiclesUnavailable {
            return "Live vehicle data unavailable"
        }
        
        if lastUpdatedAt == nil {
            return "Waiting for live vehicle update"
        }
        
        return "Live vehicle data available"
    }
    
    static func recommendationStatus(_ status: RouteRecommendationStatus) -> String {
        switch status {
        case .ready:
            return "Ready"
        case .locationUnavailable:
            return "Location unavailable"
        case .liveVehiclesUnavailable:
            return "Live vehicles unavailable"
        case .staleVehicleData:
            return "Vehicle data may be stale"
        case .etaUnavailable:
            return "ETA unavailable"
        }
    }
    
    static func transferWalkText(arrival: PickupPoint?, departure: PickupPoint?, distanceMetres: Double?) -> String {
        guard arrival?.id != departure?.id else {
            return "Use the same pickup area for the next route."
        }
        
        return "Walk to the next pickup: \(distance(distanceMetres))"
    }
}
