import Foundation
import Testing
@testable import SXM_Bus_Tracker

@MainActor
struct AuthenticationInfrastructureTests {
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    
    @Test func loginResponseDecodingMapsToAuthenticationResult() throws {
        let response = try decoder.decode(LoginResponseDTO.self, from: loginResponseData(role: "passenger"))
        let result = try AuthenticationDTOMapper(now: { Date(timeIntervalSince1970: 1_000) }).authenticationResult(from: response)
        
        #expect(result.user.id == "user-1")
        #expect(result.user.role == .passenger)
        #expect(result.accessToken == "access-token")
        #expect(result.refreshToken == "refresh-token")
        #expect(result.tokenExpiration == Date(timeIntervalSince1970: 4_600))
    }
    
    @Test func refreshResponseDecodingMapsToAuthenticationResult() throws {
        let existing = try session(role: .driver, accessToken: "old-access", refreshToken: "old-refresh")
        let response = try decoder.decode(RefreshTokenResponseDTO.self, from: refreshResponseData(role: "driver"))
        let result = try AuthenticationDTOMapper(now: { Date(timeIntervalSince1970: 2_000) }).authenticationResult(from: response, existingSession: existing)
        
        #expect(result.user.role == .driver)
        #expect(result.accessToken == "new-access-token")
        #expect(result.refreshToken == "new-refresh-token")
        #expect(result.tokenExpiration == Date(timeIntervalSince1970: 5_600))
    }
    
