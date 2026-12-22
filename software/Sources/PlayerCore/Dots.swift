/// One picture on the display: 256 by 48 dots, each on or off.
public struct Dots: Equatable, Sendable {
	public static let width = 256
	public static let height = 48
	public private(set) var lit = [Bool](repeating: false, count: width * height)

	public init() {}

	public subscript(x: Int, y: Int) -> Bool { lit[y * Self.width + x] }

	/// `clip` is the columns that may change.
	mutating func fill(_ x: Int, _ y: Int, _ width: Int, _ height: Int, on: Bool = true, clip: Range<Int> = 0..<width) {
		let columns = (x..<x + max(0, width)).clamped(to: clip.clamped(to: 0..<Self.width))
		for row in (y..<y + max(0, height)).clamped(to: 0..<Self.height) {
			for column in columns { lit[row * Self.width + column] = on }
		}
	}

	mutating func text(_ text: String, _ x: Int, _ y: Int, scale: Int = 1, on: Bool = true, clip: Range<Int> = 0..<width) {
		for (index, glyph) in Font.glyphs(text).enumerated() {
			let left = x + index * Font.advance * scale
			for (column, bits) in glyph.enumerated() {
				for row in 0..<8 where bits >> row & 1 == 1 {
					fill(left + column * scale, y + row * scale, scale, scale, on: on, clip: clip)
				}
			}
		}
	}

	static func width(of text: String, scale: Int = 1) -> Int {
		max(0, Font.glyphs(text).count * Font.advance - 1) * scale
	}

	/// Ends at column `right`, which stays free.
	mutating func text(_ text: String, endingAt right: Int, _ y: Int, scale: Int = 1, on: Bool = true) {
		self.text(text, right - Self.width(of: text, scale: scale), y, scale: scale, on: on)
	}

	/// Text in `room` columns. When it's longer, it runs through them, `seconds` after it appeared.
	mutating func running(_ text: String, _ x: Int, _ y: Int, room: Int, scale: Int = 1, on: Bool = true, seconds: Double) {
		let width = Self.width(of: text, scale: scale)
		let clip = x..<x + max(0, room)
		guard width > room else { return self.text(text, x, y, scale: scale, on: on, clip: clip) }
		let gap = 30, wait = 1.5, speed = 30.0
		let lap = Double(width + gap) / speed + wait
		let moved = Int(max(0, seconds.truncatingRemainder(dividingBy: lap) - wait) * speed)
		self.text(text, x - moved, y, scale: scale, on: on, clip: clip)
		self.text(text, x - moved + width + gap, y, scale: scale, on: on, clip: clip)
	}
}
