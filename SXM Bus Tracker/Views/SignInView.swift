import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var session: AppSession
    let message: String?
    @State private var email = ""
    @State private var password = ""
    @State private var signInTask: Task<Void, Never>?
    @State private var isShowingPasswordRecovery = false
    @State private var passwordResetToken = ""
    
    private var isSigningIn: Bool {
        session.authenticationState == .signingIn || signInTask != nil
    }
    
    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty && !isSigningIn
    }
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("SXMLiveBus")
                            .font(.largeTitle.weight(.bold))
                        Text("Sign in")
                            .font(.headline)
                        Text("Use your account email and password. Your role is assigned by the server.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    if let message {
                        Text(message)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Email", text: $email)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                        
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .submitLabel(.go)
                            .onSubmit(signIn)
                        
                        Button {
                            signIn()
                        } label: {
                            if isSigningIn {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                            } else {
                                Label("Sign In", systemImage: "lock.open")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSubmit)

                        Button("Forgot password?") {
                            isShowingPasswordRecovery = true
                        }
                        .disabled(isSigningIn)
                    }
                    .textFieldStyle(.roundedBorder)
                    
                    #if DEBUG
                    if session.isDemoAccountSwitchingEnabled {
                        DisclosureGroup("Demo Accounts") {
                            VStack(spacing: 10) {
                                ForEach(AppUserRole.allCases) { role in
                                    Button {
                                        signInDemo(as: role)
                                    } label: {
                                        HStack(alignment: .top, spacing: 12) {
                                            Image(systemName: role.systemImageName)
                                                .font(.title3)
                                                .frame(width: 28)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text("Sign in as \(role.displayName)")
                                                    .font(.headline)
                                                Text(role.demoDescription)
                                                    .font(.subheadline)
                                                    .foregroundColor(.secondary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            Spacer(minLength: 8)
                                        }
                                        .padding()
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isSigningIn)
                                }
                            }
                            .padding(.top, 8)
                        }
                    }
                    #endif
                }
                .padding()
            }
            .navigationTitle("Account")
        }
        .sheet(isPresented: $isShowingPasswordRecovery) {
            PasswordRecoveryView(initialEmail: email, initialToken: passwordResetToken)
        }
        .onOpenURL { url in
            guard url.host == "reset-password",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let token = components.queryItems?.first(where: { $0.name == "token" })?.value else { return }
            passwordResetToken = token
            isShowingPasswordRecovery = true
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
    
    private func signIn() {
        guard canSubmit else {
            return
        }
        
        let credentials = SignInCredentials(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        password = ""
        
        signInTask = Task {
            await session.signIn(credentials: credentials)
            signInTask = nil
        }
    }
    
    #if DEBUG
    private func signInDemo(as role: AppUserRole) {
        guard !isSigningIn else {
            return
        }
        
        password = ""
        signInTask = Task {
            await session.signInDemo(as: role)
            signInTask = nil
        }
    }
    #endif
}

private struct PasswordRecoveryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var email: String
    @State private var token: String
    @State private var newPassword = ""
    @State private var confirmation = ""
    @State private var message: String?
    @State private var isWorking = false

    init(initialEmail: String, initialToken: String) {
        _email = State(initialValue: initialEmail)
        _token = State(initialValue: initialToken)
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Request Reset") {
                    TextField("Account email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Send Reset Instructions") {
                        Task { await requestReset() }
                    }
                    .disabled(isWorking || !email.contains("@"))
                    Text("For privacy, the response is the same whether or not an eligible account exists.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("Set New Password") {
                    TextField("Reset token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("New password", text: $newPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirm password", text: $confirmation)
                        .textContentType(.newPassword)
                    Text("Use at least 12 characters with uppercase, lowercase, and a number.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button("Update Password") {
                        Task { await confirmReset() }
                    }
                    .disabled(isWorking || token.count < 32 || newPassword.count < 12 || newPassword != confirmation)
                }

                if let message {
                    Section("Status") { Text(message).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .navigationTitle("Password Recovery")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func requestReset() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let result = try await PasswordRecoveryService().request(email: email)
            if let developmentToken = result.developmentResetToken {
                token = developmentToken
                message = "Local development reset token loaded below. Choose and confirm a new password, then tap Update Password."
            } else {
                message = result.message
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func confirmReset() async {
        isWorking = true
        defer { isWorking = false }
        do {
            message = try await PasswordRecoveryService().confirm(token: token, newPassword: newPassword)
            newPassword = ""
            confirmation = ""
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct PasswordRecoveryService {
    private let client = APIClient()

    func request(email: String) async throws -> PasswordResetMessageDTO {
        let body = PasswordResetRequestDTO(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
        return try await client.post(body, to: endpoint("request"))
    }

    func confirm(token: String, newPassword: String) async throws -> String {
        let body = PasswordResetConfirmDTO(token: token.trimmingCharacters(in: .whitespacesAndNewlines), newPassword: newPassword)
        let response: PasswordResetMessageDTO = try await client.post(body, to: endpoint("confirm"))
        return response.message
    }

    private func endpoint(_ action: String) -> URL {
        AppConfiguration.current.apiBaseURL
            .appendingPathComponent("api")
            .appendingPathComponent("v1")
            .appendingPathComponent("auth")
            .appendingPathComponent("password-reset")
            .appendingPathComponent(action)
    }
}

private struct PasswordResetRequestDTO: Codable { let email: String }
private struct PasswordResetConfirmDTO: Codable {
    let token: String
    let newPassword: String
    enum CodingKeys: String, CodingKey { case token; case newPassword = "new_password" }
}
private struct PasswordResetMessageDTO: Codable {
    let message: String
    let developmentResetToken: String?

    enum CodingKeys: String, CodingKey {
        case message
        case developmentResetToken = "development_reset_token"
    }
}
