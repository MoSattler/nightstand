import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Something to tell the user, in words that fit the display.
public struct Trouble: LocalizedError, Equatable, Sendable {
	public let text: String
	public init(_ text: String) { self.text = text }
	public var errorDescription: String? { text }
}

enum HTTP {
	private static let session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 20
		configuration.httpAdditionalHeaders = ["User-Agent": "nightstand/0.1"]
		return URLSession(configuration: configuration)
	}()

	static func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
		var allowed = CharacterSet.alphanumerics
		allowed.insert(charactersIn: "-._~")
		var request = URLRequest(url: url)
		request.httpMethod = "POST"
		request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		request.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
		return request
	}

	/// The answer's body and status, whatever the status is.
	static func data(_ request: URLRequest) async throws -> (Data, Int) {
		let answer: (Data, URLResponse)
		do { answer = try await session.data(for: request) } catch { throw unreachable(request, error) }
		return (answer.0, (answer.1 as? HTTPURLResponse)?.statusCode ?? 0)
	}

	/// Downloads through a temporary file, so a broken download never looks finished.
	static func download(_ request: URLRequest, to file: URL) async throws {
		let answer: (URL, URLResponse)
		do { answer = try await session.download(for: request) } catch { throw unreachable(request, error) }
		defer { try? FileManager.default.removeItem(at: answer.0) }
		let response = answer.1 as? HTTPURLResponse
		guard response?.statusCode == 200, response?.mimeType?.contains("json") != true else { throw Trouble("The server didn't send the file") }
		try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		try? FileManager.default.removeItem(at: file)
		try FileManager.default.moveItem(at: answer.0, to: file)
	}

	private static func unreachable(_ request: URLRequest, _ error: Error) -> Error {
		if error is CancellationError || (error as? URLError)?.code == .cancelled { return CancellationError() }
		return Trouble("Can't reach \(request.url?.host ?? "the server")")
	}
}

/// A server's address as typed, cleaned up: "music.example.com/" is "https://music.example.com".
public func serverAddress(_ text: String) throws -> URL {
	var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
	while text.hasSuffix("/") { text.removeLast() }
	if !text.lowercased().hasPrefix("http://"), !text.lowercased().hasPrefix("https://") { text = "https://" + text }
	guard let url = URL(string: text), url.host?.isEmpty == false else { throw Trouble("That address doesn't look right") }
	return url
}

extension String {
	var nonEmpty: String? {
		let text = trimmingCharacters(in: .whitespacesAndNewlines)
		return text.isEmpty ? nil : text
	}
}
