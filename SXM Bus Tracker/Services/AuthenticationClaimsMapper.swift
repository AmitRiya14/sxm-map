import Foundation

struct AuthenticationClaimsMapper {
    func user(from claims: AuthenticationClaims) throws -> AuthenticatedUser {
        guard let userID = claims.userID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !userID.isEmpty else {
            throw AuthenticationError.malformedClaims("Missing user identifier.")
        }
        
        guard claims.accountStatus == .active else {
            throw AuthenticationError.disabledAccount
        }
        
        guard let roleValue = claims.roleValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !roleValue.isEmpty else {
            throw AuthenticationError.malformedClaims("Missing role.")
        }
        
        guard let role = AppUserRole(rawValue: roleValue) else {
            throw AuthenticationError.unknownRole(roleValue)
        }
        
        if let expiresAt = claims.expiresAt, expiresAt <= Date() {
            throw AuthenticationError.expiredSession
        }
        
        let displayName = claims.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AuthenticatedUser(
            id: userID,
            displayName: displayName?.isEmpty == false ? displayName ?? userID : userID,
            email: claims.email,
            role: role,
            permissions: claims.permissions,
            accountStatus: claims.accountStatus,
            assignedDriverID: claims.assignedDriverID,
            assignedVehicleIDs: claims.assignedVehicleIDs,
            issuedAt: claims.issuedAt,
            expiresAt: claims.expiresAt
        )
    }
}