    @Test func dtoMappingRejectsUnknownRole() throws {
        let response = try decoder.decode(LoginResponseDTO.self, from: loginResponseData(role: "superuser"))
        
        #expect(throws: AuthenticationError.unknownRole("superuser")) {
            _ = try AuthenticationDTOMapper().authenticationResult(from: response)
        }
    }
    
    @Test func dtoMappingRejectsDisabledAccount() throws {
        let response = try decoder.decode(LoginResponseDTO.self, from: loginResponseData(role: "admin", accountStatus: "disabled"))
        
        #expect(throws: AuthenticationError.disabledAccount) {
            _ = try AuthenticationDTOMapper().authenticationResult(from: response)
        }
    }
    
    @Test func dtoMappingRejectsMissingUserID() throws {
        let response = try decoder.decode(LoginResponseDTO.self, from: loginResponseData(userID: nil, role: "passenger"))
        
        #expect(throws: AuthenticationError.malformedClaims("Missing user identifier.")) {
            _ = try AuthenticationDTOMapper().authenticationResult(from: response)
        }
    }
    
    @Test func validStoredSessionRestoresWithoutRefresh() async throws {
        let store = InMemorySessionStore(session: try session(role: .passenger, expiration: Date().addingTimeInterval(600)))
        let service = RESTAuthenticationService(baseURL: testBaseURL, apiClient: stubbedAPIClient(), sessionStore: store)
        
        let restored = try await service.restoreSession()
        
        #expect(restored?.user.role == .passenger)
    }
    
    @Test func expiredAccessTokenTriggersRefreshAndUpdatesStore() async throws {
        let store = InMemorySessionStore(session: try session(role: .driver, accessToken: "expired", refreshToken: "refresh", expiration: Date().addingTimeInterval(-60)))
        let stubs = URLProtocolStub(responses: [
            "/api/v1/auth/refresh": .json(refreshResponseData(role: "driver"))
        ])
        let service = RESTAuthenticationService(baseURL: testBaseURL, apiClient: stubbedAPIClient(stubs: stubs), sessionStore: store)
        
        let restored = try await service.restoreSession()
        let stored = try #require(try store.loadSession())
        
        #expect(restored?.accessToken == "new-access-token")
        #expect(stored.accessToken == "new-access-token")
        #expect(stubs.requestCount(for: "/api/v1/auth/refresh") == 1)
    }
    
    @Test func failedRefreshDeletesStoredSession() async throws {
        let store = InMemorySessionStore(session: try session(role: .admin, accessToken: "expired", refreshToken: "refresh", expiration: Date().addingTimeInterval(-60)))
        let stubs = URLProtocolStub(responses: [
            "/api/v1/auth/refresh": .status(401)
        ])
        let service = RESTAuthenticationService(baseURL: testBaseURL, apiClient: stubbedAPIClient(stubs: stubs), sessionStore: store)
        
        await #expect(throws: AuthenticationError.expiredSession) {
            _ = try await service.restoreSession()
        }
        #expect(try store.loadSession() == nil)
    }
    
    @Test func signOutDeletesStoredSession() async throws {
        let store = InMemorySessionStore(session: try session(role: .passenger, accessToken: "access", refreshToken: "refresh"))
        let stubs = URLProtocolStub(responses: [
            "/api/v1/auth/logout": .json(Data())
        ])
        let service = RESTAuthenticationService(baseURL: testBaseURL, apiClient: stubbedAPIClient(stubs: stubs), sessionStore: store)
        _ = try await service.restoreSession()
        
        try await service.signOut()
        
        #expect(try store.loadSession() == nil)
    }
    
    @Test func protectedRequestRefreshesOnceAfter401() async throws {
        let provider = TestAuthenticationProvider(session: try session(role: .passenger, accessToken: "expired", refreshToken: "refresh"))
        let stubs = URLProtocolStub(sequence: [
            .status(401),
            .json(#"{"ok":true}"#.data(using: .utf8)!)
        ])
        let client = AuthenticatedAPIClient(apiClient: stubbedAPIClient(stubs: stubs), authenticationProvider: provider)
        let request = URLRequest(url: testBaseURL.appendingPathComponent("api/v1/protected"))
        
        let response: ProtectedResponse = try await client.send(request)
        
        #expect(response.ok)
        #expect(await provider.refreshCount == 1)
        #expect(stubs.totalRequestCount == 2)
    }
    
    @Test func second401DoesNotLoop() async throws {
        let provider = TestAuthenticationProvider(session: try session(role: .passenger, accessToken: "expired", refreshToken: "refresh"))
        let failureHandler = TestFailureHandler()
        let stubs = URLProtocolStub(sequence: [.status(401), .status(401)])
        let client = AuthenticatedAPIClient(apiClient: stubbedAPIClient(stubs: stubs), authenticationProvider: provider, failureHandler: failureHandler)
        let request = URLRequest(url: testBaseURL.appendingPathComponent("api/v1/protected"))
        
        await #expect(throws: AuthenticationError.expiredSession) {
            let _: ProtectedResponse = try await client.send(request)
        }
        #expect(await provider.refreshCount == 1)
        #expect(await failureHandler.failureCount == 1)
        #expect(stubs.totalRequestCount == 2)
    }
    
    @Test func concurrentProtectedRequestsShareRefreshOperation() async throws {
        let provider = TestAuthenticationProvider(
            session: try session(role: .driver, accessToken: "expired", refreshToken: "refresh"),
            refreshDelayNanoseconds: 50_000_000
        )
        let stubs = URLProtocolStub(sequence: [
            .status(401), .status(401), .status(401),
            .json(#"{"ok":true}"#.data(using: .utf8)!),
            .json(#"{"ok":true}"#.data(using: .utf8)!),
            .json(#"{"ok":true}"#.data(using: .utf8)!)
        ])
        let client = AuthenticatedAPIClient(apiClient: stubbedAPIClient(stubs: stubs), authenticationProvider: provider)
        let request = URLRequest(url: testBaseURL.appendingPathComponent("api/v1/protected"))
        
        async let first: ProtectedResponse = client.send(request)
        async let second: ProtectedResponse = client.send(request)
        async let third: ProtectedResponse = client.send(request)
        let responses = try await [first, second, third]
        
        #expect(responses.allSatisfy { $0.ok })
        #expect(await provider.refreshCount == 1)
    }
    
    @Test func keychainStoreSavesLoadsUpdatesAndDeletes() throws {
        let store = KeychainSessionStore(service: "com.sxmlivebus.tests.\(UUID().uuidString)")
        defer { try? store.deleteSession() }
        let original = try session(role: .passenger, accessToken: "access-1", refreshToken: "refresh-1")
        let updated = try session(role: .admin, accessToken: "access-2", refreshToken: "refresh-2")
        
        try store.saveSession(original)
        #expect(try store.loadSession()?.accessToken == "access-1")
        
        try store.updateSession(updated)
        #expect(try store.loadSession()?.user.role == .admin)
        #expect(try store.loadSession()?.refreshToken == "refresh-2")
        
        try store.deleteSession()
        #expect(try store.loadSession() == nil)
    }
    
    @Test func debugConfigurationCanUseDemoAuthentication() {
        let configuration = AppConfiguration(
            apiBaseURL: testBaseURL,
            useMockVehicleService: true,
            liveVehiclePollingInterval: 1,
            staleVehicleThreshold: 1,
            defaultETASpeedMetresPerSecond: 1,
            isDemoRoleSelectionEnabled: true,
            authenticationMode: .localDemo
        )
        
        #if DEBUG
        #expect(AuthenticationServiceFactory.makeAuthenticationProvider(configuration: configuration) is LocalDemoAuthenticationService)
        #else
        #expect(!(AuthenticationServiceFactory.makeAuthenticationProvider(configuration: configuration) is LocalDemoAuthenticationService))
        #endif
    }
    
    @Test func releaseStyleConfigurationSelectsRESTAuthentication() {
        let configuration = AppConfiguration(
            apiBaseURL: testBaseURL,
            useMockVehicleService: true,
            liveVehiclePollingInterval: 1,
            staleVehicleThreshold: 1,
            defaultETASpeedMetresPerSecond: 1,
            isDemoRoleSelectionEnabled: false,
            authenticationMode: .productionREST
        )
        
        #expect(AuthenticationServiceFactory.makeAuthenticationProvider(configuration: configuration) is RESTAuthenticationService)
    }
    
    @Test @MainActor func demoAccountControlsUnavailableWhenDisabled() {
        let configuration = AppConfiguration(
            apiBaseURL: testBaseURL,
            useMockVehicleService: true,
            liveVehiclePollingInterval: 1,
            staleVehicleThreshold: 1,
            defaultETASpeedMetresPerSecond: 1,
            isDemoRoleSelectionEnabled: false,
            authenticationMode: .localDemo
        )
        let session = AppSession(authenticationProvider: InMemoryAuthenticationProvider(), configuration: configuration)
        
        #expect(!session.isDemoAccountSwitchingEnabled)
    }
    
    private var testBaseURL: URL {
        URL(string: "https://auth.test.local")!
    }
    
    private func session(
        role: AppUserRole,
        accessToken: String = "access-token",
        refreshToken: String = "refresh-token",
        expiration: Date = Date().addingTimeInterval(600)
    ) throws -> AuthenticationSession {
        AuthenticationSession(
            user: try AuthenticationClaimsMapper().user(from: claims(role: role, expiresAt: expiration)),
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenExpiration: expiration,
            issuedAt: Date()
        )
    }
    
    private func claims(role: AppUserRole, expiresAt: Date? = Date().addingTimeInterval(600)) -> AuthenticationClaims {
        AuthenticationClaims(
            userID: "test-user",
            displayName: "Test User",
            email: "test@sxmlivebus.local",
            roleValue: role.rawValue,
            permissions: [],
            accountStatus: .active,
            assignedDriverID: role == .driver ? "driver-1" : nil,
            assignedVehicleIDs: role == .driver ? ["vehicle-1"] : [],
            issuedAt: Date(),
            expiresAt: expiresAt
        )
    }
    
    private func loginResponseData(userID: String? = "user-1", role: String, accountStatus: String = "active") -> Data {
        authResponseData(
            accessTokenKey: "access_token",
            accessToken: "access-token",
            refreshToken: "refresh-token",
            userID: userID,
            role: role,
            accountStatus: accountStatus
        )
    }
    
    private func refreshResponseData(role: String) -> Data {
        authResponseData(
            accessTokenKey: "access_token",
            accessToken: "new-access-token",
            refreshToken: "new-refresh-token",
            userID: "user-1",
            role: role,
            accountStatus: "active"
        )
    }
    
    private func authResponseData(
        accessTokenKey: String,
        accessToken: String,
        refreshToken: String,
        userID: String?,
        role: String,
        accountStatus: String
    ) -> Data {
        var user: [String: Any] = [
            "display_name": "Test User",
            "email": "test@sxmlivebus.local",
            "claims": [
                "role": role,
                "permissions": [],
                "account_status": accountStatus,
                "assigned_vehicle_ids": [],
            ],
        ]
        if let userID { user["id"] = userID }
        return try! JSONSerialization.data(withJSONObject: [
            accessTokenKey: accessToken,
            "refresh_token": refreshToken,
            "expires_in": 3600,
            "user": user,
        ])
    }
    
    private func stubbedAPIClient(stubs: URLProtocolStub = URLProtocolStub(responses: [:])) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [stubs.protocolClass]
        return APIClient(session: URLSession(configuration: configuration))
    }
}

private struct ProtectedResponse: Decodable, Equatable {
    let ok: Bool
}

@MainActor
private final class TestAuthenticationProvider: AuthenticationProviding {
    private var session: AuthenticationSession?
    private let refreshDelayNanoseconds: UInt64
    private(set) var refreshCount = 0
    
    init(session: AuthenticationSession?, refreshDelayNanoseconds: UInt64 = 0) {
        self.session = session
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
    }
    
    func restoreSession() async throws -> AuthenticationSession? {
        session
    }
    
    func signIn(credentials: SignInCredentials) async throws -> AuthenticationSession {
        guard let session else {
            throw AuthenticationError.invalidCredentials
        }
        return session
    }
    
    func signOut() async throws {
        session = nil
    }
    
    func refreshSession() async throws -> AuthenticationSession {
        refreshCount += 1
        if refreshDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: refreshDelayNanoseconds)
        }
        guard let current = session else {
            throw AuthenticationError.expiredSession
        }
        let refreshed = AuthenticationSession(
            user: current.user,
            accessToken: "refreshed-access-token",
            refreshToken: current.refreshToken,
            tokenExpiration: Date().addingTimeInterval(600),
            issuedAt: Date()
        )
        session = refreshed
        return refreshed
    }
    
    func currentSession() async -> AuthenticationSession? {
        session
    }
}

