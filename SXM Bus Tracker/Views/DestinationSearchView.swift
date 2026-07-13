import SwiftUI

struct DestinationSearchView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            List {
                if viewModel.destinationSearchText.isEmpty {
                    Section("Available Destinations") {
                        destinationRows
                    }
                } else if viewModel.filteredDestinations.isEmpty {
                    ContentUnavailableView(
                        "No Destinations",
                        systemImage: "magnifyingglass",
                        description: Text("Try a neighborhood or landmark from the demo corridor.")
                    )
                } else {
                    Section("Destinations") {
                        destinationRows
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
    
    private var destinationRows: some View {
        ForEach(viewModel.filteredDestinations) { destination in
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
                .padding(.vertical, 4)
            }
            .disabled(!destination.isAvailable)
            .accessibilityLabel(accessibilityLabel(for: destination))
        }
    }
    
    private func accessibilityLabel(for destination: Destination) -> String {
        if destination.isAvailable {
            return "Destination \(destination.name)"
        }
        
        return "Destination \(destination.name), unavailable"
    }
}
