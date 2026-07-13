import CoreLocation
import Foundation
import Testing
@testable import SXM_Bus_Tracker

struct SXM_Bus_TrackerTests {
    private let westboundRouteID = "demo-philipsburg-maho-westbound"
    private let eastboundRouteID = "demo-maho-philipsburg-eastbound"
    private let northboundRouteID = "demo-cole-bay-dutch-quarter-northbound"
    private let southboundRouteID = "demo-dutch-quarter-cole-bay-southbound"
    private let routeGroupID = "demo-philipsburg-maho"
    private let transferRouteGroupID = "demo-cole-bay-dutch-quarter"
    private let driverDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    private let driverEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    
    private var westboundCoordinates: [CLLocationCoordinate2D] {
        [
            CLLocationCoordinate2D(latitude: 18.0262, longitude: -63.0458),
            CLLocationCoordinate2D(latitude: 18.0319, longitude: -63.0661),
            CLLocationCoordinate2D(latitude: 18.0360, longitude: -63.0784),
            CLLocationCoordinate2D(latitude: 18.0416, longitude: -63.1055),
            CLLocationCoordinate2D(latitude: 18.0391, longitude: -63.1267)
        ]
    }
    
    private var northboundCoordinates: [CLLocationCoordinate2D] {
        [
            CLLocationCoordinate2D(latitude: 18.0360, longitude: -63.0784),
            CLLocationCoordinate2D(latitude: 18.0384, longitude: -63.0705),
            CLLocationCoordinate2D(latitude: 18.0410, longitude: -63.0618),
            CLLocationCoordinate2D(latitude: 18.0430, longitude: -63.0548),
            CLLocationCoordinate2D(latitude: 18.0442, longitude: -63.0485)
        ]
    }
    
    @Test func projectsCoordinateOntoRouteSegment() throws {
        let coordinate = CLLocationCoordinate2D(latitude: 18.0319, longitude: -63.0661)
        let projection = try #require(RouteDistanceCalculator.project(coordinate: coordinate, on: westboundCoordinates))
        
        #expect(projection.segmentIndex >= 0)
        #expect(projection.progressAlongRouteMetres > 0)
        #expect(projection.distanceFromRouteMetres < 25)
    }
    
    @Test func westboundRecommendationFromPhilipsburgToMaho() throws {
        let response = recommendationResponse(
            destination: mahoDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.route.routeID == westboundRouteID)
        #expect(recommendation.recommendedBoardingPickupPoint.id == "west-philipsburg")
        #expect(recommendation.type == .direct)
    }
    
