import CoreLocation
import Foundation

struct RouteDataLoader {
    nonisolated static func loadBundledRoutes() -> [BusRoute] {
        guard let routeURL = Bundle.main.url(forResource: "sxm_bus_routes", withExtension: "geojson") else {
            return []
        }
        
        do {
            let routeData = try Data(contentsOf: routeURL)
            let jsonObject = try JSONSerialization.jsonObject(with: routeData)
            guard let root = jsonObject as? [String: Any],
                  let features = root["features"] as? [[String: Any]] else {
                return []
            }
            
            return features.compactMap(route(from:))
        } catch {
            return []
        }
    }
    
    nonisolated static func loadBundledPickupPoints() -> [PickupPoint] {
        guard let pickupURL = Bundle.main.url(forResource: "sxm_pickup_points", withExtension: "geojson") else {
            return []
        }
        
        do {
            let pickupData = try Data(contentsOf: pickupURL)
            let jsonObject = try JSONSerialization.jsonObject(with: pickupData)
            guard let root = jsonObject as? [String: Any],
                  let features = root["features"] as? [[String: Any]] else {
                return []
            }
            
            return features.compactMap(pickupPoint(from:))
        } catch {
            return []
        }
    }
    
    nonisolated private static func route(from feature: [String: Any]) -> BusRoute? {
        guard let properties = feature["properties"] as? [String: Any] else {
            return nil
        }
        
        let routeID = stringValue(for: "route_id", in: properties)
        guard !routeID.isEmpty else {
            return nil
        }
        
        return BusRoute(
            id: routeID,
            routeID: routeID,
            routeGroupID: stringValue(for: "route_group_id", in: properties),
            name: stringValue(for: "name", in: properties),
            displayName: stringValue(for: "display_name", in: properties),
            originName: stringValue(for: "origin_name", in: properties),
            destinationName: stringValue(for: "destination_name", in: properties),
            originDestinationID: optionalStringValue(for: "origin_destination_id", in: properties),
            terminalDestinationID: optionalStringValue(for: "destination_id", in: properties),
            colorHex: stringValue(for: "color", in: properties),
            direction: stringValue(for: "direction", in: properties),
            isActive: boolValue(for: "active", in: properties),
            loops: boolValue(for: "loops", in: properties),
            reverseRouteID: optionalStringValue(for: "reverse_route_id", in: properties),
            destinationIDs: stringArrayValue(for: "destination_ids", in: properties)
        )
    }
    
    nonisolated private static func pickupPoint(from feature: [String: Any]) -> PickupPoint? {
        guard let properties = feature["properties"] as? [String: Any],
              let geometry = feature["geometry"] as? [String: Any],
              let geometryType = geometry["type"] as? String,
              geometryType == "Point",
              let coordinates = geometry["coordinates"] as? [Any],
              coordinates.count >= 2,
              let longitude = doubleValue(from: coordinates[0]),
              let latitude = doubleValue(from: coordinates[1]) else {
            return nil
        }
        
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            return nil
        }
        
        let pickupPointID = stringValue(for: "pickup_point_id", in: properties)
        let stableID = pickupPointID.isEmpty ? "\(latitude),\(longitude)" : pickupPointID
        
        return PickupPoint(
            id: stableID,
            pickupPointID: pickupPointID,
            name: stringValue(for: "name", in: properties),
            landmark: stringValue(for: "landmark", in: properties),
            sideOfRoad: PickupSideOfRoad(rawValue: stringValue(for: "side_of_road", in: properties)) ?? .unknown,
            boardingLandmark: optionalStringValue(for: "boarding_landmark", in: properties),
            boardingInstructions: optionalStringValue(for: "boarding_instructions", in: properties),
            safetyNote: optionalStringValue(for: "safety_note", in: properties),
            routeIDs: stringArrayValue(for: "route_ids", in: properties),
            routeGroupIDs: stringArrayValue(for: "route_group_ids", in: properties),
            direction: stringValue(for: "direction", in: properties),
            isOfficialStop: boolValue(for: "is_official_stop", in: properties),
            isAccessible: boolValue(for: "is_accessible", in: properties),
            isActive: boolValue(for: "active", in: properties),
            latitude: latitude,
            longitude: longitude
        )
    }
    
    nonisolated private static func stringValue(for key: String, in properties: [String: Any]) -> String {
        guard let value = properties[key] else {
            return ""
        }
        
        if let string = value as? String {
            return string
        }
        
        if let number = value as? NSNumber {
            return number.stringValue
        }
        
        return ""
    }
    
    nonisolated private static func optionalStringValue(for key: String, in properties: [String: Any]) -> String? {
        let value = stringValue(for: key, in: properties)
        return value.isEmpty ? nil : value
    }
    
    nonisolated private static func stringArrayValue(for key: String, in properties: [String: Any]) -> [String] {
        guard let value = properties[key] else {
            return []
        }
        
        if let strings = value as? [String] {
            return strings
        }
        
        if let array = value as? NSArray {
            return array.compactMap { item in
                if let string = item as? String {
                    return string
                }
                
                if let number = item as? NSNumber {
                    return number.stringValue
                }
                
                return nil
            }
        }
        
        if let string = value as? String {
            return [string]
        }
        
        return []
    }
    
    nonisolated private static func boolValue(for key: String, in properties: [String: Any]) -> Bool {
        guard let value = properties[key] else {
            return false
        }
        
        if let bool = value as? Bool {
            return bool
        }
        
        if let number = value as? NSNumber {
            return number.boolValue
        }
        
        if let string = value as? String {
            return ["true", "yes", "1"].contains(string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        
        return false
    }
    
    nonisolated private static func doubleValue(from value: Any) -> Double? {
        if let double = value as? Double {
            return double
        }
        
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        
        if let string = value as? String {
            return Double(string)
        }
        
        return nil
    }
}
