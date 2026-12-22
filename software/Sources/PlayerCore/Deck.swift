import Foundation

/// The player: its menus, what the knob does in them, and what's playing. The box around it calls
/// `input` when the knob moves and shows a `frame` many times a second.
@MainActor public final class Deck {
	public enum Input: Equatable, Sendable {
		/// Clicks of the knob, clockwise above zero.
		case turn(Int)
		case push
		case hold
		/// The same clicks, with the knob pushed in.
		case pushedTurn(Int)
	}

	/// What the display shows. At brightness 0 it's dark.
	public struct Frame: Equatable, Sendable {
		public var dots: Dots
		public var brightness: Double
	}

	/// The servers. Nil until they are connected.
	public var shelf: Shelf? { didSet { goHome() } }
	public var records: Records? { didSet { goHome() } }

	private let output: AudioOutput
	private let now: () -> Date

	public init(shelf: Shelf? = nil, records: Records? = nil, output: AudioOutput, volume: Int = 20, now: @escaping () -> Date = Date.init) {
		self.shelf = shelf
		self.records = records
		self.output = output
		self.now = now
		self.volume = min(Self.loudest, max(0, volume))
		touched = now()
		ticked = touched
		levels = [Level(rows: home(), since: touched)]
		output.onEnd = { [weak self] in self?.sourceEnded() }
		output.onFailure = { [weak self] in self?.failed($0) }
		applyVolume()
	}

	// MARK: - Menus

	struct Row {
		var title: String
		var detail = ""
		var isNew = false
		var act: @MainActor () async throws -> Step
	}

	/// What choosing a row leads to.
	enum Step {
		case list([Row], selected: Int = 0)
		case playing
		/// The list has done its job: on to what's playing, or back.
		case done
	}

	struct Level {
		var rows: [Row]
		var selected = 0
		/// When the selected row became it, for running its text.
		var since: Date
	}

	enum Screen { case menu, playing }

	private(set) var levels: [Level] = []
	private(set) var screen = Screen.menu
	/// Set while a chosen row's answer is awaited.
	private(set) var waitingSince: Date?
	private(set) var message: (text: String, until: Date)?
	private var waiting: Task<Void, Never>?
	private var touched: Date
	private var lastTurn = Date.distantPast

	private func home() -> [Row] {
		var rows: [Row] = []
		if session != nil { rows.append(Row(title: "Now playing") { .playing }) }
		rows.append(Row(title: "Continue listening") { [unowned self] in
			.list(try await books().started().map { id, entry in row(entry, playing: id) })
		})
		rows.append(Row(title: "Podcasts") { [unowned self] in
			.list(try await books().shows().map { show in
				Row(title: show.title) { [unowned self] in
					.list(try await books().episodes(of: show.id).map { row($0, playing: SpokenID(item: show.id, episode: $0.id)) })
				}
			})
		})
		rows.append(Row(title: "Books") { [unowned self] in
			.list(try await books().books().map { row($0, playing: SpokenID(item: $0.id)) })
		})
		rows.append(Row(title: "Music") { [unowned self] in .list(music()) })
		if let spoken = session?.spoken, spoken.chapters.count > 1 {
			rows.append(Row(title: "Chapters") { [unowned self] in
				.list(spoken.chapters.map { chapter in
					Row(title: chapter.title, detail: Text.time(chapter.start)) { [unowned self] in
						jump(to: chapter.start)
						return .done
					}
				}, selected: spoken.chapter(at: position) ?? 0)
			})
		}
		rows.append(Row(title: "Sleep timer") { [unowned self] in .list(sleepChoices()) })
		return rows
	}

	private func music() -> [Row] {
		func albums(_ entries: [Entry]) -> [Row] {
			entries.map { album in
				Row(title: album.title, detail: album.detail) { [unowned self] in .list(songs(try await music().songs(onAlbum: album.id))) }
			}
		}
		return [
			Row(title: "Albums") { [unowned self] in .list(albums(try await music().albums())) },
			Row(title: "Artists") { [unowned self] in
				.list(try await music().artists().map { artist in
					Row(title: artist.title) { [unowned self] in .list(albums(try await music().albums(by: artist.id))) }
				})
			},
			Row(title: "Playlists") { [unowned self] in
				.list(try await music().playlists().map { playlist in
					Row(title: playlist.title) { [unowned self] in .list(songs(try await music().songs(inPlaylist: playlist.id))) }
				})
			},
			Row(title: "Starred") { [unowned self] in .list(songs(try await music().starred())) },
		]
	}

