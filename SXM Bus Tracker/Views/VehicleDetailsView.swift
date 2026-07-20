import SwiftUI

struct VehicleDetailsView: View {
    let vehicle: LiveVehicle
    let destinationPickupPoint: PickupPoint?
    let selectedRouteID: String?
    let isFollowing: Bool
    let onFollowChanged: (Bool) -> Void
    
    private var etaResult: VehicleETAResult? {
        VehicleETAService.etaResult(
            for: vehicle,
            to: destinationPickupPoint,
            selectedRouteID: selectedRouteID
        )
    }
    
    var body: some View {
        NavigationView {
            List {
                Section {
                    Button { onFollowChanged(!isFollowing) } label: {
                        Label(isFollowing ? "Stop Following Bus" : "Follow Bus on Map", systemImage: isFollowing ? "location.slash" : "location.viewfinder")
                    }
                    Text(isFollowing ? "The map will stay centered as this bus updates." : "Follow keeps this bus centered until you turn it off.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    detailRow(title: "Vehicle", value: vehicle.publicVehicleCode)
                    detailRow(title: "Route ID", value: vehicle.routeID)
                    detailRow(title: "Live Status", value: vehicle.status)
                    detailRow(title: "Passenger Status", value: vehicle.operationalStatus.passengerDescription)
                    if let passengerNote = vehicle.passengerNote, !passengerNote.isEmpty {
                        detailRow(title: "Driver Note", value: passengerNote)
                    }
                    detailRow(title: "Speed", value: String(format: "%.1f m/s", vehicle.speedMetresPerSecond))
                    detailRow(title: "Heading", value: String(format: "%.0f°", vehicle.heading))
                    detailRow(title: "Last Update", value: lastUpdatedText)
                }
                
                Section(VehicleETAService.formattedEstimateLabel(for: etaResult)) {
                    detailRow(title: distanceTitle, value: VehicleETAService.formattedRemainingDistance(for: etaResult))
                    detailRow(title: arrivalTitle, value: formattedArrivalTime)
                    detailRow(title: "Passed Pickup Point", value: etaResult?.vehicleHasPassedPickupPoint == true ? "Yes" : "No")
                }
                
                Section("Debug Coordinates") {
                    detailRow(title: "Latitude", value: String(format: "%.6f", vehicle.latitude))
                    detailRow(title: "Longitude", value: String(format: "%.6f", vehicle.longitude))
                }
            }
            .navigationTitle("Vehicle Details")
        }
    }
    
    private func detailRow(title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundColor(.secondary)
            Spacer(minLength: 16)
            Text(value.isEmpty ? "Not available" : value)
                .multilineTextAlignment(.trailing)
        }
    }
    
    private var distanceTitle: String {
        guard VehicleETAService.formattedEstimateLabel(for: etaResult) == "Mock straight-line fallback" else {
            return "Remaining Route Distance"
        }
        
        return "Straight-Line Distance"
    }
    
    private var arrivalTitle: String {
        guard VehicleETAService.formattedEstimateLabel(for: etaResult) == "Mock straight-line fallback" else {
            return "Route-Based Arrival"
        }
        
        return "Fallback Arrival"
    }
    
    private var formattedArrivalTime: String {
        if etaResult?.vehicleHasPassedPickupPoint == true {
            return "Already passed pickup"
        }
        
        return VehicleETAService.formattedArrivalTime(for: etaResult)
    }
    
    private var lastUpdatedText: String {
        let relative = JourneyPresentationFormatter.lastUpdated(vehicle.lastSeenAt, relativeTo: Date())
        let absolute = vehicle.lastSeenAt.formatted(date: .abbreviated, time: .standard)
        return "\(relative) (\(absolute))"
    }
}
