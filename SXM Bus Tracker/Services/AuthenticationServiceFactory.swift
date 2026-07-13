import Foundation

enum AuthenticationServiceFactory {
    static func makeAuthenticationProvider(configuration: AppConfiguration = .current) -> any AuthenticationProviding {
        switch configuration.authenticationMode {
        case .localDemo:
            #if DEBUG
            return LocalDemoAuthenticationService()
            #else
            return RESTAuthenticationService(baseURL: configuration.apiBaseURL)
            #endif
        case .developmentREST, .productionREST:
            return RESTAuthenticationService(baseURL: configuration.apiBaseURL)
        }
    }
}
