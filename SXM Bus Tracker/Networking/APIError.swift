import Foundation

enum APIError: Error, LocalizedError {
    case invalidURL
    case invalidResponse
    case httpStatusCode(Int)
    case decodingFailed(Error)
    case networkFailed(Error)
    case requestCancelled
    case missingConfiguration
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The API URL is invalid."
        case .invalidResponse:
            return "The server returned an invalid response."
        case .httpStatusCode(let statusCode):
            return "The server returned HTTP \(statusCode)."
        case .decodingFailed:
            return "The server response could not be decoded."
        case .networkFailed:
            return "The network request failed."
        case .requestCancelled:
            return "The request was cancelled."
        case .missingConfiguration:
            return "The API configuration is missing."
        }
    }
}
