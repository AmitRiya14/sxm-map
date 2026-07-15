import Foundation
import MapLibre
import UIKit
import CoreLocation

struct LiveVehicleLayerManager {
    private static let sourceIdentifier = "sxm-live-vehicle-source"
    private static let layerIdentifier = "sxm-live-vehicles"
    private static let selectedLayerIdentifier = "sxm-selected-live-vehicle"
    
    static func addOrUpdateVehicles(_ vehicles: [LiveVehicle], on style: MLNStyle, selectedRouteID: String?, selectedVehicleID: String?) {
        addOrUpdateVehicles(vehicles, on: style, selectedRouteIDs: selectedRouteID.map { [$0] } ?? [], selectedVehicleID: selectedVehicleID)
    }
    
    static func addOrUpdateVehicles(_ vehicles: [LiveVehicle], on style: MLNStyle, selectedRouteIDs: [String], selectedVehicleID: String?) {
        let vehicleSource = vehicleSourceIfNeeded(for: style)
        let vehicleShape = shapeCollection(for: vehicles)
        vehicleSource.shape = vehicleShape
        addVehicleLayerIfNeeded(to: style, source: vehicleSource)
        updateVehicleFilter(on: style, selectedRouteIDs: selectedRouteIDs, selectedVehicleID: selectedVehicleID)
        AppLogger.debug("Live vehicle update: \(vehicleShape.shapes.count) vehicle markers", category: .vehicle)
    }
    
    private static func vehicleSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource {
        if let existingSource = style.source(withIdentifier: sourceIdentifier) as? MLNShapeSource {
            return existingSource
        }
        
        if style.source(withIdentifier: sourceIdentifier) != nil {
            AppLogger.debug("Live vehicle source identifier is already used by a different source type: \(sourceIdentifier)", category: .vehicle)
            return MLNShapeSource(identifier: "\(sourceIdentifier)-unattached", shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        }
        
        let vehicleSource = MLNShapeSource(identifier: sourceIdentifier, shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(vehicleSource)
        AppLogger.debug("Live vehicle source added: \(sourceIdentifier)", category: .vehicle)
        return vehicleSource
    }
    
    private static func addVehicleLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: layerIdentifier) == nil else {
            addSelectedVehicleLayerIfNeeded(to: style, source: source)
            return
        }
        
        let vehicleLayer = MLNCircleStyleLayer(identifier: layerIdentifier, source: source)
        vehicleLayer.circleColor = NSExpression(forConstantValue: UIColor.systemOrange)
        vehicleLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
        vehicleLayer.circleStrokeWidth = NSExpression(forConstantValue: 2)
        vehicleLayer.circleRadius = NSExpression(forConstantValue: 8)
        
        if let pickupLayer = style.layer(withIdentifier: "sxm-pickup-points") {
            style.insertLayer(vehicleLayer, above: pickupLayer)
        } else {
            style.addLayer(vehicleLayer)
        }
        
        AppLogger.debug("Live vehicle layer added: \(layerIdentifier)", category: .vehicle)
        addSelectedVehicleLayerIfNeeded(to: style, source: source)
    }
    
    private static func addSelectedVehicleLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
        guard style.layer(withIdentifier: selectedLayerIdentifier) == nil else {
            return
        }
        
        let selectedLayer = MLNCircleStyleLayer(identifier: selectedLayerIdentifier, source: source)
        selectedLayer.circleColor = NSExpression(forConstantValue: UIColor.clear)
        selectedLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemBlue)
        selectedLayer.circleOpacity = NSExpression(forConstantValue: 0.0)
        selectedLayer.circleStrokeOpacity = NSExpression(forConstantValue: 0.0)
        selectedLayer.circleStrokeWidth = NSExpression(forConstantValue: 4)
        selectedLayer.circleRadius = NSExpression(forConstantValue: 12)
        
        if let vehicleLayer = style.layer(withIdentifier: layerIdentifier) {
            style.insertLayer(selectedLayer, above: vehicleLayer)
        } else {
            style.addLayer(selectedLayer)
        }
    }
    
    private static func updateVehicleFilter(on style: MLNStyle, selectedRouteIDs: [String], selectedVehicleID: String?) {
        guard let vehicleLayer = style.layer(withIdentifier: layerIdentifier) as? MLNCircleStyleLayer else {
            return
        }
        
        let cleanRouteIDs = selectedRouteIDs.filter { !$0.isEmpty }
        if !cleanRouteIDs.isEmpty {
            vehicleLayer.predicate = NSPredicate(format: "route_id IN %@", cleanRouteIDs)
        } else {
            vehicleLayer.predicate = nil
        }
        
        guard let selectedLayer = style.layer(withIdentifier: selectedLayerIdentifier) as? MLNCircleStyleLayer else {
            return
        }
        
        if let selectedVehicleID, !selectedVehicleID.isEmpty {
            selectedLayer.predicate = NSPredicate(format: "id == %@", selectedVehicleID)
            selectedLayer.circleOpacity = NSExpression(forConstantValue: 1.0)
            selectedLayer.circleStrokeOpacity = NSExpression(forConstantValue: 1.0)
        } else {
            selectedLayer.predicate = nil
            selectedLayer.circleOpacity = NSExpression(forConstantValue: 0.0)
            selectedLayer.circleStrokeOpacity = NSExpression(forConstantValue: 0.0)
        }
    }
    
    private static func shapeCollection(for vehicles: [LiveVehicle]) -> MLNShapeCollectionFeature {
        let vehicleFeatures = vehicles.compactMap { vehicle -> MLNPointFeature? in
            let coordinate = CLLocationCoordinate2D(latitude: vehicle.latitude, longitude: vehicle.longitude)
            guard CLLocationCoordinate2DIsValid(coordinate) else {
                return nil
            }
            
            let feature = MLNPointFeature()
            feature.coordinate = coordinate
            feature.attributes = [
                "id": vehicle.id,
                "vehicle_id": vehicle.vehicleID,
                "public_vehicle_code": vehicle.publicVehicleCode,
                "route_id": vehicle.routeID,
                "latitude": vehicle.latitude,
                "longitude": vehicle.longitude,
                "heading": vehicle.heading,
                "speed_metres_per_second": vehicle.speedMetresPerSecond,
                "status": vehicle.status,
                "last_seen_at": vehicle.lastSeenAt.timeIntervalSince1970,
                "server_received_at": vehicle.serverReceivedAt?.timeIntervalSince1970 ?? 0,
                "trip_id": vehicle.tripID ?? "",
                "is_stale": vehicle.isStale
            ]
            return feature
        }
        
        return MLNShapeCollectionFeature(shapes: vehicleFeatures)
    }
}
