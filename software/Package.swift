// swift-tools-version:6.0
import PackageDescription

let package = Package(
	name: "nightstand",
	platforms: [.macOS(.v14)],
	targets: [
		// The player without its box: display, menus and servers. Foundation only, so it runs on the Pi too.
		.target(name: "PlayerCore"),
		// The player on a Mac: the box, the knob and the sound.
		.executableTarget(name: "Nightstand", dependencies: ["PlayerCore"]),
		.testTarget(name: "PlayerCoreTests", dependencies: ["PlayerCore"]),
		.testTarget(name: "NightstandTests", dependencies: ["Nightstand", "PlayerCore"]),
	],
	swiftLanguageModes: [.v5]
)
