import Foundation
import MapLibre
import UIKit
import CoreLocation

struct PickupPointLayerManager {
    private static let sourceIdentifier = "sxm-pickup-source"
    private static let layerIdentifier = "sxm-pickup-points"
    private static let recommendedSourceIdentifier = "sxm-recommended-pickup-source"
    private static let recommendedLayerIdentifier = "sxm-recommended-pickup-point"
    private static let transferSourceIdentifier = "sxm-transfer-pickup-source"
    private static let transferLayerIdentifier = "sxm-transfer-pickup-point"
    private static let resourceName = "sxm_pickup_points"
    private static let resourceExtension = "geojson"
    
    private static let circleRadiusZoomStops: [NSNumber: NSNumber] = [
        13: 5,
        15: 8
    ]
    
    static func addPickupPointsIfNeeded(to style: MLNStyle) {
        guard let pickupSource = pickupSourceIfNeeded(for: style) else {
            return
        }
        
        addPickupPointLayerIfNeeded(to: style, source: pickupSource)
        addRecommendedPickupLayerIfNeeded(to: style)
        addTransferPickupLayerIfNeeded(to: style)
    }

    static func updatePickupPointData(_ pickupPoints: [PickupPoint], on style: MLNStyle) {
        guard let source = style.source(withIdentifier: sourceIdentifier) as? MLNShapeSource else { return }
        let features: [[String: Any]] = pickupPoints.map { pickup in
            [
                "type": "Feature",
                "properties": ["pickup_point_id": pickup.pickupPointID, "name": pickup.name, "route_ids": pickup.routeIDs, "route_group_ids": pickup.routeGroupIDs, "direction": pickup.direction, "active": pickup.isActive],
                "geometry": ["type": "Point", "coordinates": [pickup.longitude, pickup.latitude]]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["type": "FeatureCollection", "features": features]),
              let shape = try? MLNShape(data: data, encoding: String.Encoding.utf8.rawValue) else { return }
        source.shape = shape
    }
    
    static func updatePickupPointFilter(on style: MLNStyle, selectedRouteID: String?) {
        updatePickupPointFilter(on: style, selectedRouteIDs: selectedRouteID.map { [$0] } ?? [])
    }
    
    static func updatePickupPointFilter(on style: MLNStyle, selectedRouteIDs: [String]) {
        guard let pickupLayer = style.layer(withIdentifier: layerIdentifier) as? MLNCircleStyleLayer else {
            return
        }
        
        let cleanRouteIDs = selectedRouteIDs.filter { !$0.isEmpty }
        if !cleanRouteIDs.isEmpty {
            let routePredicates = cleanRouteIDs.map { routeID in
                NSPredicate(format: "ANY route_ids == %@", routeID)
            }
            pickupLayer.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "active == YES"),
                NSCompoundPredicate(orPredicateWithSubpredicates: routePredicates)
            ])
            AppLogger.debug("Showing pickup points for routes: \(cleanRouteIDs.joined(separator: ","))", category: .pickup)
        } else {
            pickupLayer.predicate = NSPredicate(format: "active == YES")
            AppLogger.debug("Showing all active pickup points", category: .pickup)
        }
    }
    
    static func updateRecommendedPickupPoint(_ pickupPoint: PickupPoint?, on style: MLNStyle) {
        guard let recommendedSource = recommendedPickupSourceIfNeeded(for: style) else {
            return
        }
        
        addRecommendedPickupLayerIfNeeded(to: style)
        
        guard let pickupPoint else {
            recommendedSource.shape = MLNShapeCollectionFeature(shapes: [])
            AppLogger.debug("Recommended pickup cleared", category: .pickup)
            return
        }
        
        let coordinate = CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            recommendedSource.shape = MLNShapeCollectionFeature(shapes: [])
            return
        }
        
        let feature = MLNPointFeature()
        feature.coordinate = coordinate
        feature.attributes = [
            "id": pickupPoint.id,
            "pickup_point_id": pickupPoint.pickupPointID,
            "name": pickupPoint.name
        ]
        recommendedSource.shape = MLNShapeCollectionFeature(shapes: [feature])
        AppLogger.debug("Recommended pickup shown: \(pickupPoint.name)", category: .pickup)
    }
    
    static func updateTransferPickupPoint(_ pickupPoint: PickupPoint?, on style: MLNStyle) {
        guard let transferSource = transferPickupSourceIfNeeded(for: style) else {
            return
        }
        
        addTransferPickupLayerIfNeeded(to: style)
        
        guard let pickupPoint else {
            transferSource.shape = MLNShapeCollectionFeature(shapes: [])
            return
        }
        
        let coordinate = CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            transferSource.shape = MLNShapeCollectionFeature(shapes: [])
            return
        }
        
        let feature = MLNPointFeature()
        feature.coordinate = coordinate
        feature.attributes = [
            "id": pickupPoint.id,
            "pickup_point_id": pickupPoint.pickupPointID,
            "name": pickupPoint.name
        ]
        transferSource.shape = MLNShapeCollectionFeature(shapes: [feature])
    }
    
    private static func pickupSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
        if let existingSource = style.source(withIdentifier: sourceIdentifier) as? MLNShapeSource {
            AppLogger.debug("Pickup point source already exists: \(sourceIdentifier)", category: .pickup)
            return existingSource
        }
        
        if style.source(withIdentifier: sourceIdentifier) != nil {
            AppLogger.debug("Pickup point source identifier is already used by a different source type: \(sourceIdentifier)", category: .pickup)
            return nil
        }
        
        guard let pickupURL = Bundle.main.url(forResource: MapConfiguration.pickupPointGeoJSONResourceName, withExtension: MapConfiguration.geoJSONResourceExtension) else {
            AppLogger.debug("Pickup point GeoJSON file missing from app bundle: \(resourceName).\(resourceExtension)", category: .pickup)
            return nil
        }
        
        do {
            let pickupData = try Data(contentsOf: pickupURL)
            let pickupShape = try MLNShape(data: pickupData, encoding: String.Encoding.utf8.rawValue)
            let pickupSource = MLNShapeSource(identifier: sourceIdentifier, shape: pickupShape, options: nil)
            style.addSource(pickupSource)
            AppLogger.debug("Pickup point source added: \(sourceIdentifier)", category: .pickup)
            return pickupSource
        } catch {
            AppLogger.debug("Pickup point GeoJSON file is missing, unreadable, or invalid: \(error.localizedDescription)", category: .pickup)
            return nil
        }
    }
    
    private static func addPickupPointLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: layerIdentifier) == nil else {
            AppLogger.debug("Pickup point layer already exists: \(layerIdentifier)", category: .pickup)
            return
        }
        
        let pickupLayer = MLNCircleStyleLayer(identifier: layerIdentifier, source: source)
        pickupLayer.minimumZoomLevel = 13
        pickupLayer.predicate = NSPredicate(format: "active == YES")
        
        // These are provisional boarding landmarks rather than official stops. Orange styling
        // keeps them distinct from blue live-location and search overlays.
        pickupLayer.circleRadius = NSExpression(
            forMLNInterpolating: NSExpression(forKeyPath: "zoomLevel"),
            curveType: .linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: circleRadiusZoomStops)
        )
        pickupLayer.circleColor = NSExpression(forConstantValue: UIColor.systemOrange.withAlphaComponent(0.35))
        pickupLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemOrange)
        pickupLayer.circleStrokeWidth = NSExpression(forConstantValue: 2)
        
        style.addLayer(pickupLayer)
        AppLogger.debug("Pickup point layer added: \(layerIdentifier)", category: .pickup)
    }
    
    private static func recommendedPickupSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
        if let existingSource = style.source(withIdentifier: recommendedSourceIdentifier) as? MLNShapeSource {
            return existingSource
        }
        
        if style.source(withIdentifier: recommendedSourceIdentifier) != nil {
            AppLogger.debug("Recommended pickup source identifier is already used by a different source type: \(recommendedSourceIdentifier)", category: .pickup)
            return nil
        }
        
        let source = MLNShapeSource(
            identifier: recommendedSourceIdentifier,
            shape: MLNShapeCollectionFeature(shapes: []),
            options: nil
        )
        style.addSource(source)
        return source
    }
    
    private static func transferPickupSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
        if let existingSource = style.source(withIdentifier: transferSourceIdentifier) as? MLNShapeSource {
            return existingSource
        }
        
        if style.source(withIdentifier: transferSourceIdentifier) != nil {
            return nil
        }
        
        let source = MLNShapeSource(
            identifier: transferSourceIdentifier,
            shape: MLNShapeCollectionFeature(shapes: []),
            options: nil
        )
        style.addSource(source)
        return source
    }
    
    private static func addRecommendedPickupLayerIfNeeded(to style: MLNStyle) {
        guard style.layer(withIdentifier: recommendedLayerIdentifier) == nil,
              let source = recommendedPickupSourceIfNeeded(for: style) else {
            return
        }
        
        let layer = MLNCircleStyleLayer(identifier: recommendedLayerIdentifier, source: source)
        layer.minimumZoomLevel = 11
        layer.circleRadius = NSExpression(forConstantValue: 13)
        layer.circleColor = NSExpression(forConstantValue: UIColor.systemGreen.withAlphaComponent(0.35))
        layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemGreen)
        layer.circleStrokeWidth = NSExpression(forConstantValue: 4)
        
        if let pickupLayer = style.layer(withIdentifier: layerIdentifier) {
            style.insertLayer(layer, above: pickupLayer)
        } else {
            style.addLayer(layer)
        }
        
        AppLogger.debug("Recommended pickup layer added: \(recommendedLayerIdentifier)", category: .pickup)
    }
    
    private static func addTransferPickupLayerIfNeeded(to style: MLNStyle) {
        guard style.layer(withIdentifier: transferLayerIdentifier) == nil,
              let source = transferPickupSourceIfNeeded(for: style) else {
            return
        }
        
        let layer = MLNCircleStyleLayer(identifier: transferLayerIdentifier, source: source)
        layer.minimumZoomLevel = 11
        layer.circleRadius = NSExpression(forConstantValue: 12)
        layer.circleColor = NSExpression(forConstantValue: UIColor.systemPurple.withAlphaComponent(0.35))
        layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemPurple)
        layer.circleStrokeWidth = NSExpression(forConstantValue: 4)
        
        if let pickupLayer = style.layer(withIdentifier: recommendedLayerIdentifier) {
            style.insertLayer(layer, above: pickupLayer)
        } else {
            style.addLayer(layer)
        }
    }
}
