import CoreLocation
import Foundation
import Testing
@testable import SXM_Bus_Tracker

struct SXM_Bus_TrackerTests {
    private let westboundRouteID = "test-philipsburg-maho-outbound"
    private let eastboundRouteID = "test-maho-philipsburg-inbound"
    private let northboundRouteID = "test-cole-bay-dutch-quarter-outbound"
    private let southboundRouteID = "test-dutch-quarter-cole-bay-inbound"
    private let routeGroupID = "test-philipsburg-maho"
    private let transferRouteGroupID = "test-cole-bay-dutch-quarter"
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

    @Test func bundledNetworkContainsOnlyApprovedProvisionalDirection() throws {
        let routes = RouteDataLoader.loadBundledRoutes()
        let route = try #require(routes.first)
        let geometries = RouteGeometry.loadBundledGeometries()

        #expect(routes.count == 1)
        #expect(route.routeID == BusRoute.provisionalRouteID)
        #expect(route.direction == "outbound")
        #expect(route.reverseRouteID == nil)
        #expect(route.isProvisional)
        #expect(geometries[route.routeID]?.coordinates.count == 318)
    }

    @Test func bundledNetworkContainsEightNonOfficialBoardingAreas() {
        let pickupPoints = RouteDataLoader.loadBundledPickupPoints()

        #expect(pickupPoints.count == 8)
        #expect(pickupPoints.allSatisfy { $0.routeIDs == [BusRoute.provisionalRouteID] })
        #expect(pickupPoints.allSatisfy { !$0.isOfficialStop })
    }

    @Test func projectsCoordinateOntoRouteSegment() throws {
        let coordinate = CLLocationCoordinate2D(latitude: 18.0319, longitude: -63.0661)
        let projection = try #require(RouteDistanceCalculator.project(coordinate: coordinate, on: westboundCoordinates))

        #expect(projection.segmentIndex >= 0)
        #expect(projection.progressAlongRouteMetres > 0)
        #expect(projection.distanceFromRouteMetres < 25)
    }

    @Test func walkingFallbackIsNotTurnByTurnDirections() async {
        let pickupPoint = pickup(id: "fallback-pickup", routeID: westboundRouteID, direction: "westbound", latitude: 18.0262, longitude: -63.0458)
        let route = await FallbackWalkingDirectionsProvider().walkingRoute(
            from: CLLocationCoordinate2D(latitude: 18.0270, longitude: -63.0460),
            to: pickupPoint
        )

        #expect(route.source == .straightLineFallback)
        #expect(route.availability == .approximateOnly)
        #expect(route.steps.isEmpty)
        #expect(route.isTurnByTurn == false)
        #expect(route.message?.contains("straight line") == true)
        #expect(route.message?.contains("Walking directions are currently unavailable") == true)
    }

    @Test func backendWalkingDirectionsJSONDecodesSnakeCaseAndUnknownManeuverFallsBack() throws {
        let data = """
        {
          "distance_metres": 604.0,
          "duration_seconds": 434.9,
          "coordinates": [
            {"latitude": 18.02985, "longitude": -63.06673},
            {"latitude": 18.03020, "longitude": -63.06800},
            {"latitude": 18.03150, "longitude": -63.07000}
          ],
          "steps": [
            {"order": 1, "maneuver": "start", "instruction": "Head west on Puma Road", "distance_metres": 295.8, "street_or_landmark_name": "Puma Road"},
            {"order": 2, "maneuver": "unexpectedProviderValue", "instruction": "Continue", "distance_metres": 308.2, "street_or_landmark_name": null}
          ],
          "source": "openrouteservice",
          "availability": "available",
          "message": null
        }
        """.data(using: .utf8)!

        let dto = try JSONDecoder().decode(WalkingDirectionsResponseDTO.self, from: data)

        #expect(dto.distanceMetres == 604.0)
        #expect(dto.durationSeconds == 434.9)
        #expect(dto.coordinates.count == 3)
        #expect(dto.steps[0].distanceMetres == 295.8)
        #expect(dto.steps[0].streetOrLandmarkName == "Puma Road")
        #expect(dto.steps[1].maneuver == .fallback)
    }

    @Test func backendWalkingDirectionsConvertsToRealWalkingRoute() throws {
        let dto = WalkingDirectionsResponseDTO(
            distanceMetres: 604,
            durationSeconds: 435,
            coordinates: [
                WalkingCoordinateDTO(latitude: 18.02985, longitude: -63.06673),
                WalkingCoordinateDTO(latitude: 18.03020, longitude: -63.06800),
                WalkingCoordinateDTO(latitude: 18.03150, longitude: -63.07000)
            ],
            steps: [
                WalkingStepDTO(order: 2, maneuver: .turnLeft, instruction: "Turn left", distanceMetres: 120, streetOrLandmarkName: "Airport Road"),
                WalkingStepDTO(order: 1, maneuver: .start, instruction: "Start", distanceMetres: 30, streetOrLandmarkName: nil)
            ],
            source: "openrouteservice",
            availability: .available,
            message: nil
        )
        let fallback = WalkingDirectionsFactory.fallbackRoute(
            from: CLLocationCoordinate2D(latitude: 18.02985, longitude: -63.06673),
            to: pickup(id: "p", routeID: westboundRouteID, direction: "westbound", latitude: 18.03150, longitude: -63.07000)
        )

        let route = dto.walkingRoute(fallback: fallback)

        #expect(route.source == .realProvider)
        #expect(route.availability == .available)
        #expect(route.coordinates.count == 3)
        #expect(route.steps.map(\.order) == [1, 2])
        #expect(route.isTurnByTurn)
    }

