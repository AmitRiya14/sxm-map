import MapLibre
import UIKit

struct DestinationWalkingRouteLayerManager {
    private static let sourceID = "sxm-destination-walk-source"
    private static let casingID = "sxm-destination-walk-casing"
    private static let lineID = "sxm-destination-walk-line"
    static func update(_ route: WalkingRoute?, on style: MLNStyle) {
        let source: MLNShapeSource
        if let existing = style.source(withIdentifier: sourceID) as? MLNShapeSource { source = existing }
        else { source = MLNShapeSource(identifier: sourceID, shape: nil, options: nil); style.addSource(source) }
        if style.layer(withIdentifier: casingID) == nil { let layer = MLNLineStyleLayer(identifier: casingID, source: source); layer.lineColor = NSExpression(forConstantValue: UIColor.white); layer.lineWidth = NSExpression(forConstantValue: 9); layer.lineDashPattern = NSExpression(forConstantValue: [0.5, 1.4]); layer.lineCap = NSExpression(forConstantValue: "round"); layer.lineJoin = NSExpression(forConstantValue: "round"); style.addLayer(layer) }
        if style.layer(withIdentifier: lineID) == nil { let layer = MLNLineStyleLayer(identifier: lineID, source: source); layer.lineColor = NSExpression(forConstantValue: UIColor.systemBlue); layer.lineWidth = NSExpression(forConstantValue: 6); layer.lineDashPattern = NSExpression(forConstantValue: [0.5, 1.4]); layer.lineCap = NSExpression(forConstantValue: "round"); layer.lineJoin = NSExpression(forConstantValue: "round"); style.addLayer(layer) }
        let coordinates = route?.coordinates.filter(CLLocationCoordinate2DIsValid) ?? []
        source.shape = coordinates.count > 1 ? MLNPolyline(coordinates: coordinates, count: UInt(coordinates.count)) : nil
    }
}
