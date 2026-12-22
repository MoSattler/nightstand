import Foundation

/// The bars of the spectrum analyser, from the sound that's playing.
struct Analyser {
	/// Each bar's height and the peak above it, 0 to 1, low notes first.
	private(set) var bars: [Double]
	private(set) var peaks: [Double]

	static let size = 1024
	private static let window = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size - 1)) }

	init(count: Int) {
		bars = Array(repeating: 0, count: count)
		peaks = bars
	}

	/// Bars rise at once and fall slowly; peaks fall slower still. No samples let everything fall.
	mutating func update(_ samples: [Float], rate: Double, after seconds: Double) {
		let levels = samples.count >= Self.size ? Self.levels(samples.suffix(Self.size), rate: rate, count: bars.count) : bars.map { _ in 0 }
		for i in bars.indices {
			bars[i] = max(levels[i], bars[i] - 1.8 * seconds)
			peaks[i] = max(bars[i], peaks[i] - 0.45 * seconds)
		}
	}

	/// How loud each band is, from -66 dB at 0 to -12 dB at 1. The bands widen as notes get higher, as hearing does.
	static func levels(_ samples: ArraySlice<Float>, rate: Double, count: Int) -> [Double] {
		var real = zip(samples, window).map { Double($0) * $1 }
		var imaginary = [Double](repeating: 0, count: size)
		transform(&real, &imaginary)
		let low = 50.0, high = min(16000, rate / 2)
		func bin(_ band: Int) -> Int { Int(low * pow(high / low, Double(band) / Double(count)) * Double(size) / rate) }
		return (0..<count).map { band in
			let first = max(1, bin(band)), last = min(size / 2 - 1, max(first, bin(band + 1) - 1))
			let power = (first...last).map { real[$0] * real[$0] + imaginary[$0] * imaginary[$0] }.max() ?? 0
			let decibels = 20 * log10(max(sqrt(power) * 4 / Double(size), 1e-9))
			// Music has less in its high notes, so they count for more.
			let tilt = 14 * Double(band) / Double(count)
			return min(1, max(0, (decibels + tilt + 66) / 54))
		}
	}

	/// An in-place fast Fourier transform.
	private static func transform(_ re: inout [Double], _ im: inout [Double]) {
		let n = re.count
		var j = 0
		for i in 1..<n {
			var bit = n >> 1
			while j & bit != 0 { j ^= bit; bit >>= 1 }
			j ^= bit
			if i < j { re.swapAt(i, j); im.swapAt(i, j) }
		}
		var length = 2
		while length <= n {
			let angle = -2 * Double.pi / Double(length)
			for start in stride(from: 0, to: n, by: length) {
				for k in 0..<length / 2 {
					let c = cos(angle * Double(k)), s = sin(angle * Double(k))
					let a = start + k, b = a + length / 2
					let x = re[b] * c - im[b] * s, y = re[b] * s + im[b] * c
					re[b] = re[a] - x; im[b] = im[a] - y
					re[a] += x; im[a] += y
				}
			}
			length <<= 1
		}
	}
}