	private func songs(_ songs: [Song]) -> [Row] {
		songs.indices.map { index in
			Row(title: songs[index].title, detail: Text.time(songs[index].duration)) { [unowned self] in
				try await play(songs, at: index)
				return .playing
			}
		}
	}

	private func row(_ entry: Entry, playing id: SpokenID) -> Row {
		Row(title: entry.title, detail: entry.detail, isNew: entry.isNew) { [unowned self] in
			try await play(id)
			return .playing
		}
	}

	private func books() throws -> Shelf {
		guard let shelf else { throw Trouble("Audiobookshelf isn't connected yet") }
		return shelf
	}

	private func music() throws -> Records {
		guard let records else { throw Trouble("Navidrome isn't connected yet") }
		return records
	}

	/// Starts the menus over, when what they list is from another server.
	private func goHome() {
		stopWaiting()
		levels = [Level(rows: home(), since: now())]
		screen = .menu
	}

	/// The first menu depends on what's playing. Its selected row stays selected.
	private func renewHome() {
		guard !levels.isEmpty else { return }
		let title = levels[0].rows[levels[0].selected].title
		levels[0].rows = home()
		levels[0].selected = levels[0].rows.firstIndex { $0.title == title } ?? 0
	}

	private func choose(_ row: Row) {
		guard waiting == nil else { return }
		waitingSince = now()
		waiting = Task {
			do {
				let step = try await row.act()
				guard !Task.isCancelled else { return }
				follow(step)
			} catch is CancellationError {
				return
			} catch {
				guard !Task.isCancelled else { return }
				say(error.localizedDescription)
			}
			(waiting, waitingSince) = (nil, nil)
		}
	}

	private func follow(_ step: Step) {
		switch step {
		case .list(let rows, _) where rows.isEmpty: say("Nothing here")
		case .list(let rows, let selected): levels.append(Level(rows: rows, selected: selected, since: now()))
		case .playing: screen = .playing
		case .done:
			levels.removeLast()
			if session != nil { screen = .playing }
		}
	}

	private func stopWaiting() {
		waiting?.cancel()
		(waiting, waitingSince) = (nil, nil)
	}

	private func say(_ text: String) { message = (text, now().addingTimeInterval(4)) }

	/// Whether turning moves through a list, rather than changing the volume.
	public var isInMenu: Bool { screen == .menu }

	// MARK: - The knob

	public func input(_ input: Input) {
		let hidden = brightness == 0 || isStandingBy
		touched = now()
		isAsleep = false
		// The first touch of a dark display only lights it: you can't see what else it would do.
		if hidden { return }
		if message != nil { message = nil; return }
		switch (screen, input) {
		case (.menu, .turn(let clicks)), (.menu, .pushedTurn(let clicks)): scroll(clicks)
		case (.menu, .push):
			let level = levels[levels.count - 1]
			choose(level.rows[level.selected])
		case (.menu, .hold):
			if waiting != nil { stopWaiting() } else if levels.count > 1 { levels.removeLast() } else if session != nil { screen = .playing }
		case (.playing, .turn(let clicks)):
			volume = min(Self.loudest, max(0, volume + clicks))
			volumeShownUntil = now().addingTimeInterval(1.8)
			applyVolume()
		case (.playing, .push): togglePause()
		case (.playing, .pushedTurn(let clicks)): skip(clicks)
		case (.playing, .hold): screen = .menu
		}
	}

	/// Quick turns move further in a long list.
	private func scroll(_ clicks: Int) {
		guard waiting == nil, clicks != 0 else { return }
		let count = levels[levels.count - 1].rows.count
		let pause = now().timeIntervalSince(lastTurn) / Double(abs(clicks))
		let stride = count < 15 || pause > 0.08 ? 1 : pause > 0.04 ? 2 : 4
		lastTurn = now()
		let next = min(count - 1, max(0, levels[levels.count - 1].selected + clicks * stride))
		guard next != levels[levels.count - 1].selected else { return }
		levels[levels.count - 1].selected = next
		levels[levels.count - 1].since = now()
	}

	// MARK: - Volume

	public static let loudest = 50
	public private(set) var volume: Int
	private(set) var volumeShownUntil = Date.distantPast
	/// Falls from 1 as the sleep timer runs out.
	private var fade = 1.0

