import SwiftUI
import MapLibre
import CoreLocation
import Combine
import MapKit

// 1. This tells Xcode how to draw the map canvas using MapLibre
struct SXMMapView: UIViewRepresentable {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject var passengerLocationManager: PassengerLocationManager
    @ObservedObject var liveVehicleService: LiveVehicleServiceStore
    let selectedRouteID: String?
    let selectedRouteIDs: [String]
    let selectedVehicleID: String?
    let followsSelectedVehicle: Bool
    let recommendedPickupPoint: PickupPoint?
    let transferPoint: PickupPoint?
    let busJourneySegments: [[CLLocationCoordinate2D]]
    let walkingRoute: WalkingRoute?
    let destinationWalkingRoute: WalkingRoute?
    let previewWalkingRoutes: [WalkingRoute]
    let destinationCoordinate: CLLocationCoordinate2D?
    let walkingRouteProgress: WalkingRouteProgress?
    let walkingRouteOriginCoordinate: CLLocationCoordinate2D?
    let walkingStartDraftCoordinate: CLLocationCoordinate2D?
    let isAdjustingWalkingStart: Bool
    let centerOnUserRequestID: UUID?
    let fitTripRequestID: UUID?
    let isReviewingRouteOptions: Bool
    let passengerLocation: CLLocation?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> MLNMapView {
        // CARTO Positron is a quiet light basemap that keeps colored overlays readable.
        let styleURL = URL(string: MapConfiguration.styleURLString)

        let mapView = MLNMapView(frame: .zero, styleURL: styleURL)
        mapView.minimumZoomLevel = MapConfiguration.minimumZoomLevel
        mapView.maximumZoomLevel = MapConfiguration.maximumZoomLevel

        // CRITICAL FIX: Forces the map to fill the screen, preventing the SwiftUI blank screen bug
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        mapView.delegate = context.coordinator
        context.coordinator.addPickupTapGestureRecognizerIfNeeded(to: mapView)

        // Center the camera viewport directly over Sint Maarten
        mapView.setCenter(CLLocationCoordinate2D(latitude: MapConfiguration.initialLatitude,
                                                 longitude: MapConfiguration.initialLongitude),
                          zoomLevel: MapConfiguration.initialZoomLevel,
                          animated: false)

        return mapView
    }

