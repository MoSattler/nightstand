import PlayerCore
import SwiftUI

/// What the front shows, renewed many times a second.
@MainActor @Observable final class Front {
	var display: CGImage?
	/// How far the knob has turned, in clicks.
	var clicks = 0
	var isPushed = false
}

/// The player as it stands on the nightstand: a black metal box with the display and the knob.
struct FrontPanel: View {
	let front: Front
	/// Nil for a picture of it.
	let knob: KnobEvents?

	static let size = CGSize(width: 920, height: 270)
	private static let glass = CGSize(width: CGFloat(Glass.width) / 2, height: CGFloat(Glass.height) / 2)

	var body: some View {
		VStack(spacing: 0) {
			ZStack(alignment: .topLeading) {
				Metal()
				Text("NETWORK AUDIO PLAYER").font(.custom("Avenir Next", size: 10.5).weight(.medium)).tracking(3)
					.foregroundStyle(Color(white: 0.69)).offset(x: 34, y: 17)
				Group { if let display = front.display { Image(decorative: display, scale: 2) } }
					.frame(width: Self.glass.width, height: Self.glass.height)
					.clipShape(RoundedRectangle(cornerRadius: 4))
					.padding(4)
					.background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.035)))
					.overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(LinearGradient(colors: [.black, Color(white: 0.3)], startPoint: .top, endPoint: .bottom)))
					.offset(x: 30, y: 42)
				HStack(spacing: 22) { ForEach(["BOOKS", "PODCASTS", "MUSIC"], id: \.self) { Text($0) } }
					.modifier(Small()).offset(x: 34, y: 224)
				Knob(clicks: front.clicks, isPushed: front.isPushed)
					.overlay { if let knob { KnobPad(events: knob) } }
					.frame(width: Knob.size, height: Knob.size)
					.offset(x: 750, y: 58)
				Text("TURN / PUSH").modifier(Small()).frame(width: Knob.size).offset(x: 750, y: 206)
			}
			.frame(width: Self.size.width, height: Self.size.height - 8)
			HStack {
				ForEach(0..<2, id: \.self) { index in
					if index == 1 { Spacer() }
					UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).fill(Color(white: 0.05)).frame(width: 74, height: 8)
				}
			}
			.padding(.horizontal, 70)
		}
		.frame(width: Self.size.width, height: Self.size.height)
	}

	private struct Small: ViewModifier {
		func body(content: Content) -> some View {
			content.font(.custom("Avenir Next", size: 8.5).weight(.medium)).tracking(2).foregroundStyle(Color(white: 0.5))
		}
	}
}

/// Brushed black metal.
private struct Metal: View {
	var body: some View {
		let shape = RoundedRectangle(cornerRadius: 11)
		Canvas { context, size in
			var random = SystemRandomNumberGenerator()
			for line in 0..<Int(size.height * 2) {
				let y = CGFloat(line) / 2
				let shade = 0.16 - 0.055 * y / size.height + .random(in: -0.009...0.009, using: &random)
				context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(Color(red: shade, green: shade, blue: shade + 0.007)))
			}
		}
		.drawingGroup()
		.clipShape(shape)
		.overlay(shape.strokeBorder(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.2), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)))
	}
}

/// A ridged aluminium knob. The light on its face stays where it is while the knob turns.
private struct Knob: View {
	let clicks: Int
	let isPushed: Bool
	static let size: CGFloat = 126

	var body: some View {
		ZStack {
			Circle().fill(.black.opacity(0.75)).blur(radius: 9).offset(y: isPushed ? 5 : 11)
			ZStack {
				Circle().fill(Color(white: 0.36))
				Canvas { context, size in
					let middle = CGPoint(x: size.width / 2, y: size.height / 2)
					for ridge in 0..<90 {
						let angle = Angle.degrees(Double(ridge) * 4).radians
						var path = Path()
						path.move(to: CGPoint(x: middle.x + cos(angle) * 56.5, y: middle.y + sin(angle) * 56.5))
						path.addLine(to: CGPoint(x: middle.x + cos(angle) * 62.5, y: middle.y + sin(angle) * 62.5))
						context.stroke(path, with: .color(Color(white: 0.13)), lineWidth: 1.7)
					}
				}
				.rotationEffect(turned)
				Circle().fill(AngularGradient(stops: Self.sheen, center: .center, angle: .degrees(52))).padding(7)
				Circle().strokeBorder(Color(white: 0.88), lineWidth: 0.8).padding(7)
				Capsule().fill(Color(white: 0.1)).frame(width: 3.4, height: 15).offset(y: -44).rotationEffect(turned)
			}
			.scaleEffect(isPushed ? 0.975 : 1)
		}
		.animation(.easeOut(duration: 0.09), value: clicks)
		.animation(.easeOut(duration: 0.08), value: isPushed)
	}

	/// 24 clicks go once around.
	private var turned: Angle { .degrees(Double(clicks) * 15 - 35) }

	private static let sheen = (0...72).map { step in
		let angle = Double(step) * 5 * .pi / 180
		return Gradient.Stop(color: Color(white: (150 + 58 * cos(2 * angle) + 10 * cos(6 * angle)) / 255), location: Double(step) / 72)
	}
}

/// What hands do to the knob.
@MainActor struct KnobEvents {
	var turn: (Int) -> Void
	var push: (Bool) -> Void
}

/// Feels the mouse on the knob: a click pushes it, dragging around it turns it.
private struct KnobPad: NSViewRepresentable {
	let events: KnobEvents

	func makeNSView(context: Context) -> Pad { Pad(events) }
	func updateNSView(_ pad: Pad, context: Context) {}

	final class Pad: NSView {
		private let events: KnobEvents
		private var grip: CGFloat?
		private var isTurning = false

		init(_ events: KnobEvents) {
			self.events = events
			super.init(frame: .zero)
		}

		required init?(coder: NSCoder) { nil }

		override var mouseDownCanMoveWindow: Bool { false }
		override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

		private func angle(_ event: NSEvent) -> CGFloat {
			let point = convert(event.locationInWindow, from: nil)
			return atan2(point.x - bounds.midX, point.y - bounds.midY) * 180 / .pi
		}

		override func mouseDown(with event: NSEvent) {
			grip = angle(event)
			isTurning = false
			events.push(true)
		}

		override func mouseDragged(with event: NSEvent) {
			guard let grip else { return }
			var moved = angle(event) - grip
			if moved > 180 { moved -= 360 } else if moved < -180 { moved += 360 }
			let clicks = Int(moved / 15)
			guard clicks != 0 else { return }
			isTurning = true
			self.grip = grip + CGFloat(clicks) * 15
			events.turn(clicks)
		}

		override func mouseUp(with event: NSEvent) {
			grip = nil
			events.push(false)
		}
	}
}
