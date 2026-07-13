import CoreLocation
import Foundation

struct RouteGeometry {
    let routeID: String
    let coordinates: [CLLocationCoordinate2D]
    let direction: String
    let loops: Bool
    
    nonisolated static func loadBundledGeometries() -> [String: RouteGeometry] {
        guard let routeURL = Bundle.main.url(forResource: MapConfiguration.routeGeoJSONResourceName, withExtension: MapConfiguration.geoJSONResourceExtension) else {
            AppLogger.debug("Route geometry failed: sxm_bus_routes.geojson is missing from the app bundle", category: .route)
            return [:]
        }
        
        do {
            let routeData = try Data(contentsOf: routeURL)
            let jsonObject = try JSONSerialization.jsonObject(with: routeData)
            guard let root = jsonObject as? [String: Any],
                  let features = root["features"] as? [[String: Any]] else {
                AppLogger.debug("Route geometry failed: sxm_bus_routes.geojson is not a valid FeatureCollection", category: .route)
                return [:]
            }
            
            let geometries = features.compactMap(routeGeometry(from:))
            AppLogger.debug("Loaded route geometry count: \(geometries.count)", category: .route)
            return Dictionary(uniqueKeysWithValues: geometries.map { ($0.routeID, $0) })
        } catch {
            AppLogger.debug("Route geometry failed: unable to read sxm_bus_routes.geojson: \(error.localizedDescription)", category: .route)
            return [:]
        }
    }
    
    nonisolated private static func routeGeometry(from feature: [String: Any]) -> RouteGeometry? {
        guard let properties = feature["properties"] as? [String: Any],
              let geometry = feature["geometry"] as? [String: Any],
              let geometryType = geometry["type"] as? String,
              geometryType == "LineString",
              let coordinateValues = geometry["coordinates"] as? [Any] else {
            return nil
        }
        
        let routeID = stringValue(for: "route_id", in: properties)
        guard !routeID.isEmpty else {
            return nil
        }
        
        let coordinates = coordinateValues.compactMap { item -> CLLocationCoordinate2D? in
            guard let pair = item as? [Any],
                  pair.count >= 2,
                  let longitude = doubleValue(from: pair[0]),
                  let latitude = doubleValue(from: pair[1]),
                  latitude.isFinite,
                  longitude.isFinite else {
                return nil
            }
            
            let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            guard CLLocationCoordinate2DIsValid(coordinate) else {
                return nil
            }
            
            return coordinate
        }
        
        guard coordinates.count >= 2 else {
            return nil
        }
        
        return RouteGeometry(
            routeID: routeID,
            coordinates: coordinates,
            direction: stringValue(for: "direction", in: properties),
            loops: boolValue(for: "loops", in: properties)
        )
    }
    
    nonisolated private static func stringValue(for key: String, in properties: [String: Any]) -> String {
        guard let value = properties[key] else {
            return ""
        }
        
        if let string = value as? String {
            return string
        }
        
        if let string = value as? NSString {
            return string as String
        }
        
        if let number = value as? NSNumber {
            return number.stringValue
        }
        
        return ""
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
        
        if let string = value as? NSString {
            return ["true", "yes", "1"].contains((string as String).trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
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
        
        if let string = value as? NSString {
            return Double(string as String)
        }
        
        return nil
    }
}
