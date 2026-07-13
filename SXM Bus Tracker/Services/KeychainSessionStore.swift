import Foundation
import Security

enum SessionStoreError: Error, Equatable {
    case encodingFailed
    case decodingFailed
    case keychainFailure(OSStatus)
}

struct KeychainSessionStore: SessionStoring {
    private let service: String
    private let account: String
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    
    init(
        service: String = "com.sxmlivebus.SXM-Bus-Tracker.authentication-session",
        account: String = "current-authentication-session"
    ) {
        self.service = service
        self.account = account
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }
    
    func loadSession() throws -> AuthenticationSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        
        if status == errSecItemNotFound {
            return nil
        }
        
        guard status == errSecSuccess else {
            throw SessionStoreError.keychainFailure(status)
        }
        
        guard let data = item as? Data else {
            throw SessionStoreError.decodingFailed
        }
        
        do {
            return try decoder.decode(AuthenticationSession.self, from: data)
        } catch {
            throw SessionStoreError.decodingFailed
        }
    }
    
    func saveSession(_ session: AuthenticationSession) throws {
        let data: Data
        do {
            data = try encoder.encode(session)
        } catch {
            throw SessionStoreError.encodingFailed
        }
        
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try updateSession(session)
            return
        }
        
        guard status == errSecSuccess else {
            throw SessionStoreError.keychainFailure(status)
        }
    }
    
    func updateSession(_ session: AuthenticationSession) throws {
        let data: Data
        do {
            data = try encoder.encode(session)
        } catch {
            throw SessionStoreError.encodingFailed
        }
        
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        
        if status == errSecItemNotFound {
            try saveSession(session)
            return
        }
        
        guard status == errSecSuccess else {
            throw SessionStoreError.keychainFailure(status)
        }
    }
    
    func deleteSession() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SessionStoreError.keychainFailure(status)
        }
    }
    
    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
