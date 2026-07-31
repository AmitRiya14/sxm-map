import CoreLocation
import SwiftUI

struct RouteRecommendationView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var preference: RouteOptionPreference = .bestRoute

    var body: some View {
        VStack(spacing: 0) {
            header
            endpointCard
            modeSelector
            Divider()

            if viewModel.isPreviewingWalkingOnly {
                walkingOption
            } else {
                transitOptions
            }
        }
        .background(Color(.systemBackground))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Public transport")
                .font(.title2.bold())

            Spacer()

            Menu {
                preferenceMenu
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .frame(width: 40, height: 40)
                    .background(Color(.secondarySystemBackground), in: Circle())
            }
            .accessibilityLabel("Route options")

            if let destination = viewModel.selectedDestination {
                ShareLink(item: "Trip to \(destination.name)") {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 40, height: 40)
                        .background(Color(.secondarySystemBackground), in: Circle())
                }
                .accessibilityLabel("Share trip")
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .background(Color(.secondarySystemBackground), in: Circle())
            }
            .accessibilityLabel("Close route options")
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var endpointCard: some View {
        HStack(spacing: 12) {
            VStack(spacing: 3) {
                Circle()
                    .stroke(Color.secondary, lineWidth: 2)
                    .frame(width: 16, height: 16)
                Rectangle()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 2, height: 18)
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.tint)
            }
            .accessibilityHidden(true)

            VStack(spacing: 0) {
                HStack {
                    Text("Your location")
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                }
                .frame(minHeight: 38)

                Divider()

                Button {
                    viewModel.editTripDestination()
                } label: {
                    HStack {
                        Text(viewModel.selectedDestination?.name ?? "Choose destination")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 42)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Change the destination")
            }

            Menu {
                Button {
                    viewModel.editTripDestination()
                } label: {
                    Label("Change destination", systemImage: "pencil")
                }
                Button {
                    viewModel.requestFitTrip()
                } label: {
                    Label("Show entire route", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("More trip options")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var modeSelector: some View {
        HStack(spacing: 0) {
            modeButton(
                title: "Transit",
                duration: fastestTransitDurationText,
                systemImage: "bus.fill",
                selected: !viewModel.isPreviewingWalkingOnly
            ) {
                if let recommendation = orderedRecommendations.first {
                    viewModel.previewRecommendation(recommendation)
                }
            }

            modeButton(
                title: "Walk",
                duration: walkingDurationText,
                systemImage: "figure.walk",
                selected: viewModel.isPreviewingWalkingOnly
            ) {
                viewModel.previewWalkingOnlyOption()
            }
            .disabled(viewModel.walkingOnlyRoute == nil)
        }
        .padding(.horizontal, 10)
    }

    private func modeButton(
        title: String,
        duration: String,
        systemImage: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                    Text(duration)
                        .font(.subheadline.weight(.semibold))
                }
                Text(title)
                    .font(.caption)
                Rectangle()
                    .fill(selected ? Color.accentColor : Color.clear)
                    .frame(height: 3)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(duration)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var transitOptions: some View {
        VStack(spacing: 0) {
            optionControls

            if let message = viewModel.recommendationErrorMessage,
               orderedRecommendations.isEmpty {
                ContentUnavailableView(
                    "No route available",
                    systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                    description: Text(message)
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(orderedRecommendations.enumerated()), id: \.element.id) { index, recommendation in
                            routeCard(recommendation, isRecommended: index == 0)
                            Divider()
                                .padding(.leading, 82)
                        }

                        Text("Times are approximate and use available live vehicle information.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding()
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    private var optionControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    viewModel.refreshRouteOptions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 42, height: 42)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh routes")

                controlChip(title: "Leave now", systemImage: "chevron.down")

                Menu {
                    Label("Bus", systemImage: "checkmark")
                } label: {
                    controlChipLabel(title: "Modes", systemImage: "chevron.down")
                }

                Menu {
                    preferenceMenu
                } label: {
                    controlChipLabel(title: preference.controlTitle, systemImage: "chevron.down")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func controlChip(title: String, systemImage: String) -> some View {
        controlChipLabel(title: title, systemImage: systemImage)
            .accessibilityElement(children: .combine)
    }

    private func controlChipLabel(title: String, systemImage: String) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .lineLimit(1)
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .frame(minHeight: 42)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var preferenceMenu: some View {
        ForEach(RouteOptionPreference.allCases) { option in
            Button {
                preference = option
                if let first = orderedRecommendations.first {
                    viewModel.previewRecommendation(first)
                }
            } label: {
                if preference == option {
                    Label(option.title, systemImage: "checkmark")
                } else {
                    Text(option.title)
                }
            }
        }
    }

    private func routeCard(
        _ recommendation: RouteRecommendation,
        isRecommended: Bool
    ) -> some View {
        let summary = viewModel.routeOptionSummary(for: recommendation)
        let isSelected = viewModel.previewedRecommendation?.id == recommendation.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 0) {
                    Text(durationText(summary.totalDurationSeconds))
                        .font(.title2.weight(.semibold))
                    Text("min")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 58)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(timeRange(summary))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if isRecommended {
                            Text("Best route")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }

                    itineraryStrip(recommendation, summary: summary)

                    Text(routeDescription(recommendation))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let waiting = summary.waitingDurationSeconds {
                        Text("Next bus in \(durationText(waiting)) min")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.green)
                    } else {
                        Text("Live departure time unavailable")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if recommendation.status == .staleVehicleData {
                        Label("Live vehicle data may be delayed", systemImage: "exclamationmark.diamond.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if isSelected {
                        Button {
                            viewModel.selectRecommendation(recommendation)
                            dismiss()
                        } label: {
                            Text("Start")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 2)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.previewRecommendation(recommendation)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(routeAccessibilityLabel(recommendation, summary: summary))
        .accessibilityHint(isSelected ? "Selected. Use Start to begin this trip." : "Previews this route on the map.")
    }

    private func itineraryStrip(
        _ recommendation: RouteRecommendation,
        summary: TransitRouteOptionSummary
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                journeyChip(
                    title: durationText(summary.accessWalkingDurationSeconds),
                    systemImage: "figure.walk",
                    color: .secondary
                )

                ForEach(Array(recommendation.legs.enumerated()), id: \.element.id) { index, leg in
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)

                    journeyChip(
                        title: routeBadgeTitle(leg.route),
                        systemImage: "bus.fill",
                        color: Color(routeHex: leg.route.colorHex) ?? .accentColor
                    )

                    if index < recommendation.legs.count - 1 {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        journeyChip(
                            title: durationText(summary.transferWalkingDurationSeconds),
                            systemImage: "figure.walk",
                            color: .secondary
                        )
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                journeyChip(
                    title: durationText(summary.egressWalkingDurationSeconds),
                    systemImage: "figure.walk",
                    color: .secondary
                )
            }
        }
    }

    private func journeyChip(
        title: String,
        systemImage: String,
        color: Color
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(title)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }

    private var walkingOption: some View {
        ScrollView {
            if viewModel.isLoadingWalkingOnlyRoute {
                ProgressView("Checking walking route…")
                    .padding(32)
            } else if let route = viewModel.walkingOnlyRoute,
                      let destination = viewModel.selectedDestination {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(walkingMinutes(route)) min")
                            .font(.largeTitle.weight(.semibold))
                        Spacer()
                        Text(VehicleETAService.formattedDistance(route.distanceMetres))
                            .foregroundStyle(.secondary)
                    }

                    Label("Walk to \(destination.name)", systemImage: "figure.walk")
                        .font(.headline)

                    Text(route.source == .realProvider
                         ? "Follows available walking roads and paths."
                         : "Approximate walking route. Verify local access.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Button {
                        viewModel.selectWalkingOnlyOption()
                        dismiss()
                    } label: {
                        Text("Start")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(20)
            } else {
                ContentUnavailableView(
                    "Walking route unavailable",
                    systemImage: "figure.walk",
                    description: Text("A walking route could not be prepared for this destination.")
                )
            }
        }
    }

    private var orderedRecommendations: [RouteRecommendation] {
        switch preference {
        case .bestRoute:
            return viewModel.routeRecommendations
        case .fewerTransfers:
            return viewModel.routeRecommendations.sorted {
                if $0.legs.count != $1.legs.count {
                    return $0.legs.count < $1.legs.count
                }
                return viewModel.routeOptionSummary(for: $0).totalDurationSeconds
                    < viewModel.routeOptionSummary(for: $1).totalDurationSeconds
            }
        case .lessWalking:
            return viewModel.routeRecommendations.sorted {
                viewModel.routeOptionSummary(for: $0).totalWalkingDistanceMetres
                    < viewModel.routeOptionSummary(for: $1).totalWalkingDistanceMetres
            }
        }
    }

    private var fastestTransitDurationText: String {
        guard let recommendation = orderedRecommendations.first else { return "—" }
        return "\(durationText(viewModel.routeOptionSummary(for: recommendation).totalDurationSeconds)) min"
    }

    private var walkingDurationText: String {
        guard let walkingOnlyRoute = viewModel.walkingOnlyRoute else {
            return viewModel.isLoadingWalkingOnlyRoute ? "…" : "—"
        }
        return "\(walkingMinutes(walkingOnlyRoute)) min"
    }

    private func routeDescription(_ recommendation: RouteRecommendation) -> String {
        if let transfer = recommendation.transfer {
            return "Transfer at \(transfer.transferLocationName)"
        }
        guard let leg = recommendation.legs.first else {
            return recommendation.summary
        }
        return "From \(leg.boardingPickupPoint.name)"
    }

    private func routeBadgeTitle(_ route: BusRoute) -> String {
        if !route.name.isEmpty, route.name.count <= 14 {
            return route.name
        }
        if !route.destinationName.isEmpty {
            return route.destinationName
        }
        return route.displayName.isEmpty ? "Bus" : route.displayName
    }

    private func timeRange(_ summary: TransitRouteOptionSummary) -> String {
        "\(Self.timeFormatter.string(from: summary.departureDate)) – \(Self.timeFormatter.string(from: summary.arrivalDate))"
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        "\(max(1, Int((seconds / 60).rounded())))"
    }

    private func walkingMinutes(_ route: WalkingRoute) -> Int {
        max(1, Int((route.estimatedDurationSeconds / 60).rounded()))
    }

    private func routeAccessibilityLabel(
        _ recommendation: RouteRecommendation,
        summary: TransitRouteOptionSummary
    ) -> String {
        let routes = recommendation.legs.map { routeBadgeTitle($0.route) }.joined(separator: ", then ")
        return "\(durationText(summary.totalDurationSeconds)) minutes, \(recommendation.legs.count == 1 ? "direct" : "one transfer"), \(routes), walk \(durationText(summary.accessWalkingDurationSeconds)) minutes to the first bus"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()
}

private enum RouteOptionPreference: String, CaseIterable, Identifiable {
    case bestRoute
    case fewerTransfers
    case lessWalking

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bestRoute: return "Best route"
        case .fewerTransfers: return "Fewer transfers"
        case .lessWalking: return "Less walking"
        }
    }

    var controlTitle: String {
        self == .bestRoute ? "Filter by" : title
    }
}

private extension Color {
    init?(routeHex: String) {
        var value = routeHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let integer = Int(value, radix: 16) else {
            return nil
        }
        self.init(
            red: Double((integer >> 16) & 0xFF) / 255,
            green: Double((integer >> 8) & 0xFF) / 255,
            blue: Double(integer & 0xFF) / 255
        )
    }
}
