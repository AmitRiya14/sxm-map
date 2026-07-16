import CoreLocation
import Foundation
import MapLibre
import UIKit

struct WalkingRouteLayerManager {
    private static let sourceIdentifier = "sxm-walking-route-source"
    private static let completedSourceIdentifier = "sxm-walking-route-completed-source"
    private static let completedLayerIdentifier = "sxm-walking-route-completed"
    private static let casingLayerIdentifier = "sxm-walking-route-casing"
    private static let lineLayerIdentifier = "sxm-walking-route-line"

    static func addOrUpdateWalkingRoute(_ route: WalkingRoute?, progress: WalkingRouteProgress?, on style: MLNStyle) {
        guard let source = walkingRouteSourceIfNeeded(for: style) else {
            return
        }
        let completedSource = completedWalkingRouteSourceIfNeeded(for: style)
        if let completedSource {
            addCompletedWalkingRouteLayerIfNeeded(to: style, source: completedSource)
            completedSource.shape = shape(for: progress?.completedCoordinates)
        }
        addWalkingRouteCasingLayerIfNeeded(to: style, source: source)
        addWalkingRouteLineLayerIfNeeded(to: style, source: source)
        source.shape = shape(for: progress?.remainingCoordinates ?? route?.coordinates)
    }

    private static func walkingRouteSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
        if let existingSource = style.source(withIdentifier: sourceIdentifier) as? MLNShapeSource {
            return existingSource
        }
        if style.source(withIdentifier: sourceIdentifier) != nil {
            AppLogger.debug("Walking route source identifier is already used by another source", category: .map)
            return nil
        }
        let source = MLNShapeSource(identifier: sourceIdentifier, shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(source)
        return source
    }

    private static func completedWalkingRouteSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
        if let existingSource = style.source(withIdentifier: completedSourceIdentifier) as? MLNShapeSource {
            return existingSource
        }
        if style.source(withIdentifier: completedSourceIdentifier) != nil {
            AppLogger.debug("Completed walking route source identifier is already used by another source", category: .map)
            return nil
        }
        let source = MLNShapeSource(identifier: completedSourceIdentifier, shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(source)
        return source
    }

    private static func addCompletedWalkingRouteLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: completedLayerIdentifier) == nil else { return }
        let layer = MLNLineStyleLayer(identifier: completedLayerIdentifier, source: source)
        layer.lineColor = NSExpression(forConstantValue: UIColor.systemGray)
        layer.lineOpacity = NSExpression(forConstantValue: 0.75)
        layer.lineWidth = NSExpression(forConstantValue: 4)
        layer.lineDashPattern = NSExpression(forConstantValue: [0.4, 1.6])
        layer.lineCap = NSExpression(forConstantValue: "round")
        layer.lineJoin = NSExpression(forConstantValue: "round")
        insertWalkingLayer(layer, into: style)
    }

    private static func addWalkingRouteCasingLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: casingLayerIdentifier) == nil else { return }
        let layer = MLNLineStyleLayer(identifier: casingLayerIdentifier, source: source)
        layer.lineColor = NSExpression(forConstantValue: UIColor.white)
        layer.lineOpacity = NSExpression(forConstantValue: 0.95)
        layer.lineWidth = NSExpression(forConstantValue: 7)
        layer.lineCap = NSExpression(forConstantValue: "round")
        layer.lineJoin = NSExpression(forConstantValue: "round")
        insertWalkingLayer(layer, into: style)
    }

    private static func addWalkingRouteLineLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: lineLayerIdentifier) == nil else { return }
        let layer = MLNLineStyleLayer(identifier: lineLayerIdentifier, source: source)
        layer.lineColor = NSExpression(forConstantValue: UIColor.systemBlue)
        layer.lineOpacity = NSExpression(forConstantValue: 0.95)
        layer.lineWidth = NSExpression(forConstantValue: 4)
        layer.lineDashPattern = NSExpression(forConstantValue: [0.4, 1.4])
        layer.lineCap = NSExpression(forConstantValue: "round")
        layer.lineJoin = NSExpression(forConstantValue: "round")
        insertWalkingLayer(layer, into: style)
    }

    private static func insertWalkingLayer(_ layer: MLNStyleLayer, into style: MLNStyle) {
        if let pickupLayer = style.layer(withIdentifier: "sxm-recommended-pickup-point") {
            style.insertLayer(layer, below: pickupLayer)
        } else if let vehicleLayer = style.layer(withIdentifier: "sxm-live-vehicles") {
            style.insertLayer(layer, below: vehicleLayer)
        } else {
            style.addLayer(layer)
        }
    }

    private static func shape(for coordinates: [CLLocationCoordinate2D]?) -> MLNShape {
        guard let coordinates,
              coordinates.count >= 2 else {
            return MLNShapeCollectionFeature(shapes: [])
        }
        let validCoordinates = coordinates.filter(CLLocationCoordinate2DIsValid)
        guard validCoordinates.count >= 2 else {
            return MLNShapeCollectionFeature(shapes: [])
        }
        var routeCoordinates = validCoordinates
        return MLNPolylineFeature(coordinates: &routeCoordinates, count: UInt(routeCoordinates.count))
    }
}
