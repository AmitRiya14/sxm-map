import SwiftUI

struct AppRootView: View {
    @StateObject private var session: AppSession
    @StateObject private var networkStore: TransitNetworkStore
    @StateObject private var serviceAlertStore = ServiceAlertStore()

    init() {
        let session = AppSession()
        _session = StateObject(wrappedValue: session)
        let remote = RESTTransitNetworkService(baseURL: AppConfiguration.current.apiBaseURL, client: session.makeAuthenticatedAPIClient())
        _networkStore = StateObject(wrappedValue: TransitNetworkStore(repository: TransitNetworkRepository(remote: remote)))
    }

    var body: some View {
        Group {
            switch session.authenticationState {
            case .unknown, .restoring:
                ProgressView("Restoring session...")
            case .signedOut(let message):
                SignInView(message: message)
            case .signingIn:
                SignInView(message: nil)
            case .authenticated:
                authenticatedRoot
            case .failed(let message):
                ContentUnavailableView(
                    "Session Error",
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            }
        }
        .environmentObject(session)
        .environmentObject(networkStore)
        .environmentObject(serviceAlertStore)
        .task {
            await session.restoreSession()
        }
    }

    @ViewBuilder
    private var authenticatedRoot: some View {
        if let user = session.authenticatedUser,
           let role = session.currentRole,
           AuthorizationPolicy.canAccess(role: role, user: user) {
            Group {
                switch role {
                case .passenger:
                    ContentView(
                        serviceAlertStore: serviceAlertStore,
                        walkingDirectionsProvider: WalkingDirectionsFactory.provider(
                            appConfiguration: .current,
                            authenticatedClient: session.makeAuthenticatedAPIClient()
                        )
                    )
                case .driver:
                    DriverRootView()
                case .admin:
                    AdminRootView(serviceAlertStore: serviceAlertStore)
                }
            }
        } else {
            ContentUnavailableView(
                "Unauthorized",
                systemImage: "lock",
                description: Text(AuthenticationError.unauthorizedRoleAccess.userMessage)
            )
        }
    }
}
