import Foundation
import Testing
@testable import PlayerCore

@MainActor @Suite struct DeckTests {
	let bench = Bench()
	var deck: Deck { bench.deck }

	private func playBook() async {
		await bench.choose("Continue listening")
		await bench.choose("The Lighthouse")
	}

	private func playAlbum() async {
		for title in ["Music", "Albums", "Blue Hour", "One"] { await bench.choose(title) }
	}

	// MARK: Menus

	@Test func opensAListAndHoldingGoesBack() async {
		await bench.choose("Podcasts")
		#expect(bench.titles == ["Harbour News"])
		await bench.choose("Harbour News")
		#expect(bench.titles == ["Fog", "Rain"])
		await bench.press(.hold)
		#expect(bench.titles == ["Harbour News"])
		await bench.press(.hold, .hold)
		#expect(bench.titles.first == "Continue listening")
	}

	@Test func stopsAtTheEndsOfAList() async {
		await bench.press(.turn(-3))
		#expect(deck.levels[0].selected == 0)
		await bench.press(.turn(99))
		#expect(deck.levels[0].selected == deck.levels[0].rows.count - 1)
	}

	@Test func saysWhatWentWrong() async {
		await bench.shelf.setDown(true)
		await bench.choose("Books")
		#expect(deck.message?.text == "Can't reach the shelf")
		await bench.press(.push)
		#expect(deck.message == nil && deck.levels.count == 1)
	}

	@Test func emptyListsStayShut() async {
		await bench.choose("Music")
		await bench.choose("Playlists")
		#expect(deck.message?.text == "Nothing here" && deck.levels.count == 2)
	}

	@Test func returnsToWhatIsPlaying() async {
		await playBook()
		await bench.press(.hold)
		#expect(deck.screen == .menu)
		bench.pass(16)
		#expect(deck.screen == .playing)
	}

	// MARK: Books

	@Test func startsABookWhereTheServerHasYou() async {
		await playBook()
		#expect(deck.screen == .playing && bench.output.isPlaying)
		#expect(bench.output.time == 90 && deck.position == 90)
	}

	@Test func startsAFinishedBookOver() async {
		await bench.shelf.set(Place(time: 200, finished: true), in: FakeShelf.book)
		await playBook()
		#expect(deck.position == 0)
	}

	@Test func goesOnInTheNextFile() async {
		await playBook()
		bench.output.onEnd?()
		#expect(deck.position == 100 && bench.output.time == 0 && bench.output.isPlaying)
	}

	@Test func savesWhereYouAre() async {
		await playBook()
		await bench.press(.push)
		#expect(!bench.output.isPlaying)
		#expect(await bench.shelf.saves.isEmpty)
		await bench.press(.push)
		bench.pass(25)
		await deck.settle()
		#expect(await bench.shelf.saves.count == 1)
		await bench.press(.push)
		let last = await bench.shelf.saves.last
		#expect(abs((last?.time ?? 0) - 115) < 0.5 && last?.finished == false)
	}

	@Test func savesNothingBeforeTheSoundHasLoaded() async {
		await playBook()
		bench.output.time = nil
		bench.pass(30)
		await deck.close()
		#expect(await bench.shelf.saves.isEmpty)
	}

	@Test func triesASaveAgain() async {
		await playBook()
		bench.pass(5)
		await bench.shelf.setDown(true)
		await bench.press(.push)
		#expect(await bench.shelf.saves.isEmpty)
		await bench.shelf.setDown(false)
		bench.pass(21)
		await deck.settle()
		#expect(await bench.shelf.saves.count == 1)
	}

	@Test func marksABookFinished() async {
		await playBook()
		bench.output.onEnd?()
		bench.output.onEnd?()
		await deck.settle()
		#expect(await bench.shelf.saves.last == Place(time: 200, finished: true))
		#expect(deck.session == nil && deck.screen == .menu)
	}

	@Test func picksUpWhereThePhoneLeftOff() async {
		await playBook()
		bench.pass(2)
		await bench.press(.push)
		await bench.shelf.set(Place(time: 160), in: FakeShelf.book)
		bench.pass(90)
		await bench.press(.push, .push)
		await deck.settle()
		#expect(deck.position == 160 && bench.output.isPlaying)
	}

	@Test func skipsInHalfMinutesOnceTheKnobRests() async {
		await playBook()
		await bench.press(.pushedTurn(1), .pushedTurn(1))
		#expect(deck.seek?.time == 150 && bench.output.time == 90)
		bench.pass(1)
		#expect(deck.seek == nil && abs(deck.position - 150) < 1)
		await deck.settle()
		#expect(await bench.shelf.saves.last?.time == 150)
	}

	@Test func jumpsToAChapter() async {
		await playBook()
		await bench.press(.hold, .hold)
		await bench.choose("Chapters")
		#expect(deck.levels.last?.selected == 1)
		await bench.choose("Three")
		#expect(deck.position == 150 && deck.screen == .playing && deck.levels.count == 1)
	}

