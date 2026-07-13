import Foundation

struct MapConfiguration {
    static let styleURLString = "https://basemaps.cartocdn.com/gl/positron-gl-style/style.json"
    static let pmtilesURLString = "https://pub-b405e4f548e14da68cd8db2869d53e7c.r2.dev/sint_maarten.pmtiles"
    
    static let initialLatitude = 18.0425
    static let initialLongitude = -63.0548
    static let initialZoomLevel = 12.0
    static let minimumZoomLevel = 10.0
    static let maximumZoomLevel = 18.0
    static let userLocationZoomLevel = 15.0
    
    static let routeGeoJSONResourceName = "sxm_bus_routes"
    static let pickupPointGeoJSONResourceName = "sxm_pickup_points"
    static let geoJSONResourceExtension = "geojson"
    
    static let pmtilesSourceIdentifier = "sxm-pmtiles-source"
    static let pmtilesRoadLayerIdentifier = "sxm-pmtiles-roads"
    static let roadsSourceLayerIdentifier = "roads"
    
    static let roadFilterValues = [
        "highway",
        "major_road",
        "medium_road",
        "minor_road"
    ]
    
    static let roadWidthZoomStops: [NSNumber: NSNumber] = [
        10: 0.75,
        12: 1.5,
        14: 3.0,
        15: 5.0
    ]
}