private final class InMemoryAuthenticationProvider: AuthenticationProviding {
    func restoreSession() async throws -> AuthenticationSession? { nil }
    func signIn(credentials: SignInCredentials) async throws -> AuthenticationSession { throw AuthenticationError.invalidCredentials }
    func signOut() async throws { }
    func refreshSession() async throws -> AuthenticationSession { throw AuthenticationError.expiredSession }
    func currentSession() async -> AuthenticationSession? { nil }
}

@MainActor
private final class TestFailureHandler: AuthenticationFailureHandling {
    private(set) var failureCount = 0
    
    func handleAuthenticationFailure() async {
        failureCount += 1
    }
}

private class URLProtocolStub: URLProtocol {
    enum Response {
        case json(Data)
        case status(Int)
    }
    
    private final class State {
        var responses: [String: Response]
        var sequence: [Response]
        var counts: [String: Int] = [:]
        let lock = NSLock()
        
        init(responses: [String: Response], sequence: [Response]) {
            self.responses = responses
            self.sequence = sequence
        }
    }
    
    private let state: State
    private let dynamicClass: URLProtocolStub.Type
    
    var protocolClass: AnyClass {
        dynamicClass
    }
    
    var totalRequestCount: Int {
        state.lock.withLock {
            state.counts.values.reduce(0, +)
        }
    }
    
