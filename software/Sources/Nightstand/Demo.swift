import AVFoundation
import PlayerCore

/// A made-up library with sounds made on the spot, for trying the player without servers.
actor DemoLibrary: Shelf, Records {
	private struct Title { var id: String; var name: String; var from: String; var minutes: Double; var chapters: [String] = []; var pitch: Double }

	private let shelfBooks = [
		Title(id: "lighthouse", name: "The Lighthouse", from: "A. Keeper", minutes: 9, chapters: ["Arrival", "The First Night", "Letters", "A Light on the Water", "The Storm", "Morning"], pitch: 110),
		Title(id: "tiefe", name: "Größe und Tiefe", from: "B. Sailor", minutes: 6, chapters: ["Ebbe", "Flut"], pitch: 98),
		Title(id: "winter", name: "A Very Long Winter in the Small Harbour Town", from: "C. Frost", minutes: 8, chapters: ["November", "December", "January", "February"], pitch: 123),
		Title(id: "atlas", name: "The Atlas Room", from: "D. Mapes", minutes: 5, pitch: 131),
		Title(id: "salt", name: "Salt and Paper", from: "E. Quill", minutes: 5, pitch: 104),
	]
	private let podcasts: [(id: String, name: String, episodes: [Title])] = [
		("harbour", "Harbour News", [
			Title(id: "fog", name: "Fog warning", from: "22 Dec", minutes: 4, pitch: 147),
			Title(id: "boats", name: "The new boats are in, and nobody knows where to put them", from: "15 Dec", minutes: 5, pitch: 139),
			Title(id: "rain", name: "Rain, mostly", from: "8 Dec", minutes: 4, pitch: 156),
		]),
		("static", "Static Between Stations", [Title(id: "one", name: "1998", from: "19 Dec", minutes: 6, pitch: 165)]),
	]
	private let records: [(id: String, name: String, artist: String, songs: [(name: String, seconds: Double, pitch: Double)])] = [
		("late", "Late Train", "Blue Hour", [("First Light", 75, 220), ("Signal", 64, 262), ("Window Seat", 82, 196), ("Home Again", 70, 247)]),
		("neon", "Neon", "Night Shift", [("Corner Shop", 66, 294), ("Vending Machine", 58, 330), ("Closing Time", 73, 233)]),
	]
	private var places: [SpokenID: Place] = [SpokenID(item: "lighthouse"): Place(time: 192), SpokenID(item: "harbour", episode: "boats"): Place(time: 61)]
	private var last = [SpokenID(item: "lighthouse"), SpokenID(item: "harbour", episode: "boats")]
	private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nightstand-demo")

	private func find(_ id: SpokenID) -> (title: Title, from: String)? {
		if let episode = id.episode {
			guard let show = podcasts.first(where: { $0.id == id.item }), let title = show.episodes.first(where: { $0.id == episode }) else { return nil }
			return (title, show.name)
		}
		return shelfBooks.first { $0.id == id.item }.map { ($0, $0.from) }
	}

	func started() -> [(SpokenID, Entry)] {
		last.compactMap { id in find(id).map { (id, Entry(id: $0.title.id, title: $0.title.name, detail: $0.from)) } }
	}

	func books() -> [Entry] { shelfBooks.map { Entry(id: $0.id, title: $0.name, detail: $0.from) } }
	func shows() -> [Entry] { podcasts.map { Entry(id: $0.id, title: $0.name) } }
	func episodes(of show: String) -> [Entry] {
		(podcasts.first { $0.id == show }?.episodes ?? []).map {
			Entry(id: $0.id, title: $0.name, detail: $0.from, isNew: places[SpokenID(item: show, episode: $0.id)] == nil)
		}
	}

	func open(_ id: SpokenID) throws -> Spoken {
		guard let (title, from) = find(id) else { throw Trouble("Not in the demo") }
		let duration = title.minutes * 60
		let chapters = title.chapters.enumerated().map { Spoken.Chapter(title: $1, start: duration * Double($0) / Double(title.chapters.count)) }
		return Spoken(id: id, title: title.name, from: from, duration: duration, parts: [.init(source: try sound(title.id, duration, title.pitch), start: 0)], chapters: chapters, place: places[id])
	}

	func place(in id: SpokenID) -> Place? { places[id] }
	func save(_ place: Place, in id: SpokenID, duration: Double) {
		places[id] = place
		last.removeAll { $0 == id }
		if !place.finished { last.insert(id, at: 0) }
	}

	func albums() -> [Entry] { records.map { Entry(id: $0.id, title: $0.name, detail: $0.artist) } }
	func artists() -> [Entry] { records.map { Entry(id: $0.id, title: $0.artist) } }
	func albums(by artist: String) -> [Entry] { records.filter { $0.id == artist }.map { Entry(id: $0.id, title: $0.name) } }
	func playlists() -> [Entry] { [Entry(id: "neon", title: "Evening")] }
	func songs(inPlaylist playlist: String) -> [Song] { songs(onAlbum: playlist) }
	func starred() -> [Song] { songs(onAlbum: "late").suffix(2) }
	func songs(onAlbum album: String) -> [Song] {
		guard let record = records.first(where: { $0.id == album }) else { return [] }
		return record.songs.map { Song(id: $0.name, title: $0.name, artist: record.artist, duration: $0.seconds, type: "wav") }
	}
	func source(of song: Song) throws -> AudioSource {
		try sound(song.id, song.duration, records.flatMap(\.songs).first { $0.name == song.id }?.pitch ?? 220)
	}
	func played(_ song: Song, at time: Date) {}

	/// A slow tune over a chord, as a WAV file.
	private func sound(_ name: String, _ seconds: Double, _ pitch: Double) throws -> AudioSource {
		let file = folder.appendingPathComponent("\(name).wav")
		if FileManager.default.fileExists(atPath: file.path) { return AudioSource(url: file) }
		let rate = 22050, count = Int(seconds * Double(rate))
		let scale = [1.0, 1.125, 1.25, 1.5, 1.667, 2, 2.25, 2.5]
		var random = SystemRandomNumberGenerator()
		let notes = (0...Int(seconds * 4)).map { _ in pitch * 2 * scale.randomElement(using: &random)! }
		var samples = [Int16](repeating: 0, count: count)
		for i in samples.indices {
			let t = Double(i) / Double(rate), beat = t * 4, note = notes[Int(beat)], since = beat - beat.rounded(.down)
			var value = 0.0
			for overtone in 1...5 { value += sin(2 * .pi * note * Double(overtone) * t) * exp(-since * 3 * Double(overtone).squareRoot()) / Double(overtone) * 0.2 }
			for (part, ratio) in [0.5, 0.75, 1.25].enumerated() { value += sin(2 * .pi * pitch * ratio * t) * 0.08 * (1 + 0.5 * sin(t * (0.7 + Double(part) * 0.3))) }
			if since < 0.12, Int(beat) % 2 == 0 { value += Double.random(in: -0.12...0.12, using: &random) * (1 - since / 0.12) }
			samples[i] = Int16(max(-1, min(1, value * 0.8)) * 32000)
		}
		var data = Data()
		func put(_ text: String) { data.append(contentsOf: text.utf8) }
		func put<T: FixedWidthInteger>(_ number: T) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
		put("RIFF"); put(UInt32(36 + count * 2)); put("WAVEfmt "); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
		put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16)); put("data"); put(UInt32(count * 2))
		samples.withUnsafeBytes { data.append(contentsOf: $0) }
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try data.write(to: file)
		return AudioSource(url: file)
	}
}

