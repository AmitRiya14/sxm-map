import CoreLocation
import MapLibre
import UIKit

struct BusJourneySegmentLayerManager {
    private static let sourceIdentifier = "sxm-bus-journey-segment-source"
    private static let casingLayerIdentifier = "sxm-bus-journey-segment-casing"
    private static let lineLayerIdentifier = "sxm-bus-journey-segment-line"
    private static let endpointSourceIdentifier = "sxm-bus-journey-endpoints-source"
    private static let endpointLayerIdentifier = "sxm-bus-journey-endpoints"

    static func addOrUpdate(_ segments: [[CLLocationCoordinate2D]], on style: MLNStyle) {
        let source = shapeSource(identifier: sourceIdentifier, style: style)
        let endpointSource = shapeSource(identifier: endpointSourceIdentifier, style: style)
        addLayersIfNeeded(lineSource: source, endpointSource: endpointSource, style: style)

        let validSegments = segments
            .map { $0.filter(CLLocationCoordinate2DIsValid) }
            .filter { $0.count >= 2 }
        guard !validSegments.isEmpty else {
            source.shape = nil
            endpointSource.shape = nil
            return
        }

        let polylines: [MLNPolyline] = validSegments.map { coordinates in
            var mutableCoordinates = coordinates
            return MLNPolyline(
                coordinates: &mutableCoordinates,
                count: UInt(mutableCoordinates.count)
            )
        }
        source.shape = polylines.count == 1
            ? polylines[0]
            : MLNMultiPolyline(polylines: polylines)

        let endpoints: [MLNPointFeature] = validSegments.flatMap { coordinates in
            let boarding = MLNPointFeature()
            boarding.coordinate = coordinates[0]
            let exit = MLNPointFeature()
            exit.coordinate = coordinates[coordinates.count - 1]
            return [boarding, exit]
        }
        endpointSource.shape = MLNShapeCollectionFeature(shapes: endpoints)
    }

    private static func shapeSource(identifier: String, style: MLNStyle) -> MLNShapeSource {
        if let source = style.source(withIdentifier: identifier) as? MLNShapeSource { return source }
        let source = MLNShapeSource(identifier: identifier, shape: nil, options: nil)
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
