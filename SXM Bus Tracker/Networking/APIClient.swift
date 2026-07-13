import Foundation

struct APIClient {
    private let session: URLSession
    private let decoder: JSONDecoder
    
    nonisolated init(session: URLSession = .shared) {
        self.session = session
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }
    
    func get<Response: Decodable>(_ url: URL) async throws -> Response {
        try await send(URLRequest(url: url))
    }
    
    func send<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw APIError.invalidURL
        }
        
        do {
            let (data, response) = try await session.data(for: request)
            return try decodeResponse(data: data, response: response)
        } catch let apiError as APIError {
            throw apiError
        } catch is CancellationError {
            throw APIError.requestCancelled
        } catch {
            throw APIError.networkFailed(error)
        }
    }
    
    func post<Request: Encodable, Response: Decodable>(_ body: Request, to url: URL) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request)
    }
    
    func post<Response: Decodable>(to url: URL) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await send(request)
    }
    
    private func decodeResponse<Response: Decodable>(data: Data, response: URLResponse) throws -> Response {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw APIError.httpStatusCode(httpResponse.statusCode)
        }
        
        if Response.self == EmptyResponse.self {
            return EmptyResponse() as! Response
        }
        
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.decodingFailed(error)
        }
    }
}
