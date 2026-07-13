import Foundation

struct TransferCatalog {
    let transfers: [RouteTransfer]
    
    var activeTransfers: [RouteTransfer] {
        transfers.filter(\.isActive)
    }
    
    init(transfers: [RouteTransfer] = TransferCatalog.loadBundledTransfers()) {
        self.transfers = transfers
    }
    
    static func loadBundledTransfers() -> [RouteTransfer] {
        guard let transferURL = Bundle.main.url(forResource: "sxm_route_transfers", withExtension: "json") else {
            AppLogger.debug("Transfer catalog failed: sxm_route_transfers.json is missing from the app bundle", category: .route)
            return []
        }
        
        do {
            let data = try Data(contentsOf: transferURL)
            return try JSONDecoder().decode([RouteTransfer].self, from: data)
        } catch {
            AppLogger.debug("Transfer catalog failed: unable to read sxm_route_transfers.json: \(error.localizedDescription)", category: .route)
            return []
        }
    }
}
