import AVFoundation
import MediaToolbox
import PlayerCore

/// The Mac's sound, through AVPlayer. It streams from a server as well as from a file.
@MainActor final class Speaker: AudioOutput {
	var onEnd: (() -> Void)?
	var onFailure: ((String) -> Void)?
	var volume = 0.0 { didSet { player.volume = Float(volume) } }

	private let player = AVPlayer()
	private let ear = Ear()
	private var item: AVPlayerItem?
	private var isReady = false
	private var isPlaying = false
	private var watches: [Any] = []

	func load(_ source: AudioSource, at time: Double) {
		stop()
		let asset = AVURLAsset(url: source.url, options: source.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": source.headers])
		let item = AVPlayerItem(asset: asset)
		self.item = item
		let status = item.observe(\.status) { [weak self] item, _ in
			Task { @MainActor in self?.changed(item, startingAt: time) }
		}
		watches = [status] + [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification].map { name in
			NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { [weak self] note in
				MainActor.assumeIsolated {
					guard let self, self.item === item else { return }
					if name == AVPlayerItem.didPlayToEndTimeNotification { self.onEnd?() } else { self.onFailure?("Lost the connection") }
				}
			}
		}
		Task {
			// Listens along, for the spectrum analyser.
			guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let tap = ear.tap() else { return }
			let input = AVMutableAudioMixInputParameters(track: track)
			input.audioTapProcessor = tap
			let mix = AVMutableAudioMix()
			mix.inputParameters = [input]
			item.audioMix = mix
		}
		player.replaceCurrentItem(with: item)
	}

	private func changed(_ item: AVPlayerItem, startingAt time: Double) {
		guard item === self.item else { return }
		switch item.status {
		case .failed: onFailure?("Can't play this")
		case .readyToPlay where !isReady:
			player.seek(to: CMTime(seconds: time, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
				Task { @MainActor in
					guard let self, item === self.item else { return }
					self.isReady = true
					if self.isPlaying { self.player.play() }
				}
			}
		default: break
		}
	}

	func play() {
		isPlaying = true
		if isReady { player.play() }
	}

	func pause() {
		isPlaying = false
		player.pause()
	}

	func seek(to time: Double) {
		player.seek(to: CMTime(seconds: time, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
	}

	func stop() {
		pause()
		isReady = false
		watches.forEach { ($0 as? NSKeyValueObservation)?.invalidate(); if !($0 is NSKeyValueObservation) { NotificationCenter.default.removeObserver($0) } }
		watches = []
		item = nil
		player.replaceCurrentItem(with: nil)
	}

	var time: Double? { isReady ? player.currentTime().seconds : nil }

	func samples(_ count: Int) -> (samples: [Float], rate: Double) { ear.latest(count) }
}

/// Keeps the last moments of what AVPlayer plays.
final class Ear: @unchecked Sendable {
	private let lock = NSLock()
	private var ring = [Float](repeating: 0, count: 4096)
	private var end = 0
	private var rate = 44100.0
	private var isInterleaved = false

	func latest(_ count: Int) -> (samples: [Float], rate: Double) {
		lock.withLock { ((0..<count).map { ring[(end - count + $0 + ring.count * 2) % ring.count] }, rate) }
	}

	func tap() -> MTAudioProcessingTap? {
		var callbacks = MTAudioProcessingTapCallbacks(
			version: kMTAudioProcessingTapCallbacksVersion_0,
			clientInfo: Unmanaged.passRetained(self).toOpaque(),
			init: { _, info, storage in storage.pointee = info },
			finalize: { Unmanaged<Ear>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
			prepare: { Ear.of($0).prepare($2.pointee) },
			unprepare: nil,
			process: { tap, frames, _, buffers, framesOut, flagsOut in
				guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
				Ear.of(tap).hear(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee)
			}
		)
		var tap: MTAudioProcessingTap?
		guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr else { return nil }
		return tap
	}

	private static func of(_ tap: MTAudioProcessingTap) -> Ear { Unmanaged<Ear>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue() }

	private func prepare(_ format: AudioStreamBasicDescription) {
		lock.withLock {
			rate = format.mSampleRate
			isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
		}
	}

	/// The channels' average.
	private func hear(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
		// The sound can't wait for the display: when that is reading, these moments are left out.
		guard lock.try() else { return }
		defer { lock.unlock() }
		let channels = isInterleaved ? Int(buffers.first?.mNumberChannels ?? 1) : buffers.count
		guard channels > 0 else { return }
		for frame in max(0, frames - ring.count)..<max(0, frames) {
			var sum: Float = 0
			for channel in 0..<channels {
				let data = buffers[isInterleaved ? 0 : channel].mData?.assumingMemoryBound(to: Float.self)
				sum += data?[isInterleaved ? frame * channels + channel : frame] ?? 0
			}
			ring[end] = sum / Float(channels)
			end = (end + 1) % ring.count
		}
	}
}