    init(responses: [String: Response]) {
        let state = State(responses: responses, sequence: [])
        self.state = state
        self.dynamicClass = URLProtocolStub.makeClass(state: state)
        super.init(
            request: URLRequest(url: URL(string: "https://test.invalid/auth")!),
            cachedResponse: nil,
            client: nil
        )
    }
    
    init(sequence: [Response]) {
        let state = State(responses: [:], sequence: sequence)
        self.state = state
        self.dynamicClass = URLProtocolStub.makeClass(state: state)
        super.init(
            request: URLRequest(url: URL(string: "https://test.invalid/auth")!),
            cachedResponse: nil,
            client: nil
        )
    }

    override init(request: URLRequest, cachedResponse: CachedURLResponse?, client: URLProtocolClient?) {
        let state = State(responses: [:], sequence: [])
        self.state = state
        self.dynamicClass = URLProtocolStub.self
        super.init(request: request, cachedResponse: cachedResponse, client: client)
    }
    
    func requestCount(for path: String) -> Int {
        state.lock.withLock {
            state.counts[path, default: 0]
        }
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
    
    private static func makeClass(state: State) -> URLProtocolStub.Type {
        class DynamicURLProtocolStub: URLProtocolStub {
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
                
                let path = url.path
                let response: Response = Self.state.lock.withLock {
                    Self.state.counts[path, default: 0] += 1
                    if !Self.state.sequence.isEmpty {
                        return Self.state.sequence.removeFirst()
                    }
                    return Self.state.responses[path] ?? .status(404)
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
        DynamicURLProtocolStub.state = state
        return DynamicURLProtocolStub.self
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
