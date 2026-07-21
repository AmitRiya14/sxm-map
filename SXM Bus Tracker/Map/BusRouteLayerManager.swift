import Foundation
import MapLibre
import UIKit

struct BusRouteLayerManager {
    private static let sourceIdentifier = "sxm-route-source"
    private static let casingLayerIdentifier = "sxm-route-casing"
    private static let routeLayerIdentifier = "sxm-route-line"
    private static let selectedRouteCasingLayerIdentifier = "sxm-selected-route-casing"
    private static let selectedRouteLineLayerIdentifier = "sxm-selected-route-line"
    private static let futureRouteLineLayerIdentifier = "sxm-future-route-line"
    private static let provisionalRouteLineLayerIdentifier = "sxm-provisional-route-line"
    private static let routeResourceName = "sxm_bus_routes"
    private static let routeResourceExtension = "geojson"
    
    private static let casingWidthZoomStops: [NSNumber: NSNumber] = [
        10: 5,
        13: 7,
        15: 10
    ]
    
    private static let routeWidthZoomStops: [NSNumber: NSNumber] = [
        10: 3,
        13: 5,
        15: 8
    ]
    
    private static let selectedRouteWidthZoomStops: [NSNumber: NSNumber] = [
        10: 6,
        13: 10,
        15: 14
    ]
    
    private static let selectedRouteCasingWidthZoomStops: [NSNumber: NSNumber] = [
        10: 10,
        13: 14,
        15: 18
    ]
    
    static func addRouteLayersIfNeeded(to style: MLNStyle) {
        guard let routeSource = routeSourceIfNeeded(for: style) else {
            return
        }
        
        addRouteCasingLayerIfNeeded(to: style, source: routeSource)
        addRouteLineLayerIfNeeded(to: style, source: routeSource)
        addFutureRouteLineLayerIfNeeded(to: style, source: routeSource)
        addProvisionalRouteLineLayerIfNeeded(to: style, source: routeSource)
        addSelectedRouteCasingLayerIfNeeded(to: style, source: routeSource)
        addSelectedRouteLineLayerIfNeeded(to: style, source: routeSource)
    }
    
    static func updateRouteHighlight(on style: MLNStyle, selectedRouteID: String?) {
        updateRouteHighlight(on: style, selectedRouteIDs: selectedRouteID.map { [$0] } ?? [], activeRouteID: selectedRouteID)
    }

