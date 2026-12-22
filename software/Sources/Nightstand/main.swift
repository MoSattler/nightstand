import AppKit
import PlayerCore
import SwiftUI

// --demo: a made-up library instead of the servers. With --mute, it makes no sound and needs no speakers.
// --remote: takes the knob's moves as lines from standard input: turn 1, push, hold, skip -1.
// shot <file> saves a picture of the front.
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate(arguments: Set(CommandLine.arguments)) }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
	private let deck: Deck
	private let front = Front()
	private let connections: Connections
	private let arguments: Set<String>
	private let window = BoxWindow(contentRect: NSRect(origin: .zero, size: FrontPanel.size), styleMask: [.borderless], backing: .buffered, defer: false)
	private var servers: NSWindow?
	private var shown: Deck.Frame?
	private var timer: Timer?
	private var holding: Timer?
	private var scrolled: CGFloat = 0

	init(arguments: Set<String>) {
		self.arguments = arguments
		let volume = UserDefaults.standard.object(forKey: "volume") as? Int
		let demo = arguments.contains("--demo") ? DemoLibrary() : nil
		let output: AudioOutput = demo != nil && arguments.contains("--mute") ? MuteSpeaker() : Speaker()
		deck = Deck(shelf: demo, records: demo, output: output, volume: volume ?? 20)
		connections = Connections(deck: deck)
	}

	func applicationDidFinishLaunching(_ notification: Notification) {
		let events = KnobEvents(turn: { [unowned self] in letGo(); turn($0) }, push: { [unowned self] in $0 ? pushDown() : pushUp() })
		let content = NSHostingView(rootView: FrontPanel(front: front, knob: events))
		window.contentView = content
		window.title = "nightstand"
		window.isOpaque = false
		window.backgroundColor = .clear
		window.hasShadow = true
		window.isMovableByWindowBackground = true
		window.isReleasedWhenClosed = false
		window.center()
		window.setFrameAutosaveName("box")
		app.mainMenu = menu()
		content.menu = boxMenu()
		window.makeKeyAndOrderFront(nil)
		app.activate(ignoringOtherApps: true)

		NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel]) { [unowned self] event in
			event.window === window && handled(event) ? nil : event
		}
		timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [unowned self] _ in MainActor.assumeIsolated { show() } }
		RunLoop.main.add(timer!, forMode: .common)

		if arguments.contains("--remote") { listen() }
		if !arguments.contains("--demo"), !connections.reconnect() { showServers() }
	}

	private func show() {
		let frame = deck.frame()
		guard frame != shown else { return }
		shown = frame
		front.display = Glass.image(frame)
	}

	// MARK: - The knob

	private func turn(_ clicks: Int, pushed: Bool = false) {
		front.clicks += clicks
		deck.input(pushed ? .pushedTurn(clicks) : .turn(clicks))
		UserDefaults.standard.set(deck.volume, forKey: "volume")
	}

	private func pushDown() {
		guard holding == nil else { return }
		front.isPushed = true
		holding = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [unowned self] _ in
			MainActor.assumeIsolated {
				letGo()
				deck.input(.hold)
			}
		}
	}

	private func pushUp() {
		guard holding != nil else { return }
		letGo()
		deck.input(.push)
	}

	/// Ends a push that turned out to be a hold or a turn.
	private func letGo() {
		holding?.invalidate()
		holding = nil
		front.isPushed = false
	}

	private func handled(_ event: NSEvent) -> Bool {
		let isPushed = event.modifierFlags.contains(.shift)
		if event.type == .scrollWheel {
			// With Shift, the Mac reports a mouse wheel's turns as sideways ones.
			let moved = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
			scrolled += event.hasPreciseScrollingDeltas ? moved / 14 : moved.sign == .minus ? min(-1, moved) : max(moved == 0 ? 0 : 1, moved)
			let clicks = Int(scrolled)
			scrolled -= CGFloat(clicks)
			// Down goes down a list, up makes it louder.
			if clicks != 0 { turn(deck.isInMenu ? -clicks : clicks, pushed: isPushed) }
			return true
		}
		if event.modifierFlags.contains(.command) { return false }
		let isDown = event.type == .keyDown
		switch event.keyCode {
		case 123, 124: if isDown { turn(event.keyCode == 124 ? 1 : -1, pushed: isPushed) }
		case 125, 126: if isDown { turn((event.keyCode == 125) == deck.isInMenu ? 1 : -1, pushed: isPushed) }
		case 36, 49, 76: if !event.isARepeat { isDown ? pushDown() : pushUp() }
		case 53: if isDown, !event.isARepeat { deck.input(.hold) }
		default: return false
		}
		return true
	}

	private func listen() {
		Thread.detachNewThread { [unowned self] in
			while let line = readLine() {
				let words = line.split(separator: " "), clicks = words.count > 1 ? Int(words[1]) ?? 1 : 1
				DispatchQueue.main.async {
					MainActor.assumeIsolated {
						switch words.first {
						case "turn": self.turn(clicks)
						case "skip": self.turn(clicks, pushed: true)
						case "push": self.deck.input(.push)
						case "hold": self.deck.input(.hold)
						case "shot": self.picture(to: String(line.dropFirst(5)))
						default: break
						}
					}
				}
			}
		}
	}

	private func picture(to file: String) {
		show()
		let renderer = ImageRenderer(content: FrontPanel(front: front, knob: nil).padding(40).background(Color(white: 0.3)))
		renderer.scale = 2
		guard let image = renderer.cgImage else { return }
		try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
	}

	// MARK: - Around the box

	@objc private func showServers() {
		if servers == nil {
			let window = NSWindow(contentViewController: NSHostingController(rootView: ServersView(connections: connections)))
			window.title = "Servers"
			window.styleMask = [.titled, .closable]
			window.isReleasedWhenClosed = false
			window.center()
			servers = window
		}
		servers?.makeKeyAndOrderFront(nil)
	}

	private func boxMenu() -> NSMenu {
		let menu = NSMenu()
		menu.addItem(withTitle: "Servers…", action: #selector(showServers), keyEquivalent: ",").target = self
		menu.addItem(.separator())
		menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
		return menu
	}

	private func menu() -> NSMenu {
		let edit = NSMenu(title: "Edit")
		edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
		edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
		edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
		edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
		let windows = NSMenu(title: "Window")
		windows.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
		let bar = NSMenu()
		for menu in [boxMenu(), edit, windows] { bar.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
		return bar
	}

	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
		window.makeKeyAndOrderFront(nil)
		return false
	}

	/// The servers hear where you are before the player goes.
	func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		Task {
			await withTaskGroup(of: Void.self) { group in
				group.addTask { await self.deck.close() }
				group.addTask { try? await Task.sleep(for: .seconds(4)) }
				await group.next()
				group.cancelAll()
				sender.reply(toApplicationShouldTerminate: true)
			}
		}
		return .terminateLater
	}
}

/// A window without a frame doesn't take the keyboard by itself.
private final class BoxWindow: NSWindow {
	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { true }
}
