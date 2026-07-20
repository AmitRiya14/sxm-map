import SwiftUI
import UserNotifications

struct AccountSettingsView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    let roleChangeNote: String?
    let requiresLeaveConfirmation: Bool
    let onPrepareToLeaveRole: () async -> Void
    @State private var pendingAction: PendingAccountAction?
    @State private var isShowingPasswordChange = false
    @State private var isShowingSessions = false
    @State private var isShowingDeleteAccount = false
    @AppStorage("SXMLiveBus.SpokenWalkingDirections") private var spokenWalkingDirections = true
    @AppStorage("SXMLiveBus.Notifications.serviceAlerts") private var serviceAlertNotifications = true
    @AppStorage("SXMLiveBus.Notifications.reportUpdates") private var reportUpdateNotifications = true
    @AppStorage("SXMLiveBus.Notifications.security") private var securityNotifications = true
    @AppStorage("SXMLiveBus.Notifications.driverApproval") private var driverApprovalNotifications = true
    @State private var notificationStatusMessage: String?
    
    init(
        roleChangeNote: String? = nil,
        requiresLeaveConfirmation: Bool = false,
        onPrepareToLeaveRole: @escaping () async -> Void = {}
    ) {
        self.roleChangeNote = roleChangeNote
        self.requiresLeaveConfirmation = requiresLeaveConfirmation
        self.onPrepareToLeaveRole = onPrepareToLeaveRole
    }
    
    var body: some View {
        NavigationView {
            List {
                Section("Account") {
                    detailRow("User", value: session.authenticatedUser?.displayName ?? "Not signed in")
                    detailRow("Role", value: session.currentRole?.displayName ?? "None")
                    detailRow("Version", value: appVersion)
                }

                Section("Security") {
                    Toggle(isOn: $spokenWalkingDirections) {
                        Label("Spoken Walking Directions", systemImage: "speaker.wave.2")
                    }
                    Button { isShowingPasswordChange = true } label: {
                        Label("Change Password", systemImage: "key")
                    }
                    Button { isShowingSessions = true } label: {
                        Label("Signed-in Devices", systemImage: "laptopcomputer.and.iphone")
                    }
                }

                Section {
                    Toggle("Service alerts", isOn: $serviceAlertNotifications)
                    Toggle("Report updates", isOn: $reportUpdateNotifications)
                    Toggle("Password and security", isOn: $securityNotifications)
                    Toggle("Driver approval", isOn: $driverApprovalNotifications)
                    Button { Task { notificationStatusMessage = await AppNotificationManager.shared.requestPermissionMessage() } } label: {
                        Label("Enable Notifications", systemImage: "bell.badge")
                    }
                    if let notificationStatusMessage { Text(notificationStatusMessage).font(.caption).foregroundStyle(.secondary) }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("These controls are ready for a remote push provider. Until one is connected, events received while using the app are delivered as local notifications.")
                }
                
                if let roleChangeNote {
                    Section("Role Change") {
                        Text(roleChangeNote)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                
                #if DEBUG
                if session.isDemoAccountSwitchingEnabled {
                    Section("Development Access") {
                        ForEach(AppUserRole.allCases) { role in
                            Button {
                                runOrConfirm(.switchDemoRole(role))
                            } label: {
                                Label("Switch to \(role.displayName)", systemImage: role.systemImageName)
                            }
                            .disabled(session.currentRole == role)
                        }
                    }
                }
                #endif
                
                Section {
                    Button(role: .destructive) {
                        runOrConfirm(.signOut)
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }


                Section {
                    Button(role: .destructive) { isShowingDeleteAccount = true } label: {
                        Label("Delete Account", systemImage: "trash")
                    }
                } footer: {
                    Text("Account deletion disables sign-in immediately. This cannot be undone in the app.")
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog(
                "End active trip?",
                isPresented: pendingActionBinding,
                titleVisibility: .visible
            ) {
                Button("End Trip and Continue", role: .destructive) {
                    if let pendingAction {
                        perform(pendingAction)
                    }
                    pendingAction = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingAction = nil
                }
            } message: {
                Text("Changing accounts or signing out will stop Driver tracking for the active trip.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isShowingPasswordChange) {
                PasswordChangeView(client: session.makeAuthenticatedAPIClient()) {
                    await session.signOut()
                    dismiss()
                }
            }
            .sheet(isPresented: $isShowingSessions) {
                AccountSessionsView(client: session.makeAuthenticatedAPIClient())
            }
            .sheet(isPresented: $isShowingDeleteAccount) {
                DeleteAccountView(client: session.makeAuthenticatedAPIClient()) {
                    await session.signOut()
                    dismiss()
                }
            }
        }
    }
    
    private var pendingActionBinding: Binding<Bool> {
        Binding(
            get: { pendingAction != nil },
            set: { isPresented in
                if !isPresented {
                    pendingAction = nil
                }
            }
        )
    }
    
    private func runOrConfirm(_ action: PendingAccountAction) {
        if requiresLeaveConfirmation {
            pendingAction = action
        } else {
            perform(action)
        }
    }
    
    private func perform(_ action: PendingAccountAction) {
        Task {
            await onPrepareToLeaveRole()
            switch action {
            case .signOut:
                await session.signOut()
            case .switchDemoRole(let role):
                #if DEBUG
                await session.signInDemo(as: role)
                #endif
            }
            dismiss()
        }
    }
    
    private func detailRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
    
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        
        switch (version, build) {
        case let (version?, build?):
            return "\(version) (\(build))"
        case let (version?, nil):
            return version
        default:
            return "Demo"
        }
    }
}

private struct PasswordChangeView: View {
    let client: AuthenticatedAPIClient
    let onChanged: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmation = ""
    @State private var message: String?
    @State private var isSaving = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    SecureField("Current password", text: $currentPassword)
                        .textContentType(.password)
                    SecureField("New password", text: $newPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirm new password", text: $confirmation)
                        .textContentType(.newPassword)
                } header: {
                    Text("Password")
                } footer: {
                    Text("Use at least 12 characters with uppercase, lowercase, and a number. Changing it signs out all devices.")
                }
                if let message { Text(message).foregroundStyle(.secondary) }
                Button(isSaving ? "Updating…" : "Update Password") { Task { await save() } }
                    .disabled(isSaving || !isValid)
            }
            .navigationTitle("Change Password")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var isValid: Bool { newPassword.count >= 12 && newPassword == confirmation && newPassword.rangeOfCharacter(from: .uppercaseLetters) != nil && newPassword.rangeOfCharacter(from: .lowercaseLetters) != nil && newPassword.rangeOfCharacter(from: .decimalDigits) != nil }
    private func save() async {
        isSaving = true; defer { isSaving = false }
        do {
            var request = URLRequest(url: authURL("password/change")); request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(PasswordChangeBody(currentPassword: currentPassword, newPassword: newPassword))
            let _: EmptyResponse = try await client.send(request)
            AppNotificationManager.shared.post(.security, title: "Password changed", body: "Your password was updated and other sessions were signed out.")
            await onChanged()
        } catch { message = "Could not update the password. Check your current password and try again." }
    }
}

private struct AccountSessionsView: View {
    let client: AuthenticatedAPIClient
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [AccountSessionDTO] = []
    @State private var message: String?
    var body: some View {
        NavigationView {
            List {
                if sessions.isEmpty && message == nil { ProgressView("Loading devices…") }
                if let message { ContentUnavailableView("Devices unavailable", systemImage: "wifi.exclamationmark", description: Text(message)) }
                ForEach(sessions) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Label(item.deviceName, systemImage: "iphone")
                        Text("Signed in \(item.issuedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Sign out this device", role: .destructive) { Task { await revoke(item) } }
                            .font(.caption.weight(.semibold))
                    }.padding(.vertical, 4)
                }
            }
            .navigationTitle("Signed-in Devices")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
    }
    private func load() async {
        do { var request = URLRequest(url: authURL("sessions")); let response: AccountSessionsDTO = try await client.send(request); sessions = response.sessions }
        catch { message = "Pull to retry when you are connected." }
    }
    private func revoke(_ item: AccountSessionDTO) async {
        do { var request = URLRequest(url: authURL("sessions/\(item.id)")); request.httpMethod = "DELETE"; let _: EmptyResponse = try await client.send(request); sessions.removeAll { $0.id == item.id } }
        catch { message = "That device could not be signed out." }
    }
}

private struct DeleteAccountView: View {
    let client: AuthenticatedAPIClient
    let onDeleted: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var message: String?
    var body: some View {
        NavigationView {
            Form {
                Section("Confirm deletion") {
                    Text("Enter your password and type DELETE. Your account will be disabled immediately.")
                    SecureField("Password", text: $password)
                    TextField("Type DELETE", text: $confirmation).textInputAutocapitalization(.characters)
                }
                if let message { Text(message).foregroundStyle(.red) }
                Button("Delete My Account", role: .destructive) { Task { await remove() } }
                    .disabled(password.isEmpty || confirmation != "DELETE")
            }
            .navigationTitle("Delete Account")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
    private func remove() async {
        do { var request = URLRequest(url: authURL("account")); request.httpMethod = "DELETE"; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try JSONEncoder().encode(AccountDeleteBody(password: password)); let _: EmptyResponse = try await client.send(request); await onDeleted() }
        catch { message = "Account deletion failed. Check your password and try again." }
    }
}

private func authURL(_ path: String) -> URL { AppConfiguration.current.apiBaseURL.appendingPathComponent("api/v1/auth/\(path)") }
private struct PasswordChangeBody: Encodable { let currentPassword: String; let newPassword: String; enum CodingKeys: String, CodingKey { case currentPassword = "current_password"; case newPassword = "new_password" } }
private struct AccountDeleteBody: Encodable { let password: String }
private struct AccountSessionsDTO: Decodable { let sessions: [AccountSessionDTO] }
private struct AccountSessionDTO: Decodable, Identifiable { let id: String; let deviceName: String; let issuedAt: Date; let expiresAt: Date; enum CodingKeys: String, CodingKey { case id; case deviceName = "device_name"; case issuedAt = "issued_at"; case expiresAt = "expires_at" } }

enum AppNotificationKind: String { case serviceAlerts, reportUpdates, security, driverApproval }

final class AppNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotificationManager()
    private override init() { super.init(); UNUserNotificationCenter.current().delegate = self }
    func requestPermissionMessage() async -> String {
        do { return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) ? "Notifications enabled." : "Notifications are off. You can enable them in iOS Settings." }
        catch { return "Notification permission could not be requested." }
    }
    func post(_ kind: AppNotificationKind, title: String, body: String, identifier: String = UUID().uuidString) {
        guard UserDefaults.standard.object(forKey: "SXMLiveBus.Notifications.\(kind.rawValue)") as? Bool ?? true else { return }
        let content = UNMutableNotificationContent(); content.title = title; content.body = body; content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

private enum PendingAccountAction: Equatable {
    case signOut
    case switchDemoRole(AppUserRole)
}
