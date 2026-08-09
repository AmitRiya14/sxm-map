import Foundation

enum AccountStatus: String, Codable, Equatable {
    case pending
    case active
    case disabled
}

struct AuthenticatedUser: Identifiable, Codable, Equatable {
    let id: String
    let displayName: String
    let email: String?
    let role: AppUserRole
    let permissions: [String]
    let accountStatus: AccountStatus
    let assignedDriverID: String?
    let assignedVehicleIDs: [String]
    let issuedAt: Date?
    let expiresAt: Date?
}

struct AuthenticationClaims: Equatable {
    let userID: String?
    let displayName: String?
    let email: String?
    let roleValue: String?
    let permissions: [String]
    let accountStatus: AccountStatus
    let assignedDriverID: String?
    let assignedVehicleIDs: [String]
    let issuedAt: Date?
    let expiresAt: Date?
}

struct AuthenticationResult: Equatable {
    let user: AuthenticatedUser
    let accessToken: String?
    let refreshToken: String?
    let tokenExpiration: Date?
    let issuedAt: Date?
    
    init(
        user: AuthenticatedUser,
        accessToken: String?,
        refreshToken: String?,
        tokenExpiration: Date?,
        issuedAt: Date? = nil
    ) {
        self.user = user
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenExpiration = tokenExpiration
        self.issuedAt = issuedAt
    }
}

struct AuthenticationSession: Codable, Equatable {
    let user: AuthenticatedUser
    let accessToken: String?
    let refreshToken: String?
    let tokenExpiration: Date?
    let issuedAt: Date?
    
    init(result: AuthenticationResult) {
        user = result.user
        accessToken = result.accessToken
        refreshToken = result.refreshToken
        tokenExpiration = result.tokenExpiration
        issuedAt = result.issuedAt
    }
    
    init(
        user: AuthenticatedUser,
        accessToken: String?,
        refreshToken: String?,
        tokenExpiration: Date?,
        issuedAt: Date? = nil
    ) {
        self.user = user
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenExpiration = tokenExpiration
        self.issuedAt = issuedAt
    }
    
    var isExpired: Bool {
        guard let tokenExpiration else {
            return false
        }
        
        return tokenExpiration <= Date()
    }
    
    var expiresSoon: Bool {
        guard let tokenExpiration else {
            return false
        }
        
        return tokenExpiration <= Date().addingTimeInterval(60)
    }
    
    var requiresRefresh: Bool {
        isExpired || expiresSoon
    }
}

struct SignInCredentials: Equatable {
    let email: String
    let password: String
    
    init(email: String, password: String = "") {
        self.email = email
        self.password = password
    }
}
