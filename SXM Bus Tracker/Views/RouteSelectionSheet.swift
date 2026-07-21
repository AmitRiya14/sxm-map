import SwiftUI

struct RouteSelectionSheet: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    
    private var activeRoutes: [BusRoute] {
        viewModel.availableRoutes.filter(\.isActive)
    }
    
    private var groupedRoutes: [(groupID: String, routes: [BusRoute])] {
        Dictionary(grouping: activeRoutes, by: \.routeGroupID)
            .map { (groupID: $0.key, routes: $0.value.sorted { $0.directionDisplayName < $1.directionDisplayName }) }
            .sorted { $0.groupID < $1.groupID }
    }
    
    var body: some View {
        NavigationView {
            List {
                if viewModel.selectedRoute != nil {
                    Button("Clear Selection") {
                        viewModel.clearManualRouteSelection()
                        dismiss()
                    }
                }
                
                if !viewModel.favoriteRoutes.isEmpty {
                    Section("Favorite Routes") {
                        ForEach(viewModel.favoriteRoutes) { route in
                            routeButton(route)
                        }
                    }
                }
                ForEach(groupedRoutes, id: \.groupID) { group in
                    Section(group.routes.first?.displayName ?? group.groupID) {
                        ForEach(group.routes) { route in
                            routeButton(route)
                        }
                    }
                }
            }
            .navigationTitle("Routes")
        }
    }
    
    private func routeButton(_ route: BusRoute) -> some View {
        HStack(spacing: 12) {
            Button {
                viewModel.selectManualRoute(route)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(hex: route.colorHex) ?? .red)
                        .frame(width: 14, height: 14)
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(route.displayName.isEmpty ? route.name : route.displayName)
                            .foregroundColor(.primary)
                        Text(route.directionDisplayName)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        if route.isProvisional {
                            Text("Provisional community-mapped route")
                                .font(.caption)
                                .foregroundStyle(.purple)
                        }
                    }
                    
                    Spacer()
                }
            }
            
            Button {
                viewModel.toggleFavoriteRoute(route)
            } label: {
                Image(systemName: viewModel.isFavoriteRoute(route) ? "star.fill" : "star")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(viewModel.isFavoriteRoute(route) ? "Remove favorite route" : "Save favorite route")
        }
    }
}

private extension Color {
    init?(hex: String) {
        var cleanedHex = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanedHex.hasPrefix("#") {
            cleanedHex.removeFirst()
        }
        
        guard cleanedHex.count == 6,
              let value = Int(cleanedHex, radix: 16) else {
            return nil
        }
        
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}
