import Foundation
import Combine
import CoreLocation
import MapKit

private struct PreviewWalkingRequest {
    let origin: CLLocationCoordinate2D
    let destination: PickupPoint
}

@MainActor
final class MapViewModel: ObservableObject {
    @Published var selectedPickupPoint: PickupPoint? {
        didSet {
            recalculateETA()
        }
    }
    @Published var selectedVehicle: LiveVehicle?
    @Published var selectedRoute: BusRoute? {
        didSet {
            updateVisiblePickupPoints()
            recalculateNearestPickupPoint(force: true)
            recalculateETA()
        }
    }
    @Published var availableRoutes: [BusRoute]
    @Published private(set) var pickupPoints: [PickupPoint]
    @Published private(set) var visiblePickupPoints: [PickupPoint] = []
    @Published var isLoadingLiveVehicles = false
    @Published var userFacingErrorMessage: String?
    @Published var lastLiveVehicleUpdateTime: Date?
    @Published var centerOnUserRequestID: UUID?
    @Published var nearestPickupPoint: PickupPoint? {
        didSet {
            recalculateETA()
        }
    }
    @Published var nearestPickupPointDistanceMetres: CLLocationDistance?
    @Published var approachingVehicle: LiveVehicle?
    @Published var estimatedArrivalSeconds: TimeInterval?
    @Published var estimatedArrivalResult: VehicleETAResult?
    @Published var destinationSearchText = ""
    @Published var selectedDestination: Destination?
    @Published var isDestinationSearchPresented = false
    @Published var isRouteRecommendationsPresented = false
    @Published private(set) var routeRecommendations: [RouteRecommendation] = []
    @Published var selectedRecommendation: RouteRecommendation?
    @Published private(set) var previewedRecommendation: RouteRecommendation?
    @Published private(set) var previewWalkingRoutes: [WalkingRoute] = []
    @Published private(set) var isPreparingRoutePreview = false
    @Published private(set) var isPreviewingWalkingOnly = false
    @Published private(set) var activeJourneyLegIndex = 1
    @Published private(set) var recommendedPickupPoint: PickupPoint?
    @Published private(set) var transferPoint: PickupPoint?
    @Published private(set) var transferDeparturePickupPoint: PickupPoint?
    @Published private(set) var tripSelectionState: TripSelectionState = .none
    @Published private(set) var recommendationErrorMessage: String?
    @Published var fitTripRequestID: UUID?
    @Published private(set) var networkDataVersion = "bundled-demo-v1"
    @Published private(set) var networkSource: TransitNetworkSource = .bundled
    @Published private(set) var networkLastUpdatedAt: Date?
    @Published private(set) var networkErrorMessage: String?
    @Published private(set) var favoriteDestinationIDs: [String] = []
    @Published private(set) var favoriteRouteIDs: [String] = []
    @Published private(set) var recentDestinationIDs: [String] = []
    @Published private(set) var homeDestinationID: String?
    @Published private(set) var workDestinationID: String?
    @Published private(set) var isFollowingSelectedVehicle = false
    @Published private(set) var activePassengerJourney: PassengerJourney?
    @Published private(set) var walkingRouteToPickup: WalkingRoute?
    @Published private(set) var walkingRouteProgress: WalkingRouteProgress?
    @Published private(set) var isRecalculatingWalkingRoute = false
    @Published private(set) var walkingRerouteWarningMessage: String?
    @Published private(set) var walkingRouteOriginCoordinate: CLLocationCoordinate2D?
    @Published private(set) var walkingStartDraftCoordinate: CLLocationCoordinate2D?
    @Published private(set) var isAdjustingWalkingStart = false
    @Published var placeSearchResults: [PlaceSearchResult] = []
    @Published var selectedPlaceSearchResult: PlaceSearchResult?
    @Published var visibleMapRegion: MKCoordinateRegion?
    @Published var isChoosingDestinationOnMap = false
    @Published var placeCameraRequestID: UUID?
    @Published private(set) var walkingOnlyRoute: WalkingRoute?
    @Published private(set) var walkingOnlyProgress: WalkingRouteProgress?
    @Published private(set) var isLoadingWalkingOnlyRoute = false
    @Published private(set) var activeWalkingOnlyDestination: Destination?
    @Published private(set) var walkingRouteFromBusToDestination: WalkingRoute?
    @Published private(set) var walkingStartAdjustmentErrorMessage: String?

    private(set) var destinationCatalog: DestinationCatalog
    private var routeRecommendationService: RouteRecommendationService
    private(set) var routeGeometries: [String: RouteGeometry]
    private var latestLiveVehicles: [LiveVehicle] = []
    private var latestPassengerLocation: CLLocation?
    private var lastNearestCalculationLocation: CLLocation?
    private var lastNearestCalculationRouteID: String?
    private var lastRecommendationLocation: CLLocation?
    private var lastRecommendationVehicleSignature: String?
    private let passengerPreferencesStore: PassengerPreferencesStore
    private let passengerJourneyStore: PassengerJourneyStore
    private var walkingDirectionsProvider: WalkingDirectionsProviding
    private var walkingRouteRequestTask: Task<Void, Never>?
    private var destinationWalkingRouteRequestTask: Task<Void, Never>?
    private var previewWalkingRouteRequestTask: Task<Void, Never>?
    private var lastWalkingRouteRequestPickupID: String?
    private var lastWalkingRouteRequestLocation: CLLocation?
    private var lastWalkingRouteRequestOrigin: CLLocationCoordinate2D?
    private var lastWalkingRouteRequestDate: Date?
    private var furthestConfirmedWalkingProgressMetres: CLLocationDistance = 0
    private var walkingOffRouteCandidateCount = 0
    private var hasStartedWalkingRouteProgress = false
    private var walkingRerouteTask: Task<Void, Never>?
    private var lastWalkingRerouteDate: Date?
    private var lastWalkingRerouteOrigin: CLLocationCoordinate2D?
    private let walkingRouteMovementThresholdMetres: CLLocationDistance = 35
    private let walkingRouteRefreshCooldown: TimeInterval = 20
    private let maximumManualWalkingOriginDistanceMetres: CLLocationDistance = 250
    private let walkingProgressBackwardToleranceMetres: CLLocationDistance = 10
    private let walkingProgressMaximumAccuracyMetres: CLLocationAccuracy = 75
    private let walkingOffRouteBaseThresholdMetres: CLLocationDistance = 30
    private let walkingOffRouteRequiredUpdates = 3
    private let walkingRerouteCooldown: TimeInterval = 20
    private let walkingNearPickupDistanceMetres: CLLocationDistance = 25
    private let walkingStartedProgressThresholdMetres: CLLocationDistance = 15

    var selectedRouteID: String? {
        if isRouteRecommendationsPresented,
           !isPreviewingWalkingOnly,
           let previewedRecommendation {
            return previewedRecommendation.legs.first?.routeID
        }
        return selectedRoute?.routeID
    }

    var selectedRouteIDs: [String] {
        if isRouteRecommendationsPresented {
            if isPreviewingWalkingOnly {
                return []
            }
            if let previewedRecommendation {
                return previewedRecommendation.legs.map(\.routeID)
            }
        }

        if let selectedRecommendation {
            return selectedRecommendation.legs.map(\.routeID)
        }

        return selectedRouteID.map { [$0] } ?? []
    }

    var selectedRouteIDSet: Set<String> {
        Set(selectedRouteIDs)
    }

    var filteredDestinations: [Destination] {
        destinationCatalog.filteredDestinations(matching: destinationSearchText)
    }

    var hasActiveTrip: Bool {
        selectedRecommendation != nil || activePassengerJourney != nil || activeWalkingOnlyDestination != nil
    }

    var displayedWalkingRoute: WalkingRoute? { activeWalkingOnlyDestination == nil ? walkingRouteToPickup : walkingOnlyRoute }
    var displayedWalkingProgress: WalkingRouteProgress? { activeWalkingOnlyDestination == nil ? walkingRouteProgress : walkingOnlyProgress }

    var displayedRecommendedPickupPoint: PickupPoint? {
        if isRouteRecommendationsPresented, !isPreviewingWalkingOnly {
            return previewedRecommendation?.recommendedBoardingPickupPoint
        }
        return recommendedPickupPoint
    }

    var displayedTransferPoint: PickupPoint? {
        if isRouteRecommendationsPresented, !isPreviewingWalkingOnly {
            return previewedRecommendation?.transferArrivalPickupPoint
        }
        return transferPoint
    }

    var activeJourneyLeg: RouteRecommendationLeg? {
        selectedRecommendation?.legs.first { $0.legIndex == activeJourneyLegIndex }
            ?? selectedRecommendation?.legs.first
    }

    var activeBusJourneyCoordinates: [CLLocationCoordinate2D] {
        guard let leg = activeJourneyLeg else {
            return []
        }
        return busJourneyCoordinates(for: leg)
    }