/// Plays the demo's files without a sound: time passes, and the analyser sees what would be heard.
@MainActor final class MuteSpeaker: AudioOutput {
	var volume = 0.0
	var onEnd: (() -> Void)?
	var onFailure: ((String) -> Void)?
	private var sound: AVAudioPCMBuffer?
	private var place = 0.0
	private var playingSince: Date?
	private var end: Timer?

	func load(_ source: AudioSource, at time: Double) {
		stop()
		guard let file = try? AVAudioFile(forReading: source.url),
		      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
		      (try? file.read(into: buffer)) != nil else { onFailure?("Can't play this"); return }
		(sound, place) = (buffer, time)
	}

	var time: Double? { sound == nil ? nil : place + (playingSince.map { Date().timeIntervalSince($0) } ?? 0) }

	func play() {
		guard let sound, playingSince == nil else { return }
		playingSince = Date()
		let left = Double(sound.frameLength) / sound.format.sampleRate - place
		end = Timer.scheduledTimer(withTimeInterval: max(0, left), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.onEnd?() } }
	}

	func pause() {
		place = time ?? 0
		playingSince = nil
		end?.invalidate()
	}

	func seek(to time: Double) {
		let wasPlaying = playingSince != nil
		pause()
		place = time
		if wasPlaying { play() }
	}

	func stop() {
		pause()
		sound = nil
	}

	func samples(_ count: Int) -> (samples: [Float], rate: Double) {
		guard let sound, let time, let data = sound.floatChannelData?[0] else { return ([], 44100) }
		let end = min(Int(sound.frameLength), Int(time * sound.format.sampleRate))
		return ((max(0, end - count)..<end).map { data[$0] }, sound.format.sampleRate)
	}
}