	private func applyVolume() {
		// Squared, so each click sounds like the same step.
		output.volume = pow(Double(volume) / Double(Self.loudest), 2) * fade
	}

	// MARK: - Playing

	struct Session {
		enum Queue { case spoken(Spoken, part: Int), songs([Song], at: Int) }
		var queue: Queue
		var isPaused = false
		var pausedAt: Date?
		/// When the title appeared, for running it.
		var since: Date
		/// Where it's meant to be until the sound has loaded.
		var start = 0.0
		/// This play of the song has been counted.
		var isCounted = false
		/// Tells one song's loading from the next one's.
		var load = 0

		var spoken: Spoken? { if case .spoken(let spoken, _) = queue { spoken } else { nil } }
		var song: Song? { if case .songs(let songs, let at) = queue { songs[at] } else { nil } }
	}

	private(set) var session: Session?
	/// Asking a server how to go on: where you are now, or for the next song.
	private var preparing: Task<Void, Never>?

	var duration: Double { session?.spoken?.duration ?? session?.song?.duration ?? 0 }

	/// Where it is in the whole book, episode or song.
	var position: Double {
		guard let session else { return 0 }
		guard let time = output.time else { return session.start }
		if case .spoken(let spoken, let part) = session.queue { return spoken.parts[part].start + time }
		return time
	}

	private func play(_ id: SpokenID) async throws {
		if session?.spoken?.id == id {
			if session?.isPaused == true { togglePause() }
			return
		}
		let spoken = try await books().open(id)
		try Task.checkCancellation()
		stop()
		let place = spoken.place.flatMap { $0.finished || $0.time > spoken.duration - 5 ? nil : $0.time } ?? 0
		session = Session(queue: .spoken(spoken, part: 0), since: now())
		saved[id] = place
		start(at: place)
		renewHome()
	}

	private func play(_ songs: [Song], at index: Int) async throws {
		let source = try await music().source(of: songs[index])
		try Task.checkCancellation()
		stop()
		session = Session(queue: .songs(songs, at: index), since: now())
		load(source, at: 0)
		fetchNext()
		renewHome()
	}

	private func load(_ source: AudioSource, at time: Double) {
		output.load(source, at: time)
		if session?.isPaused == false { output.play() }
	}

	/// Plays a book or episode from a place in the whole of it.
	private func start(at time: Double) {
		guard let spoken = session?.spoken else { return }
		let part = spoken.parts.lastIndex { $0.start <= time } ?? 0
		if case .spoken(_, part) = session?.queue, output.time != nil {
			output.seek(to: time - spoken.parts[part].start)
			if session?.isPaused == false { output.play() }
		} else {
			session?.queue = .spoken(spoken, part: part)
			load(spoken.parts[part].source, at: time - spoken.parts[part].start)
		}
		session?.start = time
		noted = now()
		if case .place = sleep { sleep = .place(spoken.chapterEnd(after: time)) }
	}

	private func togglePause() {
		guard var next = session else { return }
		next.isPaused.toggle()
		let pausedAt = next.pausedAt
		next.pausedAt = next.isPaused ? now() : nil
		session = next
		if next.isPaused {
			output.pause()
			note()
		} else if let id = next.spoken?.id, let pausedAt, now().timeIntervalSince(pausedAt) > 60 {
			// You may have listened on elsewhere in the meantime.
			preparing = Task {
				let place = try? await shelf?.place(in: id)
				guard session?.spoken?.id == id, session?.isPaused == false else { return }
				if let place, !place.finished, abs(place.time - (saved[id] ?? place.time)) > 5 {
					saved[id] = place.time
					start(at: place.time)
				} else {
					resume()
				}
			}
		} else {
			resume()
		}
	}

	private func resume() {
		if output.time != nil { output.play() } else if let start = session?.start, session?.spoken != nil { self.start(at: start) } else { loadSong() }
	}

	/// Notes where you are and takes it off.
	private func stop() {
		note()
		output.stop()
		session = nil
		seek = nil
	}

	private func finish() {
		output.stop()
		session = nil
		seek = nil
		renewHome()
		screen = .menu
	}

