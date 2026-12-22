import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Books and podcasts from an Audiobookshelf server, signed in with an API key (2.26 and later).
public struct Audiobookshelf: Shelf {
	private let address: URL
	private let apiKey: String

	public init(address: String, apiKey: String) throws {
		self.address = try serverAddress(address)
		self.apiKey = apiKey
	}

	private var headers: [String: String] { ["Authorization": "Bearer \(apiKey)"] }

	/// Nil when the server has nothing there.
	private func call(_ path: String, _ query: [String: String] = [:], patch body: [String: Any]? = nil) async throws -> Data? {
		var components = URLComponents(url: address.appendingPathComponent("api/\(path)"), resolvingAgainstBaseURL: false)!
		if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0, value: $1) } }
		var request = URLRequest(url: components.url!)
		request.allHTTPHeaderFields = headers
		if let body {
			request.httpMethod = "PATCH"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.httpBody = try JSONSerialization.data(withJSONObject: body)
		}
		let (data, status) = try await HTTP.data(request)
		switch status {
		case 200..<300: return data
		case 404: return nil
		case 401, 403: throw Trouble("Audiobookshelf refused the API key")
		default: throw Trouble("Audiobookshelf answered \(status)")
		}
	}

	private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:], as type: T.Type = T.self) async throws -> T {
		guard let data = try await call(path, query) else { throw Trouble("Audiobookshelf no longer has this") }
		guard let answer = try? JSONDecoder().decode(type, from: data) else { throw Trouble("This isn't an Audiobookshelf server") }
		return answer
	}

	// MARK: - What the server answers

	private struct Item: Decodable {
		var id: String
		var isMissing: Bool?
		var isInvalid: Bool?
		var media: Media
		/// In the list of what you're in the middle of: the episode it is about.
		var recentEpisode: Episode?
	}

	private struct Media: Decodable {
		var metadata: Metadata
		var duration: Double?
		var audioFiles: [AudioFile]?
		var numAudioFiles: Int?
		var chapters: [Chapter]?
		var episodes: [Episode]?

		struct Metadata: Decodable {
			var title: String?
			var authorName: String?
			var author: String?
		}
	}

	private struct AudioFile: Decodable {
		var index: Int?
		var ino: String
		var duration: Double?
		var exclude: Bool?
	}

	private struct Chapter: Decodable {
		var start: Double
		var title: String?
	}

	private struct Episode: Decodable {
		var id: String
		var title: String?
		var publishedAt: Double?
		var audioFile: AudioFile?
		var chapters: [Chapter]?
	}

	private struct Progress: Decodable {
		var libraryItemId: String?
		var episodeId: String?
		var currentTime: Double?
		var isFinished: Bool?

		var place: Place { Place(time: currentTime ?? 0, finished: isFinished ?? false) }
	}

	private struct Me: Decodable {
		var username: String
		var mediaProgress: [Progress]?
	}

	// MARK: - Shelf

	/// Whose key it is.
	public func username() async throws -> String { try await get("me", as: Me.self).username }

	public func started() async throws -> [(SpokenID, Entry)] {
		struct Answer: Decodable { var libraryItems: [Item] }
		return try await get("me/items-in-progress", ["limit": "30"], as: Answer.self).libraryItems.compactMap { item in
			guard item.isMissing != true, item.isInvalid != true else { return nil }
			if let episode = item.recentEpisode {
				let id = SpokenID(item: item.id, episode: episode.id)
				return (id, Entry(id: episode.id, title: Self.title(episode.title), detail: item.media.metadata.title ?? ""))
			}
			guard item.media.numAudioFiles != 0 else { return nil }
			return (SpokenID(item: item.id), Self.book(item))
		}
	}

	public func books() async throws -> [Entry] {
		try await items("book").filter { $0.media.numAudioFiles != 0 }.map(Self.book)
	}

	public func shows() async throws -> [Entry] {
		try await items("podcast").map { Entry(id: $0.id, title: Self.title($0.media.metadata.title)) }
	}

	private func items(_ kind: String) async throws -> [Item] {
		struct Libraries: Decodable { var libraries: [Library]; struct Library: Decodable { var id: String; var mediaType: String } }
		struct Answer: Decodable { var results: [Item] }
		var items: [Item] = []
		for library in try await get("libraries", as: Libraries.self).libraries where library.mediaType == kind {
			items += try await get("libraries/\(library.id)/items", ["limit": "0", "minified": "1"], as: Answer.self).results
		}
		return items.filter { $0.isMissing != true && $0.isInvalid != true }
			.sorted { Self.title($0.media.metadata.title).localizedStandardCompare(Self.title($1.media.metadata.title)) == .orderedAscending }
	}

	public func episodes(of show: String) async throws -> [Entry] {
		async let me = get("me", as: Me.self)
		let item = try await get("items/\(show)", ["expanded": "1"], as: Item.self)
		let progress = try await me.mediaProgress ?? []
		let begun = Set(progress.filter { $0.libraryItemId == show && ($0.isFinished == true || ($0.currentTime ?? 0) > 0) }.compactMap(\.episodeId))
		return (item.media.episodes ?? []).filter { $0.audioFile != nil }
			.sorted { ($0.publishedAt ?? 0) > ($1.publishedAt ?? 0) }
			.map { episode in
				let day = episode.publishedAt.map { Text.day(Date(timeIntervalSince1970: $0 / 1000)) } ?? ""
				return Entry(id: episode.id, title: Self.title(episode.title), detail: day, isNew: !begun.contains(episode.id))
			}
	}

	public func open(_ id: SpokenID) async throws -> Spoken {
		async let place = place(in: id)
		let item = try await get("items/\(id.item)", ["expanded": "1"], as: Item.self)
		var files: [AudioFile]
		var chapters: [Chapter]
		var title = item.media.metadata.title
		var from = item.media.metadata.authorName ?? item.media.metadata.author ?? ""
		if let wanted = id.episode {
			guard let episode = item.media.episodes?.first(where: { $0.id == wanted }), let file = episode.audioFile else { throw Trouble("Audiobookshelf no longer has this") }
			(files, chapters, from, title) = ([file], episode.chapters ?? [], title ?? "", episode.title)
		} else {
			files = (item.media.audioFiles ?? []).filter { $0.exclude != true }.sorted { ($0.index ?? 0) < ($1.index ?? 0) }
			chapters = item.media.chapters ?? []
		}
		guard !files.isEmpty else { throw Trouble("There's no sound in this one") }
		var parts: [Spoken.Part] = []
		var start = 0.0
		for file in files {
			let url = address.appendingPathComponent("api/items/\(id.item)/file/\(file.ino)")
			parts.append(.init(source: AudioSource(url: url, headers: headers), start: start))
			start += file.duration ?? 0
		}
		return Spoken(
			id: id, title: Self.title(title), from: from, duration: start, parts: parts,
			chapters: chapters.enumerated().map { .init(title: $1.title?.nonEmpty ?? "Chapter \($0 + 1)", start: $1.start) },
			place: try await place
		)
	}

	public func place(in id: SpokenID) async throws -> Place? {
		guard let data = try await call(Self.progressPath(id)) else { return nil }
		guard let progress = try? JSONDecoder().decode(Progress.self, from: data) else { throw Trouble("This isn't an Audiobookshelf server") }
		return progress.place
	}

	public func save(_ place: Place, in id: SpokenID, duration: Double) async throws {
		let part = place.finished ? 1 : duration > 0 ? min(1, place.time / duration) : 0
		_ = try await call(Self.progressPath(id), patch: ["currentTime": place.time, "duration": duration, "progress": part, "isFinished": place.finished])
	}

	private static func progressPath(_ id: SpokenID) -> String { "me/progress/\(id.item)" + (id.episode.map { "/\($0)" } ?? "") }
	private static func title(_ title: String?) -> String { title?.nonEmpty ?? "Untitled" }
	private static func book(_ item: Item) -> Entry {
		Entry(id: item.id, title: title(item.media.metadata.title), detail: item.media.metadata.authorName ?? "")
	}
}
