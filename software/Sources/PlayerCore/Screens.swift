import Foundation

/// How each screen looks.
extension Deck {
	func draw(at now: Date) -> Dots {
		if isStandingBy { return clock(now) }
		if let message { return words(message.text) }
		if let waitingSince, now.timeIntervalSince(waitingSince) > 0.25 { return loading(now.timeIntervalSince(waitingSince)) }
		if screen == .menu || session == nil { return levels.count == 1 ? home(now) : list(now) }
		if now < volumeShownUntil { return volumeBar() }
		if let seek { return skipping(to: seek.time) }
		return session?.song == nil ? spoken(now) : song(now)
	}

	private static let rowHeight = 12
	private static let rows = 4

	/// The first row on the display, so that the selected one is on it.
	private func top(_ level: Level) -> Int {
		max(0, min(level.selected - 1, level.rows.count - Self.rows))
	}

	private func home(_ now: Date) -> Dots {
		var dots = Dots()
		let level = levels[0], top = top(level)
		for (line, row) in level.rows.dropFirst(top).prefix(Self.rows).enumerated() {
			let isSelected = top + line == level.selected
			if isSelected { dots.fill(0, line * Self.rowHeight, 130, 11) }
			dots.text(row.title, 4, line * Self.rowHeight + 2, on: !isSelected)
		}
		scrollBar(&dots, level, x: 135)
		dots.text(Text.clock(now), endingAt: 256, 8, scale: 3)
		dots.text(Text.date(now), endingAt: 256, 37)
		return dots
	}

	private func list(_ now: Date) -> Dots {
		var dots = Dots()
		let level = levels[levels.count - 1], top = top(level)
		let width = level.rows.count > Self.rows ? 249 : 256
		let left = level.rows.contains(where: \.isNew) ? 11 : 4
		for (line, row) in level.rows.dropFirst(top).prefix(Self.rows).enumerated() {
			let isSelected = top + line == level.selected
			let y = line * Self.rowHeight
			if isSelected { dots.fill(0, y, width, 11) }
			if row.isNew { dots.fill(4, y + 4, 3, 3, on: !isSelected) }
			let detail = String(row.detail.prefix(16)).trimmingCharacters(in: .whitespaces)
			let detailWidth = Dots.width(of: detail)
			dots.text(detail, endingAt: width - 3, y + 2, on: !isSelected)
			let room = width - left - 4 - (detail.isEmpty ? 0 : detailWidth + 8)
			dots.running(row.title, left, y + 2, room: room, on: !isSelected, seconds: isSelected ? now.timeIntervalSince(level.since) : 0)
		}
		scrollBar(&dots, level, x: 253)
		return dots
	}

	private func scrollBar(_ dots: inout Dots, _ level: Level, x: Int) {
		let count = level.rows.count
		guard count > Self.rows else { return }
		let height = max(6, Dots.height * Self.rows / count)
		let y = (Dots.height - height) * level.selected / (count - 1)
		dots.fill(x + 1, 0, 1, Dots.height)
		dots.fill(x, y, 3, height)
	}

	// MARK: - Playing

	private func state(_ dots: inout Dots) {
		if session?.isPaused == true {
			dots.fill(0, 0, 2, 7)
			dots.fill(4, 0, 2, 7)
		} else {
			for i in 0..<4 { dots.fill(i, i, 1, 7 - 2 * i) }
		}
	}

	private var sleepLabel: String? {
		guard sleep != nil else { return nil }
		return sleepsIn.map { "SLEEP \(Int(($0 / 60).rounded(.up)))" } ?? "SLEEP END"
	}

	private func spoken(_ now: Date) -> Dots {
		var dots = Dots()
		guard let session, let spoken = session.spoken else { return dots }
		let shown = now.timeIntervalSince(session.since)
		state(&dots)
		dots.text(spoken.id.episode == nil ? "BOOK" : "PODCAST", 8, 0)
		if let sleepLabel { dots.text(sleepLabel, 64, 0) }
		dots.text(Text.clock(now), endingAt: 256, 0)
		dots.running(spoken.title, 0, 11, room: 174, scale: 2, seconds: shown)
		let time = Text.time(position)
		dots.text(time, endingAt: 174, 30)
		let chapter = spoken.chapter(at: position).map { spoken.chapters[$0].title } ?? spoken.from
		dots.running(chapter, 0, 30, room: 174 - Dots.width(of: time) - 8, seconds: shown)
		bars(&dots, narrow, x: 184, y: 11, width: 5, segments: 9)
		progress(&dots, position)
		return dots
	}

