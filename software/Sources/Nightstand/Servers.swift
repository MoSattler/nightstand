import AppKit
import PlayerCore
import Security
import SwiftUI

/// The two servers: their addresses in the app's settings, their API keys in the keychain.
enum Server: String, CaseIterable, Identifiable {
	case audiobookshelf, navidrome

	var id: String { rawValue }
	var name: String { self == .audiobookshelf ? "Audiobookshelf" : "Navidrome" }
	var brings: String { self == .audiobookshelf ? "Books and podcasts" : "Music" }

	/// Where its web page makes API keys.
	func keyPage(at address: String) -> URL? {
		let page = self == .audiobookshelf ? "/audiobookshelf/config/api-keys" : "/app/#/player"
		return (try? serverAddress(address)).flatMap { URL(string: $0.absoluteString + page) }
	}

	var address: String {
		get { UserDefaults.standard.string(forKey: "\(rawValue).address") ?? "" }
		nonmutating set { UserDefaults.standard.set(newValue, forKey: "\(rawValue).address") }
	}

	private var item: [CFString: Any] {
		[kSecClass: kSecClassGenericPassword, kSecAttrService: Bundle.main.bundleIdentifier ?? "nightstand", kSecAttrAccount: rawValue]
	}

	var apiKey: String? {
		var answer: CFTypeRef?
		let query = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
		guard SecItemCopyMatching(query as CFDictionary, &answer) == errSecSuccess, let data = answer as? Data else { return nil }
		return String(decoding: data, as: UTF8.self)
	}

	/// Nil forgets the key.
	func keep(apiKey: String?) throws {
		SecItemDelete(item as CFDictionary)
		guard let apiKey else { return }
		let status = SecItemAdd(item.merging([kSecValueData: Data(apiKey.utf8)]) { $1 } as CFDictionary, nil)
		guard status == errSecSuccess else { throw Trouble("The keychain didn't keep the key (\(status))") }
	}
}

/// Connects the player to the servers it has keys for.
@MainActor @Observable final class Connections {
	/// Whose key each connected server has, or why it isn't connected.
	private(set) var users: [Server: String] = [:]
	private(set) var troubles: [Server: String] = [:]
	private(set) var connecting: Set<Server> = []
	@ObservationIgnored private let deck: Deck

	init(deck: Deck) { self.deck = deck }

	/// Uses the keys kept from last time. They are tried only when something is opened, so a server
	/// that is off doesn't hold up the player.
	func reconnect() -> Bool {
		for server in Server.allCases {
			guard let key = server.apiKey, !server.address.isEmpty else { continue }
			users[server] = ""
			use(server, address: server.address, apiKey: key)
		}
		return !users.isEmpty
	}

	func connect(_ server: Server, address: String, apiKey: String) async {
		connecting.insert(server)
		troubles[server] = nil
		defer { connecting.remove(server) }
		do {
			let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
			let user = switch server {
			case .audiobookshelf: try await Audiobookshelf(address: address, apiKey: key).username()
			case .navidrome: try await Navidrome(address: address, apiKey: key, cache: Self.cache).username()
			}
			try server.keep(apiKey: key)
			server.address = address
			users[server] = user
			use(server, address: address, apiKey: key)
		} catch {
			troubles[server] = error.localizedDescription
		}
	}

	func forget(_ server: Server) {
		try? server.keep(apiKey: nil)
		users[server] = nil
		if server == .audiobookshelf { deck.shelf = nil } else { deck.records = nil }
	}

	private func use(_ server: Server, address: String, apiKey: String) {
		switch server {
		case .audiobookshelf: deck.shelf = try? Audiobookshelf(address: address, apiKey: apiKey)
		case .navidrome: deck.records = try? Navidrome(address: address, apiKey: apiKey, cache: Self.cache)
		}
	}

	private static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("nightstand")
}

struct ServersView: View {
	let connections: Connections

	var body: some View {
		Form { ForEach(Server.allCases) { ServerSection(server: $0, connections: connections) } }
			.formStyle(.grouped)
			.frame(width: 460)
			.fixedSize()
	}
}

private struct ServerSection: View {
	let server: Server
	let connections: Connections
	@State private var address: String
	@State private var apiKey = ""

	init(server: Server, connections: Connections) {
		self.server = server
		self.connections = connections
		_address = State(initialValue: server.address)
	}

	var body: some View {
		Section {
			if let user = connections.users[server] {
				LabeledContent(user.isEmpty ? "Connected" : "Connected as \(user)") {
					Button("Disconnect") { connections.forget(server) }
				}
				LabeledContent("Address", value: address)
			} else {
				TextField("Address", text: $address, prompt: Text("\(server.rawValue).example.com"))
				SecureField("API key", text: $apiKey)
				HStack {
					if let page = server.keyPage(at: address) { Link("Make a key", destination: page) }
					Spacer()
					if connections.connecting.contains(server) { ProgressView().controlSize(.small) }
					Button("Connect") {
						Task {
							await connections.connect(server, address: address, apiKey: apiKey)
							if connections.users[server] != nil { apiKey = "" }
						}
					}
					.disabled(address.isEmpty || apiKey.isEmpty || connections.connecting.contains(server))
				}
				if let trouble = connections.troubles[server] { Text(trouble).foregroundStyle(.red) }
			}
		} header: {
			Text(server.name)
			Text(server.brings)
		}
	}
}
