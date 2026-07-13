import Combine
import Foundation

enum AuthenticationState: Equatable {
    case unknown
    case restoring
    case signedOut(message: String?)
    case signingIn
    case authenticated
    case failed(message: String)
}

@MainActor
final class AppSession: ObservableObject, AuthenticationFailureHandling {
    @Published private(set) var authenticationState: AuthenticationState = .unknown
    @Published private(set) var authenticatedUser: AuthenticatedUser?
    @Published private(set) var activeSession: AuthenticationSession?
    @Published private(set) var authenticationError: AuthenticationError?
    
    private let authenticationProvider: any AuthenticationProviding
    private let configuration: AppConfiguration
    
    var currentRole: AppUserRole? {
        authenticatedUser?.role
    }
    
    var currentDemoUser: DemoUser? {
        guard let authenticatedUser else {
            return nil
        }
        
        return DemoUser(
            id: authenticatedUser.id,
            displayName: authenticatedUser.displayName,
            role: authenticatedUser.role
        )
    }
    
    var isSignedIn: Bool {
        authenticatedUser != nil && authenticationState == .authenticated
    }
    
    var isRestoringSession: Bool {
        authenticationState == .restoring || authenticationState == .unknown
    }
    
    var isDemoAccountSwitchingEnabled: Bool {
        #if DEBUG
        return configuration.isDemoRoleSelectionEnabled
        #else
        return false
        #endif
    }
    
    init(
        authenticationProvider: (any AuthenticationProviding)? = nil,
        configuration: AppConfiguration? = nil
    ) {
        let resolvedConfiguration = configuration ?? AppConfiguration.current
        self.configuration = resolvedConfiguration
        self.authenticationProvider = authenticationProvider ?? AuthenticationServiceFactory.makeAuthenticationProvider(configuration: resolvedConfiguration)
    }
    
    func restoreSession() async {
        guard authenticationState == .unknown else {
            return
        }
        
        authenticationState = .restoring
        
        do {
            if let restoredSession = try await authenticationProvider.restoreSession() {
                handleRoleChangeFromTrustedSession(restoredSession)
            } else {
                clearAuthenticatedState()
                authenticationState = .signedOut(message: nil)
            }
        } catch let error as AuthenticationError {
            clearAuthenticatedState()
            authenticationError = error
            authenticationState = .signedOut(message: error.userMessage)
        } catch {
            clearAuthenticatedState()
            authenticationError = .sessionRestorationFailed
            authenticationState = .failed(message: AuthenticationError.sessionRestorationFailed.userMessage)
        }
    }
    
    func signIn(credentials: SignInCredentials) async {
        authenticationState = .signingIn
        authenticationError = nil
        
        do {
            let session = try await authenticationProvider.signIn(credentials: credentials)
            handleRoleChangeFromTrustedSession(session)
        } catch let error as AuthenticationError {
            clearAuthenticatedState()
            authenticationError = error
            authenticationState = .signedOut(message: error.userMessage)
            AppLogger.debug("Authentication failed: \(error.debugMessage)", category: .app)
        } catch {
            clearAuthenticatedState()
            authenticationError = .invalidCredentials
            authenticationState = .signedOut(message: AuthenticationError.invalidCredentials.userMessage)
        }
    }
    
    func signOut() async {
        do {
            try await authenticationProvider.signOut()
        } catch {
            authenticationError = .signOutFailed
            AppLogger.debug("Sign-out cleanup failed: \(AuthenticationError.signOutFailed.userMessage)", category: .app)
        }
        
        clearAuthenticatedState()
        authenticationState = .signedOut(message: nil)
    }
    
    func handleExpiredSession() async {
        do {
            try await authenticationProvider.signOut()
        } catch {
            AppLogger.debug("Expired-session cleanup failed: \(error.localizedDescription)", category: .app)
        }
        
        clearAuthenticatedState()
        authenticationError = .expiredSession
        authenticationState = .signedOut(message: AuthenticationError.expiredSession.userMessage)
    }
    
    func handleRoleChangeFromTrustedSession(_ session: AuthenticationSession) {
        guard session.user.accountStatus == .active else {
            clearAuthenticatedState()
            authenticationError = .disabledAccount
            authenticationState = .signedOut(message: AuthenticationError.disabledAccount.userMessage)
            return
        }
        
        guard AuthorizationPolicy.canAccess(role: session.user.role, user: session.user) else {
            clearAuthenticatedState()
            authenticationError = .unauthorizedRoleAccess
            authenticationState = .failed(message: AuthenticationError.unauthorizedRoleAccess.userMessage)
            return
        }
        
        activeSession = session
        authenticatedUser = session.user
        authenticationError = nil
        authenticationState = .authenticated
    }
    
    func handleAuthenticationFailure() async {
        await handleExpiredSession()
    }

    func makeAuthenticatedAPIClient() -> AuthenticatedAPIClient {
        AuthenticatedAPIClient(authenticationProvider: authenticationProvider, failureHandler: self)
    }
    
    #if DEBUG
    func signInDemo(as role: AppUserRole) async {
        guard isDemoAccountSwitchingEnabled,
              let email = LocalDemoAuthenticationService.demoAccountEmailsByRole[role] else {
            return
        }
        
        await signIn(credentials: SignInCredentials(email: email))
    }
    #endif
    
    private func clearAuthenticatedState() {
        activeSession = nil
        authenticatedUser = nil
    }
}
