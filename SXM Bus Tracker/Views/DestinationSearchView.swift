import SwiftUI

struct DestinationSearchView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            List {
                if viewModel.destinationSearchText.isEmpty {
                    if !viewModel.favoriteDestinations.isEmpty {
                        Section("Favorite Destinations") {
                            destinationRows(for: viewModel.favoriteDestinations)
                        }
                    }
                    
                    if !viewModel.recentDestinations.isEmpty {
                        Section {
                            destinationRows(for: viewModel.recentDestinations)
                            Button("Clear Recents") {
                                viewModel.clearRecentDestinations()
                            }
                            .font(.caption.weight(.semibold))
                        } header: {
                            Text("Recent Destinations")
                        }
                    }
                    
                    Section("Available Destinations") {
                        destinationRows(for: viewModel.filteredDestinations)
                    }
                } else if viewModel.filteredDestinations.isEmpty {
                    ContentUnavailableView(
                        "No Destinations",
                        systemImage: "magnifyingglass",
                        description: Text("Try a neighborhood or landmark from the demo corridor.")
                    )
                } else {
                    Section("Destinations") {
                        destinationRows(for: viewModel.filteredDestinations)
                    }
                }
            }
            .navigationTitle("Where to?")
            .searchable(text: $viewModel.destinationSearchText, prompt: "Search destination")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .primaryAction) {
                    if !viewModel.destinationSearchText.isEmpty {
                        Button("Clear") {
                            viewModel.destinationSearchText = ""
                        }
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    
    private func destinationRows(for destinations: [Destination]) -> some View {
        ForEach(destinations) { destination in
            HStack {
                Button {
                    viewModel.selectDestination(destination)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(destination.name)
                                .foregroundColor(.primary)
                            Spacer()
                            if !destination.isAvailable {
                                Text("Unavailable")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.secondary)
                            }
                        }
                        
                        Text(destination.description ?? destination.unavailableReason ?? "Demo destination")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!destination.isAvailable)
                .accessibilityLabel(accessibilityLabel(for: destination))
                
                Button {
                    viewModel.toggleFavoriteDestination(destination)
                } label: {
                    Image(systemName: viewModel.isFavoriteDestination(destination) ? "star.fill" : "star")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(viewModel.isFavoriteDestination(destination) ? "Remove favorite destination" : "Save favorite destination")
            }
            .padding(.vertical, 4)
        }
    }
    
    private func accessibilityLabel(for destination: Destination) -> String {
        if destination.isAvailable {
            return "Destination \(destination.name)"
        }
        
        return "Destination \(destination.name), unavailable"
    }
}