	private func song(_ now: Date) -> Dots {
		var dots = Dots()
		guard let session, let song = session.song else { return dots }
		state(&dots)
		let right = [sleepLabel, Text.time(position)].compactMap { $0 }.joined(separator: "  ")
		dots.text(right, endingAt: 256, 0)
		let title = song.artist.isEmpty ? song.title : "\(song.title) - \(song.artist)"
		dots.running(title, 8, 0, room: 256 - 8 - Dots.width(of: right) - 8, seconds: now.timeIntervalSince(session.since))
		bars(&dots, wide, x: 0, y: 12, width: 7, segments: 12)
		return dots
	}

	private func bars(_ dots: inout Dots, _ analyser: Analyser, x: Int, y: Int, width: Int, segments: Int) {
		for index in analyser.bars.indices {
			let left = x + index * (width + 1)
			func segment(_ number: Int) { dots.fill(left, y + (segments - 1 - number) * 3, width, 2) }
			// The lowest segment is always lit: it's the line the bars stand on.
			for number in 0..<max(1, Int((analyser.bars[index] * Double(segments)).rounded())) { segment(number) }
			segment(min(segments - 1, Int((analyser.peaks[index] * Double(segments)).rounded())))
		}
	}

	private func progress(_ dots: inout Dots, _ time: Double) {
		dots.fill(0, 43, Dots.width, 1)
		dots.fill(0, 41, duration > 0 ? Int(Double(Dots.width) * min(1, time / duration)) : 0, 5)
	}

	private func skipping(to time: Double) -> Dots {
		var dots = Dots()
		dots.text(Text.time(time), 0, 8, scale: 3)
		dots.text("of " + Text.time(duration), endingAt: 256, 8)
		if let spoken = session?.spoken, let chapter = spoken.chapter(at: time) {
			let left = Dots.width(of: Text.time(time), scale: 3) + 14
			let name = spoken.chapters[chapter].title
			dots.running(name, max(left, 256 - Dots.width(of: name)), 22, room: 256 - max(left, 256 - Dots.width(of: name)), seconds: 0)
		}
		progress(&dots, time)
		return dots
	}

	private func volumeBar() -> Dots {
		var dots = Dots()
		dots.text("VOLUME", 0, 8, scale: 2)
		dots.text("\(volume)", endingAt: 255, 4, scale: 3)
		for step in 0..<Deck.loudest {
			dots.fill(step * 5 + 3, step < volume ? 32 : 42, 4, step < volume ? 12 : 2)
		}
		return dots
	}

	// MARK: - The rest

	private func clock(_ now: Date) -> Dots {
		var dots = Dots()
		let time = Text.clock(now), date = Text.date(now)
		dots.text(time, (Dots.width - Dots.width(of: time, scale: 4)) / 2, 3, scale: 4)
		dots.text(date, (Dots.width - Dots.width(of: date)) / 2, 39)
		return dots
	}

	private func words(_ text: String) -> Dots {
		var lines = [""]
		for word in text.split(separator: " ") {
			let longer = lines[lines.count - 1].isEmpty ? String(word) : "\(lines[lines.count - 1]) \(word)"
			if Dots.width(of: longer) <= Dots.width { lines[lines.count - 1] = longer } else { lines.append(String(word)) }
		}
		var dots = Dots()
		let shown = lines.prefix(4)
		for (index, line) in shown.enumerated() {
			dots.text(line, (Dots.width - Dots.width(of: line)) / 2, (Dots.height - shown.count * 11) / 2 + 2 + index * 11)
		}
		return dots
	}

	private func loading(_ seconds: Double) -> Dots {
		var dots = words("Loading")
		// A light that runs to and fro.
		let steps = 12, at = Int(seconds * 14) % (2 * steps - 2)
		for step in 0..<steps {
			let isLit = step == (at < steps ? at : 2 * steps - 2 - at)
			dots.fill(92 + step * 6, isLit ? 35 : 37, 5, isLit ? 5 : 1)
		}
		return dots
	}
}
