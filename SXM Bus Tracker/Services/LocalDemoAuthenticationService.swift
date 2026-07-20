import Foundation

@MainActor
final class LocalDemoAuthenticationService: AuthenticationProviding {
    private let mapper: AuthenticationClaimsMapper
    private let sessionStore: SessionStoring
    private var cachedSession: AuthenticationSession?
    
    init(
        mapper: AuthenticationClaimsMapper? = nil,
        sessionStore: SessionStoring? = nil
    ) {
        self.mapper = mapper ?? AuthenticationClaimsMapper()
        if let sessionStore {
            self.sessionStore = sessionStore
        } else {
            #if DEBUG
            self.sessionStore = UserDefaultsSessionStore()
            #else
            self.sessionStore = InMemorySessionStore()
            #endif
        }
    }
    
    func restoreSession() async throws -> AuthenticationSession? {
        guard let storedSession = try sessionStore.loadSession() else {
            cachedSession = nil
            return nil
        }
        
        guard !storedSession.isExpired else {
            try sessionStore.clearSession()
            cachedSession = nil
            throw AuthenticationError.expiredSession
        }
        
        cachedSession = storedSession
        return storedSession
    }
    
    func signIn(credentials: SignInCredentials) async throws -> AuthenticationSession {
        guard let claims = Self.demoClaims[credentials.email.lowercased()] else {
            throw AuthenticationError.invalidCredentials
        }
        
        let user = try mapper.user(from: claims)
        let result = AuthenticationResult(
            user: user,
            accessToken: "local-demo-access-token",
            refreshToken: nil,
            tokenExpiration: claims.expiresAt
        )
        let session = AuthenticationSession(result: result)
        cachedSession = session
        try sessionStore.saveSession(session)
        return session
    }
    
    func signOut() async throws {
        cachedSession = nil
        try sessionStore.clearSession()
    }
    
    func refreshSession() async throws -> AuthenticationSession {
        guard let cachedSession else {
            throw AuthenticationError.sessionRestorationFailed
        }
        
        guard !cachedSession.isExpired else {
            try sessionStore.clearSession()
            self.cachedSession = nil
            throw AuthenticationError.expiredSession
        }
        
        return cachedSession
    }
    
    func currentSession() async -> AuthenticationSession? {
        cachedSession
    }
    
    #if DEBUG
    static let demoAccountEmailsByRole: [AppUserRole: String] = [
        .passenger: "passenger.demo@sxmlivebus.local",
        .driver: "driver.demo@sxmlivebus.local",
        .admin: "admin.demo@sxmlivebus.local",
        .operations: "operations.demo@sxmlivebus.local"
    ]
    #else
    static let demoAccountEmailsByRole: [AppUserRole: String] = [:]
    #endif
    
    private static var demoClaims: [String: AuthenticationClaims] {
        #if DEBUG
        let issuedAt = Date()
        let expiresAt = issuedAt.addingTimeInterval(60 * 60 * 8)
        return [
            "passenger.demo@sxmlivebus.local": AuthenticationClaims(
                userID: "demo-passenger",
                displayName: "Demo Passenger",
                email: "passenger.demo@sxmlivebus.local",
                roleValue: AppUserRole.passenger.rawValue,
                permissions: ["passenger:view"],
                accountStatus: .active,
                assignedDriverID: nil,
                assignedVehicleIDs: [],
                issuedAt: issuedAt,
                expiresAt: expiresAt
            ),
            "driver.demo@sxmlivebus.local": AuthenticationClaims(
                userID: "demo-driver",
                displayName: "Demo Driver",
                email: "driver.demo@sxmlivebus.local",
                roleValue: AppUserRole.driver.rawValue,
                permissions: ["driver:trip-demo"],
                accountStatus: .active,
                assignedDriverID: "demo-driver-1",
                assignedVehicleIDs: ["mock-bus-001", "mock-bus-002", "mock-bus-005"],
                issuedAt: issuedAt,
                expiresAt: expiresAt
            ),
            "admin.demo@sxmlivebus.local": AuthenticationClaims(
                userID: "demo-admin",
                displayName: "Demo Admin",
                email: "admin.demo@sxmlivebus.local",
                roleValue: AppUserRole.admin.rawValue,
                permissions: ["admin:local-demo"],
                accountStatus: .active,
                assignedDriverID: nil,
                assignedVehicleIDs: [],
                issuedAt: issuedAt,
                expiresAt: expiresAt
            ),
            "operations.demo@sxmlivebus.local": AuthenticationClaims(
                userID: "demo-operations",
                displayName: "Demo Operations",
                email: "operations.demo@sxmlivebus.local",
                roleValue: AppUserRole.operations.rawValue,
                permissions: ["operations:manage"],
                accountStatus: .active,
                assignedDriverID: nil,
                assignedVehicleIDs: [],
                issuedAt: issuedAt,
                expiresAt: expiresAt
            )
        ]
        #else
        return [:]
        #endif
    }
}
