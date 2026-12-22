import Foundation
import Testing
@testable import PlayerCore

private func setting(_ name: String) -> String? { ProcessInfo.processInfo.environment[name] }

/// Against a running server, given by address and API key. They change your place and count plays,
/// so give them a server for testing, with a book, a podcast and an album.
@Suite(.enabled(if: setting("ABS_ADDRESS") != nil)) struct AudiobookshelfTests {
	let shelf = try! Audiobookshelf(address: setting("ABS_ADDRESS")!, apiKey: setting("ABS_KEY") ?? "")

	@Test func playsABook() async throws {
		#expect(try await !shelf.username().isEmpty)
		for entry in try await shelf.books() {
			let id = SpokenID(item: entry.id)
			let book = try await shelf.open(id)
			#expect(book.title == entry.title && book.duration > 0)
			#expect(book.parts.first?.start == 0 && book.parts.map(\.start) == book.parts.map(\.start).sorted())
			for part in book.parts {
				var request = URLRequest(url: part.source.url)
				request.allHTTPHeaderFields = part.source.headers.merging(["Range": "bytes=0-99"]) { $1 }
				let (data, response) = try await URLSession.shared.data(for: request)
				#expect((response as? HTTPURLResponse)?.statusCode == 206 && data.count == 100)
			}
			try await shelf.save(Place(time: 12), in: id, duration: book.duration)
			#expect(try await shelf.place(in: id) == Place(time: 12))
			#expect(try await shelf.started().contains { $0.0 == id && $0.1 == entry })
			try await shelf.save(Place(time: book.duration, finished: true), in: id, duration: book.duration)
			#expect(try await shelf.place(in: id)?.finished == true)
			try await shelf.save(Place(time: 0), in: id, duration: book.duration)
			#expect(try await shelf.place(in: id) == Place(time: 0))
		}
	}

	@Test func playsAnEpisode() async throws {
		let show = try #require(try await shelf.shows().first)
		let episode = try #require(try await shelf.episodes(of: show.id).first)
		let id = SpokenID(item: show.id, episode: episode.id)
		let spoken = try await shelf.open(id)
		#expect(spoken.title == episode.title && spoken.from == show.title && spoken.parts.count == 1)
		try await shelf.save(Place(time: 5), in: id, duration: spoken.duration)
		#expect(try await shelf.episodes(of: show.id).first?.isNew == false)
		#expect(try await shelf.started().contains { $0.0 == id })
	}

	@Test func refusesAWrongKey() async throws {
		let other = try Audiobookshelf(address: setting("ABS_ADDRESS")!, apiKey: "wrong")
		await #expect(throws: Trouble("Audiobookshelf refused the API key")) { try await other.books() }
	}
}

@Suite(.enabled(if: setting("NAVIDROME_ADDRESS") != nil)) struct NavidromeTests {
	let records = try! Navidrome(address: setting("NAVIDROME_ADDRESS")!, apiKey: setting("NAVIDROME_KEY") ?? "", cache: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

	@Test func playsAnAlbum() async throws {
		#expect(try await !records.username().isEmpty)
		let album = try #require(try await records.albums().first)
		let song = try #require(try await records.songs(onAlbum: album.id).first)
		let file = try await records.source(of: song).url
		#expect(try Data(contentsOf: file).count > 1000)
		try await records.played(song, at: Date())
	}

	@Test func listsArtistsAndPlaylists() async throws {
		let artist = try #require(try await records.artists().first)
		#expect(try await !records.albums(by: artist.id).isEmpty)
		for playlist in try await records.playlists() { #expect(try await !records.songs(inPlaylist: playlist.id).isEmpty) }
		_ = try await records.starred()
	}

	@Test func refusesAWrongKey() async throws {
		let other = try Navidrome(address: setting("NAVIDROME_ADDRESS")!, apiKey: "wrong", cache: FileManager.default.temporaryDirectory)
		await #expect(throws: Trouble("Navidrome refused the API key")) { try await other.albums() }
	}
}