    @Test func eastboundRecommendationFromMahoToPhilipsburg() throws {
        let response = recommendationResponse(
            destination: philipsburgDestination,
            passengerLocation: CLLocation(latitude: 18.0391, longitude: -63.1267)
        )
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.route.routeID == eastboundRouteID)
        #expect(recommendation.recommendedBoardingPickupPoint.id == "east-maho")
        #expect(recommendation.type == .direct)
    }
    
    @Test func boardingPickupMustOccurBeforeDestination() {
        let routeID = "ordered-route"
        let route = BusRoute(
            id: routeID,
            routeID: routeID,
            routeGroupID: "ordered-group",
            name: routeID,
            displayName: "Ordered Demo",
            originName: "Start",
            destinationName: "End",
            originDestinationID: "start",
            terminalDestinationID: "midpoint",
            colorHex: "#E53935",
            direction: "test",
            isActive: true,
            loops: false,
            reverseRouteID: nil,
            destinationIDs: ["midpoint"]
        )
        let destination = Destination(
            id: "midpoint",
            displayName: "Midpoint",
            aliases: [],
            coordinate: CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900),
            supportedRouteGroupIDs: ["ordered-group"],
            description: nil,
            isAvailable: true,
            unavailableReason: nil
        )
        let pickupAfterDestination = PickupPoint(
            id: "after-destination",
            pickupPointID: "after-destination",
            name: "After Destination",
            landmark: "",
            routeIDs: [routeID],
            routeGroupIDs: ["ordered-group"],
            direction: "test",
            isOfficialStop: false,
            isAccessible: false,
            isActive: true,
            latitude: 18.0000,
            longitude: -62.9800
        )
        let service = RouteRecommendationService(
            routeGeometries: [
                routeID: RouteGeometry(
                    routeID: routeID,
                    coordinates: [
                        CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
                        CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900),
                        CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9800)
                    ],
                    direction: "test",
                    loops: false
                )
            ],
            transferCatalog: TransferCatalog(transfers: [])
        )
        let response = service.recommendations(
            for: destination,
            passengerLocation: CLLocation(latitude: 18.0000, longitude: -62.9810),
            availableRoutes: [route],
            pickupPoints: [pickupAfterDestination],
            liveVehicles: []
        )
        
        #expect(response.recommendations.isEmpty)
        #expect(response.emptyStateMessage == "No supported route is available with the current demo data.")
    }
    
    @Test func noTransferRecommendationWhenTransferCatalogIsEmpty() {
        let response = recommendationResponse(
            destination: unavailableDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )
        
        #expect(response.recommendations.isEmpty)
        #expect(response.emptyStateMessage == "No supported route is available with the current demo data.")
    }
    
    @Test func directRouteRemainsPreferredOverTransferJourney() throws {
        let response = transferRecommendationResponse(
            destination: mahoDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.type == .direct)
        #expect(recommendation.legs.count == 1)
        #expect(recommendation.route.routeID == westboundRouteID)
    }
    
    @Test func oneTransferRecommendationFoundWhenNoDirectRouteExists() throws {
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.legs.count == 2)
        #expect(recommendation.legs[0].routeID == westboundRouteID)
        #expect(recommendation.legs[1].routeID == northboundRouteID)
        #expect(recommendation.transferArrivalPickupPoint?.id == "west-cole-bay")
        #expect(recommendation.transferDeparturePickupPoint?.id == "north-cole-bay")
    }
    
    @Test func transferProgressOrderingIsValid() throws {
        let recommendation = try #require(transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        ).recommendations.first)
        
        #expect(recommendation.legs[0].boardingPickupPoint.id == "west-philipsburg")
        #expect(recommendation.legs[0].exitPickupPoint?.id == "west-cole-bay")
        #expect(recommendation.legs[1].boardingPickupPoint.id == "north-cole-bay")
    }
    
    @Test func wrongDirectionFirstLegIsRejected() {
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458),
            transfers: [validTransfer(from: eastboundRouteID, to: northboundRouteID)]
        )
        
        #expect(response.recommendations.isEmpty)
    }
    
    @Test func wrongDirectionSecondLegIsRejected() {
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458),
            transfers: [validTransfer(from: westboundRouteID, to: southboundRouteID)]
        )
        
        #expect(response.recommendations.isEmpty)
    }
    
    @Test func transferWithMissingPickupIDIsRejected() {
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458),
            transfers: [validTransfer(arrivalPickupID: "missing-pickup")]
        )
        
        #expect(response.recommendations.isEmpty)
    }
    
    @Test func inactiveTransferIsRejected() {
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458),
            transfers: [validTransfer(isActive: false)]
        )
        
        #expect(response.recommendations.isEmpty)
    }
    
    @Test func sameRouteTransferLoopIsRejected() {
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458),
            transfers: [validTransfer(from: westboundRouteID, to: westboundRouteID)]
        )
        
        #expect(response.recommendations.isEmpty)
    }
    
    @Test func maximumOneTransferIsEnforced() throws {
        let recommendation = try #require(transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        ).recommendations.first)
        
        #expect(recommendation.legs.count == 2)
    }
    
    @Test func transferRankingUsesWalkingDistance() throws {
        let fartherTransfer = validTransfer(id: "farther", departurePickupID: "north-middle", walkingDistance: 500)
        let closerTransfer = validTransfer(id: "closer", walkingDistance: 80)
        let response = transferRecommendationResponse(
            destination: dutchQuarterDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458),
            transfers: [fartherTransfer, closerTransfer]
        )
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.transfer?.id == "closer")
    }
    
    @Test func passengerLocationUnavailableStillProvidesRoutePlan() throws {
        let response = transferRecommendationResponse(destination: dutchQuarterDestination, passengerLocation: nil)
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.legs.count <= 2)
        #expect(recommendation.explanation?.contains("Location is required") == true || recommendation.type != .direct)
    }
    
    @Test @MainActor func clearingTransferJourneyResetsSelectedRoutes() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Dutch Quarter"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 2 })
        viewModel.selectJourneyRecommendation(recommendation)
        
        viewModel.clearJourney()
        
        #expect(viewModel.selectedRouteIDs.isEmpty)
        #expect(viewModel.selectedRecommendation == nil)
        #expect(viewModel.transferPoint == nil)
    }
    
    @Test @MainActor func activatingSecondLegUpdatesActiveRouteState() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Dutch Quarter"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 2 })
        viewModel.selectJourneyRecommendation(recommendation)
        
        viewModel.advanceToNextLeg()
        
        #expect(viewModel.activeJourneyLegIndex == 2)
        #expect(viewModel.selectedRouteID == recommendation.legs[1].routeID)
    }
    
    @Test @MainActor func directJourneyDetailStateExposesOneActiveLeg() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Maho"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 1 })
        
        viewModel.selectJourneyRecommendation(recommendation)
        
        #expect(viewModel.selectedRecommendation?.legs.count == 1)
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[0]) == .active)
        #expect(!viewModel.canReturnToPreviousJourneyLeg)
        #expect(!viewModel.canAdvanceToNextJourneyLeg)
        #expect(recommendation.transfer == nil)
    }
    
    @Test @MainActor func transferJourneyDetailStateExposesTwoOrderedLegs() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Dutch Quarter"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 2 })
        
        viewModel.selectJourneyRecommendation(recommendation)
        
        #expect(viewModel.selectedRecommendation?.legs.map(\.legIndex) == [1, 2])
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[0]) == .active)
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[1]) == .upcoming)
        #expect(!viewModel.canReturnToPreviousJourneyLeg)
        #expect(viewModel.canAdvanceToNextJourneyLeg)
        #expect(recommendation.transfer?.instructions.isEmpty == false)
    }
    
    @Test @MainActor func returningToPreviousLegUpdatesActiveRouteState() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Dutch Quarter"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 2 })
        viewModel.selectJourneyRecommendation(recommendation)
        
        viewModel.advanceToNextLeg()
        viewModel.returnToPreviousLeg()
        
        #expect(viewModel.activeJourneyLegIndex == 1)
        #expect(viewModel.selectedRouteID == recommendation.legs[0].routeID)
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[0]) == .active)
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[1]) == .upcoming)
    }
    
    @Test @MainActor func completedActiveAndUpcomingLegStatusesAreCalculated() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Dutch Quarter"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 2 })
        viewModel.selectJourneyRecommendation(recommendation)
        
        viewModel.advanceToNextLeg()
        
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[0]) == .completed)
        #expect(viewModel.journeyLegStatus(for: recommendation.legs[1]) == .active)
        #expect(viewModel.canReturnToPreviousJourneyLeg)
        #expect(!viewModel.canAdvanceToNextJourneyLeg)
    }
    
    @Test @MainActor func clearingJourneyDetailStateResetsActiveJourney() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Dutch Quarter"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 2 })
        viewModel.selectJourneyRecommendation(recommendation)
        
        viewModel.clearJourney()
        
        #expect(viewModel.selectedRecommendation == nil)
        #expect(viewModel.activeJourneyLegIndex == 1)
        #expect(viewModel.selectedRouteIDs.isEmpty)
        #expect(viewModel.recommendedPickupPoint == nil)
        #expect(viewModel.transferPoint == nil)
    }
    
    @Test func journeyPresentationFormatsUnavailableAndStaleStates() throws {
        let leg = RouteRecommendationLeg(
            id: "stale-leg",
            legIndex: 1,
            route: westboundRoute,
            originDestinationID: nil,
            destinationDestinationID: mahoDestination.id,
            boardingPickupPoint: pickup(id: "stale-pickup", routeID: westboundRouteID, direction: "westbound", latitude: 18.0262, longitude: -63.0458),
            exitPickupPoint: nil,
            direction: westboundRoute.directionDisplayName,
            routeGeometryID: westboundRouteID,
            approachingVehicles: [],
            nearestVehicleETA: nil,
            walkingDistanceMetres: nil,
            status: .staleVehicleData
        )
        
        #expect(JourneyPresentationFormatter.eta(nil) == "No bus available")
        #expect(JourneyPresentationFormatter.vehicleDataStatus(for: leg, lastUpdatedAt: Date()).contains("stale"))
        #expect(JourneyPresentationFormatter.lastUpdated(nil) == "No live update yet")
    }
    
    @Test func sameTransferArrivalAndDepartureAvoidsWalkingInstruction() {
        let pickupPoint = pickup(id: "same-transfer", routeID: westboundRouteID, direction: "westbound", latitude: 18.0360, longitude: -63.0784)
        
        let text = JourneyPresentationFormatter.transferWalkText(
            arrival: pickupPoint,
            departure: pickupPoint,
            distanceMetres: 80
        )
        
        #expect(text == "Use the same pickup area for the next route.")
    }
    
    @Test func reverseTransferJourneyRecalculationFindsOppositeDirectionRoutes() throws {
        let response = transferRecommendationResponse(
            destination: philipsburgDestination,
            passengerLocation: CLLocation(latitude: 18.0442, longitude: -63.0485),
            transfers: [validReverseTransfer()]
        )
        
        let recommendation = try #require(response.recommendations.first)
        #expect(recommendation.legs.map(\.routeID) == [southboundRouteID, eastboundRouteID])
    }
    
    @Test @MainActor func mockVehiclesRemainAssociatedWithDirectionSpecificRoutes() {
        let service = MockLiveVehicleService()
        service.startUpdates(for: [westboundRouteID, northboundRouteID])
        
        let routeIDs = Set(service.vehicles.map(\.routeID))
        
        #expect(routeIDs.contains(westboundRouteID))
        #expect(routeIDs.contains(northboundRouteID))
        #expect(!routeIDs.contains(eastboundRouteID))
        #expect(!routeIDs.contains(southboundRouteID))
    }
    
    @Test @MainActor func reverseDirectionSelectionUsesReverseRouteIDAndClearsActiveTrip() throws {
        let viewModel = MapViewModel()
        let westboundRoute = try #require(viewModel.availableRoutes.first { $0.routeID == westboundRouteID })
        viewModel.selectManualRoute(westboundRoute)
        
        viewModel.reverseSelectedRoute()
        
        #expect(viewModel.selectedRouteID == eastboundRouteID)
        #expect(viewModel.selectedDestination == nil)
        #expect(viewModel.selectedRecommendation == nil)
        #expect(viewModel.visiblePickupPoints.allSatisfy { $0.routeIDs.contains(eastboundRouteID) })
    }
    
    @Test func passengerClaimsMapToPassengerRole() throws {
        let user = try AuthenticationClaimsMapper().user(from: claims(role: .passenger))
        
        #expect(user.role == .passenger)
    }
    
    @Test func driverClaimsMapToDriverRole() throws {
        let user = try AuthenticationClaimsMapper().user(from: claims(role: .driver))
        
        #expect(user.role == .driver)
    }
    
    @Test func adminClaimsMapToAdminRole() throws {
        let user = try AuthenticationClaimsMapper().user(from: claims(role: .admin))
        
        #expect(user.role == .admin)
    }
    
    @Test func unknownRoleClaimIsRejected() {
        #expect(throws: AuthenticationError.unknownRole("superuser")) {
            try AuthenticationClaimsMapper().user(from: claims(roleValue: "superuser"))
        }
    }
    
    @Test func missingUserIDIsRejected() {
        #expect(throws: AuthenticationError.malformedClaims("Missing user identifier.")) {
            try AuthenticationClaimsMapper().user(from: claims(userID: nil, role: .passenger))
        }
    }
    
    @Test func disabledAccountIsRejected() {
        #expect(throws: AuthenticationError.disabledAccount) {
            try AuthenticationClaimsMapper().user(from: claims(role: .passenger, accountStatus: .disabled))
        }
    }
    
    @Test @MainActor func signInSuccessAuthenticatesCorrectUser() async throws {
        let session = testSession(isDemoRoleSelectionEnabled: true)
        
        await session.signIn(credentials: SignInCredentials(email: "driver.demo@sxmlivebus.local"))
        
        #expect(session.authenticationState == .authenticated)
        #expect(session.currentRole == .driver)
        #expect(session.authenticatedUser?.assignedDriverID == "demo-driver-1")
    }
    
    @Test @MainActor func signInFailureRemainsSignedOut() async throws {
        let session = testSession(isDemoRoleSelectionEnabled: true)
        
        await session.signIn(credentials: SignInCredentials(email: "missing@sxmlivebus.local"))
        
        #expect(session.currentRole == nil)
        if case .signedOut = session.authenticationState {
            #expect(true)
        } else {
            Issue.record("Expected signedOut state")
        }
    }
    
    @Test @MainActor func sessionRestorationSuccess() async throws {
        let defaults = testDefaults()
        let store = UserDefaultsSessionStore(defaults: defaults)
        let service = LocalDemoAuthenticationService(sessionStore: store)
        let session = AppSession(authenticationProvider: service, configuration: testConfiguration(isDemoRoleSelectionEnabled: true))
        _ = try await service.signIn(credentials: SignInCredentials(email: "passenger.demo@sxmlivebus.local"))
        
        await session.restoreSession()
        
        #expect(session.authenticationState == .authenticated)
        #expect(session.currentRole == .passenger)
    }
    
    @Test @MainActor func sessionRestorationExpirationReturnsSignedOut() async throws {
        let defaults = testDefaults()
        let store = UserDefaultsSessionStore(defaults: defaults)
        let expiredSession = AuthenticationSession(result: AuthenticationResult(
            user: try AuthenticationClaimsMapper().user(from: claims(role: .admin, expiresAt: Date().addingTimeInterval(60))),
            accessToken: "expired",
            refreshToken: nil,
            tokenExpiration: Date().addingTimeInterval(-60)
        ))
        try store.saveSession(expiredSession)
        let session = AppSession(
            authenticationProvider: LocalDemoAuthenticationService(sessionStore: store),
            configuration: testConfiguration(isDemoRoleSelectionEnabled: true)
        )
        
        await session.restoreSession()
        
        #expect(session.currentRole == nil)
        #expect(session.authenticationError == .expiredSession)
    }
    
    @Test @MainActor func signOutClearsAuthenticatedUser() async throws {
        let session = testSession(isDemoRoleSelectionEnabled: true)
        await session.signIn(credentials: SignInCredentials(email: "admin.demo@sxmlivebus.local"))
        
        await session.signOut()
        
        #expect(session.authenticatedUser == nil)
        #expect(session.currentRole == nil)
        #expect(session.authenticationState == .signedOut(message: nil))
    }
    
    @Test @MainActor func expiredSessionReturnsToSignedOut() async throws {
        let session = testSession(isDemoRoleSelectionEnabled: true)
        await session.signIn(credentials: SignInCredentials(email: "passenger.demo@sxmlivebus.local"))
        
        await session.handleExpiredSession()
        
        #expect(session.authenticatedUser == nil)
        #expect(session.authenticationError == .expiredSession)
    }
    
    @Test @MainActor func productionConfigurationDisablesDemoAccountSwitching() {
        let session = testSession(isDemoRoleSelectionEnabled: false)
        
        #expect(!session.isDemoAccountSwitchingEnabled)
    }
    
    @Test @MainActor func debugConfigurationPermitsDemoAccountSwitchingWhenEnabled() {
        let session = testSession(isDemoRoleSelectionEnabled: true)
        
        #if DEBUG
        #expect(session.isDemoAccountSwitchingEnabled)
        #else
        #expect(!session.isDemoAccountSwitchingEnabled)
        #endif
    }
    
    @Test @MainActor func authenticatedRoleSelectsCorrectRootExperienceState() async {
        let session = testSession(isDemoRoleSelectionEnabled: true)
        
        await session.signIn(credentials: SignInCredentials(email: "admin.demo@sxmlivebus.local"))
        
        #expect(session.currentRole == .admin)
        #expect(session.isSignedIn)
    }
    
    @Test @MainActor func passengerVehicleServiceStopsWhenLeavingPassengerMode() {
        let service = MockLiveVehicleService()
        service.startUpdates(for: [westboundRouteID])
        
        service.stopUpdates()
        
        #expect(!service.isRunning)
        #expect(!service.isLoading)
    }
    
    @Test @MainActor func driverTripStartsOnlyWithSelectedVehicleAndRoute() async throws {
        let viewModel = DriverViewModel(availableRoutes: [westboundRoute], availableVehicles: DriverViewModel.defaultVehicles)
        
        #expect(!(await viewModel.startTrip()))
        #expect(viewModel.tripStatus == .notReady)
        
        viewModel.selectedVehicle = viewModel.availableVehicles[0]
        #expect(!(await viewModel.startTrip()))
        #expect(viewModel.tripStatus == .notReady)
        
        viewModel.selectedRoute = westboundRoute
        #expect(await viewModel.startTrip())
        
        #expect(viewModel.tripStatus == .active)
        #expect(viewModel.connectionStatus == .demoConnected)
        #expect(viewModel.activeTripSession?.route.routeID == westboundRouteID)
    }
    
    @Test @MainActor func activeTripUsesActivePresentationState() async {
        let viewModel = await activeDriverViewModel()
        
        #expect(viewModel.presentationState == .activeTrip)
    }
    
    @Test @MainActor func setupPresentationIsUsedWhenNoTripIsActive() {
        let viewModel = DriverViewModel(availableRoutes: [westboundRoute], availableVehicles: DriverViewModel.defaultVehicles)
        
        #expect(viewModel.presentationState == .setup)
        #expect(!viewModel.canEndTrip)
    }
    
    @Test @MainActor func startTripCannotRunTwice() async throws {
        let viewModel = await activeDriverViewModel()
        let firstTripID = try #require(viewModel.activeTripSession?.id)
        
        #expect(!(await viewModel.startTrip()))
        
        #expect(viewModel.activeTripSession?.id == firstTripID)
        #expect(viewModel.tripStatus == .active)
    }
    
    @Test @MainActor func driverTripEndsCorrectly() async throws {
        let viewModel = await activeDriverViewModel()
        
        await viewModel.endTrip()
        
        #expect(viewModel.tripStatus == .ended)
        #expect(viewModel.connectionStatus == .offline)
        #expect(viewModel.activeTripSession?.endedAt != nil)
    }
    
    @Test @MainActor func endTripReturnsToSetupPresentationState() async {
        let viewModel = await activeDriverViewModel()
        
        await viewModel.endTrip()
        
        #expect(viewModel.presentationState == .setup)
        #expect(!viewModel.canEndTrip)
        #expect(viewModel.canStartTrip)
    }
    
    @Test @MainActor func driverSimulationCleansUpOnRoleSwitch() async throws {
        let viewModel = await activeDriverViewModel()
        
        viewModel.cleanup()
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(viewModel.tripStatus == .ended)
        #expect(viewModel.connectionStatus == .offline)
        #expect(viewModel.presentationState == .setup)
    }
    
    @Test @MainActor func driverSimulationCleansUpOnSignOut() async {
        let viewModel = await activeDriverViewModel()
        
        viewModel.cleanup()
        try? await Task.sleep(for: .milliseconds(50))
        
        #expect(viewModel.tripStatus == .ended)
        #expect(!viewModel.canEndTrip)
    }
    
    @Test @MainActor func selectedVehicleAndRouteAppearInActiveTripState() async throws {
        let viewModel = await activeDriverViewModel()
        let session = try #require(viewModel.activeTripSession)
        
        #expect(session.vehicle.id == DriverViewModel.defaultVehicles[1].id)
        #expect(session.route.routeID == westboundRouteID)
        #expect(session.route.directionDisplayName == westboundRoute.directionDisplayName)
    }
    
    @Test @MainActor func endTripActionIsNotActiveBeforeTripBegins() {
        let viewModel = DriverViewModel(availableRoutes: [westboundRoute], availableVehicles: DriverViewModel.defaultVehicles)
        
        #expect(!viewModel.canEndTrip)
        #expect(viewModel.presentationState == .setup)
    }
    
    @Test @MainActor func driverVehicleDTODecodesToDomainModel() throws {
        let data = #"{"id":"bus-204","vehicle_code":"BUS 204","display_name":"BUS 204"}"#.data(using: .utf8)!
        let dto = try driverDecoder.decode(DriverVehicleDTO.self, from: data)
        let vehicle = dto.assignment
        
        #expect(vehicle.id == "bus-204")
        #expect(vehicle.vehicleCode == "BUS 204")
        #expect(vehicle.displayName == "BUS 204")
    }
    
    @Test @MainActor func driverTripDTODecodesToSession() throws {
        let trip = try driverDecoder.decode(DriverTripDTO.self, from: driverTripResponseData())
        let session = trip.session(driver: DriverProfile(id: "driver-1", displayName: "Test Driver"))
        
        #expect(session.id == "trip-1")
        #expect(session.vehicle.id == "bus-204")
        #expect(session.route.routeID == northboundRouteID)
        #expect(session.lastLocationAt != nil)
    }
    
    @Test @MainActor func startTripRequestEncodesSnakeCase() throws {
        let request = StartDriverTripRequestDTO(vehicleID: "bus-204", routeID: northboundRouteID)
        let encoded = try driverEncoder.encode(request)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: String])
        
        #expect(object["vehicle_id"] == "bus-204")
        #expect(object["route_id"] == northboundRouteID)
    }
    
    @Test @MainActor func validDriverLocationCreatesUploadEvent() {
        var factory = DriverLocationEventFactory()
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 18.0430, longitude: -63.0548),
            altitude: 0,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            course: 90,
            speed: 7,
            timestamp: Date()
        )
        
        let event = factory.event(from: location)
        
        #expect(event?.clientEventID.isEmpty == false)
        #expect(event?.latitude == 18.0430)
        #expect(event?.longitude == -63.0548)
        #expect(event?.horizontalAccuracy == 8)
        #expect(event?.speed == 7)
        #expect(event?.heading == 90)
    }
    
    @Test @MainActor func invalidDriverLocationsAreFiltered() {
        var factory = DriverLocationEventFactory()
        let poorAccuracy = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 18.0430, longitude: -63.0548),
            altitude: 0,
            horizontalAccuracy: 150,
            verticalAccuracy: 8,
            timestamp: Date()
        )
        let impossibleSpeed = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 18.0431, longitude: -63.0547),
            altitude: 0,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            course: 90,
            speed: 90,
            timestamp: Date().addingTimeInterval(1)
        )
        
        #expect(factory.event(from: poorAccuracy) == nil)
        #expect(factory.event(from: impossibleSpeed) == nil)
    }
    
    @Test @MainActor func driverLocationFactoryPreventsNearDuplicateSamples() throws {
        var factory = DriverLocationEventFactory()
        let first = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 18.0430, longitude: -63.0548),
            altitude: 0,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: Date()
        )
        let duplicate = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 18.0430001, longitude: -63.0548001),
            altitude: 0,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: first.timestamp.addingTimeInterval(1)
        )
        
        #expect(factory.event(from: first) != nil)
        #expect(factory.event(from: duplicate) == nil)
    }
    
    @Test @MainActor func offlineDriverLocationQueueOrdersAndDeduplicatesEvents() throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 10)
        defer { try? queue.clear() }
        let first = driverLocationEvent(id: "event-1", recordedAt: Date(timeIntervalSince1970: 1))
        let second = driverLocationEvent(id: "event-2", recordedAt: Date(timeIntervalSince1970: 2))
        
        try queue.enqueue(second, tripID: "trip-1")
        try queue.enqueue(first, tripID: "trip-1")
        try queue.enqueue(first, tripID: "trip-1")
        let batch = try queue.batch(for: "trip-1")
        
        #expect(batch.map(\.event.clientEventID) == ["event-2", "event-1"])
        #expect(try queue.snapshot().pendingCount == 2)
    }
    
    @Test @MainActor func offlineDriverLocationQueueEnforcesMaximumCount() throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 2)
        defer { try? queue.clear() }
        
        try queue.enqueue(driverLocationEvent(id: "event-1"), tripID: "trip-1")
        try queue.enqueue(driverLocationEvent(id: "event-2"), tripID: "trip-1")
        try queue.enqueue(driverLocationEvent(id: "event-3"), tripID: "trip-1")
        
        #expect(try queue.batch(for: "trip-1").map(\.event.clientEventID) == ["event-2", "event-3"])
    }
    
    @Test @MainActor func offlineDriverLocationQueueDropsExpiredEvents() throws {
        let fileURL = temporaryQueueURL()
        let queue = DriverLocationQueue(fileURL: fileURL, maxAge: 60)
        let expired = QueuedDriverLocationEvent(
            tripID: "trip-1",
            event: driverLocationEvent(id: "expired"),
            enqueuedAt: Date().addingTimeInterval(-120)
        )
        let fresh = QueuedDriverLocationEvent(
            tripID: "trip-1",
            event: driverLocationEvent(id: "fresh"),
            enqueuedAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode([expired, fresh]).write(to: fileURL, options: [.atomic])
        defer { try? queue.clear() }
        
        #expect(try queue.batch(for: "trip-1").map(\.event.clientEventID) == ["fresh"])
    }
    
    @Test @MainActor func successfulUploadRemovalClearsAcceptedAndDuplicateEvents() throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 10)
        defer { try? queue.clear() }
        try queue.enqueue(driverLocationEvent(id: "accepted"), tripID: "trip-1")
        try queue.enqueue(driverLocationEvent(id: "duplicate"), tripID: "trip-1")
        try queue.enqueue(driverLocationEvent(id: "pending"), tripID: "trip-1")
        
        try queue.remove(eventIDs: ["accepted", "duplicate"])
        
        #expect(try queue.batch(for: "trip-1").map(\.event.clientEventID) == ["pending"])
    }
    
    @Test @MainActor func failedUploadRetainsQueuedEvents() throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 10)
        defer { try? queue.clear() }
        try queue.enqueue(driverLocationEvent(id: "event-1"), tripID: "trip-1")
        queue.markUploadFailure("Network unavailable")
        
        #expect(try queue.snapshot().pendingCount == 1)
        #expect(try queue.snapshot().lastUploadError == "Network unavailable")
    }
    
    @Test @MainActor func failedCoordinatorUploadRetainsEventsAndReconnects() async throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 10)
        defer { try? queue.clear() }
        try queue.enqueue(driverLocationEvent(id: "event-1"), tripID: "trip-1")
        let service = TestDriverUploadService(results: [
            .failure(APIError.networkFailed(URLError(.cannotConnectToHost)))
        ])
        let coordinator = DriverLocationUploadCoordinator(queue: queue, service: service)
        
        let didUpload = await coordinator.uploadPendingOnce(tripID: "trip-1")
        
        #expect(!didUpload)
        #expect(coordinator.connectionState == .reconnecting)
        #expect(coordinator.pendingEventCount == 1)
        #expect(coordinator.lastSuccessfulUpload == nil)
        #expect(coordinator.lastUploadError != nil)
        #expect(try queue.batch(for: "trip-1").map(\.event.clientEventID) == ["event-1"])
    }
    
    @Test @MainActor func coordinatorDrainsQueuedEventsAfterRecovery() async throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 10)
        defer { try? queue.clear() }
        try queue.enqueue(driverLocationEvent(id: "event-1"), tripID: "trip-1")
        let service = TestDriverUploadService(results: [
            .failure(APIError.networkFailed(URLError(.cannotConnectToHost))),
            .success(DriverLocationUploadResponseDTO(acceptedEventIDs: ["event-1", "event-2"], duplicateEventIDs: []))
        ])
        let coordinator = DriverLocationUploadCoordinator(queue: queue, service: service)
        
        #expect(!(await coordinator.uploadPendingOnce(tripID: "trip-1")))
        try queue.enqueue(driverLocationEvent(id: "event-2"), tripID: "trip-1")
        let didUpload = await coordinator.uploadPendingOnce(tripID: "trip-1")
        
        #expect(didUpload)
        #expect(coordinator.connectionState == .idle)
        #expect(coordinator.pendingEventCount == 0)
        #expect(coordinator.lastSuccessfulUpload != nil)
        #expect(try queue.batch(for: "trip-1").isEmpty)
        #expect(service.uploadedEventIDs == [["event-1"], ["event-1", "event-2"]])
    }
    
    @Test @MainActor func adminSummaryCountsLocalRoutesCorrectly() {
        let viewModel = AdminViewModel(
            routes: [westboundRoute, eastboundRoute],
            pickupPoints: pickupPoints,
            transfers: [validTransfer()],
            drivers: [DriverProfile(id: "driver", displayName: "Driver")],
            demoVehicles: [DriverViewModel.defaultVehicles[0]]
        )
        
        #expect(viewModel.totalDemoRoutes == 2)
        #expect(viewModel.activeDirectionSpecificRoutes == 2)
        #expect(viewModel.demoPickupPoints == pickupPoints.count)
        #expect(viewModel.activeMockVehicles == 1)
        #expect(viewModel.demoDrivers == 1)
    }
    
    @Test @MainActor func localServiceAlertCreationAndFiltering() {
        let store = ServiceAlertStore(alerts: [])
        let alert = store.createDemoAlert(
            title: "Route delay",
            message: "Demo delay.",
            severity: .delay,
            affectedRouteIDs: [westboundRouteID]
        )
        
        #expect(store.alerts.count == 1)
        #expect(store.activeAlerts(affecting: [westboundRouteID]) == [alert])
        #expect(store.activeAlerts(affecting: [eastboundRouteID]).isEmpty)
    }
    
    @Test @MainActor func localServiceAlertActivationDeactivationAndDeletion() throws {
        let store = ServiceAlertStore(alerts: [])
        let alert = store.createDemoAlert(
            title: "Route delay",
            message: "Demo delay.",
            severity: .delay,
            affectedRouteIDs: [westboundRouteID]
        )
        
        store.setAlert(alert, isActive: false)
        let inactiveAlert = try #require(store.alerts.first)
        #expect(!inactiveAlert.isActive)
        #expect(store.activeAlerts.isEmpty)
        
        store.setAlert(inactiveAlert, isActive: true)
        #expect(store.activeAlerts.count == 1)
        
        store.deleteAlert(inactiveAlert)
        #expect(store.alerts.isEmpty)
    }
    
    private func recommendationResponse(destination: Destination, passengerLocation: CLLocation?) -> RouteRecommendationResponse {
        let service = RouteRecommendationService(
            routeGeometries: [
                westboundRouteID: RouteGeometry(
                    routeID: westboundRouteID,
                    coordinates: westboundCoordinates,
                    direction: "westbound",
                    loops: false
                ),
                eastboundRouteID: RouteGeometry(
                    routeID: eastboundRouteID,
                    coordinates: Array(westboundCoordinates.reversed()),
                    direction: "eastbound",
                    loops: false
                )
            ],
            transferCatalog: TransferCatalog(transfers: [])
        )
        
        return service.recommendations(
            for: destination,
            passengerLocation: passengerLocation,
            availableRoutes: [westboundRoute, eastboundRoute],
            pickupPoints: pickupPoints,
            liveVehicles: []
        )
    }
    
    private func transferRecommendationResponse(
        destination: Destination,
        passengerLocation: CLLocation?,
        transfers: [RouteTransfer]? = nil
    ) -> RouteRecommendationResponse {
        let service = RouteRecommendationService(
            routeGeometries: [
                westboundRouteID: RouteGeometry(routeID: westboundRouteID, coordinates: westboundCoordinates, direction: "westbound", loops: false),
                eastboundRouteID: RouteGeometry(routeID: eastboundRouteID, coordinates: Array(westboundCoordinates.reversed()), direction: "eastbound", loops: false),
                northboundRouteID: RouteGeometry(routeID: northboundRouteID, coordinates: northboundCoordinates, direction: "northbound", loops: false),
                southboundRouteID: RouteGeometry(routeID: southboundRouteID, coordinates: Array(northboundCoordinates.reversed()), direction: "southbound", loops: false)
            ],
            transferCatalog: TransferCatalog(transfers: transfers ?? [validTransfer()])
        )
        
        return service.recommendations(
            for: destination,
            passengerLocation: passengerLocation,
            availableRoutes: [westboundRoute, eastboundRoute, northboundRoute, southboundRoute],
            pickupPoints: transferPickupPoints,
            liveVehicles: []
        )
    }
    
    private var mahoDestination: Destination {
        destination(id: "maho", displayName: "Maho", latitude: 18.0391, longitude: -63.1267)
    }
    
    private var philipsburgDestination: Destination {
        destination(id: "philipsburg", displayName: "Philipsburg", latitude: 18.0262, longitude: -63.0458)
    }
    
    private var simpsonBayDestination: Destination {
        destination(id: "simpson-bay", displayName: "Simpson Bay", latitude: 18.0360, longitude: -63.0784)
    }
    
    private var dutchQuarterDestination: Destination {
        Destination(
            id: "dutch-quarter",
            displayName: "Dutch Quarter",
            aliases: [],
            coordinate: CLLocationCoordinate2D(latitude: 18.0442, longitude: -63.0485),
            supportedRouteGroupIDs: [transferRouteGroupID],
            description: nil,
            isAvailable: true,
            unavailableReason: nil
        )
    }
    
    private var unavailableDestination: Destination {
        Destination(
            id: "marigot",
            displayName: "Marigot",
            aliases: [],
            coordinate: CLLocationCoordinate2D(latitude: 18.0708, longitude: -63.0847),
            supportedRouteGroupIDs: ["demo-marigot"],
            description: nil,
            isAvailable: true,
            unavailableReason: nil
        )
    }
    
    private var westboundRoute: BusRoute {
        BusRoute(
            id: westboundRouteID,
            routeID: westboundRouteID,
            routeGroupID: routeGroupID,
            name: westboundRouteID,
            displayName: "Philipsburg - Maho Demo",
            originName: "Philipsburg",
            destinationName: "Maho",
            originDestinationID: "philipsburg",
            terminalDestinationID: "maho",
            colorHex: "#E53935",
            direction: "westbound",
            isActive: true,
            loops: false,
            reverseRouteID: eastboundRouteID,
            destinationIDs: ["cole-bay", "simpson-bay", "maho"]
        )
    }
    
    private var eastboundRoute: BusRoute {
        BusRoute(
            id: eastboundRouteID,
            routeID: eastboundRouteID,
            routeGroupID: routeGroupID,
            name: eastboundRouteID,
            displayName: "Philipsburg - Maho Demo",
            originName: "Maho",
            destinationName: "Philipsburg",
            originDestinationID: "maho",
            terminalDestinationID: "philipsburg",
            colorHex: "#E53935",
            direction: "eastbound",
            isActive: true,
            loops: false,
            reverseRouteID: westboundRouteID,
            destinationIDs: ["simpson-bay", "cole-bay", "philipsburg"]
        )
    }
    
    private var northboundRoute: BusRoute {
        BusRoute(
            id: northboundRouteID,
            routeID: northboundRouteID,
            routeGroupID: transferRouteGroupID,
            name: northboundRouteID,
            displayName: "Cole Bay - Dutch Quarter Demo",
            originName: "Cole Bay",
            destinationName: "Dutch Quarter",
            originDestinationID: "cole-bay",
            terminalDestinationID: "dutch-quarter",
            colorHex: "#1976D2",
            direction: "northbound",
            isActive: true,
            loops: false,
            reverseRouteID: southboundRouteID,
            destinationIDs: ["dutch-quarter"]
        )
    }
    
    private var southboundRoute: BusRoute {
        BusRoute(
            id: southboundRouteID,
            routeID: southboundRouteID,
            routeGroupID: transferRouteGroupID,
            name: southboundRouteID,
            displayName: "Cole Bay - Dutch Quarter Demo",
            originName: "Dutch Quarter",
            destinationName: "Cole Bay",
            originDestinationID: "dutch-quarter",
            terminalDestinationID: "cole-bay",
            colorHex: "#1976D2",
            direction: "southbound",
            isActive: true,
            loops: false,
            reverseRouteID: northboundRouteID,
            destinationIDs: ["cole-bay"]
        )
    }
    
    private var pickupPoints: [PickupPoint] {
        [
            pickup(id: "west-philipsburg", routeID: westboundRouteID, direction: "westbound", latitude: 18.0262, longitude: -63.0458),
            pickup(id: "west-simpson-bay", routeID: westboundRouteID, direction: "westbound", latitude: 18.0360, longitude: -63.0784),
            pickup(id: "west-maho", routeID: westboundRouteID, direction: "westbound", latitude: 18.0391, longitude: -63.1267),
            pickup(id: "east-maho", routeID: eastboundRouteID, direction: "eastbound", latitude: 18.0391, longitude: -63.1267),
            pickup(id: "east-simpson-bay", routeID: eastboundRouteID, direction: "eastbound", latitude: 18.0360, longitude: -63.0784),
            pickup(id: "east-cole-bay", routeID: eastboundRouteID, direction: "eastbound", latitude: 18.0360, longitude: -63.0784),
            pickup(id: "east-philipsburg", routeID: eastboundRouteID, direction: "eastbound", latitude: 18.0262, longitude: -63.0458)
        ]
    }
    
    private var transferPickupPoints: [PickupPoint] {
        pickupPoints + [
            pickup(id: "west-cole-bay", routeID: westboundRouteID, groupID: routeGroupID, direction: "westbound", latitude: 18.0360, longitude: -63.0784),
            pickup(id: "north-cole-bay", routeID: northboundRouteID, groupID: transferRouteGroupID, direction: "northbound", latitude: 18.0364, longitude: -63.0777),
            pickup(id: "north-middle", routeID: northboundRouteID, groupID: transferRouteGroupID, direction: "northbound", latitude: 18.0410, longitude: -63.0618),
            pickup(id: "north-dutch-quarter", routeID: northboundRouteID, groupID: transferRouteGroupID, direction: "northbound", latitude: 18.0442, longitude: -63.0485),
            pickup(id: "south-dutch-quarter", routeID: southboundRouteID, groupID: transferRouteGroupID, direction: "southbound", latitude: 18.0442, longitude: -63.0485),
            pickup(id: "south-cole-bay", routeID: southboundRouteID, groupID: transferRouteGroupID, direction: "southbound", latitude: 18.0364, longitude: -63.0777)
        ]
    }
    
    private func validTransfer(
        id: String = "transfer",
        from fromRouteID: String? = nil,
        to toRouteID: String? = nil,
        arrivalPickupID: String = "west-cole-bay",
        departurePickupID: String = "north-cole-bay",
        walkingDistance: Double = 120,
        isActive: Bool = true
    ) -> RouteTransfer {
        RouteTransfer(
            id: id,
            fromRouteID: fromRouteID ?? westboundRouteID,
            toRouteID: toRouteID ?? northboundRouteID,
            transferPickupPointID: arrivalPickupID,
            arrivalPickupPointID: arrivalPickupID,
            departurePickupPointID: departurePickupID,
            transferLocationName: "Cole Bay Demo Transfer",
            transferLocationDestinationID: "cole-bay",
            minimumTransferWalkingDistanceMetres: walkingDistance,
            minimumTransferMinutes: 4,
            instructions: ["Transfer timing is approximate."],
            isActive: isActive,
            demoNote: "Demo-only transfer."
        )
    }
    
    private func validReverseTransfer() -> RouteTransfer {
        RouteTransfer(
            id: "reverse-transfer",
            fromRouteID: southboundRouteID,
            toRouteID: eastboundRouteID,
            transferPickupPointID: "south-cole-bay",
            arrivalPickupPointID: "south-cole-bay",
            departurePickupPointID: "east-cole-bay",
            transferLocationName: "Cole Bay Demo Transfer",
            transferLocationDestinationID: "cole-bay",
            minimumTransferWalkingDistanceMetres: 120,
            minimumTransferMinutes: 4,
            instructions: ["Transfer timing is approximate."],
            isActive: true,
            demoNote: "Demo-only reverse transfer."
        )
    }
    
    private func destination(id: String, displayName: String, latitude: Double, longitude: Double) -> Destination {
        Destination(
            id: id,
            displayName: displayName,
            aliases: [],
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            supportedRouteGroupIDs: [routeGroupID],
            description: nil,
            isAvailable: true,
            unavailableReason: nil
        )
    }
    
    private func pickup(id: String, routeID: String, direction: String, latitude: Double, longitude: Double) -> PickupPoint {
        pickup(id: id, routeID: routeID, groupID: routeGroupID, direction: direction, latitude: latitude, longitude: longitude)
    }
    
    private func pickup(id: String, routeID: String, groupID: String, direction: String, latitude: Double, longitude: Double) -> PickupPoint {
        PickupPoint(
            id: id,
            pickupPointID: id,
            name: id,
            landmark: "",
            routeIDs: [routeID],
            routeGroupIDs: [groupID],
            direction: direction,
            isOfficialStop: false,
            isAccessible: false,
            isActive: true,
            latitude: latitude,
            longitude: longitude
        )
    }
    
    private func testConfiguration(isDemoRoleSelectionEnabled: Bool) -> AppConfiguration {
        AppConfiguration(
            apiBaseURL: URL(string: "https://api.example.com") ?? URL(fileURLWithPath: "/"),
            useMockVehicleService: true,
            liveVehiclePollingInterval: 7,
            staleVehicleThreshold: 60,
            defaultETASpeedMetresPerSecond: 8,
            isDemoRoleSelectionEnabled: isDemoRoleSelectionEnabled,
            authenticationMode: .localDemo
        )
    }
    
    private func driverTripResponseData() -> Data {
        """
        {
          "id": "trip-1",
          "driver_user_id": "driver-1",
          "vehicle": {
            "id": "bus-204",
            "vehicle_code": "BUS 204",
            "display_name": "BUS 204"
          },
          "route": {
            "id": "\(northboundRouteID)",
            "display_name": "Cole Bay - Dutch Quarter Demo",
            "origin_name": "Cole Bay",
            "destination_name": "Dutch Quarter",
            "direction": "northbound",
            "color": "#1976D2",
            "is_active": true
          },
          "status": "active",
          "started_at": "2026-07-12T12:00:00Z",
          "ended_at": null,
          "last_location_at": "2026-07-12T12:01:00Z"
        }
        """.data(using: .utf8)!
    }
    
    private func driverLocationEvent(id: String, recordedAt: Date = Date()) -> DriverLocationEventDTO {
        DriverLocationEventDTO(
            clientEventID: id,
            latitude: 18.0430,
            longitude: -63.0548,
            horizontalAccuracy: 8,
            speed: 6,
            heading: 90,
            recordedAt: recordedAt
        )
    }
    
    private func temporaryQueueURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SXMDriverQueueTests", isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).json")
    }
    
    @MainActor
    private func activeDriverViewModel() async -> DriverViewModel {
        let viewModel = DriverViewModel(availableRoutes: [westboundRoute], availableVehicles: DriverViewModel.defaultVehicles)
        viewModel.selectedVehicle = DriverViewModel.defaultVehicles[1]
        viewModel.selectedRoute = westboundRoute
        _ = await viewModel.startTrip()
        return viewModel
    }
    
    @MainActor
    private func testSession(isDemoRoleSelectionEnabled: Bool) -> AppSession {
        let store = UserDefaultsSessionStore(defaults: testDefaults())
        let service = LocalDemoAuthenticationService(sessionStore: store)
        return AppSession(
            authenticationProvider: service,
            configuration: testConfiguration(isDemoRoleSelectionEnabled: isDemoRoleSelectionEnabled)
        )
    }
    
    private func claims(
        userID: String? = "user-1",
        role: AppUserRole,
        accountStatus: AccountStatus = .active,
        expiresAt: Date? = Date().addingTimeInterval(60 * 60)
    ) -> AuthenticationClaims {
        claims(
            userID: userID,
            roleValue: role.rawValue,
            accountStatus: accountStatus,
            expiresAt: expiresAt
        )
    }
    
    private func claims(
        userID: String? = "user-1",
        roleValue: String,
        accountStatus: AccountStatus = .active,
        expiresAt: Date? = Date().addingTimeInterval(60 * 60)
    ) -> AuthenticationClaims {
        AuthenticationClaims(
            userID: userID,
            displayName: "Test User",
            email: "test@sxmlivebus.local",
            roleValue: roleValue,
            permissions: [],
            accountStatus: accountStatus,
            assignedDriverID: nil,
            assignedVehicleIDs: [],
            issuedAt: Date(),
            expiresAt: expiresAt
        )
    }
    
    private func testDefaults() -> UserDefaults {
        let suiteName = "SXMTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}

@MainActor
private final class TestDriverUploadService: DriverTripProviding {
    private var results: [Result<DriverLocationUploadResponseDTO, Error>]
    private(set) var uploadedEventIDs: [[String]] = []
    
    init(results: [Result<DriverLocationUploadResponseDTO, Error>]) {
        self.results = results
    }
    
    func fetchVehicles() async throws -> [DriverVehicleAssignment] { [] }
    func fetchRoutes() async throws -> [BusRoute] { [] }
    func fetchActiveTrip(driver: DriverProfile) async throws -> DriverTripSession? { nil }
    
    func startTrip(vehicleID: String, routeID: String, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }
    
    func uploadLocations(tripID: String, events: [DriverLocationEventDTO]) async throws -> DriverLocationUploadResponseDTO {
        uploadedEventIDs.append(events.map(\.clientEventID))
        guard !results.isEmpty else {
            return DriverLocationUploadResponseDTO(acceptedEventIDs: events.map(\.clientEventID), duplicateEventIDs: [])
        }
        return try results.removeFirst().get()
    }
    
    func endTrip(tripID: String, finalLocation: DriverLocationEventDTO?, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }
}