    static func updateRouteData(routes: [BusRoute], geometries: [String: RouteGeometry], on style: MLNStyle) {
        guard let source = style.source(withIdentifier: sourceIdentifier) as? MLNShapeSource else { return }
        let features: [[String: Any]] = routes.compactMap { route in
            guard let geometry = geometries[route.routeID], geometry.coordinates.count >= 2 else { return nil }
            return [
                "type": "Feature",
                "properties": ["route_id": route.routeID, "route_group_id": route.routeGroupID, "direction": route.direction, "color": route.colorHex, "active": route.isActive, "provisional_preview": route.isProvisional],
                "geometry": ["type": "LineString", "coordinates": geometry.coordinates.map { [$0.longitude, $0.latitude] }]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["type": "FeatureCollection", "features": features]),
              let shape = try? MLNShape(data: data, encoding: String.Encoding.utf8.rawValue) else { return }
        source.shape = shape
    }
    
    static func updateRouteHighlight(on style: MLNStyle, selectedRouteIDs: [String], activeRouteID: String?) {
        let cleanRouteIDs = selectedRouteIDs.filter { !$0.isEmpty }
        let hasSelection = !cleanRouteIDs.isEmpty
        let baseRouteOpacity = hasSelection ? 0.15 : 1.0
        let selectedRouteOpacity = hasSelection ? 1.0 : 0.0
        
        if let casingLayer = style.layer(withIdentifier: casingLayerIdentifier) as? MLNLineStyleLayer {
            casingLayer.lineOpacity = NSExpression(forConstantValue: baseRouteOpacity)
            casingLayer.lineWidth = zoomInterpolatedExpression(stops: casingWidthZoomStops)
        }
        
        if let routeLayer = style.layer(withIdentifier: routeLayerIdentifier) as? MLNLineStyleLayer {
            routeLayer.lineOpacity = NSExpression(forConstantValue: baseRouteOpacity)
            routeLayer.lineWidth = zoomInterpolatedExpression(stops: routeWidthZoomStops)
        }

        if let provisionalLayer = style.layer(withIdentifier: provisionalRouteLineLayerIdentifier) as? MLNLineStyleLayer {
            let isSelected = activeRouteID == BusRoute.provisionalRouteID
            provisionalLayer.predicate = NSPredicate(format: "route_id == %@", BusRoute.provisionalRouteID)
            provisionalLayer.lineOpacity = NSExpression(forConstantValue: isSelected ? 0.8 : 0.0)
        }
        
        let futureRouteIDs = cleanRouteIDs.filter { $0 != activeRouteID }
        if let futureRouteLayer = style.layer(withIdentifier: futureRouteLineLayerIdentifier) as? MLNLineStyleLayer {
            futureRouteLayer.predicate = futureRouteIDs.isEmpty ? nil : NSPredicate(format: "route_id IN %@", futureRouteIDs)
            futureRouteLayer.lineOpacity = NSExpression(forConstantValue: futureRouteIDs.isEmpty ? 0.0 : 0.65)
        }
        
        if let activeRouteID, !activeRouteID.isEmpty, activeRouteID != BusRoute.provisionalRouteID {
            let selectedRoutePredicate = NSPredicate(format: "route_id == %@", activeRouteID)
            updateSelectedRouteLayers(on: style, predicate: selectedRoutePredicate, opacity: selectedRouteOpacity)
            AppLogger.debug("Highlighting active route: \(activeRouteID), selected routes: \(cleanRouteIDs.joined(separator: ","))", category: .route)
        } else {
            updateSelectedRouteLayers(on: style, predicate: nil, opacity: 0.0)
            AppLogger.debug("Route highlight cleared", category: .route)
        }
    }
    
    private static func routeSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
        if let existingSource = style.source(withIdentifier: sourceIdentifier) as? MLNShapeSource {
            AppLogger.debug("Route source already exists: \(sourceIdentifier)", category: .route)
            return existingSource
        }
        
        if style.source(withIdentifier: sourceIdentifier) != nil {
            AppLogger.debug("Route source identifier is already used by a different source type: \(sourceIdentifier)", category: .route)
            return nil
        }
        
        guard let routeURL = Bundle.main.url(forResource: MapConfiguration.routeGeoJSONResourceName, withExtension: MapConfiguration.geoJSONResourceExtension) else {
            AppLogger.debug("Route GeoJSON file missing from app bundle: \(routeResourceName).\(routeResourceExtension)", category: .route)
            return nil
        }
        
        do {
            let routeData = try Data(contentsOf: routeURL)
            printRouteInventory(from: routeData)
            let routeShape = try MLNShape(data: routeData, encoding: String.Encoding.utf8.rawValue)
            let routeSource = MLNShapeSource(identifier: sourceIdentifier, shape: routeShape, options: nil)
            style.addSource(routeSource)
            AppLogger.debug("Route source added: \(sourceIdentifier)", category: .route)
            return routeSource
        } catch {
            AppLogger.debug("Route GeoJSON file is missing, unreadable, or invalid: \(error.localizedDescription)", category: .route)
            return nil
        }
    }
    
