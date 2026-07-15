import SwiftUI

struct AccountSettingsView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    let roleChangeNote: String?
    let requiresLeaveConfirmation: Bool
    let onPrepareToLeaveRole: () async -> Void
    @State private var pendingAction: PendingAccountAction?
    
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

private enum PendingAccountAction: Equatable {
    case signOut
    case switchDemoRole(AppUserRole)
}