    var displayedBusJourneySegments: [[CLLocationCoordinate2D]] {
        if isRouteRecommendationsPresented {
            guard !isPreviewingWalkingOnly, let previewedRecommendation else {
                return []
            }
            return previewedRecommendation.legs
                .map(busJourneyCoordinates(for:))
                .filter { $0.count >= 2 }
        }

        let coordinates = activeBusJourneyCoordinates
        return coordinates.count >= 2 ? [coordinates] : []
    }

    private func busJourneyCoordinates(for leg: RouteRecommendationLeg) -> [CLLocationCoordinate2D] {
        guard let exit = leg.exitPickupPoint,
              let geometry = routeGeometries[leg.routeID],
              let start = RouteDistanceCalculator.project(
                coordinate: CLLocationCoordinate2D(latitude: leg.boardingPickupPoint.latitude, longitude: leg.boardingPickupPoint.longitude),
                on: geometry.coordinates
              ),
              let end = RouteDistanceCalculator.project(
                coordinate: CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude),
                on: geometry.coordinates
              ),
              end.progressAlongRouteMetres > start.progressAlongRouteMetres else {
            return []
        }

        let firstInteriorIndex = min(start.segmentIndex + 1, geometry.coordinates.count)
        let lastInteriorIndex = min(end.segmentIndex, geometry.coordinates.count - 1)
        var coordinates = [start.closestCoordinate]
        if firstInteriorIndex <= lastInteriorIndex {
            coordinates.append(contentsOf: geometry.coordinates[firstInteriorIndex...lastInteriorIndex])
        }
        coordinates.append(end.closestCoordinate)
        return coordinates
    }

    var canReturnToPreviousJourneyLeg: Bool {
        guard let selectedRecommendation else {
            return false
        }

        return activeJourneyLegIndex > (selectedRecommendation.legs.map(\.legIndex).min() ?? 1)
    }

    var canAdvanceToNextJourneyLeg: Bool {
        guard let selectedRecommendation else {
            return false
        }

        return activeJourneyLegIndex < (selectedRecommendation.legs.map(\.legIndex).max() ?? activeJourneyLegIndex)
    }

    var selectedReverseRoute: BusRoute? {
        guard selectedRecommendation?.legs.count ?? 0 <= 1 else {
            return nil
        }

        guard let reverseRouteID = selectedRoute?.reverseRouteID else {
            return nil
        }

        return availableRoutes.first { $0.routeID == reverseRouteID && $0.isActive }
    }

    init(
        destinationCatalog: DestinationCatalog? = nil,
        routeRecommendationService: RouteRecommendationService? = nil,
        walkingDirectionsProvider: WalkingDirectionsProviding? = nil
    ) {
        let bundledGeometries = RouteGeometry.loadBundledGeometries()
        self.destinationCatalog = destinationCatalog ?? DestinationCatalog()
        self.routeRecommendationService = routeRecommendationService ?? RouteRecommendationService(routeGeometries: bundledGeometries)
        self.routeGeometries = bundledGeometries
        self.passengerPreferencesStore = PassengerPreferencesStore()
        self.passengerJourneyStore = PassengerJourneyStore()
        self.walkingDirectionsProvider = walkingDirectionsProvider ?? FallbackWalkingDirectionsProvider()
        availableRoutes = Self.loadBundledRoutes()
        pickupPoints = Self.loadBundledPickupPoints()
        loadPassengerPreferences()
        updateVisiblePickupPoints()
        restorePassengerJourneyIfPossible()
    }

    func applyNetworkResult(_ result: TransitNetworkResult) {
        let network = result.network
        guard !network.routes.isEmpty, !network.pickupPoints.isEmpty else {
            networkErrorMessage = "Route data unavailable"
            return
        }
        let retainedRouteID = selectedRoute?.routeID
        availableRoutes = network.routes.filter(\.isActive)
        pickupPoints = network.pickupPoints.filter(\.isActive)
        routeGeometries = network.routeGeometries
        destinationCatalog = DestinationCatalog(destinations: network.destinations)
        routeRecommendationService = RouteRecommendationService(routeGeometries: network.routeGeometries, transferCatalog: TransferCatalog(transfers: network.transfers))
        selectedRoute = retainedRouteID.flatMap { id in availableRoutes.first { $0.routeID == id } }
        if let recommendation = selectedRecommendation,
           !recommendation.legs.allSatisfy({ leg in availableRoutes.contains { $0.routeID == leg.routeID } }) {
            clearTrip()
        }
        networkDataVersion = network.dataVersion
        networkSource = result.source
        networkLastUpdatedAt = network.lastUpdatedAt
        networkErrorMessage = result.statusMessage == "Route data unavailable" ? result.statusMessage : nil
        updateVisiblePickupPoints()
        recalculateNearestPickupPoint(force: true)
        if selectedDestination != nil { calculateRecommendations() }
        prunePassengerPreferences()
    }

    func requestCenterOnUser() {
        centerOnUserRequestID = UUID()
    }

    func requestFitTrip() {
        fitTripRequestID = UUID()
    }

    func selectManualRoute(_ route: BusRoute) {
        clearTripStateKeepingManualRoute()
        selectedRoute = route
        if route.isProvisional {
            fitTripRequestID = UUID()
        }
    }

    func toggleFavoriteRoute(_ route: BusRoute) {
        if favoriteRouteIDs.contains(route.routeID) {
            favoriteRouteIDs.removeAll { $0 == route.routeID }
        } else {
            favoriteRouteIDs.insert(route.routeID, at: 0)
        }
        savePassengerPreferences()
    }

    func isFavoriteRoute(_ route: BusRoute) -> Bool {
        favoriteRouteIDs.contains(route.routeID)
    }

    var favoriteRoutes: [BusRoute] {
        favoriteRouteIDs.compactMap { routeID in availableRoutes.first { $0.routeID == routeID && $0.isActive } }
    }

    func reverseSelectedRoute() {
        guard let reverseRoute = selectedReverseRoute else {
            return
        }

        clearTripStateKeepingManualRoute()
        selectedRoute = reverseRoute
    }

    func clearManualRouteSelection() {
        clearTrip()
    }

    func updateNearestPickupPoint(passengerLocation: CLLocation?) {
        latestPassengerLocation = passengerLocation
        if let passengerLocation, let walkingOnlyRoute { walkingOnlyProgress = WalkingRouteProgressEngine.progress(for: passengerLocation, route: walkingOnlyRoute) }
        updateWalkingRouteProgress(with: passengerLocation)
        refreshWalkingRouteToPickup()
        recalculateNearestPickupPoint(force: false)
        refreshRecommendationIfNeeded()
    }

    func configureWalkingDirectionsProvider(_ provider: WalkingDirectionsProviding) {
        walkingDirectionsProvider = provider
        lastWalkingRouteRequestPickupID = nil
        lastWalkingRouteRequestLocation = nil
        lastWalkingRouteRequestOrigin = nil
        lastWalkingRouteRequestDate = nil
        walkingRouteRequestTask?.cancel()
        walkingRouteRequestTask = nil
        refreshWalkingRouteToPickup(force: true)
    }

    func beginWalkingStartAdjustment() {
        guard activePassengerJourney?.state == .headingToPickup,
              let passengerLocation = latestPassengerLocation,
              CLLocationCoordinate2DIsValid(passengerLocation.coordinate) else {
            walkingStartAdjustmentErrorMessage = "Current location is not available yet."
            return
        }
        isAdjustingWalkingStart = true
        walkingStartAdjustmentErrorMessage = nil
        walkingStartDraftCoordinate = walkingRouteOriginCoordinate ?? activePassengerJourney?.walkingOriginCoordinate ?? passengerLocation.coordinate
    }

    func moveWalkingStartDraft(to coordinate: CLLocationCoordinate2D) {
        guard isAdjustingWalkingStart else { return }
        guard isValidFiniteCoordinate(coordinate) else {
            walkingStartAdjustmentErrorMessage = "Choose a valid starting point."
            return
        }
        walkingStartDraftCoordinate = coordinate
        walkingStartAdjustmentErrorMessage = nil
    }

    func confirmWalkingStartAdjustment() {
        guard isAdjustingWalkingStart,
              let passengerLocation = latestPassengerLocation,
              let coordinate = walkingStartDraftCoordinate else {
            return
        }
        guard isValidManualWalkingOrigin(coordinate, actualPassengerLocation: passengerLocation) else {
            walkingStartAdjustmentErrorMessage = "Choose a starting point closer to your current location."
            return
        }
        isAdjustingWalkingStart = false
        walkingStartAdjustmentErrorMessage = nil
        walkingRouteOriginCoordinate = coordinate
        updateActiveJourneyWalkingOrigin(coordinate)
        refreshWalkingRouteToPickup(force: true)
    }

    func resetWalkingStartToCurrentLocation() {
        guard let passengerLocation = latestPassengerLocation else {
            walkingStartAdjustmentErrorMessage = "Current location is not available yet."
            return
        }
        walkingStartDraftCoordinate = passengerLocation.coordinate
        walkingRouteOriginCoordinate = nil
        updateActiveJourneyWalkingOrigin(nil)
        lastWalkingRouteRequestPickupID = nil
        lastWalkingRouteRequestOrigin = nil
        walkingStartAdjustmentErrorMessage = nil
        if !isAdjustingWalkingStart {
            refreshWalkingRouteToPickup(force: true)
        }
    }

    func cancelWalkingStartAdjustment() {
        isAdjustingWalkingStart = false
        walkingStartDraftCoordinate = nil
        walkingStartAdjustmentErrorMessage = nil
    }

    func updateLiveVehicles(_ vehicles: [LiveVehicle]) {
        latestLiveVehicles = vehicles
        lastLiveVehicleUpdateTime = Date()
        if let selectedVehicle,
           !vehicles.contains(where: { $0.id == selectedVehicle.id }) {
            self.selectedVehicle = nil
            isFollowingSelectedVehicle = false
        }
        refreshPassengerJourneyWithLiveVehicles()
        recalculateETA()
        refreshRecommendationIfNeeded(vehicleOnly: true)
    }

    func updateLiveVehicleLoadingState(isLoading: Bool, errorMessage: String?, lastSuccessfulUpdate: Date?) {
        isLoadingLiveVehicles = isLoading
        userFacingErrorMessage = errorMessage
        lastLiveVehicleUpdateTime = lastSuccessfulUpdate ?? lastLiveVehicleUpdateTime
    }

    var etaDestinationPickupPoint: PickupPoint? {
        selectedPickupPoint ?? recommendedPickupPoint ?? nearestPickupPoint
    }

    func presentDestinationSearch() {
        tripSelectionState = .browsingDestinations
        isDestinationSearchPresented = true
    }

    func updateVisibleMapRegion(_ region: MKCoordinateRegion) { visibleMapRegion = region }

    func previewPlace(_ place: PlaceSearchResult) {
        selectedPlaceSearchResult = place
        placeCameraRequestID = UUID()
    }

    func clearPlaceSearch() { placeSearchResults = []; selectedPlaceSearchResult = nil }

    func planTrip(to place: PlaceSearchResult) {
        let groups = Array(Set(availableRoutes.filter(\.isActive).map(\.routeGroupID)))
        let destination = Destination(id: "external:\(place.id)", displayName: place.name, aliases: [], coordinate: place.coordinate,
            supportedRouteGroupIDs: groups, description: place.subtitle ?? place.category, isAvailable: true, unavailableReason: nil)
        selectedPlaceSearchResult = place
        selectedDestination = destination
        destinationSearchText = ""
        isDestinationSearchPresented = false
        isChoosingDestinationOnMap = false
        placeSearchResults = []
        activeWalkingOnlyDestination = nil
        walkingRouteFromBusToDestination = nil
        prepareWalkingOnlyRoute(to: destination)
        calculateRecommendations()
        isRouteRecommendationsPresented = true
        tripSelectionState = .reviewingRecommendations
        ensureRecommendationPreview()
        placeCameraRequestID = UUID()
    }

    func previewWalkingOnlyOption() {
        guard let walkingOnlyRoute else { return }
        previewWalkingRouteRequestTask?.cancel()
        previewedRecommendation = nil
        previewWalkingRoutes = [walkingOnlyRoute]
        isPreparingRoutePreview = false
        isPreviewingWalkingOnly = true
        fitTripRequestID = UUID()
    }

    func selectWalkingOnlyOption() {
        guard let selectedDestination, walkingOnlyRoute != nil else { return }
        clearRoutePreview()
        activeWalkingOnlyDestination = selectedDestination
        selectedRecommendation = nil; activePassengerJourney = nil; selectedRoute = nil; recommendedPickupPoint = nil
        isRouteRecommendationsPresented = false; tripSelectionState = .activeTrip
        placeCameraRequestID = UUID()
    }

    func cancelWalkingOnlyTrip() {
        clearPlaceSearch()
        clearRoutePreview()
        activeWalkingOnlyDestination = nil; walkingOnlyRoute = nil; walkingOnlyProgress = nil; selectedDestination = nil; walkingRouteFromBusToDestination = nil; tripSelectionState = .none
    }

    private func prepareWalkingOnlyRoute(to destination: Destination) {
        guard let origin = latestPassengerLocation?.coordinate, let coordinate = destination.coordinate else { walkingOnlyRoute = nil; return }
        isLoadingWalkingOnlyRoute = true
        let target = syntheticPickup(at: coordinate, name: destination.name)
        Task { [weak self, walkingDirectionsProvider] in
            let route = await walkingDirectionsProvider.walkingRoute(from: origin, to: target)
            guard !Task.isCancelled else { return }
            self?.walkingOnlyRoute = route; self?.isLoadingWalkingOnlyRoute = false
            if let location = self?.latestPassengerLocation { self?.walkingOnlyProgress = WalkingRouteProgressEngine.progress(for: location, route: route) }
        }
    }

    func beginDestinationPinSelection() {
        isDestinationSearchPresented = false
        selectedPlaceSearchResult = nil
        placeSearchResults = []
        isChoosingDestinationOnMap = true
    }

    func confirmDroppedDestination() {
        guard let coordinate = visibleMapRegion?.center, CLLocationCoordinate2DIsValid(coordinate) else { return }
        planTrip(to: PlaceSearchResult(id: "pin-\(coordinate.latitude)-\(coordinate.longitude)", name: "Dropped pin", subtitle: "Chosen on map", latitude: coordinate.latitude, longitude: coordinate.longitude, category: "Map location", phoneNumber: nil, websiteURL: nil, distanceMetres: latestPassengerLocation?.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)), source: .droppedPin))
    }

    func selectDestination(_ destination: Destination) {
        clearPlaceSearch()
        selectedDestination = destination
        recordRecentDestination(destination)
        destinationSearchText = ""
        isDestinationSearchPresented = false
        activeWalkingOnlyDestination = nil
        walkingRouteFromBusToDestination = nil
        prepareWalkingOnlyRoute(to: destination)
        calculateRecommendations()
        isRouteRecommendationsPresented = true
        tripSelectionState = .reviewingRecommendations
        ensureRecommendationPreview()
    }

    func toggleFavoriteDestination(_ destination: Destination) {
        if favoriteDestinationIDs.contains(destination.id) {
            favoriteDestinationIDs.removeAll { $0 == destination.id }
        } else {
            favoriteDestinationIDs.insert(destination.id, at: 0)
        }
        savePassengerPreferences()
    }

    func setSavedPlace(_ kind: SavedPlaceKind, destination: Destination?) {
        switch kind {
        case .home: homeDestinationID = destination?.id
        case .work: workDestinationID = destination?.id
        }
        savePassengerPreferences()
    }

    func savedDestination(for kind: SavedPlaceKind) -> Destination? {
        let id = kind == .home ? homeDestinationID : workDestinationID
        return id.flatMap(destinationCatalog.destination(withID:))
    }

    func selectVehicle(_ vehicle: LiveVehicle, follow: Bool = false) {
        selectedVehicle = vehicle
        isFollowingSelectedVehicle = follow
    }

    func setFollowSelectedVehicle(_ enabled: Bool) {
        isFollowingSelectedVehicle = enabled && selectedVehicle != nil
    }

    func isFavoriteDestination(_ destination: Destination) -> Bool {
        favoriteDestinationIDs.contains(destination.id)
    }

    var favoriteDestinations: [Destination] {
        favoriteDestinationIDs.compactMap { destinationCatalog.destination(withID: $0) }
    }

    var recentDestinations: [Destination] {
        recentDestinationIDs.compactMap { destinationCatalog.destination(withID: $0) }
    }

    func clearRecentDestinations() {
        recentDestinationIDs = []
        savePassengerPreferences()
    }

    func calculateRecommendations() {
        guard let selectedDestination else {
            routeRecommendations = []
            recommendationErrorMessage = nil
            return
        }

        let response = routeRecommendationService.recommendations(
            for: selectedDestination,
            passengerLocation: latestPassengerLocation,
            availableRoutes: availableRoutes,
            pickupPoints: pickupPoints,
            liveVehicles: latestLiveVehicles
        )

        routeRecommendations = response.recommendations
        recommendationErrorMessage = response.emptyStateMessage
        lastRecommendationLocation = latestPassengerLocation
        lastRecommendationVehicleSignature = recommendationVehicleSignature
        if isRouteRecommendationsPresented {
            ensureRecommendationPreview()
        }
    }

    func previewRecommendation(_ recommendation: RouteRecommendation) {
        guard routeRecommendations.contains(where: { $0.id == recommendation.id }) else {
            return
        }
        isPreviewingWalkingOnly = false
        previewedRecommendation = recommendation
        preparePreviewWalkingRoutes(for: recommendation)
        fitTripRequestID = UUID()
    }

    func endRoutePreview() {
        clearRoutePreview()
        if hasActiveTrip {
            fitTripRequestID = UUID()
        }
    }

    func selectRecommendation(_ recommendation: RouteRecommendation) {
        clearRoutePreview()
        activeWalkingOnlyDestination = nil
        selectedRecommendation = recommendation
        activeJourneyLegIndex = 1
        applyActiveJourneyLeg()
        selectedVehicle = nil
        isRouteRecommendationsPresented = false
        tripSelectionState = .activeTrip
        startPassengerJourney(from: recommendation)
        recalculateETA()
        refreshWalkingRouteToPickup()
        refreshDestinationWalkingRoute(for: recommendation)
        fitTripRequestID = UUID()
    }

    func routeOptionSummary(
        for recommendation: RouteRecommendation,
        now: Date = Date()
    ) -> TransitRouteOptionSummary {
        let walkingSpeedMetresPerSecond = 1.25
        let ridingSpeedMetresPerSecond = max(1, AppConfiguration.current.defaultETASpeedMetresPerSecond)
        let accessDistance = max(0, recommendation.walkingDistanceMetres ?? 0)
        let transferDistance = max(0, recommendation.transferWalkingDistanceMetres ?? 0)
        let egressDistance: CLLocationDistance = {
            guard let exit = recommendation.legs.last?.exitPickupPoint,
                  let destination = recommendation.destination.coordinate else {
                return 0
            }
            return CLLocation(latitude: exit.latitude, longitude: exit.longitude)
                .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        }()
        let accessDuration = accessDistance / walkingSpeedMetresPerSecond
        let transferWalkingDuration = transferDistance / walkingSpeedMetresPerSecond
        let egressDuration = egressDistance / walkingSpeedMetresPerSecond
        let ridingDuration = recommendation.legs.reduce(0) { result, leg in
            result + (WalkingRouteProgressEngine.routeLength(busJourneyCoordinates(for: leg)) / ridingSpeedMetresPerSecond)
        }
        let waitingDuration = recommendation.legs.first?.nearestVehicleETA?.estimatedSeconds
        let transferBuffer = TimeInterval((recommendation.transfer?.minimumTransferMinutes ?? 0) * 60)
        let totalDuration = accessDuration
            + (waitingDuration ?? 0)
            + ridingDuration
            + max(transferWalkingDuration, transferBuffer)
            + egressDuration

        return TransitRouteOptionSummary(
            totalDurationSeconds: max(60, totalDuration),
            accessWalkingDurationSeconds: accessDuration,
            transferWalkingDurationSeconds: transferWalkingDuration,
            egressWalkingDurationSeconds: egressDuration,
            waitingDurationSeconds: waitingDuration,
            ridingDurationSeconds: ridingDuration,
            totalWalkingDistanceMetres: accessDistance + transferDistance + egressDistance,
            departureDate: now,
            arrivalDate: now.addingTimeInterval(max(60, totalDuration)),
            isApproximate: true
        )
    }

    private func ensureRecommendationPreview() {
        guard isRouteRecommendationsPresented, !routeRecommendations.isEmpty else {
            clearRoutePreview()
            return
        }
        let preferredID = previewedRecommendation?.id ?? selectedRecommendation?.id
        let recommendation = preferredID.flatMap { id in
            routeRecommendations.first { $0.id == id }
        } ?? routeRecommendations[0]
        if previewedRecommendation != recommendation || isPreviewingWalkingOnly {
            previewRecommendation(recommendation)
        }
    }

    private func preparePreviewWalkingRoutes(for recommendation: RouteRecommendation) {
        previewWalkingRouteRequestTask?.cancel()
        let requests = previewWalkingRequests(for: recommendation)
        previewWalkingRoutes = requests.map {
            WalkingDirectionsFactory.fallbackRoute(from: $0.origin, to: $0.destination)
        }
        guard !requests.isEmpty else {
            isPreparingRoutePreview = false
            return
        }

        isPreparingRoutePreview = true
        let recommendationID = recommendation.id
        previewWalkingRouteRequestTask = Task { [weak self, walkingDirectionsProvider] in
            var resolvedRoutes: [WalkingRoute] = []
            for request in requests {
                guard !Task.isCancelled else { return }
                let route = await walkingDirectionsProvider.walkingRoute(
                    from: request.origin,
                    to: request.destination
                )
                resolvedRoutes.append(route)
            }
            guard !Task.isCancelled,
                  self?.previewedRecommendation?.id == recommendationID else {
                return
            }
            self?.previewWalkingRoutes = resolvedRoutes
            self?.isPreparingRoutePreview = false
            self?.previewWalkingRouteRequestTask = nil
        }
    }

    private func previewWalkingRequests(for recommendation: RouteRecommendation) -> [PreviewWalkingRequest] {
        var requests: [PreviewWalkingRequest] = []

        if let origin = latestPassengerLocation?.coordinate,
           let firstPickup = recommendation.legs.first?.boardingPickupPoint {
            requests.append(PreviewWalkingRequest(origin: origin, destination: firstPickup))
        }

        if let arrival = recommendation.transferArrivalPickupPoint,
           let departure = recommendation.transferDeparturePickupPoint,
           arrival.id != departure.id {
            let origin = CLLocationCoordinate2D(latitude: arrival.latitude, longitude: arrival.longitude)
            requests.append(PreviewWalkingRequest(origin: origin, destination: departure))
        }

        if let exit = recommendation.legs.last?.exitPickupPoint,
           let destinationCoordinate = recommendation.destination.coordinate {
            let origin = CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude)
            requests.append(
                PreviewWalkingRequest(
                    origin: origin,
                    destination: syntheticPickup(
                        at: destinationCoordinate,
                        name: recommendation.destination.name
                    )
                )
            )
        }

        return requests
    }

    private func clearRoutePreview() {
        previewWalkingRouteRequestTask?.cancel()
        previewWalkingRouteRequestTask = nil
        previewedRecommendation = nil
        previewWalkingRoutes = []
        isPreparingRoutePreview = false
        isPreviewingWalkingOnly = false
    }

    private func refreshDestinationWalkingRoute(for recommendation: RouteRecommendation) {
        destinationWalkingRouteRequestTask?.cancel()
        guard let destinationCoordinate = recommendation.destination.coordinate,
              let exit = recommendation.legs.last?.exitPickupPoint else {
            walkingRouteFromBusToDestination = nil
            destinationWalkingRouteRequestTask = nil
            return
        }
        let origin = CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude)
        let target = syntheticPickup(at: destinationCoordinate, name: recommendation.destination.name)
        let recommendationID = recommendation.id
        destinationWalkingRouteRequestTask = Task { [weak self, walkingDirectionsProvider] in
            let route = await walkingDirectionsProvider.walkingRoute(from: origin, to: target)
            guard !Task.isCancelled,
                  self?.selectedRecommendation?.id == recommendationID else { return }
            self?.walkingRouteFromBusToDestination = route
            self?.destinationWalkingRouteRequestTask = nil
        }
    }

    private func syntheticPickup(at coordinate: CLLocationCoordinate2D, name: String) -> PickupPoint {
        PickupPoint(id: "destination-\(coordinate.latitude)-\(coordinate.longitude)", pickupPointID: "destination", name: name, landmark: name, routeIDs: [], routeGroupIDs: [], direction: "destination", isOfficialStop: false, isAccessible: true, isActive: true, latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func selectJourneyRecommendation(_ recommendation: RouteRecommendation) {
        selectRecommendation(recommendation)
    }

    func activateJourneyLeg(_ legIndex: Int) {
        guard selectedRecommendation?.legs.contains(where: { $0.legIndex == legIndex }) == true else {
            return
        }

        activeJourneyLegIndex = legIndex
        applyActiveJourneyLeg()
    }

    func advanceToNextLeg() {
        activateJourneyLeg(activeJourneyLegIndex + 1)
    }

    func returnToPreviousLeg() {
        activateJourneyLeg(activeJourneyLegIndex - 1)
    }

    func journeyLegStatus(for leg: RouteRecommendationLeg) -> JourneyLegProgressStatus {
        if leg.legIndex < activeJourneyLegIndex {
            return .completed
        }

        if leg.legIndex == activeJourneyLegIndex {
            return .active
        }

        return .upcoming
    }

    func clearJourney() {
        cancelActivePassengerJourney()
    }

    var eligibleJourneyVehicles: [LiveVehicle] {
        guard let activeLeg = activeJourneyLeg else {
            return []
        }
        return latestLiveVehicles
            .filter { $0.routeID == activeLeg.routeID && $0.isEligibleForNewBoarding }
            .sorted { first, second in first.lastSeenAt > second.lastSeenAt }
    }

    var suggestedJourneyVehicle: LiveVehicle? {
        if let approachingVehicle,
           eligibleJourneyVehicles.contains(where: { $0.id == approachingVehicle.id }) {
            return approachingVehicle
        }
        return eligibleJourneyVehicles.first
    }

    func selectJourneyVehicle(_ vehicle: LiveVehicle) {
        guard var journey = activePassengerJourney,
              eligibleJourneyVehicles.contains(where: { $0.id == vehicle.id }) else {
            return
        }
        selectedVehicle = vehicle
        journey.selectedVehicleID = vehicle.id
        journey.state = .busApproaching
        journey.lastKnownETASeconds = estimatedArrivalSeconds
        journey.updatedAt = Date()
        activePassengerJourney = journey
        passengerJourneyStore.save(journey)
    }

    func performPassengerJourneyPrimaryAction() {
        guard var journey = activePassengerJourney else {
            return
        }
        switch journey.state {
        case .headingToPickup:
            journey.state = .waitingAtPickup
        case .waitingAtPickup:
            if let vehicle = suggestedJourneyVehicle {
                selectedVehicle = vehicle
                journey.selectedVehicleID = vehicle.id
                journey.state = .busApproaching
            }
        case .busApproaching:
            journey.state = .riding
        case .riding:
            if journey.currentLegIndex < journey.totalLegCount {
                journey.state = .transferRequired
            } else {
                journey.state = .approachingDestination
            }
        case .transferRequired:
            journey.currentLegIndex += 1
            activeJourneyLegIndex = journey.currentLegIndex
            applyActiveJourneyLeg()
            selectedVehicle = nil
            journey.selectedVehicleID = nil
            journey.state = .waitingAtPickup
        case .approachingDestination:
            journey.state = .completed
        case .completed, .cancelled:
            break
        }
        journey.lastKnownETASeconds = estimatedArrivalSeconds
        journey.updatedAt = Date()
        activePassengerJourney = journey
        refreshWalkingRouteToPickup()
        persistOrClearCompletedPassengerJourney(journey)
    }

    func cancelActivePassengerJourney() {
        if var journey = activePassengerJourney {
            journey.state = .cancelled
            journey.updatedAt = Date()
            activePassengerJourney = journey
        }
        passengerJourneyStore.clear()
        clearTrip()
    }

    func refreshActiveJourney() {
        refreshRecommendationIfNeeded(vehicleOnly: true)
    }

    func clearTrip() {
        clearPlaceSearch()
        clearRoutePreview()
        selectedDestination = nil
        selectedRecommendation = nil
        activeJourneyLegIndex = 1
        recommendedPickupPoint = nil
        transferPoint = nil
        transferDeparturePickupPoint = nil
        routeRecommendations = []
        recommendationErrorMessage = nil
        selectedRoute = nil
        selectedPickupPoint = nil
        selectedVehicle = nil
        tripSelectionState = .none
        lastRecommendationLocation = nil
        lastRecommendationVehicleSignature = nil
        activePassengerJourney = nil
        walkingRouteToPickup = nil
        walkingRouteFromBusToDestination = nil
        destinationWalkingRouteRequestTask?.cancel()
        destinationWalkingRouteRequestTask = nil
        activeWalkingOnlyDestination = nil
        walkingOnlyRoute = nil
        walkingOnlyProgress = nil
        isLoadingWalkingOnlyRoute = false
        walkingRouteRequestTask?.cancel()
        walkingRouteRequestTask = nil
        walkingRerouteTask?.cancel()
        walkingRerouteTask = nil
        isRecalculatingWalkingRoute = false
        walkingRerouteWarningMessage = nil
        walkingRouteProgress = nil
        furthestConfirmedWalkingProgressMetres = 0
        walkingOffRouteCandidateCount = 0
        clearWalkingOriginState()
        passengerJourneyStore.clear()
    }

    private func clearTripStateKeepingManualRoute() {
        clearPlaceSearch()
        clearRoutePreview()
        selectedDestination = nil
        selectedRecommendation = nil
        activeJourneyLegIndex = 1
        recommendedPickupPoint = nil
        transferPoint = nil
        transferDeparturePickupPoint = nil
        routeRecommendations = []
        recommendationErrorMessage = nil
        selectedPickupPoint = nil
        selectedVehicle = nil
        tripSelectionState = .none
        lastRecommendationLocation = nil
        lastRecommendationVehicleSignature = nil
        walkingRouteToPickup = nil
        walkingRouteFromBusToDestination = nil
        destinationWalkingRouteRequestTask?.cancel()
        destinationWalkingRouteRequestTask = nil
        activeWalkingOnlyDestination = nil
        walkingOnlyRoute = nil
        walkingOnlyProgress = nil
        isLoadingWalkingOnlyRoute = false
        walkingRouteRequestTask?.cancel()
        walkingRouteRequestTask = nil
        walkingRerouteTask?.cancel()
        walkingRerouteTask = nil
        isRecalculatingWalkingRoute = false
        walkingRerouteWarningMessage = nil
        walkingRouteProgress = nil
        furthestConfirmedWalkingProgressMetres = 0
        walkingOffRouteCandidateCount = 0
        clearWalkingOriginState()
    }

    private func recordRecentDestination(_ destination: Destination) {
        guard destination.isAvailable else {
            return
        }
        recentDestinationIDs.removeAll { $0 == destination.id }
        recentDestinationIDs.insert(destination.id, at: 0)
        recentDestinationIDs = Array(recentDestinationIDs.prefix(8))
        savePassengerPreferences()
    }

    private func loadPassengerPreferences() {
        let preferences = passengerPreferencesStore.load()
        favoriteDestinationIDs = preferences.favoriteDestinationIDs
        favoriteRouteIDs = preferences.favoriteRouteIDs
        recentDestinationIDs = preferences.recentDestinationIDs
        homeDestinationID = preferences.homeDestinationID
        workDestinationID = preferences.workDestinationID
        prunePassengerPreferences()
    }

    private func savePassengerPreferences() {
        passengerPreferencesStore.save(
            PassengerPreferences(
                favoriteDestinationIDs: favoriteDestinationIDs,
                favoriteRouteIDs: favoriteRouteIDs,
                recentDestinationIDs: recentDestinationIDs,
                homeDestinationID: homeDestinationID,
                workDestinationID: workDestinationID
            )
        )
    }

    private func prunePassengerPreferences() {
        let destinationIDs = Set(destinationCatalog.destinations.map(\.id))
        let routeIDs = Set(availableRoutes.map(\.routeID))
        let prunedFavoriteDestinationIDs = favoriteDestinationIDs.filter { destinationIDs.contains($0) }
        let prunedFavoriteRouteIDs = favoriteRouteIDs.filter { routeIDs.contains($0) }
        let prunedRecentDestinationIDs = recentDestinationIDs.filter { destinationIDs.contains($0) }
        let prunedHomeDestinationID = homeDestinationID.flatMap { destinationIDs.contains($0) ? $0 : nil }
        let prunedWorkDestinationID = workDestinationID.flatMap { destinationIDs.contains($0) ? $0 : nil }
        if prunedFavoriteDestinationIDs != favoriteDestinationIDs ||
            prunedFavoriteRouteIDs != favoriteRouteIDs ||
            prunedRecentDestinationIDs != recentDestinationIDs || prunedHomeDestinationID != homeDestinationID || prunedWorkDestinationID != workDestinationID {
            favoriteDestinationIDs = prunedFavoriteDestinationIDs
            favoriteRouteIDs = prunedFavoriteRouteIDs
            recentDestinationIDs = prunedRecentDestinationIDs
            homeDestinationID = prunedHomeDestinationID
            workDestinationID = prunedWorkDestinationID
            savePassengerPreferences()
        }
    }

    func showRouteOptionsAgain() {
        guard selectedDestination != nil else {
            return
        }

        calculateRecommendations()
        isRouteRecommendationsPresented = true
        tripSelectionState = .reviewingRecommendations
        ensureRecommendationPreview()
    }

    func refreshRouteOptions() {
        guard let selectedDestination else { return }
        prepareWalkingOnlyRoute(to: selectedDestination)
        calculateRecommendations()
        ensureRecommendationPreview()
    }

    func editTripDestination() {
        clearRoutePreview()
        isRouteRecommendationsPresented = false
        tripSelectionState = .browsingDestinations
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.isDestinationSearchPresented = true
        }
    }

    func refreshRecommendationIfNeeded(vehicleOnly: Bool = false) {
        guard selectedDestination != nil else {
            return
        }

        let movedEnough: Bool
        if let latestPassengerLocation, let lastRecommendationLocation {
            movedEnough = latestPassengerLocation.distance(from: lastRecommendationLocation) >= 25
        } else {
            movedEnough = latestPassengerLocation != nil && lastRecommendationLocation == nil
        }

        let vehicleSignature = recommendationVehicleSignature
        let vehiclesChanged = vehicleSignature != lastRecommendationVehicleSignature

        guard movedEnough || vehiclesChanged else {
            return
        }

        calculateRecommendations()

        if let selectedRecommendation,
           let refreshedSelection = routeRecommendations.first(where: { $0.id == selectedRecommendation.id }) {
            self.selectedRecommendation = refreshedSelection
            applyActiveJourneyLeg()
            recalculateETA()
        }
    }

    private func startPassengerJourney(from recommendation: RouteRecommendation) {
        let journey = PassengerJourney(
            id: UUID().uuidString,
            destinationID: recommendation.destination.id,
            destinationDisplayName: recommendation.destination.displayName,
            selectedRouteIDs: recommendation.legs.map(\.routeID),
            selectedRouteDirections: recommendation.legs.map(\.direction),
            recommendedPickupID: recommendation.legs.first?.boardingPickupPoint.id,
            transferPickupID: recommendation.transferDeparturePickupPoint?.id,
            walkingOriginLatitude: nil,
            walkingOriginLongitude: nil,
            destinationLatitude: recommendation.destination.coordinate?.latitude,
            destinationLongitude: recommendation.destination.coordinate?.longitude,
            selectedVehicleID: nil,
            state: .headingToPickup,
            createdAt: Date(),
            updatedAt: Date(),
            currentLegIndex: 1,
            totalLegCount: recommendation.legs.count,
            lastKnownETASeconds: recommendation.nearestVehicleETA?.estimatedArrivalSeconds,
            restoredFromPersistence: false
        )
        activePassengerJourney = journey
        passengerJourneyStore.save(journey)
    }

    private func restorePassengerJourneyIfPossible() {
        guard var journey = passengerJourneyStore.load(),
              !journey.state.isTerminal,
              destinationCatalog.destination(withID: journey.destinationID) != nil,
              journey.selectedRouteIDs.allSatisfy({ routeID in availableRoutes.contains { $0.routeID == routeID && $0.isActive } }),
              journey.recommendedPickupID.map({ pickupID in pickupPoints.contains { $0.id == pickupID && $0.isActive } }) ?? true else {
            passengerJourneyStore.clear()
            return
        }
        journey.restoredFromPersistence = true
        activePassengerJourney = journey
        walkingRouteOriginCoordinate = journey.walkingOriginCoordinate
        selectedDestination = destinationCatalog.destination(withID: journey.destinationID)
        selectedRoute = journey.selectedRouteIDs.first.flatMap { routeID in availableRoutes.first { $0.routeID == routeID } }
        selectedPickupPoint = journey.recommendedPickupID.flatMap { pickupID in pickupPoints.first { $0.id == pickupID } }
        activeJourneyLegIndex = journey.currentLegIndex
        tripSelectionState = .activeTrip
        refreshWalkingRouteToPickup()
    }

    private func refreshPassengerJourneyWithLiveVehicles() {
        guard var journey = activePassengerJourney else {
            return
        }
        if let selectedVehicleID = journey.selectedVehicleID,
           let liveVehicle = latestLiveVehicles.first(where: { $0.id == selectedVehicleID }) {
            selectedVehicle = liveVehicle
            if journey.state == .waitingAtPickup {
                journey.state = .busApproaching
                journey.updatedAt = Date()
            }
        } else if journey.selectedVehicleID != nil,
                  journey.state != .riding {
            journey.selectedVehicleID = nil
            selectedVehicle = nil
            journey.updatedAt = Date()
        }
        journey.lastKnownETASeconds = estimatedArrivalSeconds
        activePassengerJourney = journey
        refreshWalkingRouteToPickup()
        passengerJourneyStore.save(journey)
    }

    private func persistOrClearCompletedPassengerJourney(_ journey: PassengerJourney) {
        if journey.state.isTerminal {
            clearWalkingOriginState()
            walkingRerouteTask?.cancel()
            walkingRerouteTask = nil
            isRecalculatingWalkingRoute = false
            walkingRouteProgress = nil
            passengerJourneyStore.clear()
        } else {
            passengerJourneyStore.save(journey)
        }
    }

    private func applyActiveJourneyLeg() {
        guard let selectedRecommendation,
              let activeLeg = selectedRecommendation.legs.first(where: { $0.legIndex == activeJourneyLegIndex }) ?? selectedRecommendation.legs.first else {
            return
        }
        let previousPickupID = selectedPickupPoint?.id

        selectedRoute = activeLeg.route
        recommendedPickupPoint = selectedRecommendation.legs.first?.boardingPickupPoint
        transferPoint = selectedRecommendation.transferArrivalPickupPoint
        transferDeparturePickupPoint = selectedRecommendation.transferDeparturePickupPoint
        selectedPickupPoint = activeLeg.boardingPickupPoint
        if let previousPickupID,
           previousPickupID != activeLeg.boardingPickupPoint.id {
            updateActiveJourneyWalkingOrigin(nil)
            clearWalkingOriginState()
            walkingRouteToPickup = nil
            walkingRouteProgress = nil
            walkingRerouteTask?.cancel()
            walkingRerouteTask = nil
            isRecalculatingWalkingRoute = false
        }
        recalculateETA()
        refreshWalkingRouteToPickup()
    }

    private func refreshWalkingRouteToPickup(force: Bool = false) {
        guard activePassengerJourney?.state == .headingToPickup,
              let passengerLocation = latestPassengerLocation,
              let pickupPoint = activeJourneyLeg?.boardingPickupPoint ?? recommendedPickupPoint ?? selectedPickupPoint,
              CLLocationCoordinate2DIsValid(passengerLocation.coordinate) else {
            walkingRouteToPickup = nil
            walkingRouteRequestTask?.cancel()
            walkingRouteRequestTask = nil
            return
        }

        let origin = resolvedWalkingRouteOrigin(actualPassengerLocation: passengerLocation)
        walkingRouteOriginCoordinate = activePassengerJourney?.walkingOriginCoordinate
        let fallback = WalkingDirectionsFactory.fallbackRoute(from: origin, to: pickupPoint)
        if walkingRouteToPickup == nil || walkingRouteToPickup?.availability == .approximateOnly {
            walkingRouteToPickup = fallback
        }

        guard shouldRequestWalkingRoute(for: passengerLocation, origin: origin, pickupPoint: pickupPoint, force: force) else {
            return
        }
        if force {
            walkingRouteRequestTask?.cancel()
            walkingRouteRequestTask = nil
        }
        guard walkingRouteRequestTask == nil else {
            return
        }

        let provider = walkingDirectionsProvider
        let pickupID = pickupPoint.id
        let requestOrigin = origin
        walkingRouteRequestTask = Task { [weak self] in
            let route = await provider.walkingRoute(from: requestOrigin, to: pickupPoint)
            await MainActor.run {
                guard let self else { return }
                self.walkingRouteRequestTask = nil
                guard !Task.isCancelled else {
                    return
                }
                guard self.activePassengerJourney?.state == .headingToPickup,
                      (self.activeJourneyLeg?.boardingPickupPoint.id ?? self.recommendedPickupPoint?.id ?? self.selectedPickupPoint?.id) == pickupID else {
                    return
                }
                self.walkingRouteToPickup = route
                self.resetWalkingRouteProgress(for: route)
                self.updateWalkingRouteProgress(with: self.latestPassengerLocation)
                self.lastWalkingRouteRequestPickupID = pickupID
                self.lastWalkingRouteRequestLocation = passengerLocation
                self.lastWalkingRouteRequestOrigin = requestOrigin
                self.lastWalkingRouteRequestDate = Date()
                self.fitTripRequestID = UUID()
            }
        }
    }

    private func shouldRequestWalkingRoute(for passengerLocation: CLLocation, origin: CLLocationCoordinate2D, pickupPoint: PickupPoint, force: Bool) -> Bool {
        if force || lastWalkingRouteRequestPickupID != pickupPoint.id || !coordinatesMatch(lastWalkingRouteRequestOrigin, origin) {
            return true
        }
        guard let lastWalkingRouteRequestLocation,
              let lastWalkingRouteRequestDate else {
            return true
        }
        let movedEnough = passengerLocation.distance(from: lastWalkingRouteRequestLocation) >= walkingRouteMovementThresholdMetres
        let cooldownElapsed = Date().timeIntervalSince(lastWalkingRouteRequestDate) >= walkingRouteRefreshCooldown
        return movedEnough && cooldownElapsed
    }

    private func updateWalkingRouteProgress(with passengerLocation: CLLocation?) {
        guard activePassengerJourney?.state == .headingToPickup,
              let passengerLocation,
              let route = walkingRouteToPickup,
              route.coordinates.count >= 2 else {
            walkingRouteProgress = nil
            walkingOffRouteCandidateCount = 0
            return
        }
        guard passengerLocation.horizontalAccuracy >= 0,
              passengerLocation.horizontalAccuracy <= walkingProgressMaximumAccuracyMetres else {
            walkingOffRouteCandidateCount = 0
            return
        }
        guard var progress = WalkingRouteProgressEngine.progress(for: passengerLocation, route: route) else {
            return
        }
        let previousProgress = furthestConfirmedWalkingProgressMetres
        if progress.progressDistanceMetres + walkingProgressBackwardToleranceMetres < previousProgress {
            evaluateOffRoute(location: passengerLocation, progress: progress)
            return
        }
        if let existingProgress = walkingRouteProgress,
           progress.progressDistanceMetres > existingProgress.progressDistanceMetres {
            let elapsed = max(1, progress.updatedAt.timeIntervalSince(existingProgress.updatedAt))
            let maximumLikelyProgress = existingProgress.progressDistanceMetres + (elapsed * 3.0) + 30
            if progress.progressDistanceMetres > maximumLikelyProgress,
               progress.distanceFromRouteMetres > 10 {
                evaluateOffRoute(location: passengerLocation, progress: progress)
                return
            }
        }
        if progress.progressDistanceMetres < previousProgress {
            progress = progressAtFurthestConfirmedPoint(route: route, fallback: progress)
        }
        walkingRouteProgress = progress
        furthestConfirmedWalkingProgressMetres = max(furthestConfirmedWalkingProgressMetres, progress.progressDistanceMetres)
        if progress.progressDistanceMetres >= walkingStartedProgressThresholdMetres {
            hasStartedWalkingRouteProgress = true
        }
        evaluateOffRoute(location: passengerLocation, progress: progress)
    }

    private func progressAtFurthestConfirmedPoint(route: WalkingRoute, fallback: WalkingRouteProgress) -> WalkingRouteProgress {
        guard let coordinate = coordinate(on: route.coordinates, at: furthestConfirmedWalkingProgressMetres),
              let projected = WalkingRouteProgressEngine.progress(
                for: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
                route: route
              ) else {
            return fallback
        }
        return projected
    }

    private func evaluateOffRoute(location: CLLocation, progress: WalkingRouteProgress) {
        guard !progress.isNearPickup,
              let pickupLocation = pickupLocationForActiveLeg(),
              location.distance(from: pickupLocation) > walkingNearPickupDistanceMetres,
              walkingRouteRequestTask == nil,
              walkingRerouteTask == nil else {
            walkingOffRouteCandidateCount = 0
            return
        }
        if activePassengerJourney?.walkingOriginCoordinate != nil,
           !hasStartedWalkingRouteProgress {
            walkingOffRouteCandidateCount = 0
            return
        }
        let threshold = max(walkingOffRouteBaseThresholdMetres, location.horizontalAccuracy * 1.5)
        guard progress.distanceFromRouteMetres > threshold else {
            walkingOffRouteCandidateCount = 0
            return
        }
        walkingOffRouteCandidateCount += 1
        guard walkingOffRouteCandidateCount >= walkingOffRouteRequiredUpdates else {
            return
        }
        requestWalkingRerouteFromCurrentLocation(location)
    }

    private func requestWalkingRerouteFromCurrentLocation(_ location: CLLocation) {
        guard let pickupPoint = activeJourneyLeg?.boardingPickupPoint ?? recommendedPickupPoint ?? selectedPickupPoint,
              activePassengerJourney?.state == .headingToPickup,
              walkingRerouteTask == nil else {
            return
        }
        if let lastWalkingRerouteDate,
           Date().timeIntervalSince(lastWalkingRerouteDate) < walkingRerouteCooldown {
            return
        }
        if let lastWalkingRerouteOrigin,
           CLLocation(latitude: lastWalkingRerouteOrigin.latitude, longitude: lastWalkingRerouteOrigin.longitude)
            .distance(from: location) < 10 {
            return
        }
        isRecalculatingWalkingRoute = true
        walkingRerouteWarningMessage = nil
        walkingOffRouteCandidateCount = 0
        let provider = walkingDirectionsProvider
        let origin = location.coordinate
        let pickupID = pickupPoint.id
        lastWalkingRerouteDate = Date()
        lastWalkingRerouteOrigin = origin
        walkingRerouteTask = Task { [weak self] in
            let route = await provider.walkingRoute(from: origin, to: pickupPoint)
            await MainActor.run {
                guard let self else { return }
                self.walkingRerouteTask = nil
                self.isRecalculatingWalkingRoute = false
                guard !Task.isCancelled,
                      self.activePassengerJourney?.state == .headingToPickup,
                      (self.activeJourneyLeg?.boardingPickupPoint.id ?? self.recommendedPickupPoint?.id ?? self.selectedPickupPoint?.id) == pickupID else {
                    return
                }
                guard route.source == .realProvider, route.availability == .available else {
                    self.walkingRerouteWarningMessage = "Could not recalculate walking route. Keep following the previous route or adjust the starting point."
                    return
                }
                self.updateActiveJourneyWalkingOrigin(nil)
                self.walkingRouteOriginCoordinate = nil
                self.walkingRouteToPickup = route
                self.resetWalkingRouteProgress(for: route)
                self.updateWalkingRouteProgress(with: self.latestPassengerLocation)
                self.fitTripRequestID = UUID()
            }
        }
    }

    private func resetWalkingRouteProgress(for route: WalkingRoute?) {
        furthestConfirmedWalkingProgressMetres = 0
        walkingOffRouteCandidateCount = 0
        hasStartedWalkingRouteProgress = false
        walkingRouteProgress = nil
        if let route,
           let passengerLocation = latestPassengerLocation {
            walkingRouteProgress = WalkingRouteProgressEngine.progress(for: passengerLocation, route: route)
            furthestConfirmedWalkingProgressMetres = walkingRouteProgress?.progressDistanceMetres ?? 0
        }
    }

    private func pickupLocationForActiveLeg() -> CLLocation? {
        let pickupPoint = activeJourneyLeg?.boardingPickupPoint ?? recommendedPickupPoint ?? selectedPickupPoint
        guard let pickupPoint else { return nil }
        return CLLocation(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
    }

    private func coordinate(on coordinates: [CLLocationCoordinate2D], at distance: CLLocationDistance) -> CLLocationCoordinate2D? {
        let validCoordinates = coordinates.filter(CLLocationCoordinate2DIsValid)
        guard let first = validCoordinates.first else { return nil }
        guard distance > 0 else { return first }
        var accumulated: CLLocationDistance = 0
        for index in 1..<validCoordinates.count {
            let start = validCoordinates[index - 1]
            let end = validCoordinates[index]
            let segmentLength = CLLocation(latitude: start.latitude, longitude: start.longitude)
                .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
            guard segmentLength > 0 else { continue }
            if accumulated + segmentLength >= distance {
                let fraction = min(max((distance - accumulated) / segmentLength, 0), 1)
                return CLLocationCoordinate2D(
                    latitude: start.latitude + ((end.latitude - start.latitude) * fraction),
                    longitude: start.longitude + ((end.longitude - start.longitude) * fraction)
                )
            }
            accumulated += segmentLength
        }
        return validCoordinates.last
    }

    private func resolvedWalkingRouteOrigin(actualPassengerLocation: CLLocation) -> CLLocationCoordinate2D {
        if let manualOrigin = activePassengerJourney?.walkingOriginCoordinate,
           isValidManualWalkingOrigin(manualOrigin, actualPassengerLocation: actualPassengerLocation) {
            return manualOrigin
        }
        return actualPassengerLocation.coordinate
    }

    private func updateActiveJourneyWalkingOrigin(_ coordinate: CLLocationCoordinate2D?) {
        guard var journey = activePassengerJourney else { return }
        journey.walkingOriginLatitude = coordinate?.latitude
        journey.walkingOriginLongitude = coordinate?.longitude
        journey.updatedAt = Date()
        activePassengerJourney = journey
        passengerJourneyStore.save(journey)
    }

    private func clearWalkingOriginState() {
        walkingRouteOriginCoordinate = nil
        walkingStartDraftCoordinate = nil
        isAdjustingWalkingStart = false
        walkingStartAdjustmentErrorMessage = nil
        lastWalkingRouteRequestOrigin = nil
        lastWalkingRouteRequestPickupID = nil
        lastWalkingRouteRequestLocation = nil
        lastWalkingRouteRequestDate = nil
    }

    private func isValidManualWalkingOrigin(_ coordinate: CLLocationCoordinate2D, actualPassengerLocation: CLLocation) -> Bool {
        guard isValidFiniteCoordinate(coordinate) else { return false }
        let selectedLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return selectedLocation.distance(from: actualPassengerLocation) <= maximumManualWalkingOriginDistanceMetres
    }

    private func isValidFiniteCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        CLLocationCoordinate2DIsValid(coordinate)
            && coordinate.latitude.isFinite
            && coordinate.longitude.isFinite
    }

    private func coordinatesMatch(_ lhs: CLLocationCoordinate2D?, _ rhs: CLLocationCoordinate2D) -> Bool {
        guard let lhs else { return false }
        return abs(lhs.latitude - rhs.latitude) < 0.000001 && abs(lhs.longitude - rhs.longitude) < 0.000001
    }

    private func recalculateNearestPickupPoint(force: Bool) {
        guard let passengerLocation = latestPassengerLocation else {
            nearestPickupPoint = nil
            nearestPickupPointDistanceMetres = nil
            lastNearestCalculationLocation = nil
            lastNearestCalculationRouteID = selectedRouteID
            return
        }

        if !force,
           let lastNearestCalculationLocation,
           lastNearestCalculationRouteID == selectedRouteID,
           passengerLocation.distance(from: lastNearestCalculationLocation) < 10 {
            return
        }

        lastNearestCalculationLocation = passengerLocation
        lastNearestCalculationRouteID = selectedRouteID

        let matchingPickupPoints = visiblePickupPoints.filter { pickupPoint in
            guard pickupPoint.isActive,
                  CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)) else {
                return false
            }

            if !selectedRouteIDSet.isEmpty {
                return !selectedRouteIDSet.isDisjoint(with: Set(pickupPoint.routeIDs))
            }

            return true
        }

        var nearestPoint: PickupPoint?
        var nearestDistance: CLLocationDistance?

        for pickupPoint in matchingPickupPoints {
            let pickupLocation = CLLocation(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
            let distance = passengerLocation.distance(from: pickupLocation)

            if nearestDistance == nil || distance < (nearestDistance ?? .greatestFiniteMagnitude) {
                nearestPoint = pickupPoint
                nearestDistance = distance
            }
        }

        nearestPickupPoint = nearestPoint
        nearestPickupPointDistanceMetres = nearestDistance
    }

    private func updateVisiblePickupPoints() {
        visiblePickupPoints = pickupPoints.filter { pickupPoint in
            guard pickupPoint.isActive else {
                return false
            }

            if !selectedRouteIDSet.isEmpty {
                return !selectedRouteIDSet.isDisjoint(with: Set(pickupPoint.routeIDs))
            }

            return true
        }
    }

    private func recalculateETA() {
        let result = VehicleETAService.soonestApproachingVehicle(
            from: latestLiveVehicles,
            to: etaDestinationPickupPoint,
            selectedRouteID: selectedRouteID
        )

        approachingVehicle = result?.vehicle
        estimatedArrivalSeconds = result?.estimatedArrivalSeconds
        estimatedArrivalResult = result
    }

    private var recommendationVehicleSignature: String {
        latestLiveVehicles
            .map { vehicle in
                "\(vehicle.id):\(vehicle.routeID):\(vehicle.lastSeenAt.timeIntervalSince1970):\(vehicle.latitude):\(vehicle.longitude):\(vehicle.operationalStatus.rawValue)"
            }
            .joined(separator: "|")
    }

    private static func loadBundledRoutes() -> [BusRoute] {
        guard let routeURL = Bundle.main.url(forResource: "sxm_bus_routes", withExtension: "geojson") else {
            AppLogger.debug("Route selection failed: sxm_bus_routes.geojson is missing from the app bundle", category: .route)
            return []
        }

        do {
            let routeData = try Data(contentsOf: routeURL)
            let jsonObject = try JSONSerialization.jsonObject(with: routeData)
            guard let root = jsonObject as? [String: Any],
                  let features = root["features"] as? [[String: Any]] else {
                AppLogger.debug("Route selection failed: sxm_bus_routes.geojson is not a valid FeatureCollection", category: .route)
                return []
            }

            var routes: [BusRoute] = []
            for feature in features {
                if let route = route(from: feature) {
                    routes.append(route)
                }
            }
            return routes
        } catch {
            AppLogger.debug("Route selection failed: unable to read sxm_bus_routes.geojson: \(error.localizedDescription)", category: .route)
            return []
        }
    }

    private static func route(from feature: [String: Any]) -> BusRoute? {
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

    private static func loadBundledPickupPoints() -> [PickupPoint] {
        guard let pickupURL = Bundle.main.url(forResource: "sxm_pickup_points", withExtension: "geojson") else {
            AppLogger.debug("Nearest pickup point failed: sxm_pickup_points.geojson is missing from the app bundle", category: .pickup)
            return []
        }

        do {
            let pickupData = try Data(contentsOf: pickupURL)
            let jsonObject = try JSONSerialization.jsonObject(with: pickupData)
            guard let root = jsonObject as? [String: Any],
                  let features = root["features"] as? [[String: Any]] else {
                AppLogger.debug("Nearest pickup point failed: sxm_pickup_points.geojson is not a valid FeatureCollection", category: .pickup)
                return []
            }

            var pickupPoints: [PickupPoint] = []
            for feature in features {
                if let pickupPoint = pickupPoint(from: feature) {
                    pickupPoints.append(pickupPoint)
                }
            }
            return pickupPoints
        } catch {
            AppLogger.debug("Nearest pickup point failed: unable to read sxm_pickup_points.geojson: \(error.localizedDescription)", category: .pickup)
            return []
        }
    }

    private static func pickupPoint(from feature: [String: Any]) -> PickupPoint? {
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

    private static func optionalStringValue(for key: String, in properties: [String: Any]) -> String? {
        let value = stringValue(for: key, in: properties)
        return value.isEmpty ? nil : value
    }

    private static func stringArrayValue(for key: String, in properties: [String: Any]) -> [String] {
        guard let value = properties[key] else {
            return []
        }

        if let strings = value as? [String] {
            return strings
        }

        if let strings = value as? [NSString] {
            return strings.map { $0 as String }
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

    private static func doubleValue(from value: Any) -> Double? {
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

struct PassengerPreferences: Codable, Equatable {
    var favoriteDestinationIDs: [String] = []
    var favoriteRouteIDs: [String] = []
    var recentDestinationIDs: [String] = []
    var homeDestinationID: String?
    var workDestinationID: String?
}

enum SavedPlaceKind: String, CaseIterable, Identifiable {
    case home, work
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var systemImage: String { self == .home ? "house.fill" : "briefcase.fill" }
}

struct PassengerPreferencesStore {
    private let key: String
    private let defaults: UserDefaults

    init(key: String = "SXMLiveBus.PassengerPreferences.v1", defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    func load() -> PassengerPreferences {
        guard let data = defaults.data(forKey: key),
              let preferences = try? JSONDecoder().decode(PassengerPreferences.self, from: data) else {
            return PassengerPreferences()
        }
        return preferences
    }

    func save(_ preferences: PassengerPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}

enum PassengerJourneyState: String, Codable, CaseIterable, Identifiable {
    case headingToPickup = "heading_to_pickup"
    case waitingAtPickup = "waiting_at_pickup"
    case busApproaching = "bus_approaching"
    case riding
    case transferRequired = "transfer_required"
    case approachingDestination = "approaching_destination"
    case completed
    case cancelled

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .headingToPickup: return "Heading to pickup"
        case .waitingAtPickup: return "Waiting at pickup"
        case .busApproaching: return "Bus approaching"
        case .riding: return "Riding"
        case .transferRequired: return "Transfer required"
        case .approachingDestination: return "Approaching destination"
        case .completed: return "Completed"
        case .cancelled: return "Cancelled"
        }
    }

    var primaryActionTitle: String {
        switch self {
        case .headingToPickup: return "I'm at the pickup area"
        case .waitingAtPickup: return "Select approaching bus"
        case .busApproaching: return "I boarded this bus"
        case .riding: return "I got off"
        case .transferRequired: return "I reached the transfer point"
        case .approachingDestination: return "Complete journey"
        case .completed: return "Journey complete"
        case .cancelled: return "Journey cancelled"
        }
    }

    var isTerminal: Bool {
        self == .completed || self == .cancelled
    }
}

struct PassengerJourney: Identifiable, Codable, Equatable {
    let id: String
    let destinationID: String
    let destinationDisplayName: String
    let selectedRouteIDs: [String]
    let selectedRouteDirections: [String]
    let recommendedPickupID: String?
    let transferPickupID: String?
    var walkingOriginLatitude: Double?
    var walkingOriginLongitude: Double?
    let destinationLatitude: Double?
    let destinationLongitude: Double?
    var selectedVehicleID: String?
    var state: PassengerJourneyState
    let createdAt: Date
    var updatedAt: Date
    var currentLegIndex: Int
    let totalLegCount: Int
    var lastKnownETASeconds: TimeInterval?
    var restoredFromPersistence: Bool

    var walkingOriginCoordinate: CLLocationCoordinate2D? {
        guard let walkingOriginLatitude,
              let walkingOriginLongitude else {
            return nil
        }
        let coordinate = CLLocationCoordinate2D(latitude: walkingOriginLatitude, longitude: walkingOriginLongitude)
        return CLLocationCoordinate2DIsValid(coordinate) && coordinate.latitude.isFinite && coordinate.longitude.isFinite ? coordinate : nil
    }
}

struct PassengerJourneyStore {
    private let key: String
    private let defaults: UserDefaults

    init(key: String = "SXMLiveBus.ActivePassengerJourney.v1", defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    func load() -> PassengerJourney? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(PassengerJourney.self, from: data)
    }

    func save(_ journey: PassengerJourney) {
        guard let data = try? JSONEncoder().encode(journey) else {
            return
        }
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
