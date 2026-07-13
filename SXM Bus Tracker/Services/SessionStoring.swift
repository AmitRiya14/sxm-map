import Foundation

protocol SessionStoring {
    func loadSession() throws -> AuthenticationSession?
    func saveSession(_ session: AuthenticationSession) throws
    func updateSession(_ session: AuthenticationSession) throws
    func deleteSession() throws
}

extension SessionStoring {
    func updateSession(_ session: AuthenticationSession) throws {
        try saveSession(session)
    }
    
    func clearSession() throws {
        try deleteSession()
    }
}

#if DEBUG
struct UserDefaultsSessionStore: SessionStoring {
    private let defaults: UserDefaults
    private let key: String
    
    init(defaults: UserDefaults = .standard, key: String = "SXMLiveBus.demoAuthenticationSession") {
        self.defaults = defaults
        self.key = key
    }
    
    func loadSession() throws -> AuthenticationSession? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        
        return try JSONDecoder().decode(AuthenticationSession.self, from: data)
    }
    
    func saveSession(_ session: AuthenticationSession) throws {
        // Demo metadata only. Real access and refresh tokens must be stored in Keychain.
        let data = try JSONEncoder().encode(session)
        defaults.set(data, forKey: key)
    }
    
    func deleteSession() throws {
        defaults.removeObject(forKey: key)
    }
}
#endif

final class InMemorySessionStore: SessionStoring {
    private var session: AuthenticationSession?
    
    init(session: AuthenticationSession? = nil) {
        self.session = session
    }
    
    func loadSession() throws -> AuthenticationSession? {
        session
    }
    
    func saveSession(_ session: AuthenticationSession) throws {
        self.session = session
    }
    
    func updateSession(_ session: AuthenticationSession) throws {
        self.session = session
    }
    
    func deleteSession() throws {
        session = nil
    }
}
