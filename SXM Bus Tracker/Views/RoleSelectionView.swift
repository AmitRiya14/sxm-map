import SwiftUI

struct RoleSelectionView: View {
    @EnvironmentObject private var session: AppSession
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("SXMLiveBus")
                            .font(.largeTitle.weight(.bold))
                        Text("Development role access")
                            .font(.headline)
                        Text("Production access will require authenticated accounts and server-assigned roles.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    #if DEBUG
                    ForEach(AppUserRole.allCases) { role in
                        Button {
                            Task {
                                await session.signInDemo(as: role)
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: role.systemImageName)
                                    .font(.title3)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Continue as \(role.displayName)")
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
                        .accessibilityLabel("Continue as \(role.displayName)")
                    }
                    #else
                    ContentUnavailableView(
                        "Sign-In Required",
                        systemImage: "lock",
                        description: Text("Production authentication is not connected yet.")
                    )
                    #endif
                }
                .padding()
            }
            .navigationTitle("Choose Role")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}
