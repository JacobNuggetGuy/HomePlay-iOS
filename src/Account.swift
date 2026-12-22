import Security
import SwiftUI

// API tokens belong to one profile and one exact server. Never persist in the profile JSON.
enum Credentials {
    struct Failure: LocalizedError {
        var status: OSStatus
        var errorDescription: String? { "Keychain access failed (\(status)). Check the app’s signing profile." }
    }
    static func query(_ id: UUID, google: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: google ? "HomePlay.YouTube" : "HomePlay.Invidious",
            kSecAttrAccount as String: id.uuidString,
        ]
    }
    static func read(_ id: UUID, server: String, google: Bool = false) -> String? {
        guard !server.isEmpty else { return nil }
        var q = query(id, google: google)
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data,
            let record = try? JSONDecoder().decode([String: String].self, from: data), record["server"] == server
        else { return nil }
        return record["token"]
    }
    static func clear(_ id: UUID, google: Bool = false) throws {
        let status = SecItemDelete(query(id, google: google) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw Failure(status: status) }
    }
    static func save(_ id: UUID, server: String, token: String, google: Bool = false) throws {
        var q = query(id, google: google)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecValueData as String] = try JSONEncoder().encode(["server": server, "token": token])
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
}
struct Account {
    let server: String
    let token: String
    func send(_ path: String, method: String = "GET") async throws -> Data {
        let url = try Server.url(server).appendingPathComponent("api/v1/auth/" + path)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else { throw HTTPFailure(code: status) }
        return data
    }
    func entries(_ path: String) async throws -> [Entry] {
        try await Decode.page(JSONSerialization.jsonObject(with: send(path))).items
    }
    func change(_ item: Entry, remove: Bool) async throws {
        guard item.kind == .channel && Entry.valid(item.key) else { throw Problem.format }
        _ = try await send("subscriptions/" + item.key, method: remove ? "DELETE" : "POST")
    }
}
struct AccountScreen: View {
    @Environment(Store.self) var store
    @State private var token = ""
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        Form {
            Section {
                Text(store.prefs.server)
                if store.account != nil {
                    Text("\(store.remoteChannels.count) subscriptions")
                    Button("Refresh subscriptions") { connect() }
                    Button("Disconnect", role: .destructive) {
                        do {
                            try store.disconnect()
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                } else {
                    SecureField("Invidious API token", text: $token).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Connect") { connect() }.disabled(
                        token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } footer: {
                Text(
                    "Only enter an API token issued by this Invidious server. Grant access to subscriptions, feed and playlists. Connecting switches Following to the server account. Disconnecting restores local follows and deletes this token from Keychain. Revoke it on the server if needed."
                )
            }.disabled(busy)
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
        }.navigationTitle("Invidious account").navigationBarTitleDisplayMode(.inline)
    }
    func connect() {
        let id = store.profile.id
        let account =
            store.account
            ?? Account(server: store.prefs.server, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let channels = try await account.entries("subscriptions")
                guard id == store.profile.id, store.prefs.server == account.server else { return }
                if store.account == nil { try Credentials.save(id, server: account.server, token: account.token) }
                token = ""
                store.account = account
                store.remoteChannels = channels
                store.remoteFailure = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
struct ServerPlaylists: View {
    @Environment(Store.self) var store
    @State private var lists: [Entry]?
    @State private var error: String?
    @State private var revision = UUID()
    var body: some View {
        List {
            if let error {
                Retry(message: error) { revision = UUID() }
            } else if let lists {
                if lists.isEmpty { Text("No playlists on this server.") }
                ForEach(lists) { item in
                    NavigationLink(item.title) { ServerPlaylist(item: item) }
                }
            } else {
                ProgressView()
            }
        }.navigationTitle("Invidious playlists").task(id: revision) {
            error = nil
            do { lists = try await store.account?.entries("playlists") ?? [] } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct ServerPlaylist: View {
    @Environment(Store.self) var store
    let item: Entry
    @State private var videos: [Entry]?
    @State private var error: String?
    @State private var revision = UUID()
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if let error {
                    Retry(message: error) { revision = UUID() }
                } else if let videos {
                    if let first = videos.first {
                        Button("Play loaded videos") { store.play(first, rest: Array(videos.dropFirst())) }
                    } else {
                        Text("This playlist is empty.")
                    }
                    ForEach(videos) { video in Tile(item: video) }
                } else {
                    ProgressView()
                }
            }.padding()
        }.navigationTitle(item.title)
            .task(id: revision) {
                error = nil
                guard let account = store.account, Entry.valid(item.key) else {
                    error = "Check your account connection."
                    return
                }
                do { videos = try await account.entries("playlists/" + item.key).filter { $0.kind == .video } } catch {
                    self.error = error.localizedDescription
                }
            }
    }
}
