import Foundation
import Combine
import CoreLocation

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
    @Published private(set) var activePassengerJourney: PassengerJourney?
    @Published private(set) var walkingRouteToPickup: WalkingRoute?
    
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
    
    var selectedRouteID: String? {
        selectedRoute?.routeID
    }
    
    var selectedRouteIDs: [String] {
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
        selectedRecommendation != nil || activePassengerJourney != nil
    }
    
    var activeJourneyLeg: RouteRecommendationLeg? {
        selectedRecommendation?.legs.first { $0.legIndex == activeJourneyLegIndex }
            ?? selectedRecommendation?.legs.first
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
        routeRecommendationService: RouteRecommendationService? = nil
    ) {
        let bundledGeometries = RouteGeometry.loadBundledGeometries()
        self.destinationCatalog = destinationCatalog ?? DestinationCatalog()
        self.routeRecommendationService = routeRecommendationService ?? RouteRecommendationService(routeGeometries: bundledGeometries)
        self.routeGeometries = bundledGeometries
        self.passengerPreferencesStore = PassengerPreferencesStore()
        self.passengerJourneyStore = PassengerJourneyStore()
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
        refreshWalkingRouteToPickup()
        recalculateNearestPickupPoint(force: false)
        refreshRecommendationIfNeeded()
    }
    
    func updateLiveVehicles(_ vehicles: [LiveVehicle]) {
        latestLiveVehicles = vehicles
        lastLiveVehicleUpdateTime = Date()
        if let selectedVehicle,
           !vehicles.contains(where: { $0.id == selectedVehicle.id }) {
            self.selectedVehicle = nil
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
    
    func selectDestination(_ destination: Destination) {
        selectedDestination = destination
        recordRecentDestination(destination)
        destinationSearchText = ""
        isDestinationSearchPresented = false
        calculateRecommendations()
        isRouteRecommendationsPresented = true
        tripSelectionState = .reviewingRecommendations
    }
    
    func toggleFavoriteDestination(_ destination: Destination) {
        if favoriteDestinationIDs.contains(destination.id) {
            favoriteDestinationIDs.removeAll { $0 == destination.id }
        } else {
            favoriteDestinationIDs.insert(destination.id, at: 0)
        }
        savePassengerPreferences()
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
    }
    
    func selectRecommendation(_ recommendation: RouteRecommendation) {
        selectedRecommendation = recommendation
        activeJourneyLegIndex = 1
        applyActiveJourneyLeg()
        selectedVehicle = nil
        isRouteRecommendationsPresented = false
        tripSelectionState = .activeTrip
        startPassengerJourney(from: recommendation)
        recalculateETA()
        refreshWalkingRouteToPickup()
        fitTripRequestID = UUID()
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
        passengerJourneyStore.clear()
    }
    
    private func clearTripStateKeepingManualRoute() {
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
        prunePassengerPreferences()
    }
    
    private func savePassengerPreferences() {
        passengerPreferencesStore.save(
            PassengerPreferences(
                favoriteDestinationIDs: favoriteDestinationIDs,
                favoriteRouteIDs: favoriteRouteIDs,
                recentDestinationIDs: recentDestinationIDs
            )
        )
    }
    
    private func prunePassengerPreferences() {
        let destinationIDs = Set(destinationCatalog.destinations.map(\.id))
        let routeIDs = Set(availableRoutes.map(\.routeID))
        let prunedFavoriteDestinationIDs = favoriteDestinationIDs.filter { destinationIDs.contains($0) }
        let prunedFavoriteRouteIDs = favoriteRouteIDs.filter { routeIDs.contains($0) }
        let prunedRecentDestinationIDs = recentDestinationIDs.filter { destinationIDs.contains($0) }
        if prunedFavoriteDestinationIDs != favoriteDestinationIDs ||
            prunedFavoriteRouteIDs != favoriteRouteIDs ||
            prunedRecentDestinationIDs != recentDestinationIDs {
            favoriteDestinationIDs = prunedFavoriteDestinationIDs
            favoriteRouteIDs = prunedFavoriteRouteIDs
            recentDestinationIDs = prunedRecentDestinationIDs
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
        
        selectedRoute = activeLeg.route
        recommendedPickupPoint = selectedRecommendation.legs.first?.boardingPickupPoint
        transferPoint = selectedRecommendation.transferArrivalPickupPoint
        transferDeparturePickupPoint = selectedRecommendation.transferDeparturePickupPoint
        selectedPickupPoint = activeLeg.boardingPickupPoint
        recalculateETA()
        refreshWalkingRouteToPickup()
    }
    
    private func refreshWalkingRouteToPickup() {
        guard activePassengerJourney?.state == .headingToPickup,
              let passengerLocation = latestPassengerLocation,
              let pickupPoint = activeJourneyLeg?.boardingPickupPoint ?? recommendedPickupPoint ?? selectedPickupPoint,
              CLLocationCoordinate2DIsValid(passengerLocation.coordinate) else {
            walkingRouteToPickup = nil
            return
        }
        
        walkingRouteToPickup = WalkingDirectionsFactory.fallbackRoute(
            from: passengerLocation.coordinate,
            to: pickupPoint
        )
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
