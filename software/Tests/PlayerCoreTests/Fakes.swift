import Foundation
@testable import PlayerCore

/// A shelf with one book in two files, and one show.
actor FakeShelf: Shelf {
	static let book = SpokenID(item: "book")
	static let episode = SpokenID(item: "show", episode: "new")
	var places: [SpokenID: Place] = [book: Place(time: 90)]
	var saves: [Place] = []
	var isDown = false

	func set(_ place: Place?, in id: SpokenID) { places[id] = place }
	func setDown(_ down: Bool) { isDown = down }

	func started() -> [(SpokenID, Entry)] { [(Self.book, Entry(id: "book", title: "The Lighthouse", detail: "A. Keeper"))] }
	func books() throws -> [Entry] {
		if isDown { throw Trouble("Can't reach the shelf") }
		return (1...20).map { Entry(id: $0 == 1 ? "book" : "book\($0)", title: "Book \($0)") }
	}
	func shows() -> [Entry] { [Entry(id: "show", title: "Harbour News")] }
	func episodes(of show: String) -> [Entry] { [Entry(id: "new", title: "Fog", detail: "12 Dec", isNew: true), Entry(id: "old", title: "Rain", detail: "5 Dec")] }
	func open(_ id: SpokenID) throws -> Spoken {
		let parts = [0.0, 100].map { Spoken.Part(source: AudioSource(url: URL(string: "https://shelf.test/\(id.item)/\(Int($0))")!), start: $0) }
		let chapters = [("One", 0.0), ("Two", 80), ("Three", 150)].map { Spoken.Chapter(title: $0.0, start: $0.1) }
		return Spoken(id: id, title: "The Lighthouse", from: "A. Keeper", duration: 200, parts: parts, chapters: id.episode == nil ? chapters : [], place: places[id])
	}
	func place(in id: SpokenID) -> Place? { places[id] }
	func save(_ place: Place, in id: SpokenID, duration: Double) throws {
		if isDown { throw Trouble("Can't reach the shelf") }
		places[id] = place
		saves.append(place)
	}
}

actor FakeRecords: Records {
	static let songs = ["One", "Two", "Three"].map { Song(id: $0, title: $0, artist: "Band", duration: 100, type: "flac") }
	var plays: [String] = []

	func albums() -> [Entry] { [Entry(id: "album", title: "Blue Hour", detail: "Band")] }
	func artists() -> [Entry] { [Entry(id: "band", title: "Band")] }
	func albums(by artist: String) -> [Entry] { albums() }
	func playlists() -> [Entry] { [] }
	func songs(onAlbum album: String) -> [Song] { Self.songs }
	func songs(inPlaylist playlist: String) -> [Song] { [] }
	func starred() -> [Song] { [] }
	func source(of song: Song) -> AudioSource { AudioSource(url: URL(fileURLWithPath: "/songs/\(song.id)")) }
	func played(_ song: Song, at time: Date) { plays.append(song.id) }
}

@MainActor final class FakeOutput: AudioOutput {
	var source: AudioSource?
	var time: Double?
	var isPlaying = false
	var volume = 0.0
	var onEnd: (() -> Void)?
	var onFailure: ((String) -> Void)?

	func load(_ source: AudioSource, at time: Double) { (self.source, self.time, isPlaying) = (source, time, false) }
	func play() { isPlaying = true }
	func pause() { isPlaying = false }
	func seek(to time: Double) { self.time = time }
	func stop() { (source, time, isPlaying) = (nil, nil, false) }
	func samples(_ count: Int) -> (samples: [Float], rate: Double) { ([], 44100) }
}

@MainActor final class FakeClock { var time = Date(timeIntervalSince1970: 1_797_980_000) }

/// A player whose clock the test turns.
@MainActor final class Bench {
	let shelf = FakeShelf(), records = FakeRecords(), output = FakeOutput(), clock = FakeClock()
	let deck: Deck

	init() {
		let clock = clock
		deck = Deck(shelf: shelf, records: records, output: output) { clock.time }
	}

	/// Lets time pass, with the sound playing along.
	func pass(_ seconds: Double) {
		for _ in 0..<Int(seconds * 10) {
			clock.time += 0.1
			if output.isPlaying, let at = output.time { output.time = at + 0.1 }
			_ = deck.frame()
		}
	}

	func press(_ inputs: Deck.Input...) async {
		for input in inputs {
			clock.time += 0.2
			deck.input(input)
			await deck.settle()
		}
	}

	/// Chooses the row with this title in the current list.
	func choose(_ title: String) async {
		let level = deck.levels[deck.levels.count - 1]
		guard let index = level.rows.firstIndex(where: { $0.title == title }) else { fatalError("No row \(title) in \(level.rows.map(\.title))") }
		for _ in 0..<abs(index - level.selected) { await press(.turn(index > level.selected ? 1 : -1)) }
		await press(.push)
	}

	var titles: [String] { deck.levels[deck.levels.count - 1].rows.map(\.title) }
}
