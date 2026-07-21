import SwiftUI

struct PickupPointDetailsView: View {
    let pickupPoint: PickupPoint
    
    var body: some View {
        NavigationView {
            List {
                Section {
                    detailRow(title: "Name", value: pickupPoint.name)
                    detailRow(title: "Landmark", value: pickupPoint.landmark)
                    detailRow(title: "Direction", value: pickupPoint.direction)
                    detailRow(title: "Routes", value: pickupPoint.routeIDs.joined(separator: ", "))
                    detailRow(title: "Status", value: pickupPoint.isOfficialStop ? "Official stop" : "Recommended boarding area — not an official stop")
                    detailRow(title: "Accessibility", value: pickupPoint.isAccessible ? "Reported accessible" : "Unknown")
                }
                
                Section("Debug Coordinates") {
                    detailRow(title: "Latitude", value: String(format: "%.6f", pickupPoint.latitude))
                    detailRow(title: "Longitude", value: String(format: "%.6f", pickupPoint.longitude))
                }
            }
            .navigationTitle("Pickup Point Details")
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
}
