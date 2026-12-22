import CoreGraphics
import Foundation
import PlayerCore

/// Draws the dots as a fluorescent display shows them: blue-green, with a glow around what's lit.
struct Glass {
	/// Pixels from one dot to the next. The last one is the gap.
	static let pitch = 5
	/// Dark glass around the dots, in dots.
	static let margin = 7
	static let width = (Dots.width + 2 * margin) * pitch
	static let height = (Dots.height + 2 * margin) * pitch

	private static let color: [Float] = [96, 255, 222]
	private static let glass: [Float] = [4, 8, 9]
	private static let columns = Dots.width + 2 * margin
	private static let rows = Dots.height + 2 * margin

	static func image(_ frame: Deck.Frame) -> CGImage {
		var lit = [Float](repeating: 0, count: columns * rows)
		if frame.brightness > 0 {
			for y in 0..<Dots.height { for x in 0..<Dots.width where frame.dots[x, y] { lit[(y + margin) * columns + x + margin] = 1 } }
		}
		let wide = blurred(lit, by: 4), near = blurred(lit, by: 1.1)
		let light = Float(frame.brightness)
		var pixels = [UInt8](repeating: 255, count: width * height * 4)
		pixels.withUnsafeMutableBufferPointer { pixels in
			for py in 0..<height {
				let (y0, y1, fy) = between(py, rows)
				let row = py / pitch, isGapRow = py % pitch == pitch - 1
				let isDotRow = (margin..<margin + Dots.height).contains(row)
				for px in 0..<width {
					let (x0, x1, fx) = between(px, columns)
					func at(_ field: [Float]) -> Float {
						let top = field[y0 * columns + x0] * (1 - fx) + field[y0 * columns + x1] * fx
						let bottom = field[y1 * columns + x0] * (1 - fx) + field[y1 * columns + x1] * fx
						return top * (1 - fy) + bottom * fy
					}
					let column = px / pitch
					var power = at(wide) * 0.30 + at(near) * 0.35
					if isDotRow, !isGapRow, px % pitch != pitch - 1, (margin..<margin + Dots.width).contains(column) {
						power += lit[row * columns + column] * 0.95
						// Unlit dots show faintly while the display is on.
						if light > 0 { power += 0.045 }
					}
					let pixel = (py * width + px) * 4
					for channel in 0..<3 { pixels[pixel + channel] = UInt8(min(255, glass[channel] + color[channel] * power * light)) }
				}
			}
		}
		let data = CGDataProvider(data: Data(pixels) as CFData)!
		return CGImage(
			width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
			space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
			provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent
		)!
	}

	/// The two dots a pixel lies between, and how far it is towards the second.
	private static func between(_ pixel: Int, _ count: Int) -> (Int, Int, Float) {
		let place = (Float(pixel) + 0.5) / Float(pitch) - 0.5
		let first = Int(place.rounded(.down))
		return (max(0, first), min(count - 1, first + 1), place - Float(first))
	}

	private static func blurred(_ field: [Float], by sigma: Float) -> [Float] {
		let reach = Int((sigma * 3).rounded(.up))
		var kernel = (-reach...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
		let sum = kernel.reduce(0, +)
		kernel = kernel.map { $0 / sum }
		func pass(_ field: [Float], _ step: Int, _ length: Int, _ lines: Int, _ lineStep: Int) -> [Float] {
			var result = [Float](repeating: 0, count: field.count)
			for line in 0..<lines {
				for at in 0..<length {
					let value = field[line * lineStep + at * step]
					if value == 0 { continue }
					for offset in max(-reach, -at)...min(reach, length - 1 - at) {
						result[line * lineStep + (at + offset) * step] += value * kernel[offset + reach]
					}
				}
			}
			return result
		}
		return pass(pass(field, 1, columns, rows, columns), columns, rows, columns, 1)
	}
}