	@Test func triesAgainAfterAFailureFromTheSamePlace() async {
		await playBook()
		bench.pass(5)
		bench.output.onFailure?("Lost the connection")
		#expect(deck.message?.text == "Lost the connection" && bench.output.source == nil)
		await bench.press(.push, .push)
		#expect(bench.output.isPlaying && abs(deck.position - 95) < 0.5)
	}

	// MARK: Music

	@Test func playsAnAlbumThroughAndCountsPlays() async {
		await playAlbum()
		#expect(bench.output.source?.url.lastPathComponent == "One")
		bench.pass(40)
		await deck.settle()
		#expect(await bench.records.plays.isEmpty)
		bench.pass(15)
		await deck.settle()
		#expect(await bench.records.plays == ["One"])
		bench.output.onEnd?()
		await deck.settle()
		#expect(bench.output.source?.url.lastPathComponent == "Two" && bench.output.isPlaying)
		#expect(await bench.records.plays == ["One"])
	}

	@Test func skipsSongs() async {
		await playAlbum()
		await bench.press(.pushedTurn(1))
		await deck.settle()
		#expect(deck.session?.song?.id == "Two" && bench.output.isPlaying)
		bench.pass(5)
		await bench.press(.pushedTurn(-1))
		#expect(deck.session?.song?.id == "Two" && bench.output.time == 0)
		await bench.press(.pushedTurn(-1))
		#expect(deck.session?.song?.id == "One")
	}

	// MARK: Volume, sleep and light

	@Test func turnsTheVolumeWhilePlaying() async {
		await playBook()
		let before = bench.output.volume
		await bench.press(.turn(5))
		#expect(deck.volume == 25 && bench.output.volume > before)
		await bench.press(.turn(99))
		#expect(deck.volume == Deck.loudest && bench.output.volume == 1)
	}

	@Test func sleepsAfterItsTime() async {
		await playBook()
		await bench.press(.hold, .hold)
		await bench.choose("Sleep timer")
		await bench.choose("15 minutes")
		let volume = bench.output.volume
		bench.output.time = 0
		bench.pass(40)
		#expect(deck.brightness == 0 && bench.output.isPlaying)
		bench.pass(850)
		#expect(bench.output.volume < volume)
		bench.pass(15)
		#expect(!bench.output.isPlaying && deck.isAsleep && bench.output.volume == volume)
		await bench.press(.push)
		#expect(!bench.output.isPlaying && deck.brightness == 1)
		await bench.press(.push)
		#expect(bench.output.isPlaying)
	}

	@Test func sleepsAtTheEndOfTheChapter() async {
		await playBook()
		await bench.press(.hold, .hold)
		await bench.choose("Sleep timer")
		await bench.choose("End of chapter")
		bench.pass(55)
		#expect(bench.output.isPlaying)
		bench.pass(6)
		#expect(!bench.output.isPlaying && deck.isAsleep)
	}

	@Test func becomesAClockWhenNobodyIsThere() async {
		bench.pass(31)
		#expect(deck.isStandingBy && deck.brightness < 1)
		await bench.press(.push)
		#expect(!deck.isStandingBy && deck.levels.count == 1)
	}
}

@Suite struct DisplayTests {
	private func picture(_ text: String) -> [String] {
		var dots = Dots()
		dots.text(text, 0, 0)
		return (0..<8).map { y in (0..<Dots.width(of: text)).map { dots[$0, y] ? "#" : "." }.joined() }
	}

	@Test func writesUmlauts() {
		#expect(picture("ü") == [".#.#.", ".....", "#...#", "#...#", "#...#", "#..##", ".##.#", "....."])
		#expect(picture("Ä").first == ".#.#.")
		#expect(Dots.width(of: "Größe") == 29)
	}

	@Test func spellsOutWhatItHasNoLetterFor() {
		#expect(picture("“Æ”…") == picture("\"AE\"..."))
		#expect(picture("Ж") != picture("?"))
	}

	@Test func runsLongText() {
		var still = Dots(), moved = Dots()
		let text = "A title that is far too long for the room it has"
		still.running(text, 0, 0, room: 60, seconds: 1)
		moved.running(text, 0, 0, room: 60, seconds: 3)
		#expect(still != moved)
		#expect((60..<Dots.width).allSatisfy { x in (0..<8).allSatisfy { !moved[x, $0] } })
	}

	@Test func showsANoteInItsBand() {
		let tone = (0..<Analyser.size).map { Float(sin(2 * .pi * 1000 * Double($0) / 44100)) }
		let levels = Analyser.levels(tone[...], rate: 44100, count: 32)
		let loudest = levels.indices.max { levels[$0] < levels[$1] }!
		let expected = Int(log(1000.0 / 50) / log(16000.0 / 50) * 32)
		#expect(abs(loudest - expected) <= 1 && levels[loudest] > 0.9 && levels[2] < 0.2)
	}
}