    func updateUIView(_ uiView: MLNMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.enableUserLocationIfPermitted(on: uiView)
        context.coordinator.handleCenterOnUserRequestIfNeeded(on: uiView)
        context.coordinator.followSelectedVehicleIfNeeded(on: uiView)
        context.coordinator.handlePlaceCameraRequestIfNeeded(on: uiView)

        guard let style = uiView.style else {
            return
        }

        context.coordinator.applyNetworkDataIfNeeded(on: style)
        context.coordinator.applyRouteHighlightIfNeeded(on: style)
        context.coordinator.applyPickupFilterIfNeeded(on: style)
        context.coordinator.applyRecommendedPickupIfNeeded(on: style)
        context.coordinator.applyBusJourneySegmentIfNeeded(on: style)
        context.coordinator.applyWalkingRouteIfNeeded(on: style)
        context.coordinator.applyDestinationWalkingRouteIfNeeded(on: style)
        context.coordinator.applyPreviewWalkingRoutesIfNeeded(on: style)
        context.coordinator.applyDestinationMarkerIfNeeded(on: style)
        context.coordinator.applyWalkingStartIfNeeded(on: style)
        context.coordinator.applyUserLocationLabelIfNeeded(on: style)
        context.coordinator.applyVehicleLayerIfNeeded(on: style)
        context.coordinator.applyPlaceSearchMarkersIfNeeded(on: style)
        context.coordinator.handleFitTripRequestIfNeeded(on: uiView)
    }
}

    // 2. The Coordinator waits for the map to finish loading
    class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: SXMMapView

        private let sourceID = MapConfiguration.pmtilesSourceIdentifier
        private let roadLayerID = MapConfiguration.pmtilesRoadLayerIdentifier
        private let pickupPointLayerID = "sxm-pickup-points"
        private let liveVehicleLayerID = "sxm-live-vehicles"
        private let walkingStartSourceID = "sxm-walking-start-source"
        private let walkingStartCircleLayerID = "sxm-walking-start-circle"
        private let walkingStartLabelLayerID = "sxm-walking-start-label"
        private let userLocationLabelSourceID = "sxm-user-location-label-source"
        private let userLocationLabelLayerID = "sxm-user-location-label"
        private let placeSearchSourceID = "sxm-place-search-results"
        private let placeSearchLayerID = "sxm-place-search-results-layer"
        private weak var pickupTapGestureRecognizer: UITapGestureRecognizer?
        private var hasConfiguredUserLocation = false
        private var lastHandledCenterOnUserRequestID: UUID?
        private var lastRouteHighlightKey: String?
        private var lastPickupFilterKey: String?
        private var lastRecommendedPickupKey: String?
        private var lastBusJourneySegmentKey: String?
        private var lastWalkingRouteKey: String?
        private var lastDestinationWalkingRouteKey: String?
        private var lastPreviewWalkingRoutesKey: String?
        private var lastDestinationMarkerKey: String?
        private var lastWalkingStartKey: String?
        private var lastUserLocationLabelKey: String?
        private var lastVehicleLayerKey: String?
        private var lastHandledFitTripRequestID: UUID?
        private var lastFollowedVehicleKey: String?
        private var lastNetworkDataVersion: String?
        private var lastPlaceSearchKey: String?
        private var lastPlaceCameraRequestID: UUID?

        init(_ parent: SXMMapView) {
            self.parent = parent
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            AppLogger.debug("Map style loaded", category: .map)
            resetAppliedMapState()

            guard let customSource = addPMTilesSourceIfNeeded(to: style) else {
                return
            }

            addRoadLayerIfNeeded(to: style, source: customSource)
            BusRouteLayerManager.addRouteLayersIfNeeded(to: style)
            PickupPointLayerManager.addPickupPointsIfNeeded(to: style)
            applyNetworkDataIfNeeded(on: style)
            applyRouteHighlightIfNeeded(on: style)
            applyPickupFilterIfNeeded(on: style)
            applyRecommendedPickupIfNeeded(on: style)
            applyBusJourneySegmentIfNeeded(on: style)
            applyWalkingRouteIfNeeded(on: style)
            applyDestinationWalkingRouteIfNeeded(on: style)
            applyPreviewWalkingRoutesIfNeeded(on: style)
            applyDestinationMarkerIfNeeded(on: style)
            applyWalkingStartIfNeeded(on: style)
            applyUserLocationLabelIfNeeded(on: style)
            applyVehicleLayerIfNeeded(on: style)
            applyPlaceSearchMarkersIfNeeded(on: style)
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
            AppLogger.debug("Map failed to load: \(error.localizedDescription)", category: .map)
        }

        func applyRouteHighlightIfNeeded(on style: MLNStyle) {
            let key = routeStateKey
            guard key != lastRouteHighlightKey else {
                return
            }

            BusRouteLayerManager.updateRouteHighlight(
                on: style,
                selectedRouteIDs: parent.selectedRouteIDs,
                activeRouteID: parent.selectedRouteID
            )
            lastRouteHighlightKey = key
        }

        func applyNetworkDataIfNeeded(on style: MLNStyle) {
            guard parent.viewModel.networkDataVersion != lastNetworkDataVersion else { return }
            BusRouteLayerManager.updateRouteData(routes: parent.viewModel.availableRoutes, geometries: parent.viewModel.routeGeometries, on: style)
            PickupPointLayerManager.updatePickupPointData(parent.viewModel.pickupPoints, on: style)
            lastNetworkDataVersion = parent.viewModel.networkDataVersion
            lastRouteHighlightKey = nil
            lastPickupFilterKey = nil
        }

        func applyPickupFilterIfNeeded(on style: MLNStyle) {
            let key = routeStateKey
            guard key != lastPickupFilterKey else {
                return
            }

            PickupPointLayerManager.updatePickupPointFilter(on: style, selectedRouteIDs: parent.selectedRouteIDs)
            lastPickupFilterKey = key
        }

        func applyVehicleLayerIfNeeded(on style: MLNStyle) {
            let key = vehicleLayerStateKey
            guard key != lastVehicleLayerKey else {
                return
            }

            LiveVehicleLayerManager.addOrUpdateVehicles(
                parent.liveVehicleService.vehicles,
                on: style,
                selectedRouteIDs: parent.selectedRouteIDs,
                selectedVehicleID: parent.selectedVehicleID
            )
            lastVehicleLayerKey = key
        }

        func applyPlaceSearchMarkersIfNeeded(on style: MLNStyle) {
            let selectedID = parent.viewModel.selectedPlaceSearchResult?.id
            let key = parent.viewModel.placeSearchResults.map { "\($0.id)|\($0.latitude)|\($0.longitude)" }.joined(separator: ";") + "#\(selectedID ?? "")"
            guard key != lastPlaceSearchKey else { return }
            let source: MLNShapeSource
            if let existing = style.source(withIdentifier: placeSearchSourceID) as? MLNShapeSource { source = existing }
            else { source = MLNShapeSource(identifier: placeSearchSourceID, shape: nil, options: nil); style.addSource(source) }
            if style.layer(withIdentifier: placeSearchLayerID) == nil {
                let layer = MLNCircleStyleLayer(identifier: placeSearchLayerID, source: source)
                layer.circleColor = NSExpression(forConditional: NSPredicate(format: "selected == YES"), trueExpression: NSExpression(forConstantValue: UIColor.systemPurple), falseExpression: NSExpression(forConstantValue: UIColor.systemTeal))
                layer.circleRadius = NSExpression(forConditional: NSPredicate(format: "selected == YES"), trueExpression: NSExpression(forConstantValue: 10), falseExpression: NSExpression(forConstantValue: 7))
                layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.white); layer.circleStrokeWidth = NSExpression(forConstantValue: 2.5)
                style.addLayer(layer)
            }
            let features = parent.viewModel.placeSearchResults.map { result -> MLNPointFeature in
                let feature = MLNPointFeature(); feature.coordinate = result.coordinate; feature.attributes = ["id": result.id, "selected": result.id == selectedID]; return feature
            }
            source.shape = MLNShapeCollectionFeature(shapes: features)
            lastPlaceSearchKey = key
        }

        func handlePlaceCameraRequestIfNeeded(on mapView: MLNMapView) {
            guard let requestID = parent.viewModel.placeCameraRequestID, requestID != lastPlaceCameraRequestID,
                  let place = parent.viewModel.selectedPlaceSearchResult else { return }
            lastPlaceCameraRequestID = requestID
            mapView.setCenter(place.coordinate, zoomLevel: 16, animated: true)
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            let bounds = mapView.visibleCoordinateBounds
            let region = MKCoordinateRegion(center: mapView.centerCoordinate, span: MKCoordinateSpan(latitudeDelta: abs(bounds.ne.latitude - bounds.sw.latitude), longitudeDelta: abs(bounds.ne.longitude - bounds.sw.longitude)))
            parent.viewModel.updateVisibleMapRegion(region)
        }

        func applyRecommendedPickupIfNeeded(on style: MLNStyle) {
            let key = [
                parent.recommendedPickupPoint?.id ?? "",
                parent.transferPoint?.id ?? ""
            ].joined(separator: "#")
            guard key != lastRecommendedPickupKey else {
                return
            }

            PickupPointLayerManager.updateRecommendedPickupPoint(parent.recommendedPickupPoint, on: style)
            PickupPointLayerManager.updateTransferPickupPoint(parent.transferPoint, on: style)
            lastRecommendedPickupKey = key
        }

        func applyBusJourneySegmentIfNeeded(on style: MLNStyle) {
            let key = parent.busJourneySegments
                .map { segment in
                    segment.map { "\($0.latitude),\($0.longitude)" }.joined(separator: ";")
                }
                .joined(separator: "#")
            guard key != lastBusJourneySegmentKey else { return }
            BusJourneySegmentLayerManager.addOrUpdate(parent.busJourneySegments, on: style)
            lastBusJourneySegmentKey = key
        }

        func applyWalkingRouteIfNeeded(on style: MLNStyle) {
            let key = walkingRouteStateKey
            guard key != lastWalkingRouteKey else {
                return
            }

            WalkingRouteLayerManager.addOrUpdateWalkingRoute(parent.walkingRoute, progress: parent.walkingRouteProgress, on: style)
            lastWalkingRouteKey = key
        }

        func applyDestinationWalkingRouteIfNeeded(on style: MLNStyle) {
            let key = parent.destinationWalkingRoute?.coordinates.map { "\($0.latitude),\($0.longitude)" }.joined(separator: "|") ?? "none"
            guard key != lastDestinationWalkingRouteKey else { return }
            DestinationWalkingRouteLayerManager.update(parent.destinationWalkingRoute, on: style)
            lastDestinationWalkingRouteKey = key
        }

        func applyPreviewWalkingRoutesIfNeeded(on style: MLNStyle) {
            let key = parent.previewWalkingRoutes
                .map { route in
                    route.coordinates.map { "\($0.latitude),\($0.longitude)" }.joined(separator: "|")
                }
                .joined(separator: "#")
            guard key != lastPreviewWalkingRoutesKey else { return }
            DestinationWalkingRouteLayerManager.updatePreview(parent.previewWalkingRoutes, on: style)
            lastPreviewWalkingRoutesKey = key
        }

        func applyDestinationMarkerIfNeeded(on style: MLNStyle) {
            let sourceID = "sxm-trip-destination-source"
            let layerID = "sxm-trip-destination-circle"
            let key = parent.destinationCoordinate.map { "\($0.latitude),\($0.longitude)" } ?? "none"
            guard key != lastDestinationMarkerKey else { return }
            let source: MLNShapeSource
            if let existing = style.source(withIdentifier: sourceID) as? MLNShapeSource {
                source = existing
            } else {
                source = MLNShapeSource(identifier: sourceID, shape: nil, options: nil)
                style.addSource(source)
            }
            if style.layer(withIdentifier: layerID) == nil {
                let layer = MLNCircleStyleLayer(identifier: layerID, source: source)
                layer.circleColor = NSExpression(forConstantValue: UIColor.systemPurple)
                layer.circleRadius = NSExpression(forConstantValue: 10)
                layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
                layer.circleStrokeWidth = NSExpression(forConstantValue: 3)
                style.addLayer(layer)
            }
            if let coordinate = parent.destinationCoordinate, CLLocationCoordinate2DIsValid(coordinate) {
                let feature = MLNPointFeature()
                feature.coordinate = coordinate
                source.shape = feature
            } else {
                source.shape = nil
            }
            lastDestinationMarkerKey = key
        }

        func applyWalkingStartIfNeeded(on style: MLNStyle) {
            let key = walkingStartStateKey
            guard key != lastWalkingStartKey else {
                return
            }
            guard let source = walkingStartSourceIfNeeded(for: style) else {
                return
            }
            addWalkingStartCircleLayerIfNeeded(to: style, source: source)
            addWalkingStartLabelLayerIfNeeded(to: style, source: source)
            source.shape = walkingStartShape
            lastWalkingStartKey = key
        }

        func applyUserLocationLabelIfNeeded(on style: MLNStyle) {
            let key = userLocationLabelStateKey
            guard key != lastUserLocationLabelKey else {
                return
            }
            guard let source = userLocationLabelSourceIfNeeded(for: style) else {
                return
            }
            addUserLocationLabelLayerIfNeeded(to: style, source: source)
            source.shape = userLocationLabelShape
            lastUserLocationLabelKey = key
        }

        private func resetAppliedMapState() {
            lastRouteHighlightKey = nil
            lastPickupFilterKey = nil
            lastRecommendedPickupKey = nil
            lastBusJourneySegmentKey = nil
            lastWalkingRouteKey = nil
            lastDestinationWalkingRouteKey = nil
            lastPreviewWalkingRoutesKey = nil
            lastDestinationMarkerKey = nil
            lastWalkingStartKey = nil
            lastUserLocationLabelKey = nil
            lastVehicleLayerKey = nil
            lastNetworkDataVersion = nil
        }

        private var routeStateKey: String {
            [
                parent.selectedRouteID ?? "",
                parent.selectedRouteIDs.joined(separator: ",")
            ].joined(separator: "#")
        }

        private var vehicleLayerStateKey: String {
            let vehiclesKey = parent.liveVehicleService.vehicles
                .map { vehicle in
                    [
                        vehicle.id,
                        vehicle.routeID,
                        String(format: "%.7f", vehicle.latitude),
                        String(format: "%.7f", vehicle.longitude),
                        String(format: "%.2f", vehicle.heading),
                        String(format: "%.2f", vehicle.speedMetresPerSecond),
                        vehicle.status,
                        String(vehicle.lastSeenAt.timeIntervalSince1970)
                    ].joined(separator: "|")
                }
                .joined(separator: ";")

            return [
                routeStateKey,
                parent.selectedVehicleID ?? "",
                vehiclesKey
            ].joined(separator: "#")
        }

        private var walkingRouteStateKey: String {
            guard let walkingRoute = parent.walkingRoute else {
                return "none"
            }
            return [
                walkingRoute.source.rawValue,
                walkingRoute.availability.rawValue,
                String(format: "%.1f", walkingRoute.distanceMetres),
                String(format: "%.1f", parent.walkingRouteProgress?.progressDistanceMetres ?? -1),
                walkingRoute.coordinates.map { coordinate in
                    String(format: "%.6f,%.6f", coordinate.latitude, coordinate.longitude)
                }.joined(separator: "|")
            ].joined(separator: "#")
        }

        private var walkingStartStateKey: String {
            guard let coordinate = visibleWalkingStartCoordinate else {
                return "none"
            }
            return [
                parent.isAdjustingWalkingStart ? "adjusting" : "confirmed",
                String(format: "%.6f", coordinate.latitude),
                String(format: "%.6f", coordinate.longitude)
            ].joined(separator: "#")
        }

        private var userLocationLabelStateKey: String {
            guard parent.isAdjustingWalkingStart,
                  let coordinate = parent.passengerLocation?.coordinate,
                  CLLocationCoordinate2DIsValid(coordinate) else {
                return "none"
            }
            return [
                String(format: "%.6f", coordinate.latitude),
                String(format: "%.6f", coordinate.longitude)
            ].joined(separator: "#")
        }

        private var visibleWalkingStartCoordinate: CLLocationCoordinate2D? {
            if parent.isAdjustingWalkingStart {
                return parent.walkingStartDraftCoordinate ?? parent.passengerLocation?.coordinate
            }
            return parent.walkingRouteOriginCoordinate
        }

        private var walkingStartShape: MLNShape {
            guard let coordinate = visibleWalkingStartCoordinate,
                  CLLocationCoordinate2DIsValid(coordinate) else {
                return MLNShapeCollectionFeature(shapes: [])
            }
            let feature = MLNPointFeature()
            feature.coordinate = coordinate
            feature.attributes = ["label": "Walking start"]
            return feature
        }

        private var userLocationLabelShape: MLNShape {
            guard parent.isAdjustingWalkingStart,
                  let coordinate = parent.passengerLocation?.coordinate,
                  CLLocationCoordinate2DIsValid(coordinate) else {
                return MLNShapeCollectionFeature(shapes: [])
            }
            let feature = MLNPointFeature()
            feature.coordinate = coordinate
            feature.attributes = ["label": "Your location"]
            return feature
        }

        func handleFitTripRequestIfNeeded(on mapView: MLNMapView) {
            guard let requestID = parent.fitTripRequestID,
                  requestID != lastHandledFitTripRequestID else {
                return
            }

            lastHandledFitTripRequestID = requestID

            if parent.isReviewingRouteOptions {
                var previewCoordinates: [CLLocationCoordinate2D] = []
                if let passengerCoordinate = parent.passengerLocation?.coordinate,
                   CLLocationCoordinate2DIsValid(passengerCoordinate) {
                    previewCoordinates.append(passengerCoordinate)
                }
                previewCoordinates.append(contentsOf: parent.previewWalkingRoutes.flatMap(\.coordinates))
                previewCoordinates.append(contentsOf: parent.busJourneySegments.flatMap { $0 })
                if let destinationCoordinate = parent.destinationCoordinate,
                   CLLocationCoordinate2DIsValid(destinationCoordinate) {
                    previewCoordinates.append(destinationCoordinate)
                }
                if previewCoordinates.count >= 2 {
                    fitMap(mapView, to: previewCoordinates)
                } else if let coordinate = previewCoordinates.first {
                    mapView.setCenter(coordinate, zoomLevel: 14.5, animated: true)
                }
                return
            }

            if parent.recommendedPickupPoint == nil,
               let selectedRouteID = parent.selectedRouteID,
               let routeCoordinates = parent.viewModel.routeGeometries[selectedRouteID]?.coordinates,
               routeCoordinates.count >= 2 {
                fitMap(mapView, to: routeCoordinates)
                return
            }

            guard let pickupPoint = parent.recommendedPickupPoint else {
                return
            }

            let pickupCoordinate = CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
            guard CLLocationCoordinate2DIsValid(pickupCoordinate) else {
                return
            }

            guard let passengerLocation = parent.passengerLocation,
                  CLLocationCoordinate2DIsValid(passengerLocation.coordinate) else {
                mapView.setCenter(pickupCoordinate, zoomLevel: 14.5, animated: true)
                return
            }

            let routeCoordinates = parent.walkingRoute?.coordinates.filter(CLLocationCoordinate2DIsValid) ?? []
            let startCoordinate = visibleWalkingStartCoordinate
            let fitCoordinates = [passengerLocation.coordinate, pickupCoordinate, startCoordinate].compactMap { $0 } + routeCoordinates
            if fitCoordinates.count >= 2 {
                fitMap(mapView, to: fitCoordinates)
                return
            }

            let midpoint = CLLocationCoordinate2D(
                latitude: (passengerLocation.coordinate.latitude + pickupCoordinate.latitude) / 2,
                longitude: (passengerLocation.coordinate.longitude + pickupCoordinate.longitude) / 2
            )
            let distance = passengerLocation.distance(from: CLLocation(latitude: pickupCoordinate.latitude, longitude: pickupCoordinate.longitude))
            mapView.setCenter(midpoint, zoomLevel: zoomLevel(for: distance), animated: true)
        }

        private func fitMap(_ mapView: MLNMapView, to coordinates: [CLLocationCoordinate2D]) {
            let validCoordinates = coordinates.filter(CLLocationCoordinate2DIsValid)
            guard let first = validCoordinates.first else {
                return
            }
            var southwest = first
            var northeast = first
            for coordinate in validCoordinates.dropFirst() {
                southwest.latitude = min(southwest.latitude, coordinate.latitude)
                southwest.longitude = min(southwest.longitude, coordinate.longitude)
                northeast.latitude = max(northeast.latitude, coordinate.latitude)
                northeast.longitude = max(northeast.longitude, coordinate.longitude)
            }
            let bounds = MLNCoordinateBounds(sw: southwest, ne: northeast)
            mapView.setVisibleCoordinateBounds(
                bounds,
                edgePadding: UIEdgeInsets(
                    top: 110,
                    left: 36,
                    bottom: parent.isReviewingRouteOptions ? 360 : 180,
                    right: 36
                ),
                animated: true,
                completionHandler: nil
            )
        }

        private func zoomLevel(for distance: CLLocationDistance) -> Double {
            switch distance {
            case 0..<400:
                return 15.5
            case 400..<1_000:
                return 14.5
            case 1_000..<2_500:
                return 13.5
            default:
                return 12.5
            }
        }

        func enableUserLocationIfPermitted(on mapView: MLNMapView) {
            let authorizationStatus = parent.passengerLocationManager.authorizationStatus
            guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else {
                return
            }

            if !hasConfiguredUserLocation || !mapView.showsUserLocation {
                mapView.showsUserLocation = true
                hasConfiguredUserLocation = true
                AppLogger.debug("Map user-location display enabled", category: .location)
    }
}



        func handleCenterOnUserRequestIfNeeded(on mapView: MLNMapView) {
            guard let requestID = parent.centerOnUserRequestID,
                  requestID != lastHandledCenterOnUserRequestID else {
                return
            }

            lastHandledCenterOnUserRequestID = requestID

            guard let location = parent.passengerLocation,
                  CLLocationCoordinate2DIsValid(location.coordinate) else {
                return
            }

            mapView.setCenter(location.coordinate, zoomLevel: MapConfiguration.userLocationZoomLevel, animated: true)
        }

        func followSelectedVehicleIfNeeded(on mapView: MLNMapView) {
            guard parent.followsSelectedVehicle,
                  let selectedID = parent.selectedVehicleID,
                  let vehicle = parent.liveVehicleService.vehicles.first(where: { $0.id == selectedID }) else {
                lastFollowedVehicleKey = nil
                return
            }
            let key = "\(vehicle.id)|\(vehicle.latitude)|\(vehicle.longitude)|\(vehicle.lastSeenAt.timeIntervalSince1970)"
            guard key != lastFollowedVehicleKey else { return }
            lastFollowedVehicleKey = key
            mapView.setCenter(CLLocationCoordinate2D(latitude: vehicle.latitude, longitude: vehicle.longitude), zoomLevel: max(mapView.zoomLevel, 15), animated: true)
        }

        func addPickupTapGestureRecognizerIfNeeded(to mapView: MLNMapView) {
            if let pickupTapGestureRecognizer,
               mapView.gestureRecognizers?.contains(pickupTapGestureRecognizer) == true {
                return
            }

            let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleMapTap(_:)))
            tapGestureRecognizer.cancelsTouchesInView = false
            mapView.addGestureRecognizer(tapGestureRecognizer)
            pickupTapGestureRecognizer = tapGestureRecognizer
        }

        @objc private func handleMapTap(_ gestureRecognizer: UITapGestureRecognizer) {
            guard gestureRecognizer.state == .ended,
                  let mapView = gestureRecognizer.view as? MLNMapView else {
                return
            }

            let tapPoint = gestureRecognizer.location(in: mapView)
            if parent.isAdjustingWalkingStart {
                let coordinate = mapView.convert(tapPoint, toCoordinateFrom: mapView)
                parent.viewModel.moveWalkingStartDraft(to: coordinate)
                return
            }

            let vehicleFeatures = mapView.visibleFeatures(at: tapPoint, styleLayerIdentifiers: Set([liveVehicleLayerID]))
            if let feature = vehicleFeatures.first,
               let vehicle = liveVehicle(from: feature) {
                parent.viewModel.selectVehicle(vehicle)
                return
            }

            let features = mapView.visibleFeatures(at: tapPoint, styleLayerIdentifiers: Set([pickupPointLayerID]))

            guard let feature = features.first,
                  let pickupPoint = pickupPoint(from: feature) else {
                return
            }

            parent.viewModel.selectedPickupPoint = pickupPoint
        }

        private func walkingStartSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
            if let existingSource = style.source(withIdentifier: walkingStartSourceID) as? MLNShapeSource {
                return existingSource
            }
            if style.source(withIdentifier: walkingStartSourceID) != nil {
                return nil
            }
            let source = MLNShapeSource(identifier: walkingStartSourceID, shape: MLNShapeCollectionFeature(shapes: []), options: nil)
            style.addSource(source)
            return source
        }

        private func addWalkingStartCircleLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
            guard style.layer(withIdentifier: walkingStartCircleLayerID) == nil else { return }
            let layer = MLNCircleStyleLayer(identifier: walkingStartCircleLayerID, source: source)
            layer.circleColor = NSExpression(forConstantValue: UIColor.systemOrange)
            layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
            layer.circleStrokeWidth = NSExpression(forConstantValue: 3)
            layer.circleRadius = NSExpression(forConstantValue: parent.isAdjustingWalkingStart ? 10 : 8)
            style.addLayer(layer)
        }

        private func addWalkingStartLabelLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
            guard style.layer(withIdentifier: walkingStartLabelLayerID) == nil else { return }
            let layer = MLNSymbolStyleLayer(identifier: walkingStartLabelLayerID, source: source)
            layer.text = NSExpression(forKeyPath: "label")
            layer.textColor = NSExpression(forConstantValue: UIColor.black)
            layer.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            layer.textHaloWidth = NSExpression(forConstantValue: 1.5)
            layer.textFontSize = NSExpression(forConstantValue: 12)
            layer.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.4)))
            layer.textAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(layer)
        }

        private func userLocationLabelSourceIfNeeded(for style: MLNStyle) -> MLNShapeSource? {
            if let existingSource = style.source(withIdentifier: userLocationLabelSourceID) as? MLNShapeSource {
                return existingSource
            }
            if style.source(withIdentifier: userLocationLabelSourceID) != nil {
                return nil
            }
            let source = MLNShapeSource(identifier: userLocationLabelSourceID, shape: MLNShapeCollectionFeature(shapes: []), options: nil)
            style.addSource(source)
            return source
        }

        private func addUserLocationLabelLayerIfNeeded(to style: MLNStyle, source: MLNShapeSource) {
            guard style.layer(withIdentifier: userLocationLabelLayerID) == nil else { return }
            let layer = MLNSymbolStyleLayer(identifier: userLocationLabelLayerID, source: source)
            layer.text = NSExpression(forKeyPath: "label")
            layer.textColor = NSExpression(forConstantValue: UIColor.systemBlue)
            layer.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            layer.textHaloWidth = NSExpression(forConstantValue: 1.5)
            layer.textFontSize = NSExpression(forConstantValue: 12)
            layer.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: -1.4)))
            layer.textAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(layer)
        }

        private func liveVehicle(from feature: MLNFeature) -> LiveVehicle? {
            guard let pointFeature = feature as? MLNPointFeature else {
                AppLogger.debug("Tapped vehicle feature does not contain point geometry", category: .vehicle)
                return nil
            }

            let attributes = feature.attributes
            let vehicleID = stringValue(for: "vehicle_id", in: attributes)
            let coordinate = pointFeature.coordinate
            guard !vehicleID.isEmpty,
                  CLLocationCoordinate2DIsValid(coordinate) else {
                return nil
            }

            let lastSeenTimestamp = doubleValue(for: "last_seen_at", in: attributes)
            return LiveVehicle(
                id: stringValue(for: "id", in: attributes).isEmpty ? vehicleID : stringValue(for: "id", in: attributes),
                vehicleID: vehicleID,
                publicVehicleCode: stringValue(for: "public_vehicle_code", in: attributes),
                routeID: stringValue(for: "route_id", in: attributes),
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                heading: doubleValue(for: "heading", in: attributes),
                speedMetresPerSecond: doubleValue(for: "speed_metres_per_second", in: attributes),
                status: stringValue(for: "status", in: attributes),
                lastSeenAt: Date(timeIntervalSince1970: lastSeenTimestamp),
                serverReceivedAt: optionalDate(from: doubleValue(for: "server_received_at", in: attributes)),
                tripID: stringValue(for: "trip_id", in: attributes).isEmpty ? nil : stringValue(for: "trip_id", in: attributes)
            )
        }

        private func optionalDate(from timestamp: Double) -> Date? {
            guard timestamp > 0 else {
                return nil
            }
            return Date(timeIntervalSince1970: timestamp)
        }

        private func pickupPoint(from feature: MLNFeature) -> PickupPoint? {
            guard let pointFeature = feature as? MLNPointFeature else {
                AppLogger.debug("Tapped pickup feature does not contain point geometry", category: .pickup)
                return nil
            }

            let attributes = feature.attributes
            let pickupPointID = stringValue(for: "pickup_point_id", in: attributes)
            let name = stringValue(for: "name", in: attributes)
            let landmark = stringValue(for: "landmark", in: attributes)
            let routeIDs = stringArrayValue(for: "route_ids", in: attributes)
            let routeGroupIDs = stringArrayValue(for: "route_group_ids", in: attributes)
            let direction = stringValue(for: "direction", in: attributes)
            let isOfficialStop = boolValue(for: "is_official_stop", in: attributes)
            let isAccessible = boolValue(for: "is_accessible", in: attributes)
            let isActive = boolValue(for: "active", in: attributes)
            let coordinate = pointFeature.coordinate
            let stableID = pickupPointID.isEmpty ? "\(coordinate.latitude),\(coordinate.longitude)" : pickupPointID

            return PickupPoint(
                id: stableID,
                pickupPointID: pickupPointID,
                name: name,
                landmark: landmark,
                routeIDs: routeIDs,
                routeGroupIDs: routeGroupIDs,
                direction: direction,
                isOfficialStop: isOfficialStop,
                isAccessible: isAccessible,
                isActive: isActive,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
        }

        private func stringValue(for key: String, in attributes: [String: Any]) -> String {
            guard let value = attributes[key] else {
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

        private func stringArrayValue(for key: String, in attributes: [String: Any]) -> [String] {
            guard let value = attributes[key] else {
                return []
            }

            if let strings = value as? [String] {
                return strings
            }

            if let nsStrings = value as? [NSString] {
                return nsStrings.map { $0 as String }
            }

            if let array = value as? NSArray {
                return array.compactMap { item in
                    if let string = item as? String {
                        return string
                    }

                    if let string = item as? NSString {
                        return string as String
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

            if let string = value as? NSString {
                return [string as String]
            }

            return []
        }

        private func doubleValue(for key: String, in attributes: [String: Any]) -> Double {
            guard let value = attributes[key] else {
                return 0
            }

            if let double = value as? Double {
                return double
            }

            if let number = value as? NSNumber {
                return number.doubleValue
            }

            if let string = value as? String {
                return Double(string) ?? 0
            }

            if let string = value as? NSString {
                return Double(string as String) ?? 0
            }

            return 0
        }

        private func boolValue(for key: String, in attributes: [String: Any]) -> Bool {
            guard let value = attributes[key] else {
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

        private func boolValue(from string: String) -> Bool {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1":
                return true
            default:
                return false
            }
        }

        private func addPMTilesSourceIfNeeded(to style: MLNStyle) -> MLNVectorTileSource? {
            if let existingSource = style.source(withIdentifier: sourceID) as? MLNVectorTileSource {
                AppLogger.debug("PMTiles source already exists: \(sourceID)", category: .map)
                return existingSource
            }

            guard let pmtilesFormattedURL = URL(string: "pmtiles://\(MapConfiguration.pmtilesURLString)") else {
                AppLogger.debug("Map failed to load: invalid PMTiles URL", category: .map)
                return nil
            }

            let customSource = MLNVectorTileSource(identifier: sourceID, configurationURL: pmtilesFormattedURL)
            style.addSource(customSource)
            AppLogger.debug("PMTiles source added: \(sourceID)", category: .map)

            return customSource
        }

        private func addRoadLayerIfNeeded(to style: MLNStyle, source: MLNVectorTileSource) {
            guard style.layer(withIdentifier: roadLayerID) == nil else {
                AppLogger.debug("Road layer already exists: \(roadLayerID)", category: .map)
                return
            }

            let roadLayer = MLNLineStyleLayer(identifier: roadLayerID, source: source)
            roadLayer.sourceLayerIdentifier = MapConfiguration.roadsSourceLayerIdentifier

            // If no roads appear, temporarily remove this predicate. The PMTiles metadata says
            // roads have a string field named "kind", but the actual feature values may differ.
            roadLayer.predicate = NSPredicate(format: "kind IN %@", MapConfiguration.roadFilterValues)

            roadLayer.lineColor = NSExpression(forConstantValue: UIColor.systemBlue)
            roadLayer.lineOpacity = NSExpression(forConstantValue: 0.85)
            roadLayer.lineWidth = NSExpression(
                forMLNInterpolating: NSExpression(forKeyPath: "zoomLevel"),
                curveType: .linear,
                parameters: nil,
                stops: NSExpression(forConstantValue: MapConfiguration.roadWidthZoomStops)
            )

            style.addLayer(roadLayer)
            AppLogger.debug("Road layer added: \(roadLayerID)", category: .map)
        }
    }
