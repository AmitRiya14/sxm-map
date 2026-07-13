import Foundation

struct AuthorizationPolicy {
    static func canAccess(role: AppUserRole, user: AuthenticatedUser) -> Bool {
        user.role == role && user.accountStatus == .active
    }
}
