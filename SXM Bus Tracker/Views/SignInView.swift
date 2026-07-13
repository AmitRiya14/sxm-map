import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var session: AppSession
    let message: String?
    @State private var email = ""
    @State private var password = ""
    @State private var signInTask: Task<Void, Never>?
    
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
