import CoreLocation
import SwiftUI

struct NearestPickupCard: View {
    let pickupPoint: PickupPoint?
    let distanceMetres: CLLocationDistance?
    let approachingVehicle: LiveVehicle?
    let estimatedArrivalResult: VehicleETAResult?
    let hasPassengerLocation: Bool
    let onViewTapped: () -> Void
    
    @State private var isCollapsed = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nearest Pickup")
                        .font(.subheadline.weight(.semibold))
                    Text(summaryText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(isCollapsed ? 1 : 2)
                }
                
                Spacer(minLength: 8)
                
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.up" : "chevron.down")
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "Expand nearest pickup details" : "Collapse nearest pickup details")
            }
            
            if !isCollapsed {
                details
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.95))
        .cornerRadius(8)
        .shadow(radius: 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    
    @ViewBuilder
    private var details: some View {
        if !hasPassengerLocation {
            Text("Tap the location button to find a nearby pickup point.")
                .font(.footnote)
                .foregroundColor(.secondary)
        } else if let pickupPoint {
            VStack(alignment: .leading, spacing: 6) {
                Text(pickupPoint.name)
                    .font(.footnote.weight(.semibold))
                if !pickupPoint.landmark.isEmpty {
                    Text(pickupPoint.landmark)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Text("Walking distance: \(VehicleETAService.formattedDistance(distanceMetres))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("Routes: \(pickupPoint.routeIDs.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("Next bus: \(approachingVehicle?.publicVehicleCode ?? "No bus available")")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("ETA: \(VehicleETAService.formattedArrivalTime(for: estimatedArrivalResult))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Button("View Pickup", action: onViewTapped)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityLabel("View pickup point details")
            }
        } else {
            Text("No pickup points found for this route.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
    
    private var summaryText: String {
        guard hasPassengerLocation else {
            return "Location needed"
        }
        
        guard let pickupPoint else {
            return "No pickup point found"
        }
        
        let eta = VehicleETAService.formattedArrivalTime(for: estimatedArrivalResult)
        return "\(pickupPoint.name), \(VehicleETAService.formattedDistance(distanceMetres)), \(eta)"
    }
}
