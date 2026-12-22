import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Music from a Navidrome server, signed in with an API key (0.65 and later). Every request is a
/// form post, which keeps the key out of addresses and the server's logs. So a song is downloaded
/// before it plays: a player asks for an address.
public struct Navidrome: Records {
	private let address: URL
	private let apiKey: String
	/// Where the songs last played are kept.
	private let folder: URL

	public init(address: String, apiKey: String, cache: URL) throws {
		self.address = try serverAddress(address)
		self.apiKey = apiKey
		folder = cache.appendingPathComponent("songs")
	}

	private func request(_ method: String, _ fields: [String: String]) -> URLRequest {
		let always = ["apiKey": apiKey, "v": "1.16.1", "c": "nightstand", "f": "json"]
		return HTTP.form(address.appendingPathComponent("rest/\(method)"), always.merging(fields) { $1 })
	}

	private struct Answer: Decodable {
		var response: Response
		enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
	}

	/// Every answer Navidrome gives here, each in the field of what was asked.
	private struct Response: Decodable {
		var status: String
		var error: Failure?
		var tokenInfo: TokenInfo?
		var albumList2: Albums?
		var artists: Artists?
		var artist: Albums?
		var album: Songs?
		var playlists: Playlists?
		var playlist: Songs?
		var starred2: Songs?

		struct Failure: Decodable { var code: Int?; var message: String? }
		struct TokenInfo: Decodable { var username: String }
		struct Albums: Decodable { var album: [Album]? }
		struct Album: Decodable { var id: String; var name: String; var artist: String?; var year: Int? }
		struct Artists: Decodable { var index: [Index]?; struct Index: Decodable { var artist: [Artist]? } }
		struct Artist: Decodable { var id: String; var name: String }
		struct Playlists: Decodable { var playlist: [Playlist]? }
		struct Playlist: Decodable { var id: String; var name: String }
		struct Songs: Decodable { var song: [Track]?; var entry: [Track]? }
		struct Track: Decodable { var id: String; var title: String?; var artist: String?; var duration: Double?; var suffix: String?; var isVideo: Bool? }
	}

	private func call(_ method: String, _ fields: [String: String] = [:]) async throws -> Response {
		let (data, _) = try await HTTP.data(request(method, fields))
		guard let answer = try? JSONDecoder().decode(Answer.self, from: data).response else { throw Trouble("This isn't a Navidrome server") }
		guard answer.status == "ok" else {
			switch answer.error?.code {
			case 44: throw Trouble("Navidrome refused the API key")
			case 10, 42: throw Trouble("Navidrome is too old for API keys")
			default: throw Trouble(answer.error?.message ?? "Navidrome refused")
			}
		}
		return answer
	}

	/// Whose key it is.
	public func username() async throws -> String {
		guard let name = try await call("tokenInfo").tokenInfo?.username else { throw Trouble("This isn't a Navidrome server") }
		return name
	}

	public func albums() async throws -> [Entry] {
		let page = 500
		var albums: [Response.Album] = []
		while true {
			let next = try await call("getAlbumList2", ["type": "alphabeticalByName", "size": "\(page)", "offset": "\(albums.count)"]).albumList2?.album ?? []
			albums += next
			if next.count < page { return albums.map { Entry(id: $0.id, title: $0.name, detail: $0.artist ?? "") } }
		}
	}

	public func artists() async throws -> [Entry] {
		(try await call("getArtists").artists?.index ?? []).flatMap { $0.artist ?? [] }.map { Entry(id: $0.id, title: $0.name) }
	}

	public func albums(by artist: String) async throws -> [Entry] {
		(try await call("getArtist", ["id": artist]).artist?.album ?? []).map { Entry(id: $0.id, title: $0.name, detail: $0.year.map(String.init) ?? "") }
	}

	public func playlists() async throws -> [Entry] {
		(try await call("getPlaylists").playlists?.playlist ?? []).map { Entry(id: $0.id, title: $0.name) }
	}

	public func songs(onAlbum album: String) async throws -> [Song] { Self.songs(try await call("getAlbum", ["id": album]).album?.song) }
	public func songs(inPlaylist playlist: String) async throws -> [Song] { Self.songs(try await call("getPlaylist", ["id": playlist]).playlist?.entry) }
	public func starred() async throws -> [Song] { Self.songs(try await call("getStarred2").starred2?.song) }

	private static func songs(_ tracks: [Response.Track]?) -> [Song] {
		(tracks ?? []).filter { $0.isVideo != true }.map {
			Song(id: $0.id, title: $0.title?.nonEmpty ?? "Untitled", artist: $0.artist ?? "", duration: $0.duration ?? 0, type: ($0.suffix ?? "").lowercased())
		}
	}

	/// The types played as they are. Navidrome converts the others to MP3.
	private static let playable: Set = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff"]
	private static let kept = 40

	public func source(of song: Song) async throws -> AudioSource {
		let asItIs = Self.playable.contains(song.type)
		let name = song.id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
		let file = folder.appendingPathComponent("\(name).\(asItIs ? song.type : "mp3")")
		if !FileManager.default.fileExists(atPath: file.path) {
			let request = asItIs
				? request("download", ["id": song.id, "format": "raw"])
				: request("stream", ["id": song.id, "format": "mp3", "maxBitRate": "320"])
			try await HTTP.download(request, to: file)
			tidy()
		}
		try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
		return AudioSource(url: file)
	}

	/// Keeps the songs played last.
	private func tidy() {
		let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
		func used(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
		for file in files.sorted(by: { used($0) > used($1) }).dropFirst(Self.kept) { try? FileManager.default.removeItem(at: file) }
	}

	public func played(_ song: Song, at time: Date) async throws {
		_ = try await call("scrobble", ["id": song.id, "time": "\(Int(time.timeIntervalSince1970 * 1000))", "submission": "true"])
	}
}
