import Foundation

enum AppLogCategory: String {
    case map = "Map"
    case route = "Route"
    case pickup = "Pickup"
    case vehicle = "Vehicle"
    case eta = "ETA"
    case network = "Network"
    case location = "Location"
    case app = "App"
}

enum AppLogger {
    static var isVerboseETALoggingEnabled = false
    
    static func debug(_ message: @autoclosure () -> String, category: AppLogCategory) {
        #if DEBUG
        print("[\(category.rawValue)] \(message())")
        #endif
    }
    
    static func etaVerbose(_ message: @autoclosure () -> String) {
        #if DEBUG
        guard isVerboseETALoggingEnabled else {
            return
        }
        
        print("[\(AppLogCategory.eta.rawValue)] \(message())")
        #endif
    }
}