    private static func addRouteCasingLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: casingLayerIdentifier) == nil else {
            AppLogger.debug("Route casing layer already exists: \(casingLayerIdentifier)", category: .route)
            return
        }
        
        let casingLayer = MLNLineStyleLayer(identifier: casingLayerIdentifier, source: source)
        casingLayer.lineColor = NSExpression(forConstantValue: UIColor.darkGray)
        casingLayer.lineOpacity = NSExpression(forConstantValue: 0.9)
        casingLayer.lineWidth = zoomInterpolatedExpression(stops: casingWidthZoomStops)
        casingLayer.predicate = NSPredicate(format: "provisional_preview != YES")
        
        if let routeLayer = style.layer(withIdentifier: routeLayerIdentifier) {
            style.insertLayer(casingLayer, below: routeLayer)
        } else {
            style.addLayer(casingLayer)
        }
        
        AppLogger.debug("Route casing layer added: \(casingLayerIdentifier)", category: .route)
    }
    
    private static func addRouteLineLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: routeLayerIdentifier) == nil else {
            AppLogger.debug("Route line layer already exists: \(routeLayerIdentifier)", category: .route)
            return
        }
        
        let routeLayer = MLNLineStyleLayer(identifier: routeLayerIdentifier, source: source)
        
        // Non-provisional route features use the standard route treatment. The active
        // community-mapped route is styled separately below to communicate its status.
        // The feature has a "color" property, but this SDK version is not yet verified
        // for safely converting GeoJSON string properties into UIColor expressions.
        routeLayer.lineColor = NSExpression(forConstantValue: UIColor.systemRed)
        routeLayer.lineOpacity = NSExpression(forConstantValue: 0.95)
        routeLayer.lineWidth = zoomInterpolatedExpression(stops: routeWidthZoomStops)
        routeLayer.predicate = NSPredicate(format: "provisional_preview != YES")
        
        style.addLayer(routeLayer)
        AppLogger.debug("Route line layer added: \(routeLayerIdentifier)", category: .route)
    }
    
    private static func addSelectedRouteCasingLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: selectedRouteCasingLayerIdentifier) == nil else {
            AppLogger.debug("Selected route casing layer already exists: \(selectedRouteCasingLayerIdentifier)", category: .route)
            return
        }
        
        let selectedRouteCasingLayer = MLNLineStyleLayer(identifier: selectedRouteCasingLayerIdentifier, source: source)
        selectedRouteCasingLayer.lineColor = NSExpression(forConstantValue: UIColor.white)
        selectedRouteCasingLayer.lineOpacity = NSExpression(forConstantValue: 0.0)
        selectedRouteCasingLayer.lineWidth = zoomInterpolatedExpression(stops: selectedRouteCasingWidthZoomStops)
        
        if let routeLayer = style.layer(withIdentifier: routeLayerIdentifier) {
            style.insertLayer(selectedRouteCasingLayer, above: routeLayer)
        } else {
            style.addLayer(selectedRouteCasingLayer)
        }
        
        AppLogger.debug("Selected route casing layer added: \(selectedRouteCasingLayerIdentifier)", category: .route)
    }
    
    private static func addFutureRouteLineLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: futureRouteLineLayerIdentifier) == nil else {
            return
        }
        
        let futureRouteLayer = MLNLineStyleLayer(identifier: futureRouteLineLayerIdentifier, source: source)
        futureRouteLayer.lineColor = NSExpression(forConstantValue: UIColor.systemBlue)
        futureRouteLayer.lineOpacity = NSExpression(forConstantValue: 0.0)
        futureRouteLayer.lineWidth = zoomInterpolatedExpression(stops: selectedRouteWidthZoomStops)
        futureRouteLayer.lineDashPattern = NSExpression(forConstantValue: [1.5, 1.2])
        
        if let routeLayer = style.layer(withIdentifier: routeLayerIdentifier) {
            style.insertLayer(futureRouteLayer, above: routeLayer)
        } else {
            style.addLayer(futureRouteLayer)
        }
    }

    private static func addProvisionalRouteLineLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: provisionalRouteLineLayerIdentifier) == nil else { return }
        let layer = MLNLineStyleLayer(identifier: provisionalRouteLineLayerIdentifier, source: source)
        layer.predicate = NSPredicate(format: "route_id == %@", BusRoute.provisionalRouteID)
        layer.lineColor = NSExpression(forConstantValue: UIColor.systemPurple)
        layer.lineOpacity = NSExpression(forConstantValue: 0.0)
        layer.lineWidth = zoomInterpolatedExpression(stops: selectedRouteWidthZoomStops)
        layer.lineDashPattern = NSExpression(forConstantValue: [1.2, 1.2])
        if let selectedCasing = style.layer(withIdentifier: selectedRouteCasingLayerIdentifier) {
            style.insertLayer(layer, below: selectedCasing)
        } else {
            style.addLayer(layer)
        }
    }
    
    private static func addSelectedRouteLineLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: selectedRouteLineLayerIdentifier) == nil else {
            AppLogger.debug("Selected route line layer already exists: \(selectedRouteLineLayerIdentifier)", category: .route)
            return
        }
        
        let selectedRouteLayer = MLNLineStyleLayer(identifier: selectedRouteLineLayerIdentifier, source: source)
        // The base route layer and selected-route layer use the same geometry, so they
        // can look like separate overlapping lines when both are visible.
        selectedRouteLayer.lineColor = NSExpression(forConstantValue: UIColor.systemBlue)
        selectedRouteLayer.lineOpacity = NSExpression(forConstantValue: 0.0)
        selectedRouteLayer.lineWidth = zoomInterpolatedExpression(stops: selectedRouteWidthZoomStops)
        
        if let selectedRouteCasingLayer = style.layer(withIdentifier: selectedRouteCasingLayerIdentifier) {
            style.insertLayer(selectedRouteLayer, above: selectedRouteCasingLayer)
        } else {
            style.addLayer(selectedRouteLayer)
        }
        
        AppLogger.debug("Selected route line layer added: \(selectedRouteLineLayerIdentifier)", category: .route)
    }
    
    private static func updateSelectedRouteLayers(on style: MLNStyle, predicate: NSPredicate?, opacity: Double) {
        if let selectedRouteCasingLayer = style.layer(withIdentifier: selectedRouteCasingLayerIdentifier) as? MLNLineStyleLayer {
            selectedRouteCasingLayer.predicate = predicate
            selectedRouteCasingLayer.lineOpacity = NSExpression(forConstantValue: opacity)
            selectedRouteCasingLayer.lineWidth = zoomInterpolatedExpression(stops: selectedRouteCasingWidthZoomStops)
        }
        
        if let selectedRouteLayer = style.layer(withIdentifier: selectedRouteLineLayerIdentifier) as? MLNLineStyleLayer {
            selectedRouteLayer.predicate = predicate
            selectedRouteLayer.lineOpacity = NSExpression(forConstantValue: opacity)
            selectedRouteLayer.lineWidth = zoomInterpolatedExpression(stops: selectedRouteWidthZoomStops)
        }
    }
    
    private static func zoomInterpolatedExpression(stops: [NSNumber: NSNumber]) -> NSExpression {
        NSExpression(
            forMLNInterpolating: NSExpression(forKeyPath: "zoomLevel"),
            curveType: .linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: stops)
        )
    }
    
    private static func routeFeatureCount() -> Int {
        guard let routeURL = Bundle.main.url(forResource: routeResourceName, withExtension: routeResourceExtension),
              let routeData = try? Data(contentsOf: routeURL),
              let jsonObject = try? JSONSerialization.jsonObject(with: routeData),
              let root = jsonObject as? [String: Any],
              let features = root["features"] as? [[String: Any]] else {
            return 0
        }
        
        return features.count
    }
    
    private static func printRouteInventory(from routeData: Data) {
        guard let jsonObject = try? JSONSerialization.jsonObject(with: routeData),
              let root = jsonObject as? [String: Any],
              let features = root["features"] as? [[String: Any]] else {
            AppLogger.debug("Route GeoJSON inventory unavailable: invalid FeatureCollection", category: .route)
            return
        }
        
        AppLogger.debug("Total route features: \(features.count)", category: .route)
        for feature in features {
            guard let properties = feature["properties"] as? [String: Any] else {
                AppLogger.debug("Route feature missing properties", category: .route)
                continue
            }
            
            AppLogger.debug("Route feature route_id: \(stringValue(for: "route_id", in: properties))", category: .route)
            AppLogger.debug("Route feature display_name: \(stringValue(for: "display_name", in: properties))", category: .route)
            AppLogger.debug("Route feature direction: \(stringValue(for: "direction", in: properties))", category: .route)
            AppLogger.debug("Route feature active: \(boolValue(for: "active", in: properties))", category: .route)
        }
    }
    
    private static func stringValue(for key: String, in properties: [String: Any]) -> String {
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
    
    private static func boolValue(for key: String, in properties: [String: Any]) -> Bool {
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
            return boolValue(from: string)
        }
        
        if let string = value as? NSString {
            return boolValue(from: string as String)
        }
        
        return false
    }
    
    private static func boolValue(from string: String) -> Bool {
        switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "1":
            return true
        default:
            return false
        }
    }
}
