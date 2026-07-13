import Foundation

protocol AuthenticationProviding {
    func restoreSession() async throws -> AuthenticationSession?
    func signIn(credentials: SignInCredentials) async throws -> AuthenticationSession
    func signOut() async throws
    func refreshSession() async throws -> AuthenticationSession
    func currentSession() async -> AuthenticationSession?
}
