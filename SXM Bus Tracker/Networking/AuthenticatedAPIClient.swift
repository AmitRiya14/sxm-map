import Foundation

protocol AuthenticationFailureHandling: AnyObject {
    func handleAuthenticationFailure() async
}

actor AuthenticatedAPIClient {
    private let apiClient: APIClient
    private let authenticationProvider: any AuthenticationProviding
    private weak var failureHandler: AuthenticationFailureHandling?
    private var refreshTask: Task<AuthenticationSession, Error>?
    
    init(
        apiClient: APIClient = APIClient(),
        authenticationProvider: any AuthenticationProviding,
        failureHandler: AuthenticationFailureHandling? = nil
    ) {
        self.apiClient = apiClient
        self.authenticationProvider = authenticationProvider
        self.failureHandler = failureHandler
    }
    
    func send<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        try await send(request, hasRetriedAfterRefresh: false)
    }
    
    private func send<Response: Decodable>(_ request: URLRequest, hasRetriedAfterRefresh: Bool) async throws -> Response {
        guard let session = await authenticationProvider.currentSession(),
              let accessToken = session.accessToken,
              !accessToken.isEmpty else {
            await handleUnrecoverableAuthenticationFailure()
            throw AuthenticationError.expiredSession
        }
        
        var authenticatedRequest = request
        authenticatedRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        do {
            return try await apiClient.send(authenticatedRequest)
        } catch APIError.httpStatusCode(401) where !hasRetriedAfterRefresh {
            _ = try await refreshOnce()
            return try await send(request, hasRetriedAfterRefresh: true)
        } catch APIError.httpStatusCode(401) {
            await handleUnrecoverableAuthenticationFailure()
            throw AuthenticationError.expiredSession
        }
    }
    
    private func refreshOnce() async throws -> AuthenticationSession {
        if let refreshTask {
            return try await refreshTask.value
        }
        
        let task = Task<AuthenticationSession, Error> {
            try await authenticationProvider.refreshSession()
        }
        refreshTask = task
        defer {
            refreshTask = nil
        }
        
        do {
            return try await task.value
        } catch {
            await handleUnrecoverableAuthenticationFailure()
            throw error
        }
    }
    
    private func handleUnrecoverableAuthenticationFailure() async {
        await failureHandler?.handleAuthenticationFailure()
    }
}
