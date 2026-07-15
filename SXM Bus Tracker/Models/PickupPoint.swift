import Foundation

enum PickupSideOfRoad: String, Codable, Equatable {
    case northSide = "north_side"
    case southSide = "south_side"
    case eastSide = "east_side"
    case westSide = "west_side"
    case lagoonSide = "lagoon_side"
    case seaSide = "sea_side"
    case airportSide = "airport_side"
    case oppositeSide = "opposite_side"
    case unknown
    
    var guidanceText: String {
        switch self {
        case .northSide: return "Wait on the north side of the road."
        case .southSide: return "Wait on the south side of the road."
        case .eastSide: return "Wait on the east side of the road."
        case .westSide: return "Wait on the west side of the road."
        case .lagoonSide: return "Wait on the lagoon side of the road."
        case .seaSide: return "Wait on the sea side of the road."
        case .airportSide: return "Wait on the airport side of the road."
        case .oppositeSide: return "Wait on the opposite side only if it is the marked boarding area."
        case .unknown: return "Confirm the correct travel direction and wait in a safe, legal boarding area."
        }
    }
}

struct PickupPoint: Identifiable, Equatable {
    let id: String
    let pickupPointID: String
    let name: String
    let landmark: String
    let sideOfRoad: PickupSideOfRoad
    let boardingLandmark: String?
    let boardingInstructions: String?
    let safetyNote: String?
    let routeIDs: [String]
    let routeGroupIDs: [String]
    let direction: String
    let isOfficialStop: Bool
    let isAccessible: Bool
    let isActive: Bool
    let latitude: Double
    let longitude: Double
    
    init(
        id: String,
        pickupPointID: String,
        name: String,
        landmark: String,
        sideOfRoad: PickupSideOfRoad = .unknown,
        boardingLandmark: String? = nil,
        boardingInstructions: String? = nil,
        safetyNote: String? = nil,
        routeIDs: [String],
        routeGroupIDs: [String],
        direction: String,
        isOfficialStop: Bool,
        isAccessible: Bool,
        isActive: Bool,
        latitude: Double,
        longitude: Double
    ) {
        self.id = id
        self.pickupPointID = pickupPointID
        self.name = name
        self.landmark = landmark
        self.sideOfRoad = sideOfRoad
        self.boardingLandmark = boardingLandmark
        self.boardingInstructions = boardingInstructions
        self.safetyNote = safetyNote
        self.routeIDs = routeIDs
        self.routeGroupIDs = routeGroupIDs
        self.direction = direction
        self.isOfficialStop = isOfficialStop
        self.isAccessible = isAccessible
        self.isActive = isActive
        self.latitude = latitude
        self.longitude = longitude
    }
}