	private func sourceEnded() {
		guard let session else { return }
		switch session.queue {
		case .spoken(let spoken, let part) where part + 1 < spoken.parts.count:
			start(at: spoken.parts[part + 1].start)
		case .spoken(let spoken, _):
			note(Place(time: spoken.duration, finished: true), in: spoken)
			finish()
			if case .place = sleep { fallAsleep() }
		case .songs(let songs, let at):
			countPlay(always: true)
			if case .song = sleep {
				finish()
				fallAsleep()
			} else if at + 1 < songs.count {
				change(to: at + 1)
			} else {
				finish()
			}
		}
	}

	private func failed(_ text: String) {
		guard session != nil else { return }
		// Trying again starts from here.
		let place = position
		session?.start = place
		session?.isPaused = true
		session?.pausedAt = now()
		output.stop()
		say(text)
	}

	// MARK: Skipping

	/// Where a skip will land once the knob rests.
	private(set) var seek: (time: Double, at: Date)?
	private static let step = 30.0

	/// Half minutes in a book or episode, songs in a list of them.
	private func skip(_ clicks: Int) {
		guard let session, clicks != 0 else { return }
		switch session.queue {
		case .spoken(let spoken, _):
			let time = (seek?.time ?? position) + Double(clicks) * Self.step
			seek = (min(max(0, spoken.duration - 5), max(0, time)), now().addingTimeInterval(0.6))
		case .songs(let songs, let at):
			// Back first returns to the song's start, as on any player.
			if clicks < 0, position > 4 { output.seek(to: 0) } else { change(to: min(songs.count - 1, max(0, at + clicks.signum()))) }
		}
	}

	private func jump(to time: Double) {
		seek = nil
		if session?.isPaused == true { session?.isPaused = false; session?.pausedAt = nil }
		start(at: time)
		note(Place(time: time))
	}

	private func change(to index: Int) {
		guard case .songs(let songs, let at) = session?.queue, index != at else { return }
		session?.queue = .songs(songs, at: index)
		session?.since = now()
		session?.start = 0
		session?.isCounted = false
		loadSong()
	}

	private func loadSong() {
		guard let song = session?.song, let records else { return }
		session?.load += 1
		let load = session?.load
		output.stop()
		preparing = Task {
			do {
				let source = try await records.source(of: song)
				guard session?.load == load, session?.song == song else { return }
				self.load(source, at: 0)
				fetchNext()
			} catch {
				guard session?.load == load else { return }
				failed(error.localizedDescription)
			}
		}
	}

	/// Has the next song ready, so it follows at once.
	private func fetchNext() {
		guard case .songs(let songs, let at) = session?.queue, at + 1 < songs.count, let records else { return }
		Task { _ = try? await records.source(of: songs[at + 1]) }
	}

	// MARK: - Telling the servers

	/// The last place the server and the player agreed on.
	private var saved: [SpokenID: Double] = [:]
	private var places: [SpokenID: (place: Place, duration: Double)] = [:]
	private var plays: [(song: Song, time: Date)] = []
	private var noted = Date.distantPast
	private var sending: Task<Void, Never>?
	private var retryAt = Date.distantFuture

	/// Notes where you are, for Audiobookshelf. Only once the sound has loaded: until then nothing
	/// says that you are there.
	private func note(_ place: Place? = nil) {
		guard let spoken = session?.spoken, place != nil || output.time != nil else { return }
		note(place ?? Place(time: position), in: spoken)
	}

	private func note(_ place: Place, in spoken: Spoken) {
		noted = now()
		if !place.finished, place.time == saved[spoken.id] { return }
		saved[spoken.id] = place.time
		places[spoken.id] = (place, spoken.duration)
		send()
	}

	/// A song counts as played after half of it, or four minutes.
	private func countPlay(always: Bool = false) {
		guard let session, !session.isCounted, let song = session.song else { return }
		guard always || (output.time ?? 0) >= min(240, max(10, song.duration / 2)) else { return }
		self.session?.isCounted = true
		plays.append((song, session.since))
		send()
	}

	/// Sends what the servers don't know yet. What fails is tried again.
	private func send() {
		guard sending == nil else { return }
		retryAt = .distantFuture
		sending = Task {
			while let (id, noted) = places.first, let shelf {
				places[id] = nil
				do {
					try await shelf.save(noted.place, in: id, duration: noted.duration)
				} catch {
					if places[id] == nil { places[id] = noted }
					retryAt = now().addingTimeInterval(20)
					break
				}
			}
			while let play = plays.first, let records {
				do {
					try await records.played(play.song, at: play.time)
					plays.removeFirst()
				} catch {
					retryAt = now().addingTimeInterval(20)
					break
				}
			}
			sending = nil
		}
	}

