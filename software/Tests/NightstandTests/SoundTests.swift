import AVFoundation
import Testing
@testable import Nightstand
@testable import PlayerCore

@MainActor @Suite struct SoundTests {
	/// The analyser gets what is played. A reader takes the player's place, so no speakers are needed.
	@Test func hearsWhatPlays() async throws {
		let demo = DemoLibrary()
		let song = try #require(await demo.songs(onAlbum: "late").first)
		let asset = AVURLAsset(url: try await demo.source(of: song).url)
		let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
		let ear = Ear()
		let input = AVMutableAudioMixInputParameters(track: track)
		input.audioTapProcessor = try #require(ear.tap())
		let mix = AVMutableAudioMix()
		mix.inputParameters = [input]
		let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: nil)
		output.audioMix = mix
		let reader = try AVAssetReader(asset: asset)
		reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 5, preferredTimescale: 1000))
		reader.add(output)
		reader.startReading()
		while output.copyNextSampleBuffer() != nil {}
		let (samples, rate) = ear.latest(Analyser.size)
		#expect(rate > 0 && samples.contains { abs($0) > 0.05 })
		#expect(Analyser.levels(samples[...], rate: rate, count: 32).max()! > 0.5)
	}

	/// A book streams from the server, with the key in a header, from the middle.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ABS_ADDRESS"] != nil)) func streamsFromTheServer() async throws {
		let environment = ProcessInfo.processInfo.environment
		let shelf = try Audiobookshelf(address: environment["ABS_ADDRESS"]!, apiKey: environment["ABS_KEY"] ?? "")
		for entry in try await shelf.books() {
			let part = try #require(try await shelf.open(SpokenID(item: entry.id)).parts.last)
			let speaker = Speaker()
			var failure: String?
			speaker.onFailure = { failure = $0 }
			speaker.load(part.source, at: 40)
			for _ in 0..<100 where speaker.time == nil && failure == nil { try await Task.sleep(for: .milliseconds(50)) }
			#expect(failure == nil && abs((speaker.time ?? 0) - 40) < 0.1, "\(entry.title)")
			speaker.stop()
		}
	}
}
