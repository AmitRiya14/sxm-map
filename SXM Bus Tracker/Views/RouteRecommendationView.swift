import SwiftUI
import CoreLocation

struct RouteRecommendationView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            List {
                if viewModel.isLoadingWalkingOnlyRoute {
                    Section("Walking") { ProgressView("Checking walking route…") }
                } else if let walking = viewModel.walkingOnlyRoute {
                    Section("Walking") {
                        HStack { Label("Walk", systemImage: "figure.walk").font(.headline); Spacer(); if walkingIsBest { Text("Recommended").font(.caption.bold()).foregroundStyle(.green) } }
                        detailText(title: "Distance", value: VehicleETAService.formattedDistance(walking.distanceMetres))
                        detailText(title: "Time", value: "About \(max(1, Int((walking.estimatedDurationSeconds / 60).rounded()))) min")
                        Text(walking.source == .realProvider ? "Follows available walking roads and paths." : "Approximate walking direction; verify local access.").font(.caption).foregroundStyle(.secondary)
                        Button("Walk There") { viewModel.selectWalkingOnlyOption(); dismiss() }.buttonStyle(.borderedProminent)
                    }
                }
                if let message = viewModel.recommendationErrorMessage,
                   viewModel.routeRecommendations.isEmpty {
                    ContentUnavailableView(
                        "No Route Available",
                        systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                        description: Text(message)
                    )
                } else {
                    Section(destinationTitle) {
                        ForEach(viewModel.routeRecommendations) { recommendation in
                            recommendationRow(recommendation)
                        }
                    }
                }
            }
            .navigationTitle("Route Options")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var walkingIsBest: Bool {
        guard let walking = viewModel.walkingOnlyRoute else { return false }
        guard let bus = viewModel.routeRecommendations.first else { return true }
        let access = bus.walkingDistanceMetres ?? 0
        let egress = bus.legs.last?.exitPickupPoint.flatMap { exit -> Double? in
            guard let destination = bus.destination.coordinate else { return nil }
            return CLLocation(latitude: exit.latitude, longitude: exit.longitude).distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        } ?? 0
        return walking.distanceMetres <= access + egress + 500
    }
    
    private var destinationTitle: String {
        guard let destination = viewModel.selectedDestination else {
            return "Recommendations"
        }
        
        return "To \(destination.name)"
    }
    
    private func recommendationRow(_ recommendation: RouteRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch recommendation.type {
            case .direct:
                Text("Direct")
                    .font(.headline)
                if let leg = recommendation.legs.first {
                    detailText(title: "Route", value: routeTitle(leg.route))
                    detailText(title: "Board at", value: leg.boardingPickupPoint.name)
                    detailText(title: "Approximate distance", value: VehicleETAService.formattedDistance(leg.walkingDistanceMetres))
                    detailText(title: "ETA", value: VehicleETAService.formattedArrivalTime(for: leg.nearestVehicleETA))
                }
            case .oneTransfer(let transfer):
                Text("1 transfer")
                    .font(.headline)
                if recommendation.legs.count == 2 {
                    let firstLeg = recommendation.legs[0]
                    let secondLeg = recommendation.legs[1]
                    detailText(title: "Board at", value: firstLeg.boardingPickupPoint.name)
                    detailText(title: "Take", value: routeTitle(firstLeg.route))
                    detailText(title: "Transfer at", value: transfer.transferLocationName)
                    detailText(title: "Continue on", value: routeTitle(secondLeg.route))
                    detailText(title: "Exit near", value: recommendation.destination.name)
                    detailText(title: "Distance to first pickup", value: VehicleETAService.formattedDistance(firstLeg.walkingDistanceMetres))
                    detailText(title: "Transfer walk", value: VehicleETAService.formattedDistance(recommendation.transferWalkingDistanceMetres))
                    detailText(title: "Leg 1 buses", value: "\(firstLeg.approachingVehicles.count) approaching")
                    detailText(title: "Leg 2 buses", value: "\(secondLeg.approachingVehicles.count) approaching")
                    Text("Transfer timing is approximate.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            if let explanation = recommendation.explanation {
                Text(explanation)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            
            Button("Use This Route") {
                viewModel.selectRecommendation(recommendation)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Use route \(recommendation.route.displayName)")
        }
        .padding(.vertical, 6)
    }
    
    private func detailText(title: String, value: String) -> Text {
        Text("\(title): \(value)")
    }
    
    private func routeTitle(_ route: BusRoute) -> String {
        route.displayName.isEmpty ? route.name : route.displayName
    }
}