	/// Notes where you are and waits until the servers know. For switching the player off.
	public func close() async {
		note()
		output.pause()
		await sending?.value
		if !places.isEmpty { send(); await sending?.value }
	}

	// MARK: - Sleep

	enum Sleep: Equatable {
		case time(Date)
		/// When a book or episode gets here.
		case place(Double)
		/// When the song ends.
		case song
	}

	private(set) var sleep: Sleep?
	private(set) var isAsleep = false
	private static let fading = 20.0

	private func sleepChoices() -> [Row] {
		func choice(_ title: String, _ sleep: @escaping @MainActor () -> Sleep?) -> Row {
			Row(title: title) { [unowned self] in
				self.sleep = sleep()
				fade = 1
				applyVolume()
				return .done
			}
		}
		var rows = sleep == nil ? [] : [choice("Off") { nil }]
		rows += [15, 30, 45, 60].map { minutes in
			choice("\(minutes) minutes") { [unowned self] in .time(now().addingTimeInterval(Double(minutes) * 60)) }
		}
		if let spoken = session?.spoken {
			let name = !spoken.chapters.isEmpty ? "chapter" : spoken.id.episode != nil ? "episode" : "book"
			rows.append(choice("End of \(name)") { [unowned self] in .place(spoken.chapterEnd(after: position)) })
		} else if session != nil {
			rows.append(choice("End of song") { .song })
		}
		return rows
	}

	/// Seconds until it sleeps, or nil when only the end of something says.
	var sleepsIn: Double? { if case .time(let date) = sleep { date.timeIntervalSince(now()) } else { nil } }

	private func fallAsleep() {
		if session?.isPaused == false { togglePause() }
		sleep = nil
		fade = 1
		applyVolume()
		isAsleep = true
	}

	// MARK: - Time passing

	private var ticked: Date
	private(set) var wide = Analyser(count: 32)
	private(set) var narrow = Analyser(count: 12)

	private func tick() {
		let time = now()
		let passed = min(1, max(0, time.timeIntervalSince(ticked)))
		ticked = time

		if let seek, time >= seek.at {
			self.seek = nil
			start(at: seek.time)
			note(Place(time: seek.time))
		}
		if let session, !session.isPaused {
			if session.spoken != nil, time.timeIntervalSince(noted) > 20 { note() }
			countPlay()
		}
		if time >= retryAt { send() }

		if let left = sleepsIn {
			if left <= 0 { fallAsleep() } else if left < Self.fading || fade < 1 { fade = min(1, left / Self.fading); applyVolume() }
		} else if case .place(let end) = sleep, session?.isPaused == false, output.time != nil, position >= end - 0.3 {
			fallAsleep()
		}
		// Left alone, the menu makes room for what's playing.
		if screen == .menu, session?.isPaused == false, waiting == nil, idle > 15 { screen = .playing }
		if let message, time >= message.until { self.message = nil }

		let sound: (samples: [Float], rate: Double) = session?.isPaused == false ? output.samples(Analyser.size) : ([], 44100)
		wide.update(sound.samples, rate: sound.rate, after: passed)
		narrow.update(sound.samples, rate: sound.rate, after: passed)
	}

	private var idle: Double { now().timeIntervalSince(touched) }

	/// Nothing plays and nobody is there: it's a clock.
	var isStandingBy: Bool { session?.isPaused != false && idle > 30 && waiting == nil }

	var brightness: Double {
		if isAsleep { return 0 }
		if idle <= 30 { return 1 }
		if isStandingBy { return 0.3 }
		return sleep == nil ? 0.45 : 0
	}

	public func frame() -> Frame {
		tick()
		return Frame(dots: draw(at: now()), brightness: brightness)
	}

	/// Waits until what was chosen has opened and the servers know everything. For tests.
	func settle() async {
		repeat {
			await waiting?.value
			await preparing?.value
			await sending?.value
		} while waiting != nil || sending != nil
	}
}

extension Spoken {
	func chapter(at time: Double) -> Int? { chapters.lastIndex { $0.start <= time + 0.01 } }

	/// Where the chapter at `time` ends, or the whole without chapters.
	func chapterEnd(after time: Double) -> Double { chapters.first { $0.start > time + 0.5 }?.start ?? duration }
}
