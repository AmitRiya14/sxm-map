import Foundation

struct LoginRequestDTO: Encodable, Equatable {
    let email: String
    let password: String
    let deviceName: String?
    enum CodingKeys: String, CodingKey { case email, password; case deviceName = "device_name" }
}

struct LogoutRequestDTO: Encodable { let refreshToken: String?; enum CodingKeys: String, CodingKey { case refreshToken = "refresh_token" } }

struct LoginResponseDTO: Decodable, Equatable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: TimeInterval?
    let user: AuthenticatedUserDTO?
    
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

struct RefreshTokenRequestDTO: Encodable, Equatable {
    let refreshToken: String
    
    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

struct RefreshTokenResponseDTO: Decodable, Equatable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: TimeInterval?
    let user: AuthenticatedUserDTO?
    
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

struct AuthenticatedUserDTO: Decodable, Equatable {
    let id: String?
    let displayName: String?
    let email: String?
    let claims: UserClaimsDTO?
    
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case email
        case claims
    }
}

struct UserClaimsDTO: Decodable, Equatable {
    let role: String?
    let permissions: [String]?
    let accountStatus: AccountStatus?
    let assignedDriverID: String?
    let assignedVehicleIDs: [String]?
    let issuedAt: Date?
    let expiresAt: Date?
    
    enum CodingKeys: String, CodingKey {
        case role
        case permissions
        case accountStatus = "account_status"
        case assignedDriverID = "assigned_driver_id"
        case assignedVehicleIDs = "assigned_vehicle_ids"
        case issuedAt = "issued_at"
        case expiresAt = "expires_at"
    }
}

struct AuthenticationDTOMapper {
    private let claimsMapper: AuthenticationClaimsMapper
    private let now: () -> Date
    
    init(claimsMapper: AuthenticationClaimsMapper = AuthenticationClaimsMapper(), now: @escaping () -> Date = Date.init) {
        self.claimsMapper = claimsMapper
        self.now = now
    }
    
    func authenticationResult(from response: LoginResponseDTO) throws -> AuthenticationResult {
        try authenticationResult(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresIn: response.expiresIn,
            userDTO: response.user,
            existingRefreshToken: nil,
            requiresRefreshToken: true
        )
    }
    
    func authenticationResult(from response: RefreshTokenResponseDTO, existingSession: AuthenticationSession) throws -> AuthenticationResult {
        try authenticationResult(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresIn: response.expiresIn,
            userDTO: response.user,
            existingRefreshToken: existingSession.refreshToken,
            requiresRefreshToken: true
        )
    }
    
    private func authenticationResult(
        accessToken: String?,
        refreshToken: String?,
        expiresIn: TimeInterval?,
        userDTO: AuthenticatedUserDTO?,
        existingRefreshToken: String?,
        requiresRefreshToken: Bool
    ) throws -> AuthenticationResult {
        let trimmedAccessToken = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmedAccessToken, !trimmedAccessToken.isEmpty else {
            throw AuthenticationError.malformedClaims("Missing access token.")
        }
        
        let resolvedRefreshToken = refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? existingRefreshToken
        if requiresRefreshToken, resolvedRefreshToken?.isEmpty != false {
            throw AuthenticationError.malformedClaims("Missing refresh token.")
        }
        
        guard let expiresIn, expiresIn.isFinite, expiresIn > 0 else {
            throw AuthenticationError.malformedClaims("Invalid token expiration.")
        }
        
        guard let userDTO else {
            throw AuthenticationError.malformedClaims("Missing user.")
        }
        
        let issuedAt = now()
        let tokenExpiration = issuedAt.addingTimeInterval(expiresIn)
        let user = try claimsMapper.user(from: userDTO.authenticationClaims(issuedAt: issuedAt, expiresAt: tokenExpiration))
        
        return AuthenticationResult(
            user: user,
            accessToken: trimmedAccessToken,
            refreshToken: resolvedRefreshToken,
            tokenExpiration: tokenExpiration,
            issuedAt: issuedAt
        )
    }
}

private extension AuthenticatedUserDTO {
    func authenticationClaims(issuedAt: Date, expiresAt: Date) -> AuthenticationClaims {
        AuthenticationClaims(
            userID: id,
            displayName: displayName,
            email: email,
            roleValue: claims?.role,
            permissions: claims?.permissions ?? [],
            accountStatus: claims?.accountStatus ?? .active,
            assignedDriverID: claims?.assignedDriverID,
            assignedVehicleIDs: claims?.assignedVehicleIDs ?? [],
            issuedAt: claims?.issuedAt ?? issuedAt,
            expiresAt: claims?.expiresAt ?? expiresAt
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
