import Foundation

/// Times and dates as the display writes them.
enum Text {
	/// "3:12:45", or "2:41" under an hour.
	static func time(_ seconds: Double) -> String {
		let all = Int(max(0, seconds))
		let (hours, minutes, rest) = (all / 3600, all / 60 % 60, all % 60)
		return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
	}

	static func clock(_ date: Date) -> String { format(date, "HH:mm") }
	static func date(_ date: Date) -> String { format(date, "EEE d MMM").uppercased() }
	/// "12 Dec", or "Dec 2024" for another year.
	static func day(_ date: Date, now: Date = Date()) -> String {
		format(date, Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? "d MMM" : "MMM yyyy")
	}

	private static func format(_ date: Date, _ pattern: String) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_GB")
		formatter.dateFormat = pattern
		return formatter.string(from: date)
	}
}
