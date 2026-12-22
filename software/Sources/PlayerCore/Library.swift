import Foundation

/// A line in a list: a book, a show, an episode, an album, an artist or a playlist.
public struct Entry: Equatable, Sendable {
	public var id: String
	public var title: String
	/// What stands at the right: an author, a date, a length.
	public var detail: String
	/// Not listened to yet.
	public var isNew: Bool

	public init(id: String, title: String, detail: String = "", isNew: Bool = false) {
		self.id = id
		self.title = title
		self.detail = detail
		self.isNew = isNew
	}
}

/// Where a sound is: a file, or an address with the headers it asks for.
public struct AudioSource: Equatable, Sendable {
	public var url: URL
	public var headers: [String: String]

	public init(url: URL, headers: [String: String] = [:]) {
		self.url = url
		self.headers = headers
	}
}

/// A book, or with an episode, an episode of a show.
public struct SpokenID: Hashable, Sendable {
	public var item: String
	public var episode: String?

	public init(item: String, episode: String? = nil) {
		self.item = item
		self.episode = episode
	}
}

/// A book or episode, ready to play.
public struct Spoken: Equatable, Sendable {
	/// One of its files, and where in the whole it starts.
	public struct Part: Equatable, Sendable {
		public var source: AudioSource
		public var start: Double
		public init(source: AudioSource, start: Double) { self.source = source; self.start = start }
	}

	public struct Chapter: Equatable, Sendable {
		public var title: String
		public var start: Double
		public init(title: String, start: Double) { self.title = title; self.start = start }
	}

	public var id: SpokenID
	public var title: String
	/// The author, or the show.
	public var from: String
	public var duration: Double
	public var parts: [Part]
	public var chapters: [Chapter]
	public var place: Place?

	public init(id: SpokenID, title: String, from: String, duration: Double, parts: [Part], chapters: [Chapter] = [], place: Place? = nil) {
		self.id = id
		self.title = title
		self.from = from
		self.duration = duration
		self.parts = parts
		self.chapters = chapters
		self.place = place
	}
}

/// How far you are in a book or episode, in seconds.
public struct Place: Equatable, Sendable {
	public var time: Double
	public var finished: Bool

	public init(time: Double, finished: Bool = false) {
		self.time = time
		self.finished = finished
	}
}

public struct Song: Equatable, Sendable {
	public var id: String
	public var title: String
	public var artist: String
	public var duration: Double
	/// The file's type, such as "flac".
	public var type: String

	public init(id: String, title: String, artist: String, duration: Double, type: String) {
		self.id = id
		self.title = title
		self.artist = artist
		self.duration = duration
		self.type = type
	}
}

/// Books and podcasts, and where you are in them.
public protocol Shelf: Sendable {
	/// What you're in the middle of, last played first.
	func started() async throws -> [(SpokenID, Entry)]
	func books() async throws -> [Entry]
	func shows() async throws -> [Entry]
	/// A show's episodes, newest first.
	func episodes(of show: String) async throws -> [Entry]
	func open(_ id: SpokenID) async throws -> Spoken
	/// Where you are now, or nil when you haven't started.
	func place(in id: SpokenID) async throws -> Place?
	func save(_ place: Place, in id: SpokenID, duration: Double) async throws
}

/// Music.
public protocol Records: Sendable {
	func albums() async throws -> [Entry]
	func artists() async throws -> [Entry]
	func albums(by artist: String) async throws -> [Entry]
	func playlists() async throws -> [Entry]
	func songs(onAlbum album: String) async throws -> [Song]
	func songs(inPlaylist playlist: String) async throws -> [Song]
	func starred() async throws -> [Song]
	/// Makes a song ready to play.
	func source(of song: Song) async throws -> AudioSource
	/// Counts a play that began at `time`.
	func played(_ song: Song, at time: Date) async throws
}

/// What makes the sound. It plays one source at a time.
@MainActor public protocol AudioOutput: AnyObject {
	func load(_ source: AudioSource, at time: Double)
	func play()
	func pause()
	func seek(to time: Double)
	func stop()
	/// Where it is in the source, once that has loaded.
	var time: Double? { get }
	/// 0 to 1.
	var volume: Double { get set }
	/// The source played to its end.
	var onEnd: (() -> Void)? { get set }
	var onFailure: ((String) -> Void)? { get set }
	/// The latest sound, for the spectrum analyser.
	func samples(_ count: Int) -> (samples: [Float], rate: Double)
}
