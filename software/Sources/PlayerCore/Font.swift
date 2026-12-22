import Foundation

/// The display's letters, 5 dots wide and 7 high, with an eighth row for tails.
/// A glyph is its five columns; bit 0 is the top row.
enum Font {
	/// From one letter's start to the next.
	static let advance = 6

	/// The glyphs a text takes. Accents are drawn on the letter; what the display has no letter for
	/// is written in Latin ones.
	static func glyphs(_ text: String) -> [[UInt8]] { text.flatMap(glyphs) }

	private static func glyphs(_ character: Character) -> [[UInt8]] {
		if let glyph = ascii(character) { return [glyph] }
		if let glyph = own[character] { return [glyph] }
		if let plain = spelled[character] { return plain.compactMap(ascii) }
		let scalars = Array(String(character).decomposedStringWithCanonicalMapping.unicodeScalars)
		if scalars.count > 1, let base = ascii(Character(scalars[0])) {
			return [scalars.dropFirst().reduce(base) { accented($0, Character(scalars[0]), $1) }]
		}
		let latin = String(character).applyingTransform(.toLatin, reverse: false)?.folding(options: .diacriticInsensitive, locale: nil) ?? ""
		let known = latin.compactMap(ascii)
		return known.isEmpty ? [ascii("?")!] : known
	}

	private static func ascii(_ character: Character) -> [UInt8]? {
		guard let code = character.asciiValue, code >= 32, Int(code) - 32 < table.count else { return nil }
		return table[Int(code) - 32]
	}

	private static func accented(_ glyph: [UInt8], _ letter: Character, _ mark: Unicode.Scalar) -> [UInt8] {
		if mark == "\u{327}" { return with(glyph, [0, 0, 0x80, 0, 0]) }
		let marks: [UInt8]
		switch mark {
		case "\u{308}": marks = [0, 1, 0, 1, 0]
		case "\u{301}": marks = [0, 0, 2, 1, 0]
		case "\u{300}": marks = [0, 1, 2, 0, 0]
		case "\u{302}": marks = [0, 2, 1, 2, 0]
		case "\u{30C}": marks = [0, 1, 2, 1, 0]
		case "\u{303}", "\u{304}": marks = [0, 1, 1, 1, 0]
		case "\u{30A}": marks = [0, 0, 1, 0, 0]
		default: return glyph
		}
		if letter.isUppercase {
			// A capital is as high as the display's letters go, so it gives up a row for its accent.
			let lower = glyph.map { ($0 & 0b11) << 1 | $0 & 0b1111_1000 }
			return with(lower, marks.map { $0 & 1 | $0 >> 1 })
		}
		return with(letter == "i" ? glyph.map { $0 & 0xFC } : glyph, marks)
	}

	private static func with(_ glyph: [UInt8], _ marks: [UInt8]) -> [UInt8] { zip(glyph, marks).map { $0 | $1 } }

	private static let own: [Character: [UInt8]] = ["ß": [0x7E, 0x01, 0x49, 0x56, 0x20]]
	private static let spelled: [Character: String] = [
		"…": "...", "–": "-", "—": "-", "‘": "'", "’": "'", "“": "\"", "”": "\"", "„": "\"", "·": "-", "\u{A0}": " ",
		"æ": "ae", "Æ": "AE", "œ": "oe", "Œ": "OE", "ø": "o", "Ø": "O", "ł": "l", "Ł": "L", "đ": "d", "Đ": "D",
	]

	private static let table: [[UInt8]] = """
	0000000000 00005F0000 0007000700 147F147F14 242A7F2A12 2313086462 3649562050 0008070300 001C224100 0041221C00
	2A1C7F1C2A 08083E0808 0080703000 0808080808 0000606000 2010080402 3E4141413E 00427F4000 7249494946 2141494D33
	1814127F10 2745454539 3C4A494931 4121110907 3649494936 464949291E 0000140000 0040340000 0008142241 1414141414
	0041221408 0201590906 3E415D594E 7C1211127C 7F49494936 3E41414122 7F4141413E 7F49494941 7F09090901 3E41415173
	7F0808087F 00417F4100 2040413F01 7F08142241 7F40404040 7F021C027F 7F0408107F 3E4141413E 7F09090906 3E4151215E
	7F09192946 2649494932 03017F0103 3F4040403F 1F2040201F 3F4038403F 6314081463 0304780403 6159494D43 007F414141
	0204081020 004141417F 0402010204 4040404040 0003070800 2054547840 7F28444438 3844444428 384444287F 3854545418
	00087E0902 18A4A49C78 7F08040478 00447D4000 2040403D00 7F10284400 00417F4000 7C04780478 7C08040478 3844444438
	FC18242418 18242418FC 7C08040408 4854545424 04043F4424 3C4040207C 1C2040201C 3C4030403C 4428102844 4C9090907C
	4464544C44 0008364100 0000770000 0041360800 0201020402
	""".split(whereSeparator: \.isWhitespace).map { word in
		stride(from: 0, to: 10, by: 2).map { at in
			let start = word.index(word.startIndex, offsetBy: at)
			return UInt8(word[start..<word.index(start, offsetBy: 2)], radix: 16)!
		}
	}
}
