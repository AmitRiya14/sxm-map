import SwiftUI

struct VehicleDetailsView: View {
    let vehicle: LiveVehicle
    let destinationPickupPoint: PickupPoint?
    let selectedRouteID: String?
    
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
                    detailRow(title: "Vehicle", value: vehicle.publicVehicleCode)
                    detailRow(title: "Route ID", value: vehicle.routeID)
                    detailRow(title: "Status", value: vehicle.status)
                    detailRow(title: "Speed", value: String(format: "%.1f m/s", vehicle.speedMetresPerSecond))
                    detailRow(title: "Heading", value: String(format: "%.0f°", vehicle.heading))
                    detailRow(title: "Last Update", value: vehicle.lastSeenAt.formatted(date: .abbreviated, time: .standard))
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
}