    @Test func restWalkingDirectionsRequestIncludesQueryParameters() throws {
        let pickupPoint = pickup(id: "pickup-123", routeID: westboundRouteID, direction: "westbound", latitude: 18.0315, longitude: -63.07)
        let request = try #require(RESTWalkingDirectionsProvider.request(
            baseURL: URL(string: "http://127.0.0.1:8000")!,
            origin: CLLocationCoordinate2D(latitude: 18.02985, longitude: -63.06673),
            pickupPoint: pickupPoint
        ))
        let components = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } })

        #expect(request.httpMethod == "GET")
        #expect(components.path == "/api/v1/walking-directions")
        #expect(query["origin_latitude"] == "18.0298500")
        #expect(query["origin_longitude"] == "-63.0667300")
        #expect(query["destination_latitude"] == "18.0315000")
        #expect(query["destination_longitude"] == "-63.0700000")
        #expect(query["pickup_point_id"] == "pickup-123")
    }

    @Test func restWalkingDirectionsUsesAuthenticatedClientAndBearerToken() async throws {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [WalkingDirectionsURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        WalkingDirectionsURLProtocol.reset()
        WalkingDirectionsURLProtocol.responseStatusCode = 200
        WalkingDirectionsURLProtocol.responseData = realWalkingDirectionsJSON()
        let authProvider = TestAuthenticationProvider(accessToken: "passenger-token")
        let client = AuthenticatedAPIClient(
            apiClient: APIClient(session: session),
            authenticationProvider: authProvider
        )
        let provider = RESTWalkingDirectionsProvider(baseURL: URL(string: "https://api.example.test")!, client: client)
        let pickupPoint = pickup(id: "pickup-auth", routeID: westboundRouteID, direction: "westbound", latitude: 18.0315, longitude: -63.07)

        let route = await provider.walkingRoute(
            from: CLLocationCoordinate2D(latitude: 18.02985, longitude: -63.06673),
            to: pickupPoint
        )

        #expect(route.source == .realProvider)
        #expect(route.coordinates.count == 3)
        #expect(WalkingDirectionsURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer passenger-token")
    }

    @Test func restWalkingDirectionsHTTPErrorFallsBackSafely() async throws {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [WalkingDirectionsURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        WalkingDirectionsURLProtocol.reset()
        WalkingDirectionsURLProtocol.responseStatusCode = 503
        WalkingDirectionsURLProtocol.responseData = Data("{\"detail\":\"unavailable\"}".utf8)
        let client = AuthenticatedAPIClient(
            apiClient: APIClient(session: session),
            authenticationProvider: TestAuthenticationProvider(accessToken: "passenger-token")
        )
        let provider = RESTWalkingDirectionsProvider(baseURL: URL(string: "https://api.example.test")!, client: client)
        let pickupPoint = pickup(id: "pickup-fallback", routeID: westboundRouteID, direction: "westbound", latitude: 18.0315, longitude: -63.07)

        let route = await provider.walkingRoute(
            from: CLLocationCoordinate2D(latitude: 18.02985, longitude: -63.06673),
            to: pickupPoint
        )

        #expect(route.source == .straightLineFallback)
        #expect(route.availability == .approximateOnly)
        #expect(route.steps.isEmpty)
    }

    @Test func walkingProgressProjectsOntoSimpleRouteSegment() throws {
        let route = testWalkingRoute(coordinates: [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ])
        let location = CLLocation(latitude: 18.0001, longitude: -62.9950, horizontalAccuracy: 5)
        let progress = try #require(WalkingRouteProgressEngine.progress(for: location, route: route))

        #expect(progress.segmentIndex == 0)
        #expect(progress.progressDistanceMetres > 500)
        #expect(progress.progressDistanceMetres < 600)
        #expect(progress.distanceFromRouteMetres < 20)
    }

    @Test func walkingRouteSplitIncludesProjectedPointInCompletedAndRemaining() throws {
        let coordinates = [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9950),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ]
        let projected = CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9975)
        let split = WalkingRouteProgressEngine.splitRoute(coordinates, at: projected, segmentIndex: 0)

        #expect(split.completed.count == 2)
        #expect(split.remaining.count == 3)
        #expect(split.completed.last?.longitude == projected.longitude)
        #expect(split.remaining.first?.longitude == projected.longitude)
    }

    @MainActor
    @Test func progressDoesNotMoveBackwardsFromGPSJitter() async throws {
        let provider = StaticWalkingDirectionsProvider(route: testWalkingRoute(coordinates: [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ]))
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -63.0000, horizontalAccuracy: 5))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "progress-jitter"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -62.9950, horizontalAccuracy: 5))
        let progressed = try #require(viewModel.walkingRouteProgress?.progressDistanceMetres)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -62.99505, horizontalAccuracy: 5))
        let jittered = try #require(viewModel.walkingRouteProgress?.progressDistanceMetres)

        #expect(jittered >= progressed - 10)
    }

    @MainActor
    @Test func offRouteRequiresConsecutiveUpdatesAndTriggersOneReroute() async throws {
        let provider = StaticWalkingDirectionsProvider(route: testWalkingRoute(coordinates: [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ]))
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -63.0000, horizontalAccuracy: 5))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "offroute-one"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.00045, longitude: -62.9960, horizontalAccuracy: 5))
        #expect(await provider.callCount == 1)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.00046, longitude: -62.9960, horizontalAccuracy: 5))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.00047, longitude: -62.9960, horizontalAccuracy: 5))
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(await provider.callCount == 2)
    }

    @MainActor
    @Test func poorAccuracySuppressesOffRouteDetection() async throws {
        let provider = StaticWalkingDirectionsProvider(route: testWalkingRoute(coordinates: [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ]))
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -63.0000, horizontalAccuracy: 5))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "poor-accuracy"))
        try await Task.sleep(nanoseconds: 100_000_000)
        for _ in 0..<4 {
            viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0008, longitude: -62.9960, horizontalAccuracy: 120))
        }

        #expect(await provider.callCount == 1)
    }

    @MainActor
    @Test func failedReroutePreservesOldRoute() async throws {
        let oldRoute = testWalkingRoute(coordinates: [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ])
        let failedFallback = WalkingDirectionsFactory.fallbackRoute(
            from: CLLocationCoordinate2D(latitude: 18.0005, longitude: -62.9960),
            to: pickup(id: "failed-reroute", routeID: westboundRouteID, direction: "westbound", latitude: 18.0315, longitude: -63.07)
        )
        let provider = QueuedWalkingDirectionsProvider(routes: [oldRoute, failedFallback])
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -63.0000, horizontalAccuracy: 5))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "failed-reroute"))
        try await Task.sleep(nanoseconds: 100_000_000)
        for index in 0..<3 {
            viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0005 + Double(index) * 0.00001, longitude: -62.9960, horizontalAccuracy: 5))
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(viewModel.walkingRouteToPickup?.source == .realProvider)
        #expect(viewModel.walkingRerouteWarningMessage != nil)
    }

    @MainActor
    @Test func manualOriginIsNotReusedAfterLiveReroute() async throws {
        let provider = StaticWalkingDirectionsProvider(route: testWalkingRoute(coordinates: [
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -63.0000),
            CLLocationCoordinate2D(latitude: 18.0000, longitude: -62.9900)
        ]))
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0000, longitude: -63.0000, horizontalAccuracy: 5))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "manual-not-reused"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: CLLocationCoordinate2D(latitude: 18.0001, longitude: -63.0000))
        viewModel.confirmWalkingStartAdjustment()
        try await Task.sleep(nanoseconds: 100_000_000)
        for index in 0..<3 {
            viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0005 + Double(index) * 0.00001, longitude: -62.9960, horizontalAccuracy: 5))
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        let lastOrigin = try #require(await provider.origins.last)
        #expect(abs(lastOrigin.latitude - 18.0005) < 0.0001)
    }

    @MainActor
    @Test func walkingRouteRefreshSuppressesDuplicateRequests() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        let recommendation = walkingRecommendation(pickupID: "test-pickup")

        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.02985, longitude: -63.06673))
        viewModel.selectRecommendation(recommendation)
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.029851, longitude: -63.066731))
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(await provider.callCount == 1)
    }

    @MainActor
    @Test func walkingRouteDefaultOriginEqualsGPSLocation() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        let gps = CLLocation(latitude: 18.02985, longitude: -63.06673)

        viewModel.updateNearestPickupPoint(passengerLocation: gps)
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "default-origin"))
        try await Task.sleep(nanoseconds: 100_000_000)

        let origin = try #require(await provider.origins.first)
        #expect(abs(origin.latitude - gps.coordinate.latitude) < 0.000001)
        #expect(abs(origin.longitude - gps.coordinate.longitude) < 0.000001)
    }

    @MainActor
    @Test func manualWalkingOriginIsSentAndBypassesCooldown() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        let gps = CLLocation(latitude: 18.02985, longitude: -63.06673)
        let manualOrigin = CLLocationCoordinate2D(latitude: 18.03010, longitude: -63.06690)

        viewModel.updateNearestPickupPoint(passengerLocation: gps)
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "manual-origin"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: manualOrigin)
        viewModel.confirmWalkingStartAdjustment()
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(await provider.callCount == 2)
        let origin = try #require(await provider.origins.last)
        #expect(abs(origin.latitude - manualOrigin.latitude) < 0.000001)
        #expect(abs(origin.longitude - manualOrigin.longitude) < 0.000001)
    }

    @MainActor
    @Test func resetWalkingOriginRestoresGPSOrigin() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        let gps = CLLocation(latitude: 18.02985, longitude: -63.06673)

        viewModel.updateNearestPickupPoint(passengerLocation: gps)
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "reset-origin"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: CLLocationCoordinate2D(latitude: 18.03010, longitude: -63.06690))
        viewModel.confirmWalkingStartAdjustment()
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.resetWalkingStartToCurrentLocation()
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(viewModel.walkingRouteOriginCoordinate == nil)
        let origin = try #require(await provider.origins.last)
        #expect(abs(origin.latitude - gps.coordinate.latitude) < 0.000001)
        #expect(abs(origin.longitude - gps.coordinate.longitude) < 0.000001)
    }

    @MainActor
    @Test func farManualWalkingOriginIsRejected() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)

        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.02985, longitude: -63.06673))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "far-origin"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: CLLocationCoordinate2D(latitude: 18.04000, longitude: -63.08000))
        viewModel.confirmWalkingStartAdjustment()

        #expect(viewModel.walkingStartAdjustmentErrorMessage == "Choose a starting point closer to your current location.")
        #expect(viewModel.walkingRouteOriginCoordinate == nil)
    }

    @MainActor
    @Test func changingPickupClearsManualWalkingOrigin() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)

        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.02985, longitude: -63.06673))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "pickup-one"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: CLLocationCoordinate2D(latitude: 18.03010, longitude: -63.06690))
        viewModel.confirmWalkingStartAdjustment()
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "pickup-two"))

        #expect(viewModel.walkingRouteOriginCoordinate == nil)
    }

    @MainActor
    @Test func cancellingJourneyClearsManualWalkingOrigin() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)

        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.02985, longitude: -63.06673))
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "cancel-origin"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: CLLocationCoordinate2D(latitude: 18.03010, longitude: -63.06690))
        viewModel.confirmWalkingStartAdjustment()
        let staleSearchResult = PlaceSearchResult(
            id: "stale-philipsburg",
            name: "Philipsburg",
            subtitle: nil,
            latitude: 18.0262,
            longitude: -63.0458,
            category: "Destination",
            phoneNumber: nil,
            websiteURL: nil,
            distanceMetres: nil,
            source: .verifiedDestination
        )
        viewModel.placeSearchResults = [staleSearchResult]
        viewModel.selectedPlaceSearchResult = staleSearchResult
        viewModel.cancelActivePassengerJourney()

        #expect(viewModel.walkingRouteOriginCoordinate == nil)
        #expect(viewModel.isAdjustingWalkingStart == false)
        #expect(viewModel.placeSearchResults.isEmpty)
        #expect(viewModel.selectedPlaceSearchResult == nil)
        #expect(viewModel.walkingRouteFromBusToDestination == nil)
    }

    @MainActor
    @Test func selectingVerifiedDestinationClearsSearchMarkers() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Philipsburg"))
        let result = PlaceSearchResult(
            id: "destination:philipsburg",
            name: "Philipsburg",
            subtitle: nil,
            latitude: 18.0262,
            longitude: -63.0458,
            category: "Verified destination",
            phoneNumber: nil,
            websiteURL: nil,
            distanceMetres: nil,
            source: .verifiedDestination
        )
        viewModel.placeSearchResults = [result]
        viewModel.selectedPlaceSearchResult = result

        viewModel.selectDestination(destination)

        #expect(viewModel.placeSearchResults.isEmpty)
        #expect(viewModel.selectedPlaceSearchResult == nil)
    }

    @MainActor
    @Test func actualGPSAndWalkingStartRemainSeparate() async throws {
        let provider = CountingWalkingDirectionsProvider()
        let viewModel = MapViewModel(walkingDirectionsProvider: provider)
        let gps = CLLocation(latitude: 18.02985, longitude: -63.06673)
        let manualOrigin = CLLocationCoordinate2D(latitude: 18.03010, longitude: -63.06690)

        viewModel.updateNearestPickupPoint(passengerLocation: gps)
        viewModel.selectRecommendation(walkingRecommendation(pickupID: "separate-origin"))
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.beginWalkingStartAdjustment()
        viewModel.moveWalkingStartDraft(to: manualOrigin)
        viewModel.confirmWalkingStartAdjustment()

        #expect(viewModel.walkingRouteOriginCoordinate?.latitude == manualOrigin.latitude)
        #expect(viewModel.walkingRouteToPickup?.coordinates.first?.latitude == manualOrigin.latitude)
        #expect(abs(gps.coordinate.latitude - manualOrigin.latitude) > 0.000001)
    }

    @Test func pickupBoardingMetadataDecodesFromNetworkDTO() throws {
        let json = """
        {
          "schema_version": 1,
          "data_version": "test",
          "generated_at": "2026-07-14T12:00:00Z",
          "last_updated_at": "2026-07-14T12:00:00Z",
          "demo_only": true,
          "destinations": [
            {"id":"a","name":"A","aliases":[],"latitude":18.0,"longitude":-63.0,"supported_route_group_ids":["g"],"is_active":true,"demo_note":null},
            {"id":"b","name":"B","aliases":[],"latitude":18.1,"longitude":-63.1,"supported_route_group_ids":["g"],"is_active":true,"demo_note":null}
          ],
          "route_groups": [{"id":"g","display_name":"A - B","origin_destination_id":"a","destination_destination_id":"b","is_active":true,"demo_note":null}],
          "routes": [{"id":"r","route_group_id":"g","name":"R","display_name":"Route R","origin_name":"A","destination_name":"B","direction":"westbound","reverse_route_id":null,"origin_destination_id":"a","destination_destination_id":"b","destination_ids":["b"],"color":"#000000","loops":true,"is_active":true,"demo_note":null}],
          "route_geometries": [{"route_id":"r","coordinates":[[-63.0,18.0],[-63.1,18.1]],"version":"v1","updated_at":"2026-07-14T12:00:00Z"}],
          "pickup_points": [{
            "id":"p",
            "name":"Pickup",
            "landmark":"Pharmacy",
            "side_of_road":"lagoon_side",
            "boarding_landmark":"beside the pharmacy entrance",
            "boarding_instructions":"Wait on the lagoon side of Airport Road.",
            "safety_note":"Do not wait across the road.",
            "latitude":18.0,
            "longitude":-63.0,
            "direction":"westbound",
            "route_ids":["r"],
            "route_group_ids":["g"],
            "destination_id":null,
            "sequence":1,
            "is_official_stop":false,
            "is_accessible":false,
            "is_active":true,
            "demo_note":null
          }],
          "transfers": []
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let dto = try decoder.decode(NetworkBootstrapDTO.self, from: json)
        let network = try TransitNetworkDTOMapper().map(dto)
        let pickupPoint = try #require(network.pickupPoints.first)

        #expect(network.routes.first?.reverseRouteID == nil)
        #expect(pickupPoint.sideOfRoad == .lagoonSide)
        #expect(pickupPoint.boardingLandmark == "beside the pharmacy entrance")
        #expect(pickupPoint.boardingInstructions == "Wait on the lagoon side of Airport Road.")
        #expect(pickupPoint.safetyNote == "Do not wait across the road.")
    }

    @Test func provisionalRouteWithoutPickupIsExcludedFromRecommendations() {
        let route = BusRoute(
            id: BusRoute.provisionalRouteID,
            routeID: BusRoute.provisionalRouteID,
            routeGroupID: "provisional-philipsburg-maho",
            name: "philipsburg-to-maho-provisional",
            displayName: "Philipsburg to Maho — Provisional",
            originName: "Philipsburg",
            destinationName: "Maho / Mullet Bay",
            originDestinationID: "philipsburg",
            terminalDestinationID: "mullet-bay-provisional",
            colorHex: "#8E44AD",
            direction: "outbound",
            isActive: true,
            loops: false,
            reverseRouteID: nil,
            destinationIDs: []
        )
        let geometry = RouteGeometry(
            routeID: route.routeID,
            coordinates: [
                CLLocationCoordinate2D(latitude: 18.024808, longitude: -63.045215),
                CLLocationCoordinate2D(latitude: 18.048757, longitude: -63.12888)
            ],
            direction: "outbound",
            loops: false
        )
        let destination = Destination(
            id: "mullet-bay-provisional",
            displayName: "Mullet Bay route endpoint (Provisional)",
            aliases: ["Maho"],
            coordinate: CLLocationCoordinate2D(latitude: 18.048757, longitude: -63.12888),
            supportedRouteGroupIDs: [route.routeGroupID],
            description: "Provisional community-mapped route.",
            isAvailable: true,
            unavailableReason: nil
        )
        let service = RouteRecommendationService(routeGeometries: [route.routeID: geometry])

        let response = service.recommendations(
            for: destination,
            passengerLocation: CLLocation(latitude: 18.024808, longitude: -63.045215),
            availableRoutes: [route],
            pickupPoints: [],
            liveVehicles: []
        )

        #expect(response.recommendations.isEmpty)
        #expect(route.reverseRouteID == nil)
        #expect(route.loops == false)
    }

    @Test func journeyInstructionsIncludeWalkingPickupBoardingAndDestinationSteps() throws {
        let recommendation = try #require(recommendationResponse(
            destination: mahoDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        ).recommendations.first)
        let walkingRoute = WalkingDirectionsFactory.fallbackRoute(
            from: CLLocationCoordinate2D(latitude: 18.0270, longitude: -63.0460),
            to: recommendation.legs[0].boardingPickupPoint
        )

        let instructions = JourneyInstructionBuilder.instructions(
            for: recommendation,
            walkingRoute: walkingRoute,
            selectedVehicle: nil,
            journeyState: .headingToPickup
        )

        #expect(instructions.map(\.title) == [
            "Walk to pickup",
            "Wait at pickup",
            "Board identified vehicle",
            "Get off",
            "Walk to destination"
        ])
        #expect(instructions[0].status == .current)
        #expect(instructions[0].detail.contains("straight line"))
        #expect(instructions[1].detail.contains("safe, legal boarding area"))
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
        #expect(response.emptyStateMessage == "No supported route is available in the required travel direction.")
    }

    @Test func noTransferRecommendationWhenTransferCatalogIsEmpty() {
        let response = recommendationResponse(
            destination: unavailableDestination,
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )

        #expect(response.recommendations.isEmpty)
        #expect(response.emptyStateMessage == "No supported route is available in the required travel direction.")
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

    @Test @MainActor func selectingDestinationPreviewsWithoutStartingJourney() throws {
        let viewModel = MapViewModel()
        viewModel.clearJourney()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Maho"))
        viewModel.updateNearestPickupPoint(
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )

        viewModel.selectDestination(destination)

        let preview = try #require(viewModel.previewedRecommendation)
        #expect(viewModel.isRouteRecommendationsPresented)
        #expect(viewModel.selectedRecommendation == nil)
        #expect(viewModel.activePassengerJourney == nil)
        #expect(viewModel.selectedRouteIDs == preview.legs.map(\.routeID))
        #expect(!viewModel.displayedBusJourneySegments.isEmpty)
        #expect(!viewModel.previewWalkingRoutes.isEmpty)
    }

    @Test @MainActor func startingPreviewCommitsPassengerJourney() throws {
        let viewModel = MapViewModel()
        viewModel.clearJourney()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Maho"))
        viewModel.updateNearestPickupPoint(
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )
        viewModel.selectDestination(destination)
        let preview = try #require(viewModel.previewedRecommendation)

        viewModel.selectRecommendation(preview)

        #expect(viewModel.previewedRecommendation == nil)
        #expect(viewModel.selectedRecommendation?.id == preview.id)
        #expect(viewModel.activePassengerJourney != nil)
        #expect(!viewModel.isRouteRecommendationsPresented)
    }

    @Test @MainActor func routeOptionSummaryIncludesWalkingAndRidingTime() throws {
        let viewModel = MapViewModel()
        viewModel.clearJourney()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Maho"))
        viewModel.updateNearestPickupPoint(
            passengerLocation: CLLocation(latitude: 18.0262, longitude: -63.0458)
        )
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first)

        let summary = viewModel.routeOptionSummary(
            for: recommendation,
            now: Date(timeIntervalSince1970: 1_000)
        )

        #expect(summary.totalDurationSeconds >= 60)
        #expect(summary.accessWalkingDurationSeconds >= 0)
        #expect(summary.ridingDurationSeconds > 0)
        #expect(summary.arrivalDate > summary.departureDate)
        #expect(summary.isApproximate)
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

    @Test @MainActor func activeJourneyCreatesAndClearsWalkingMapRoute() throws {
        let viewModel = MapViewModel()
        let destination = try #require(viewModel.destinationCatalog.destination(matching: "Maho"))
        viewModel.updateNearestPickupPoint(passengerLocation: CLLocation(latitude: 18.0270, longitude: -63.0460))
        viewModel.selectDestination(destination)
        let recommendation = try #require(viewModel.routeRecommendations.first { $0.legs.count == 1 })

        viewModel.selectJourneyRecommendation(recommendation)

        let walkingRoute = try #require(viewModel.walkingRouteToPickup)
        #expect(walkingRoute.source == .straightLineFallback)
        #expect(walkingRoute.coordinates.count == 2)

        viewModel.performPassengerJourneyPrimaryAction()

        #expect(viewModel.activePassengerJourney?.state == .waitingAtPickup)
        #expect(viewModel.walkingRouteToPickup == nil)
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

    @Test @MainActor func mockVehiclesRemainAssociatedWithProvisionalRoute() {
        let service = MockLiveVehicleService()
        service.startUpdates(for: [BusRoute.provisionalRouteID])

        let routeIDs = Set(service.vehicles.map(\.routeID))

        #expect(routeIDs == [BusRoute.provisionalRouteID])
        #expect(service.vehicles.count == 2)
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

    @Test @MainActor func liveVehicleDTODecodesFleetEndpointShape() throws {
        let data = """
        {
          "vehicles": [
            {
              "vehicle_id": "vehicle-1",
              "public_vehicle_code": "BUS 204",
              "route_id": "\(westboundRouteID)",
              "latitude": 18.043,
              "longitude": -63.055,
              "heading": 92,
              "speed_mps": 7.5,
              "status": "active",
              "location_timestamp": "2026-07-13T12:00:00Z",
              "server_received_at": "2026-07-13T12:00:03Z",
              "trip_id": "trip-1",
              "freshness": "fresh"
            }
          ]
        }
        """.data(using: .utf8)!

        let response = try driverDecoder.decode(LiveVehiclesResponseDTO.self, from: data)
        let vehicle = try #require(response.vehicles.first?.liveVehicle(now: Date(timeIntervalSince1970: 1_784_000_000)))

        #expect(vehicle.id == "vehicle-1")
        #expect(vehicle.publicVehicleCode == "BUS 204")
        #expect(vehicle.routeID == westboundRouteID)
        #expect(vehicle.tripID == "trip-1")
        #expect(vehicle.status == "fresh")
    }

    @Test @MainActor func liveVehicleFilteringRejectsInvalidCoordinatesAndStaleVehicles() {
        let now = Date(timeIntervalSince1970: 1_000)
        let result = RESTLiveVehicleService.activeVehicles(
            from: [
                liveVehicleDTO(id: "fresh", latitude: 18.0, longitude: -63.0, timestamp: now.addingTimeInterval(-10)),
                liveVehicleDTO(id: "invalid", latitude: 118.0, longitude: -63.0, timestamp: now),
                liveVehicleDTO(id: "stale", latitude: 18.0, longitude: -63.0, timestamp: now.addingTimeInterval(-90))
            ],
            selectedRouteIDs: [],
            staleVehicleThreshold: 60,
            now: now
        )

        #expect(result.vehicles.map(\.id) == ["fresh"])
        #expect(result.removedStaleCount == 1)
    }

    @Test @MainActor func liveVehicleFilteringCollapsesDuplicateVehicleIDs() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let result = RESTLiveVehicleService.activeVehicles(
            from: [
                liveVehicleDTO(id: "vehicle-1", latitude: 18.0, longitude: -63.0, timestamp: now.addingTimeInterval(-20)),
                liveVehicleDTO(id: "vehicle-1", latitude: 18.1, longitude: -63.1, timestamp: now.addingTimeInterval(-5))
            ],
            selectedRouteIDs: [],
            staleVehicleThreshold: 60,
            now: now
        )

        let vehicle = try #require(result.vehicles.first)
        #expect(result.vehicles.count == 1)
        #expect(vehicle.latitude == 18.1)
    }

    @Test @MainActor func futureVehicleTimestampIsClampedForAge() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let vehicle = try #require(liveVehicleDTO(id: "vehicle-1", timestamp: now.addingTimeInterval(60)).liveVehicle(now: now))

        #expect(vehicle.lastSeenAt == now)
        #expect(vehicle.age(relativeTo: now) == 0)
    }

    @Test @MainActor func restLiveVehicleServiceRetainsLastGoodVehiclesAfterFailure() async throws {
        let stubs = LiveVehicleURLProtocolStub(sequence: [
            .json(liveVehicleFleetData(vehicleID: "vehicle-1")),
            .status(500)
        ])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [stubs.protocolClass]
        let service = RESTLiveVehicleService(
            baseURL: URL(string: "https://live.test.local")!,
            pollingInterval: 30,
            staleVehicleThreshold: 60,
            apiClient: APIClient(session: URLSession(configuration: configuration)),
            now: { Date(timeIntervalSince1970: 1_784_000_010) }
        )

        await service.fetchVehiclesForTesting()
        #expect(service.vehicles.map(\.id) == ["vehicle-1"])

        await service.fetchVehiclesForTesting()
        #expect(service.vehicles.map(\.id) == ["vehicle-1"])
        #expect(service.errorMessage != nil)
        #expect(stubs.totalRequestCount == 2)
    }

    @Test @MainActor func serviceSelectionUsesMockOnlyForDemoOrExplicitFallback() {
        let localDemo = LiveVehicleServiceStore(configuration: appConfiguration(mode: .localDemo, useMockVehicles: false))
        let developmentREST = LiveVehicleServiceStore(configuration: appConfiguration(mode: .developmentREST, useMockVehicles: false))
        let productionREST = LiveVehicleServiceStore(configuration: appConfiguration(mode: .productionREST, useMockVehicles: false))
        let productionMockRequest = LiveVehicleServiceStore(configuration: appConfiguration(mode: .productionREST, useMockVehicles: true))
        let fallback = LiveVehicleServiceStore(configuration: appConfiguration(mode: .developmentREST, useMockVehicles: true))

        #expect(localDemo.usesMockVehicleService)
        #expect(!developmentREST.usesMockVehicleService)
        #expect(!productionREST.usesMockVehicleService)
        #expect(!productionMockRequest.usesMockVehicleService)
        #expect(fallback.usesMockVehicleService)
    }

    @Test func environmentValidationRejectsInvalidProductionURL() {
        let message = AppConfiguration.validationErrorMessage(
            environment: .production,
            apiBaseURL: URL(string: "https://api.example.com")!,
            authenticationMode: .productionREST
        )

        #expect(message == "Production API base URL must be configured before release.")
    }

    @Test func stagingRequiresHTTPSAndRESTAuthentication() {
        let httpMessage = AppConfiguration.validationErrorMessage(
            environment: .staging,
            apiBaseURL: URL(string: "http://staging.sxmlivebus.test")!,
            authenticationMode: .developmentREST
        )
        let authMessage = AppConfiguration.validationErrorMessage(
            environment: .staging,
            apiBaseURL: URL(string: "https://staging.sxmlivebus.test")!,
            authenticationMode: .localDemo
        )

        #expect(httpMessage == "Staging requires an HTTPS API base URL.")
        #expect(authMessage == "localDemo is not allowed in Staging.")
    }

    @Test func serviceAlertDTODecodesAndMapsSeverity() throws {
        let data = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "Route advisory",
          "message": "Expect short delays.",
          "severity": "warning",
          "affected_route_ids": ["\(westboundRouteID)"],
          "affected_route_group_ids": [],
          "starts_at": "2026-07-13T18:00:00Z",
          "ends_at": null,
          "is_active": true,
          "created_at": "2026-07-13T18:00:00Z",
          "updated_at": "2026-07-13T18:00:00Z"
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let dto = try decoder.decode(ServiceAlertDTO.self, from: data)
        let alert = dto.serviceAlert

        #expect(alert.severity == .warning)
        #expect(alert.affectedRouteIDs == [westboundRouteID])
        #expect(alert.isCurrentlyActive(at: Date(timeIntervalSince1970: 1_784_000_100)))
    }

    @Test func serviceAlertFilteringAndSeverityOrdering() {
        let now = Date(timeIntervalSince1970: 1_000)
        let expired = localAlert(title: "Expired", severity: .severe, routeIDs: [westboundRouteID], start: now.addingTimeInterval(-200), end: now.addingTimeInterval(-100))
        let info = localAlert(title: "Info", severity: .info, routeIDs: [westboundRouteID], start: now.addingTimeInterval(-10), end: nil)
        let severe = localAlert(title: "Severe", severity: .severe, routeIDs: [westboundRouteID], start: now.addingTimeInterval(-20), end: nil)
        let otherRoute = localAlert(title: "Other", severity: .warning, routeIDs: [eastboundRouteID], start: now.addingTimeInterval(-10), end: nil)

        let alerts = [expired, info, severe, otherRoute]
            .filter { $0.isCurrentlyActive(at: now) && $0.affects(routeIDs: [westboundRouteID]) }
            .sorted { $0.severity.priority < $1.severity.priority }

        #expect(alerts.map(\.title) == ["Severe", "Info"])
    }

    @Test func passengerPreferencesPersistFavoritesAndRecents() {
        let defaults = testDefaults()
        let store = PassengerPreferencesStore(key: "test-preferences", defaults: defaults)
        let preferences = PassengerPreferences(
            favoriteDestinationIDs: ["maho"],
            favoriteRouteIDs: [westboundRouteID],
            recentDestinationIDs: ["cole-bay", "maho"]
        )

        store.save(preferences)

        #expect(store.load() == preferences)
    }

    @Test func passengerPreferencesHandleMalformedDataSafely() {
        let defaults = testDefaults()
        defaults.set(Data("not-json".utf8), forKey: "bad-preferences")
        let store = PassengerPreferencesStore(key: "bad-preferences", defaults: defaults)

        #expect(store.load() == PassengerPreferences())
    }

    @Test func adminTripDTODecodesStaleDisplayState() throws {
        let data = """
        {
          "trip_id": "trip-1",
          "vehicle_id": "bus-204",
          "vehicle_code": "BUS 204",
          "route_id": "\(westboundRouteID)",
          "route_display_name": "Philipsburg - Maho",
          "status": "active",
          "freshness_status": "stale",
          "started_at": "2026-07-13T17:00:00Z",
          "ended_at": null,
          "last_location_at": "2026-07-13T17:05:00Z",
          "server_last_received_at": "2026-07-13T17:05:10Z",
          "location_age_seconds": 1800,
          "visible_to_passengers": false,
          "expiration_allowed": true,
          "driver_display_identifier": "Development Driver"
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let dto = try decoder.decode(AdminTripSummaryDTO.self, from: data)
        let trip = dto.summary

        #expect(trip.freshnessStatus == "stale")
        #expect(trip.expirationAllowed)
        #expect(!trip.visibleToPassengers)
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
        #expect(viewModel.trackingModeText.contains("Tracking active"))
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
        #expect(viewModel.trackingModeText == "Tracking stopped")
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
        let request = StartDriverTripRequestDTO(assignmentID: "assignment-1")
        let encoded = try driverEncoder.encode(request)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: String])

        #expect(object["assignment_id"] == "assignment-1")
        #expect(object["vehicle_id"] == nil)
        #expect(object["route_id"] == nil)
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

    @Test @MainActor func driverLocationFactoryAcceptsMeaningfulMovementAfterMinimumInterval() throws {
        var factory = DriverLocationEventFactory(configuration: testTrackingConfiguration)
        let first = driverCLLocation(latitude: 18.0360, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 100))
        let moved = driverCLLocation(latitude: 18.0363, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 111))

        #expect(factory.eventDecision(from: first).event != nil)
        let decision = factory.eventDecision(from: moved)

        if case .accepted(_, let reason) = decision {
            #expect(reason == .movement)
        } else {
            Issue.record("Expected moved location to be accepted.")
        }
    }

    @Test @MainActor func driverLocationFactorySkipsMinimumTimeAndNearDuplicateLocations() throws {
        var factory = DriverLocationEventFactory(configuration: testTrackingConfiguration)
        let first = driverCLLocation(latitude: 18.0360, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 100))
        let tooSoon = driverCLLocation(latitude: 18.0363, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 105))
        let nearDuplicate = driverCLLocation(latitude: 18.03601, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 120))

        #expect(factory.eventDecision(from: first).event != nil)
        #expect(factory.eventDecision(from: tooSoon) == .skipped(.minimumInterval))
        #expect(factory.eventDecision(from: nearDuplicate) == .skipped(.insufficientMovement))
    }

    @Test @MainActor func driverLocationFactoryAcceptsHeartbeatWhileStationary() throws {
        var factory = DriverLocationEventFactory(configuration: testTrackingConfiguration)
        let first = driverCLLocation(latitude: 18.0360, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 100))
        let heartbeat = driverCLLocation(latitude: 18.03601, longitude: -63.0784, timestamp: Date(timeIntervalSince1970: 200))

        #expect(factory.eventDecision(from: first).event != nil)
        let decision = factory.eventDecision(from: heartbeat)

        if case .accepted(_, let reason) = decision {
            #expect(reason == .heartbeat)
        } else {
            Issue.record("Expected stationary heartbeat to be accepted.")
        }
    }

    @Test @MainActor func driverLocationFactoryRejectsPoorAccuracy() throws {
        var factory = DriverLocationEventFactory(configuration: testTrackingConfiguration)
        let poorAccuracy = driverCLLocation(
            latitude: 18.0360,
            longitude: -63.0784,
            horizontalAccuracy: 250,
            timestamp: Date(timeIntervalSince1970: 100)
        )

        #expect(factory.eventDecision(from: poorAccuracy) == .skipped(.poorAccuracy))
    }

    @Test @MainActor func driverLocationFactoryRejectsLocationCapturedBeforeShiftStart() {
        var factory = DriverLocationEventFactory(configuration: testTrackingConfiguration)
        let shiftStartedAt = Date(timeIntervalSince1970: 200)
        let cachedLocation = driverCLLocation(
            latitude: 18.0360,
            longitude: -63.0784,
            timestamp: Date(timeIntervalSince1970: 199)
        )

        #expect(
            factory.eventDecision(from: cachedLocation, notBefore: shiftStartedAt)
                == .skipped(.invalidTimestamp)
        )
    }

    @Test func driverTrackingConfigurationUsesLowerPowerSettings() {
        let configuration = DriverTrackingConfiguration.pilot

        #expect(configuration.lowPowerDesiredAccuracy > configuration.normalDesiredAccuracy)
        #expect(configuration.lowPowerDistanceFilter > configuration.normalDistanceFilter)
        #expect(configuration.lowPowerUploadInterval > configuration.normalUploadInterval)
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

    @Test @MainActor func offlineDriverLocationQueuePersistsUnsentEventsAcrossInstances() throws {
        let fileURL = temporaryQueueURL()
        let queue = DriverLocationQueue(fileURL: fileURL, maxEventCount: 10)
        defer { try? queue.clear() }

        try queue.enqueue(driverLocationEvent(id: "event-1"), tripID: "trip-1")
        let restoredQueue = DriverLocationQueue(fileURL: fileURL, maxEventCount: 10)

        #expect(try restoredQueue.batch(for: "trip-1").map(\.event.clientEventID) == ["event-1"])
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

    @Test @MainActor func coordinatorPreventsConcurrentQueueDrainTasks() async throws {
        let queue = DriverLocationQueue(fileURL: temporaryQueueURL(), maxEventCount: 10)
        defer { try? queue.clear() }
        try queue.enqueue(driverLocationEvent(id: "event-1"), tripID: "trip-1")
        let service = TestDriverUploadService(
            results: [
                .success(DriverLocationUploadResponseDTO(acceptedEventIDs: ["event-1"], duplicateEventIDs: []))
            ],
            uploadDelayNanoseconds: 50_000_000
        )
        let coordinator = DriverLocationUploadCoordinator(queue: queue, service: service)

        async let first: Bool = coordinator.uploadPendingOnce(tripID: "trip-1")
        async let second: Bool = coordinator.uploadPendingOnce(tripID: "trip-1")
        let results = await [first, second]

        #expect(results.filter { $0 }.count == 1)
        #expect(service.uploadedEventIDs.count == 1)
        #expect(try queue.batch(for: "trip-1").isEmpty)
    }

    @Test @MainActor func driverViewModelRestoresActiveTripFromService() async throws {
        let service = TestRestoringDriverTripService(route: westboundRoute, vehicle: DriverViewModel.defaultVehicles[0])
        let viewModel = DriverViewModel(availableRoutes: [], availableVehicles: [])

        await viewModel.configure(service: service, driverProfile: DriverProfile(id: "driver-1", displayName: "Driver"))

        #expect(viewModel.tripStatus == .active)
        #expect(viewModel.activeTripSession?.id == "restored-trip")
        #expect(viewModel.selectedRoute?.routeID == westboundRouteID)
    }

    @Test @MainActor func adminSummaryCountsLocalRoutesCorrectly() {
        let viewModel = AdminViewModel(
            routes: [westboundRoute, eastboundRoute],
            pickupPoints: pickupPoints,
            transfers: [validTransfer()],
            drivers: [DriverProfile(id: "driver", displayName: "Driver")],
            availableVehicles: [DriverViewModel.defaultVehicles[0]]
        )

        #expect(viewModel.totalRoutes == 2)
        #expect(viewModel.activeDirectionSpecificRoutes == 2)
        #expect(viewModel.boardingAreas == pickupPoints.count)
        #expect(viewModel.activeMockVehicles == 1)
        #expect(viewModel.availableDrivers == 1)
    }

    @Test func adminSummaryDTODecodesOperationsPayload() throws {
        let data = """
        {
          "server_time": "2026-07-13T18:00:00Z",
          "database_reachable": true,
          "active_trip_count": 2,
          "live_vehicle_count": 1,
          "stale_trip_count": 1,
          "vehicles_missing_recent_updates_count": 3,
          "location_events_recent_count": 12,
          "fleet_last_location_at": "2026-07-13T17:59:00Z",
          "active_route_count": 4,
          "active_vehicle_count": 5
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let dto = try decoder.decode(AdminOperationsSummaryDTO.self, from: data)
        let summary = dto.summary

        #expect(summary.databaseReachable)
        #expect(summary.activeTripCount == 2)
        #expect(summary.liveVehicleCount == 1)
        #expect(summary.staleTripCount == 1)
        #expect(summary.activeVehicleCount == 5)
    }

    @Test @MainActor func adminRefreshDoesNotCreateDuplicateTasks() async {
        let service = TestAdminOperationsService(delayNanoseconds: 50_000_000)
        let viewModel = AdminViewModel()
        viewModel.configureOperationsService(service)

        async let first: Void = viewModel.refreshOperations()
        async let second: Void = viewModel.refreshOperations()
        _ = await (first, second)

        #expect(service.fetchCount == 1)
        #expect(viewModel.operationsSummary?.activeTripCount == 1)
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

    private func walkingRecommendation(pickupID: String) -> RouteRecommendation {
        let route = BusRoute(
            id: westboundRouteID,
            routeID: westboundRouteID,
            routeGroupID: routeGroupID,
            name: westboundRouteID,
            displayName: "Route",
            originName: "Origin",
            destinationName: "Destination",
            originDestinationID: "philipsburg",
            terminalDestinationID: "maho",
            colorHex: "#000000",
            direction: "westbound",
            isActive: true,
            loops: false,
            reverseRouteID: nil,
            destinationIDs: ["maho"]
        )
        let pickupPoint = pickup(id: pickupID, routeID: westboundRouteID, direction: "westbound", latitude: 18.0315, longitude: -63.07)
        let leg = RouteRecommendationLeg(
            id: "\(pickupID)-leg-1",
            legIndex: 1,
            route: route,
            originDestinationID: "philipsburg",
            destinationDestinationID: "maho",
            boardingPickupPoint: pickupPoint,
            exitPickupPoint: nil,
            direction: "westbound",
            routeGeometryID: westboundRouteID,
            approachingVehicles: [],
            nearestVehicleETA: nil,
            walkingDistanceMetres: 100,
            status: .ready
        )
        return RouteRecommendation(
            id: "rec-\(pickupID)",
            type: .direct,
            destination: destination(id: "maho", displayName: "Maho", latitude: 18.0391, longitude: -63.1267),
            legs: [leg],
            transfer: nil,
            transferArrivalPickupPoint: nil,
            transferDeparturePickupPoint: nil,
            walkingDistanceMetres: 100,
            transferWalkingDistanceMetres: nil,
            totalApproximateWalkingDistanceMetres: 100,
            status: .ready,
            explanation: nil,
            summary: "Walk to pickup"
        )
    }

    private func testWalkingRoute(coordinates: [CLLocationCoordinate2D]) -> WalkingRoute {
        let routeDistance = WalkingRouteProgressEngine.routeLength(coordinates)
        return WalkingRoute(
            distanceMetres: routeDistance,
            estimatedDurationSeconds: routeDistance / 1.25,
            coordinates: coordinates,
            steps: [
                WalkingStep(order: 1, maneuver: .start, instruction: "Start walking", distanceMetres: routeDistance / 2),
                WalkingStep(order: 2, maneuver: .continueStraight, instruction: "Continue", distanceMetres: routeDistance / 2),
                WalkingStep(order: 3, maneuver: .arrive, instruction: "Arrive", distanceMetres: 0)
            ],
            source: .realProvider,
            availability: .available,
            message: nil
        )
    }

    private func testConfiguration(isDemoRoleSelectionEnabled: Bool) -> AppConfiguration {
        AppConfiguration(
            environment: .localDevelopment,
            apiBaseURL: URL(string: "https://api.example.com") ?? URL(fileURLWithPath: "/"),
            useMockVehicleService: true,
            liveVehiclePollingInterval: 7,
            staleVehicleThreshold: 60,
            defaultETASpeedMetresPerSecond: 8,
            longRunningTripReminderInterval: 8 * 60 * 60,
            isDemoRoleSelectionEnabled: isDemoRoleSelectionEnabled,
            authenticationMode: .localDemo,
            isVerboseLoggingEnabled: true,
            areDebugDiagnosticsVisible: true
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

    private func localAlert(
        title: String,
        severity: ServiceAlertSeverity,
        routeIDs: [String],
        start: Date,
        end: Date?
    ) -> ServiceAlert {
        ServiceAlert(
            id: UUID(),
            title: title,
            message: "Message",
            severity: severity,
            affectedRouteIDs: routeIDs,
            affectedRouteGroupIDs: [],
            startDate: start,
            endDate: end,
            isActive: true,
            isLocalDemoAlert: true
        )
    }

    private var testTrackingConfiguration: DriverTrackingConfiguration {
        DriverTrackingConfiguration(
            normalDesiredAccuracy: 10,
            lowPowerDesiredAccuracy: 100,
            normalDistanceFilter: 25,
            lowPowerDistanceFilter: 75,
            minimumTimeBetweenAcceptedEvents: 10,
            maximumHeartbeatInterval: 60,
            normalUploadInterval: 8,
            lowPowerUploadInterval: 20,
            maximumUploadBatchSize: 25,
            minimumMeaningfulMovementDistance: 15,
            maximumAcceptedHorizontalAccuracy: 75,
            maximumReasonableSpeed: 70,
            maximumFutureTimestampSkew: 60
        )
    }

    private func driverCLLocation(
        latitude: Double,
        longitude: Double,
        horizontalAccuracy: Double = 8,
        speed: Double = 8,
        heading: Double = 90,
        timestamp: Date
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: 0,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: 8,
            course: heading,
            speed: speed,
            timestamp: timestamp
        )
    }

    private func temporaryQueueURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SXMDriverQueueTests", isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).json")
    }

    private func appConfiguration(mode: AuthenticationMode, useMockVehicles: Bool) -> AppConfiguration {
        AppConfiguration(
            environment: mode == .productionREST ? .production : .localDevelopment,
            apiBaseURL: URL(string: "https://api.example.com")!,
            useMockVehicleService: useMockVehicles,
            liveVehiclePollingInterval: 7,
            staleVehicleThreshold: 60,
            defaultETASpeedMetresPerSecond: 8,
            longRunningTripReminderInterval: 8 * 60 * 60,
            isDemoRoleSelectionEnabled: mode == .localDemo,
            authenticationMode: mode,
            isVerboseLoggingEnabled: true,
            areDebugDiagnosticsVisible: true
        )
    }

    private func liveVehicleDTO(
        id: String,
        routeID: String? = nil,
        latitude: Double = 18.043,
        longitude: Double = -63.055,
        timestamp: Date
    ) -> LiveVehicleDTO {
        LiveVehicleDTO(
            vehicleID: id,
            publicVehicleCode: id.uppercased(),
            routeID: routeID ?? westboundRouteID,
            latitude: latitude,
            longitude: longitude,
            heading: 90,
            speedMetresPerSecond: 7,
            status: "active",
            locationTimestamp: timestamp,
            serverReceivedAt: timestamp.addingTimeInterval(2),
            tripID: "trip-\(id)",
            freshness: nil
        )
    }

    private func liveVehicleFleetData(vehicleID: String) -> Data {
        """
        {
          "vehicles": [
            {
              "vehicle_id": "\(vehicleID)",
              "public_vehicle_code": "BUS 204",
              "route_id": "\(westboundRouteID)",
              "latitude": 18.043,
              "longitude": -63.055,
              "heading": 92,
              "speed_mps": 7.5,
              "status": "active",
              "location_timestamp": "2026-07-13T12:00:00Z",
              "server_received_at": "2026-07-13T12:00:03Z",
              "trip_id": "trip-1"
            }
          ]
        }
        """.data(using: .utf8)!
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
    private let uploadDelayNanoseconds: UInt64
    private(set) var uploadedEventIDs: [[String]] = []

    init(results: [Result<DriverLocationUploadResponseDTO, Error>], uploadDelayNanoseconds: UInt64 = 0) {
        self.results = results
        self.uploadDelayNanoseconds = uploadDelayNanoseconds
    }

    func fetchVehicles() async throws -> [DriverVehicleAssignment] { [] }
    func fetchRoutes() async throws -> [BusRoute] { [] }
    func fetchActiveTrip(driver: DriverProfile) async throws -> DriverTripSession? { nil }

    func startTrip(vehicleID: String, routeID: String, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }

    func uploadLocations(tripID: String, events: [DriverLocationEventDTO]) async throws -> DriverLocationUploadResponseDTO {
        if uploadDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: uploadDelayNanoseconds)
        }
        uploadedEventIDs.append(events.map(\.clientEventID))
        guard !results.isEmpty else {
            return DriverLocationUploadResponseDTO(acceptedEventIDs: events.map(\.clientEventID), duplicateEventIDs: [])
        }
        return try results.removeFirst().get()
    }

    func updateOperationalStatus(tripID: String, status: DriverOperationalStatus, passengerNote: String?, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }

    func endTrip(tripID: String, finalLocation: DriverLocationEventDTO?, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }
}

@MainActor
private final class TestRestoringDriverTripService: DriverTripProviding {
    private let route: BusRoute
    private let vehicle: DriverVehicleAssignment

    init(route: BusRoute, vehicle: DriverVehicleAssignment) {
        self.route = route
        self.vehicle = vehicle
    }

    func fetchVehicles() async throws -> [DriverVehicleAssignment] {
        [vehicle]
    }

    func fetchRoutes() async throws -> [BusRoute] {
        [route]
    }

    func fetchActiveTrip(driver: DriverProfile) async throws -> DriverTripSession? {
        DriverTripSession(
            id: "restored-trip",
            driver: driver,
            vehicle: vehicle,
            route: route,
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: nil,
            lastLocationAt: Date(timeIntervalSince1970: 1_010)
        )
    }

    func startTrip(vehicleID: String, routeID: String, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }

    func uploadLocations(tripID: String, events: [DriverLocationEventDTO]) async throws -> DriverLocationUploadResponseDTO {
        DriverLocationUploadResponseDTO(acceptedEventIDs: events.map(\.clientEventID), duplicateEventIDs: [])
    }

    func updateOperationalStatus(tripID: String, status: DriverOperationalStatus, passengerNote: String?, driver: DriverProfile) async throws -> DriverTripSession {
        DriverTripSession(
            id: tripID,
            driver: driver,
            vehicle: vehicle,
            route: route,
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: nil,
            lastLocationAt: nil,
            operationalStatus: status,
            passengerNote: passengerNote,
            operationalStatusUpdatedAt: Date(timeIntervalSince1970: 1_010)
        )
    }

    func endTrip(tripID: String, finalLocation: DriverLocationEventDTO?, driver: DriverProfile) async throws -> DriverTripSession {
        throw AuthenticationError.sessionRestorationFailed
    }
}

private class LiveVehicleURLProtocolStub: URLProtocol {
    enum Response {
        case json(Data)
        case status(Int)
    }

    private final class State {
        var sequence: [Response]
        var count = 0
        let lock = NSLock()

        init(sequence: [Response]) {
            self.sequence = sequence
        }
    }

    private let state: State
    private let dynamicClass: LiveVehicleURLProtocolStub.Type

    var protocolClass: AnyClass {
        dynamicClass
    }

    var totalRequestCount: Int {
        state.lock.withLock {
            state.count
        }
    }

    init(sequence: [Response]) {
        let state = State(sequence: sequence)
        self.state = state
        self.dynamicClass = LiveVehicleURLProtocolStub.makeClass(state: state)
        super.init(
            request: URLRequest(url: URL(string: "https://test.invalid/live-vehicles")!),
            cachedResponse: nil,
            client: nil
        )
    }

    override init(request: URLRequest, cachedResponse: CachedURLResponse?, client: URLProtocolClient?) {
        let state = State(sequence: [])
        self.state = state
        self.dynamicClass = LiveVehicleURLProtocolStub.self
        super.init(request: request, cachedResponse: cachedResponse, client: client)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
    }

    override func stopLoading() {
    }

    private static func makeClass(state: State) -> LiveVehicleURLProtocolStub.Type {
        class DynamicLiveVehicleURLProtocolStub: LiveVehicleURLProtocolStub {
            static var state: State!

            override class func canInit(with request: URLRequest) -> Bool {
                true
            }

            override class func canonicalRequest(for request: URLRequest) -> URLRequest {
                request
            }

            override func startLoading() {
                guard let url = request.url else {
                    client?.urlProtocol(self, didFailWithError: APIError.invalidURL)
                    return
                }

                let response: Response = Self.state.lock.withLock {
                    Self.state.count += 1
                    return Self.state.sequence.isEmpty ? .status(404) : Self.state.sequence.removeFirst()
                }

                let statusCode: Int
                let data: Data
                switch response {
                case .json(let body):
                    statusCode = 200
                    data = body
                case .status(let status):
                    statusCode = status
                    data = Data()
                }

                let httpResponse = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {
            }
        }
        DynamicLiveVehicleURLProtocolStub.state = state
        return DynamicLiveVehicleURLProtocolStub.self
    }
}

@MainActor
private final class TestAdminOperationsService: AdminOperationsProviding {
    private let delayNanoseconds: UInt64
    private(set) var fetchCount = 0

    init(delayNanoseconds: UInt64 = 0) {
        self.delayNanoseconds = delayNanoseconds
    }

    func fetchSummary() async throws -> AdminOperationsSummary {
        fetchCount += 1
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return AdminOperationsSummary(
            serverTime: Date(timeIntervalSince1970: 1_000),
            databaseReachable: true,
            activeTripCount: 1,
            liveVehicleCount: 1,
            staleTripCount: 0,
            vehiclesMissingRecentUpdatesCount: 0,
            locationEventsRecentCount: 2,
            fleetLastLocationAt: Date(timeIntervalSince1970: 990),
            activeRouteCount: 4,
            activeVehicleCount: 3,
            refreshedAt: Date(timeIntervalSince1970: 1_001)
        )
    }

    func expireStaleTrip(tripID: String) async throws -> ExpireStaleTripResponse {
        ExpireStaleTripResponse(tripID: tripID, expired: true, reason: "stale_timeout")
    }

    func fetchTrips(filter: AdminTripFilter) async throws -> [AdminTripSummary] {
        [
            AdminTripSummary(
                tripID: "trip-1",
                vehicleID: "bus-204",
                vehicleCode: "BUS 204",
                routeID: "route-1",
                routeDisplayName: "Route",
                status: "active",
                freshnessStatus: filter == .stale ? "stale" : "fresh",
                startedAt: Date(timeIntervalSince1970: 900),
                endedAt: nil,
                lastLocationAt: Date(timeIntervalSince1970: 990),
                serverLastReceivedAt: Date(timeIntervalSince1970: 991),
                locationAgeSeconds: 10,
                visibleToPassengers: true,
                expirationAllowed: filter == .stale,
                driverDisplayIdentifier: "Driver"
            )
        ]
    }

    func fetchPassengerReports(status: PassengerReportReviewStatus?) async throws -> [AdminPassengerReport] {
        []
    }

    func updatePassengerReport(reportID: String, status: PassengerReportReviewStatus, adminNote: String?) async throws -> AdminPassengerReport {
        AdminPassengerReport(
            id: reportID,
            category: .appProblem,
            description: "Description",
            contactEmail: "passenger@example.test",
            routeID: nil,
            pickupID: nil,
            vehicleID: nil,
            tripID: nil,
            serviceAlertID: nil,
            source: "test",
            appVersion: nil,
            appEnvironment: nil,
            status: status,
            createdAt: Date(timeIntervalSince1970: 1_000),
            reviewedAt: Date(timeIntervalSince1970: 1_010),
            resolvedAt: status == .resolved ? Date(timeIntervalSince1970: 1_020) : nil,
            adminNote: adminNote
        )
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

private func realWalkingDirectionsJSON() -> Data {
    Data("""
    {
      "distance_metres": 604.0,
      "duration_seconds": 434.9,
      "coordinates": [
        {"latitude": 18.02985, "longitude": -63.06673},
        {"latitude": 18.03020, "longitude": -63.06800},
        {"latitude": 18.03150, "longitude": -63.07000}
      ],
      "steps": [
        {"order": 1, "maneuver": "start", "instruction": "Head west on Puma Road", "distance_metres": 295.8, "street_or_landmark_name": "Puma Road"},
        {"order": 2, "maneuver": "arrive", "instruction": "Arrive at your destination", "distance_metres": 0.0, "street_or_landmark_name": "-"}
      ],
      "source": "openrouteservice",
      "availability": "available",
      "message": null
    }
    """.utf8)
}

private final class TestAuthenticationProvider: AuthenticationProviding {
    private let session: AuthenticationSession

    init(accessToken: String) {
        session = AuthenticationSession(
            user: AuthenticatedUser(
                id: "passenger",
                displayName: "Passenger",
                email: "passenger@example.test",
                role: .passenger,
                permissions: [],
                accountStatus: .active,
                assignedDriverID: nil,
                assignedVehicleIDs: [],
                issuedAt: Date(),
                expiresAt: Date().addingTimeInterval(900)
            ),
            accessToken: accessToken,
            refreshToken: "refresh",
            tokenExpiration: Date().addingTimeInterval(900),
            issuedAt: Date()
        )
    }

    func restoreSession() async throws -> AuthenticationSession? { session }
    func signIn(credentials: SignInCredentials) async throws -> AuthenticationSession { session }
    func signOut() async throws {}
    func refreshSession() async throws -> AuthenticationSession { session }
    func currentSession() async -> AuthenticationSession? { session }
}

private final class WalkingDirectionsURLProtocol: URLProtocol {
    private static let lock = NSLock()
    static var responseStatusCode = 200
    static var responseData = Data()
    static var lastRequest: URLRequest?

    static func reset() {
        lock.withLock {
            responseStatusCode = 200
            responseData = Data()
            lastRequest = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let snapshot = Self.lock.withLock { () -> (Int, Data) in
            Self.lastRequest = request
            return (Self.responseStatusCode, Self.responseData)
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: snapshot.0,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: snapshot.1)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private actor CountingWalkingDirectionsProvider: WalkingDirectionsProviding {
    private(set) var callCount = 0
    private(set) var origins: [CLLocationCoordinate2D] = []

    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute {
        callCount += 1
        origins.append(origin)
        return await MainActor.run {
            WalkingRoute(
                distanceMetres: 604,
                estimatedDurationSeconds: 435,
                coordinates: [
                    origin,
                    CLLocationCoordinate2D(latitude: (origin.latitude + pickupPoint.latitude) / 2, longitude: (origin.longitude + pickupPoint.longitude) / 2),
                    CLLocationCoordinate2D(latitude: pickupPoint.latitude, longitude: pickupPoint.longitude)
                ],
                steps: [
                    WalkingStep(order: 1, maneuver: .start, instruction: "Head west", distanceMetres: 300),
                    WalkingStep(order: 2, maneuver: .arrive, instruction: "Arrive", distanceMetres: 0)
                ],
                source: .realProvider,
                availability: .available,
                message: nil
            )
        }
    }
}

private actor StaticWalkingDirectionsProvider: WalkingDirectionsProviding {
    private let route: WalkingRoute
    private(set) var callCount = 0
    private(set) var origins: [CLLocationCoordinate2D] = []

    init(route: WalkingRoute) {
        self.route = route
    }

    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute {
        callCount += 1
        origins.append(origin)
        return route
    }
}

private actor QueuedWalkingDirectionsProvider: WalkingDirectionsProviding {
    private var routes: [WalkingRoute]
    private(set) var callCount = 0
    private(set) var origins: [CLLocationCoordinate2D] = []

    init(routes: [WalkingRoute]) {
        self.routes = routes
    }

    func walkingRoute(from origin: CLLocationCoordinate2D, to pickupPoint: PickupPoint) async -> WalkingRoute {
        callCount += 1
        origins.append(origin)
        if routes.isEmpty {
            return await MainActor.run {
                WalkingDirectionsFactory.fallbackRoute(from: origin, to: pickupPoint)
            }
        }
        return routes.removeFirst()
    }
}

private extension CLLocation {
    convenience init(latitude: CLLocationDegrees, longitude: CLLocationDegrees, horizontalAccuracy: CLLocationAccuracy) {
        self.init(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: 0,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: -1,
            timestamp: Date()
        )
    }
}
