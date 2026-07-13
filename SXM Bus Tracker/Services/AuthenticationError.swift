import Foundation

enum AuthenticationError: Error, Equatable {
    case invalidCredentials
    case unknownRole(String)
    case disabledAccount
    case expiredSession
    case malformedClaims(String)
    case sessionRestorationFailed
    case unauthorizedRoleAccess
    case signOutFailed
    
    var userMessage: String {
        switch self {
        case .invalidCredentials:
            return "We could not sign you in. Check your email, password, and local backend connection."
        case .unknownRole:
            return "This account has an unsupported role."
        case .disabledAccount:
            return "This account is disabled."
        case .expiredSession:
            return "Your session expired. Please sign in again."
        case .malformedClaims:
            return "The account information is incomplete."
        case .sessionRestorationFailed:
            return "We could not restore your session."
        case .unauthorizedRoleAccess:
            return "This account is not authorized for that experience."
        case .signOutFailed:
            return "We could not sign you out."
        }
    }
    
    var debugMessage: String {
        switch self {
        case .unknownRole(let role):
            return "Unknown role claim: \(role)"
        case .malformedClaims(let reason):
            return "Malformed claims: \(reason)"
        default:
            return userMessage
        }
    }
}
