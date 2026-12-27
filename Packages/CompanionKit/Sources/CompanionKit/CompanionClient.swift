import Foundation

/// HTTP/WebSocket client for talking to a paired Android Companion App over local Wi-Fi.
public actor CompanionClient {
  public let endpoint: CompanionEndpoint
  private let authToken: String
  private let session: URLSession

  public init(endpoint: CompanionEndpoint, authToken: String) {
    self.endpoint = endpoint
    self.authToken = authToken
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15
    config.waitsForConnectivity = false
    self.session = URLSession(configuration: config)
  }

  private func request(_ path: String, method: String = "GET") throws -> URLRequest {
    guard let base = endpoint.baseURL, let url = URL(string: path, relativeTo: base) else {
      throw URLError(.badURL)
    }
    var req = URLRequest(url: url)
    req.httpMethod = method
    req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
    return req
  }

  public func fetchAlbum(limit: Int = 200) async throws -> [CompanionAlbumItem] {
    let req = try request("/v1/album?limit=\(limit)")
    let (data, resp) = try await session.data(for: req)
    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw URLError(.badServerResponse)
    }
    return try JSONDecoder().decode([CompanionAlbumItem].self, from: data)
  }

  public func fetchThumbnail(mediaID: String, width: Int = 320) async throws -> Data {
    let safeID = mediaID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? mediaID
    let req = try request("/v1/album/thumb/\(safeID)?w=\(width)")
    let (data, resp) = try await session.data(for: req)
    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw URLError(.badServerResponse)
    }
    return data
  }

  public func pushClipboard(text: String) async throws {
    var req = try request("/v1/clipboard", method: "POST")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(["text": text])
    let (_, resp) = try await session.data(for: req)
    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw URLError(.badServerResponse)
    }
  }
}
