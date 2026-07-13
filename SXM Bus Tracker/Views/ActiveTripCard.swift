import CoreLocation
import SwiftUI

struct ActiveTripCard: View {
    let recommendation: RouteRecommendation
    let lastVehicleUpdateTime: Date?
    let activeLegIndex: Int
    let canReverseDirection: Bool
    let onViewJourney: () -> Void
    let onViewOptions: () -> Void
    let onReverseDirection: () -> Void
    let onAdvanceLeg: () -> Void
    let onClearTrip: () -> Void
    
    @State private var isCollapsed = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trip to \(recommendation.destination.name)")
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
                .accessibilityLabel(isCollapsed ? "Expand trip details" : "Collapse trip details")
            }
            
            if !isCollapsed {
                VStack(alignment: .leading, spacing: 6) {
                    Text(activeRouteTitle)
                        .font(.footnote.weight(.semibold))
                    Text("Leg \(activeLeg.legIndex) of \(recommendation.legs.count)")
                        .font(.footnote)
                    Text(nextActionText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("ETA: \(JourneyPresentationFormatter.eta(activeLeg.nearestVehicleETA))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(JourneyPresentationFormatter.vehicleDataStatus(for: activeLeg, lastUpdatedAt: lastVehicleUpdateTime))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(JourneyPresentationFormatter.lastUpdated(lastVehicleUpdateTime))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    
                    HStack {
                        Button("View Journey", action: onViewJourney)
                            .buttonStyle(.borderedProminent)
                        Button("Route Options", action: onViewOptions)
                            .buttonStyle(.bordered)
                        Button("Reverse Direction", action: onReverseDirection)
                            .buttonStyle(.bordered)
                            .disabled(!canReverseDirection)
                        if recommendation.legs.count > 1 {
                            Button("Next Leg", action: onAdvanceLeg)
                                .buttonStyle(.bordered)
                                .disabled(activeLeg.legIndex >= recommendation.legs.count)
                        }
                        Button("Clear Trip", role: .destructive, action: onClearTrip)
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.95))
        .cornerRadius(8)
        .shadow(radius: 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    
    private var summaryText: String {
        "\(nextActionText), \(JourneyPresentationFormatter.eta(activeLeg.nearestVehicleETA))"
    }
    
    private var activeLeg: RouteRecommendationLeg {
        recommendation.legs.first { $0.legIndex == activeLegIndex } ?? recommendation.legs[0]
    }
    
    private var activeRouteTitle: String {
        JourneyPresentationFormatter.routeTitle(activeLeg.route)
    }
    
    private var nextActionText: String {
        if activeLeg.nearestVehicleETA == nil {
            return "Walk to \(activeLeg.boardingPickupPoint.name)"
        }
        
        return "Board at \(activeLeg.boardingPickupPoint.name)"
    }
}
