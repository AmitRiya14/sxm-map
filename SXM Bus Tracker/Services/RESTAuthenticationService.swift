import Foundation
import UIKit

final class RESTAuthenticationService: AuthenticationProviding {
    private let baseURL: URL
    private let apiClient: APIClient
    private let sessionStore: SessionStoring
    private let mapper: AuthenticationDTOMapper
    private var cachedSession: AuthenticationSession?
    
    init(
        baseURL: URL,
        apiClient: APIClient = APIClient(),
        sessionStore: SessionStoring = KeychainSessionStore(),
        mapper: AuthenticationDTOMapper = AuthenticationDTOMapper()
    ) {
        self.baseURL = baseURL
        self.apiClient = apiClient
        self.sessionStore = sessionStore
        self.mapper = mapper
    }
    
    func restoreSession() async throws -> AuthenticationSession? {
        guard let storedSession = try sessionStore.loadSession() else {
            cachedSession = nil
            return nil
        }
        
        guard storedSession.requiresRefresh else {
            cachedSession = storedSession
            return storedSession
        }
        
        do {
            cachedSession = storedSession
            let refreshedSession = try await refreshSession()
            return refreshedSession
        } catch {
            try? sessionStore.deleteSession()
            cachedSession = nil
            throw AuthenticationError.expiredSession
        }
    }
    
    func signIn(credentials: SignInCredentials) async throws -> AuthenticationSession {
        let request = LoginRequestDTO(email: credentials.email, password: credentials.password, deviceName: UIDevice.current.name)
        let response: LoginResponseDTO = try await apiClient.post(request, to: endpoint("login"))
        let result = try mapper.authenticationResult(from: response)
        let session = AuthenticationSession(result: result)
        try sessionStore.saveSession(session)
        cachedSession = session
        return session
    }
    
    func signOut() async throws {
        let session = cachedSession ?? (try? sessionStore.loadSession())
        defer {
            cachedSession = nil
            try? sessionStore.deleteSession()
        }
        
        guard let accessToken = session?.accessToken, !accessToken.isEmpty else {
            return
        }
        
        var request = URLRequest(url: endpoint("logout"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(LogoutRequestDTO(refreshToken: session?.refreshToken))
        let _: EmptyResponse? = try? await apiClient.send(request)
    }
    
    func refreshSession() async throws -> AuthenticationSession {
        let session = try cachedSession ?? sessionStore.loadSession()
        guard let session else {
            throw AuthenticationError.sessionRestorationFailed
        }
        
        guard let refreshToken = session.refreshToken, !refreshToken.isEmpty else {
            try? sessionStore.deleteSession()
            cachedSession = nil
            throw AuthenticationError.expiredSession
        }
        
        let request = RefreshTokenRequestDTO(refreshToken: refreshToken)
        let response: RefreshTokenResponseDTO = try await apiClient.post(request, to: endpoint("refresh"))
        let result = try mapper.authenticationResult(from: response, existingSession: session)
        let refreshedSession = AuthenticationSession(result: result)
        try sessionStore.updateSession(refreshedSession)
        cachedSession = refreshedSession
        return refreshedSession
    }
    
    func currentSession() async -> AuthenticationSession? {
        if let cachedSession {
            return cachedSession
        }
        
        cachedSession = try? sessionStore.loadSession()
        return cachedSession
    }
    
    func currentUser() async throws -> AuthenticatedUser {
        guard let accessToken = cachedSession?.accessToken, !accessToken.isEmpty else {
            throw AuthenticationError.expiredSession
        }
        
        var request = URLRequest(url: endpoint("me"))
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let response: AuthenticatedUserDTO = try await apiClient.send(request)
        let now = Date()
        return try AuthenticationClaimsMapper().user(from: AuthenticationClaims(
            userID: response.id,
            displayName: response.displayName,
            email: response.email,
            roleValue: response.claims?.role,
            permissions: response.claims?.permissions ?? [],
            accountStatus: response.claims?.accountStatus ?? .active,
            assignedDriverID: response.claims?.assignedDriverID,
            assignedVehicleIDs: response.claims?.assignedVehicleIDs ?? [],
            issuedAt: response.claims?.issuedAt ?? now,
            expiresAt: response.claims?.expiresAt
        ))
    }
    
    private func endpoint(_ name: String) -> URL {
        baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("auth")
            .appendingPathComponent(name)
    }
}
