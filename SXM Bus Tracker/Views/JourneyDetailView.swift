import Combine
import SwiftUI

struct JourneyDetailView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var statusRefreshDate = Date()
    
    var body: some View {
        NavigationView {
            Group {
                if let recommendation = viewModel.selectedRecommendation {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            header(for: recommendation)
                            timeline(for: recommendation)
                            legCards(for: recommendation)
                            controls()
                        }
                        .padding()
                    }
                } else {
                    ContentUnavailableView(
                        "No Active Journey",
                        systemImage: "map",
                        description: Text("Choose a destination and route to view journey details.")
                    )
                }
            }
            .navigationTitle("Journey Detail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityLabel("Return to map")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { date in
            statusRefreshDate = date
        }
    }
    
    private func header(for recommendation: RouteRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(recommendation.destination.name)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 10) {
                DetailBadge(title: "Type", value: JourneyPresentationFormatter.recommendationType(recommendation), systemImage: "arrow.triangle.branch")
                DetailBadge(title: "Legs", value: "\(recommendation.legs.count)", systemImage: "list.number")
                DetailBadge(title: "Walk", value: JourneyPresentationFormatter.distance(recommendation.totalApproximateWalkingDistanceMetres), systemImage: "figure.walk")
                DetailBadge(title: "Current", value: "Leg \(viewModel.activeJourneyLegIndex)", systemImage: "location.circle")
                DetailBadge(title: "Status", value: JourneyPresentationFormatter.recommendationStatus(recommendation.status), systemImage: "checkmark.seal")
            }
            
            if let transfer = recommendation.transfer {
                Label("Transfer at \(transfer.transferLocationName)", systemImage: "arrow.left.arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Text("Timing is approximate and based on current demo vehicle data.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    
    private func timeline(for recommendation: RouteRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Steps")
                .font(.headline)
            
            ForEach(timelineSteps(for: recommendation)) { step in
                JourneyTimelineStepView(step: step)
            }
        }
    }
    
    private func legCards(for recommendation: RouteRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Legs")
                .font(.headline)
            
            ForEach(recommendation.legs) { leg in
                JourneyLegCard(
                    leg: leg,
                    status: viewModel.journeyLegStatus(for: leg),
                    lastVehicleUpdateTime: viewModel.lastLiveVehicleUpdateTime,
                    refreshDate: statusRefreshDate
                )
                
                if leg.legIndex == 1,
                   recommendation.legs.count > 1,
                   let transfer = recommendation.transfer {
                    TransferSection(
                        transfer: transfer,
                        arrivalPickup: recommendation.transferArrivalPickupPoint,
                        departurePickup: recommendation.transferDeparturePickupPoint,
                        outgoingLeg: recommendation.legs.dropFirst().first,
                        lastVehicleUpdateTime: viewModel.lastLiveVehicleUpdateTime,
                        refreshDate: statusRefreshDate
                    )
                }
            }
        }
    }
    
    private func controls() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Manual Leg Controls")
                .font(.headline)
            
            Text("Prototype control for demo journeys. Boarding is not detected automatically.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            
            HStack {
                Button {
                    viewModel.returnToPreviousLeg()
                } label: {
                    Label("Previous Leg", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.canReturnToPreviousJourneyLeg)
                
                Button {
                    viewModel.advanceToNextLeg()
                } label: {
                    Label("Next Leg", systemImage: "chevron.right")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canAdvanceToNextJourneyLeg)
            }
            .controlSize(.regular)
            
            Button {
                dismiss()
            } label: {
                Label("View on Map", systemImage: "map")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            
            Button(role: .destructive) {
                viewModel.clearJourney()
                dismiss()
            } label: {
                Label("Clear Journey", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.top, 4)
        }
        .accessibilityElement(children: .contain)
    }
    
    private func timelineSteps(for recommendation: RouteRecommendation) -> [JourneyTimelineStep] {
        guard let firstLeg = recommendation.legs.first else {
            return []
        }
        
        if recommendation.legs.count == 1 {
            return [
                JourneyTimelineStep(title: "Walk to boarding pickup", detail: pickupDetail(firstLeg.boardingPickupPoint), value: JourneyPresentationFormatter.walkingDistance(firstLeg.walkingDistanceMetres), systemImage: "figure.walk"),
                JourneyTimelineStep(title: "Board route", detail: "\(JourneyPresentationFormatter.routeTitle(firstLeg.route)) toward \(firstLeg.direction)", value: JourneyPresentationFormatter.liveVehicleSummary(for: firstLeg), systemImage: "bus"),
                JourneyTimelineStep(title: "Ride toward destination", detail: firstLeg.exitPickupPoint?.name ?? recommendation.destination.name, value: JourneyPresentationFormatter.eta(firstLeg.nearestVehicleETA), systemImage: "arrow.forward"),
                JourneyTimelineStep(title: "Exit near destination", detail: recommendation.destination.name, value: firstLeg.exitPickupPoint?.landmark.nilIfEmpty, systemImage: "mappin.and.ellipse")
            ]
        }
        
        guard let secondLeg = recommendation.legs.dropFirst().first else {
            return []
        }
        
        return [
            JourneyTimelineStep(title: "Walk to first boarding pickup", detail: pickupDetail(firstLeg.boardingPickupPoint), value: JourneyPresentationFormatter.walkingDistance(firstLeg.walkingDistanceMetres), systemImage: "figure.walk"),
            JourneyTimelineStep(title: "Board first route", detail: "\(JourneyPresentationFormatter.routeTitle(firstLeg.route)) toward \(firstLeg.direction)", value: JourneyPresentationFormatter.eta(firstLeg.nearestVehicleETA), systemImage: "bus"),
            JourneyTimelineStep(title: "Exit for transfer", detail: firstLeg.exitPickupPoint?.name ?? recommendation.transfer?.transferLocationName, value: recommendation.transfer?.transferLocationName, systemImage: "figure.wave"),
            JourneyTimelineStep(title: "Move to transfer departure", detail: JourneyPresentationFormatter.transferWalkText(arrival: recommendation.transferArrivalPickupPoint, departure: recommendation.transferDeparturePickupPoint, distanceMetres: recommendation.transferWalkingDistanceMetres), value: recommendation.transfer?.instructions.joined(separator: " "), systemImage: "arrow.left.arrow.right"),
            JourneyTimelineStep(title: "Board second route", detail: "\(JourneyPresentationFormatter.routeTitle(secondLeg.route)) toward \(secondLeg.direction)", value: JourneyPresentationFormatter.eta(secondLeg.nearestVehicleETA), systemImage: "bus.fill"),
            JourneyTimelineStep(title: "Exit near destination", detail: recommendation.destination.name, value: secondLeg.exitPickupPoint?.name, systemImage: "mappin.and.ellipse")
        ]
    }
    
    private func pickupDetail(_ pickupPoint: PickupPoint) -> String {
        if pickupPoint.landmark.isEmpty {
            return pickupPoint.name
        }
        
        return "\(pickupPoint.name) - \(pickupPoint.landmark)"
    }
}

struct JourneyLegCard: View {
    let leg: RouteRecommendationLeg
    let status: JourneyLegProgressStatus
    let lastVehicleUpdateTime: Date?
    let refreshDate: Date
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Label(status.title, systemImage: status.systemImageName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(statusBackground)
                    .clipShape(Capsule())
                
                Spacer(minLength: 8)
                
                Text("Leg \(leg.legIndex)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            
            Text(JourneyPresentationFormatter.routeTitle(leg.route))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            
            DetailRow(title: "Direction", value: leg.direction)
            DetailRow(title: "Board", value: pickupText(leg.boardingPickupPoint))
            DetailRow(title: "Exit", value: leg.exitPickupPoint.map(pickupText) ?? "Near destination")
            DetailRow(title: "Walk to board", value: JourneyPresentationFormatter.distance(leg.walkingDistanceMetres))
            DetailRow(title: "Vehicles", value: JourneyPresentationFormatter.liveVehicleSummary(for: leg))
            DetailRow(title: "Nearest ETA", value: JourneyPresentationFormatter.eta(leg.nearestVehicleETA))
            DetailRow(title: "Last update", value: JourneyPresentationFormatter.lastUpdated(lastVehicleUpdateTime, relativeTo: refreshDate))
            
            Label(JourneyPresentationFormatter.vehicleDataStatus(for: leg, lastUpdatedAt: lastVehicleUpdateTime), systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: status == .active ? 2 : 1)
        )
        .cornerRadius(8)
        .opacity(status == .completed ? 0.75 : 1)
        .accessibilityElement(children: .combine)
    }
    
    private var statusBackground: Color {
        switch status {
        case .completed:
            return Color.green.opacity(0.15)
        case .active:
            return Color.accentColor.opacity(0.18)
        case .upcoming:
            return Color(.tertiarySystemFill)
        }
    }
    
    private var borderColor: Color {
        switch status {
        case .completed:
            return .green.opacity(0.6)
        case .active:
            return .accentColor
        case .upcoming:
            return Color(.separator)
        }
    }
    
    private func pickupText(_ pickupPoint: PickupPoint) -> String {
        if pickupPoint.landmark.isEmpty {
            return pickupPoint.name
        }
        
        return "\(pickupPoint.name) - \(pickupPoint.landmark)"
    }
}

private struct TransferSection: View {
    let transfer: RouteTransfer
    let arrivalPickup: PickupPoint?
    let departurePickup: PickupPoint?
    let outgoingLeg: RouteRecommendationLeg?
    let lastVehicleUpdateTime: Date?
    let refreshDate: Date
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Transfer", systemImage: "arrow.left.arrow.right.circle")
                .font(.headline)
            
            DetailRow(title: "Location", value: transfer.transferLocationName)
            DetailRow(title: "Arrive", value: arrivalPickup?.name ?? "Not available")
            DetailRow(title: "Depart", value: departurePickup?.name ?? "Not available")
            DetailRow(title: "Walk", value: JourneyPresentationFormatter.transferWalkText(arrival: arrivalPickup, departure: departurePickup, distanceMetres: transfer.minimumTransferWalkingDistanceMetres))
            DetailRow(title: "Minimum time", value: "\(transfer.minimumTransferMinutes) min")
            
            ForEach(transfer.instructions, id: \.self) { instruction in
                Label(instruction, systemImage: "info.circle")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Text("Connection is not guaranteed.")
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            
            if let outgoingLeg {
                DetailRow(title: "Outgoing vehicles", value: JourneyPresentationFormatter.liveVehicleSummary(for: outgoingLeg))
                DetailRow(title: "Outgoing ETA", value: JourneyPresentationFormatter.eta(outgoingLeg.nearestVehicleETA))
                DetailRow(title: "Outgoing update", value: JourneyPresentationFormatter.lastUpdated(lastVehicleUpdateTime, relativeTo: refreshDate))
                Text(JourneyPresentationFormatter.vehicleDataStatus(for: outgoingLeg, lastUpdatedAt: lastVehicleUpdateTime))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color(.systemBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.purple.opacity(0.5), lineWidth: 1)
        )
        .cornerRadius(8)
        .accessibilityElement(children: .combine)
    }
}

private struct JourneyTimelineStep: Identifiable {
    let id = UUID()
    let title: String
    let detail: String?
    let value: String?
    let systemImage: String
}

private struct JourneyTimelineStepView: View {
    let step: JourneyTimelineStep
    
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: step.systemImage)
                .frame(width: 26, height: 26)
                .foregroundColor(.accentColor)
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                
                if let detail = step.detail?.nilIfEmpty {
                    Text(detail)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                if let value = step.value?.nilIfEmpty {
                    Text(value)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DetailBadge: View {
    let title: String
    let value: String
    let systemImage: String
    
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(8)
    }
}

private struct DetailRow: View {
    let title: String
    let value: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
