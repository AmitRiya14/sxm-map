import CoreLocation
import MapLibre
import UIKit

struct BusJourneySegmentLayerManager {
    private static let sourceIdentifier = "sxm-bus-journey-segment-source"
    private static let casingLayerIdentifier = "sxm-bus-journey-segment-casing"
    private static let lineLayerIdentifier = "sxm-bus-journey-segment-line"
    private static let endpointSourceIdentifier = "sxm-bus-journey-endpoints-source"
    private static let endpointLayerIdentifier = "sxm-bus-journey-endpoints"

    static func addOrUpdate(_ coordinates: [CLLocationCoordinate2D], on style: MLNStyle) {
        let source = shapeSource(identifier: sourceIdentifier, style: style)
        let endpointSource = shapeSource(identifier: endpointSourceIdentifier, style: style)
        addLayersIfNeeded(lineSource: source, endpointSource: endpointSource, style: style)

        guard coordinates.count >= 2 else {
            source.shape = MLNShapeCollectionFeature(shapes: [])
            endpointSource.shape = MLNShapeCollectionFeature(shapes: [])
            return
        }

        var validCoordinates = coordinates.filter(CLLocationCoordinate2DIsValid)
        guard validCoordinates.count >= 2 else { return }
        source.shape = MLNPolylineFeature(coordinates: &validCoordinates, count: UInt(validCoordinates.count))
        let boarding = MLNPointFeature()
        boarding.coordinate = validCoordinates[0]
        let exit = MLNPointFeature()
        exit.coordinate = validCoordinates[validCoordinates.count - 1]
        endpointSource.shape = MLNShapeCollectionFeature(shapes: [boarding, exit])
    }

    private static func shapeSource(identifier: String, style: MLNStyle) -> MLNShapeSource {
        if let source = style.source(withIdentifier: identifier) as? MLNShapeSource { return source }
        let source = MLNShapeSource(identifier: identifier, shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(source)
        return source
    }

    private static func addLayersIfNeeded(lineSource: MLNShapeSource, endpointSource: MLNShapeSource, style: MLNStyle) {
        if style.layer(withIdentifier: casingLayerIdentifier) == nil {
            let casing = MLNLineStyleLayer(identifier: casingLayerIdentifier, source: lineSource)
            casing.lineColor = NSExpression(forConstantValue: UIColor.white)
            casing.lineOpacity = NSExpression(forConstantValue: 0.95)
            casing.lineWidth = NSExpression(forConstantValue: 12)
            casing.lineCap = NSExpression(forConstantValue: "round")
            casing.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(casing)
        }
        if style.layer(withIdentifier: lineLayerIdentifier) == nil {
            let line = MLNLineStyleLayer(identifier: lineLayerIdentifier, source: lineSource)
            line.lineColor = NSExpression(forConstantValue: UIColor.systemBlue)
            line.lineOpacity = NSExpression(forConstantValue: 1.0)
            line.lineWidth = NSExpression(forConstantValue: 8)
            line.lineCap = NSExpression(forConstantValue: "round")
            line.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(line)
        }
        if style.layer(withIdentifier: endpointLayerIdentifier) == nil {
            let endpoints = MLNCircleStyleLayer(identifier: endpointLayerIdentifier, source: endpointSource)
            endpoints.circleColor = NSExpression(forConstantValue: UIColor.systemBlue)
            endpoints.circleRadius = NSExpression(forConstantValue: 7)
            endpoints.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
            endpoints.circleStrokeWidth = NSExpression(forConstantValue: 3)
            style.addLayer(endpoints)
        }
    }
}
