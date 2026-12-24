import SwiftUI

/// YouTube account via the TV device pairing — the exact flow the Roku uses
/// (client identity scraped from base.js, /o/oauth2/device/code, token
/// polling) — plus subscriptions through the same Innertube browse backend.
/// Replaces the redirect-based OAuth that Google blocks for unofficial apps.

// MARK: - Token storage (Keychain via the app's Credentials helper)

enum YouTubeSession {
    static let serverKey = "youtube-tv"
    struct StoredToken: Codable {
        var accessToken: String
        var refreshToken: String
        var expires: TimeInterval
        var clientId: String
        var clientSecret: String
    }

    static func read(_ profile: UUID) -> StoredToken? {
        guard let raw = Credentials.read(profile, server: serverKey, google: true) else { return nil }
        return raw.data(using: .utf8).flatMap { try? JSONDecoder().decode(StoredToken.self, from: $0) }
    }

    static func save(_ profile: UUID, _ token: StoredToken) throws {
        try Credentials.clear(profile, google: true)
        let data = try JSONEncoder().encode(token)
        try Credentials.save(
            profile, server: serverKey, token: String(data: data, encoding: .utf8) ?? "", google: true)
    }

    /// A fresh access token, refreshing when expired. nil when disconnected.
    static func accessToken(for profile: UUID) async -> String? {
        guard var token = read(profile) else { return nil }
        if token.expires < Date().timeIntervalSince1970 {
            guard let refreshed = try? await TVPairing.refresh(
                TVPairing.Token(
                    accessToken: token.accessToken, refreshToken: token.refreshToken,
                    expires: token.expires, clientId: token.clientId,
                    clientSecret: token.clientSecret))
            else { return nil }
            token.accessToken = refreshed.accessToken
            token.expires = refreshed.expires
            try? save(profile, token)
        }
        return token.accessToken
    }
}

// MARK: - Store extension (keeps the names the app already uses)

extension Store {
    /// Subscriptions via the Roku backend: FEsubscriptions browse with the
    /// paired account's token. Fills youtubeVideos (latest subscription
    /// videos) and youtubeChannels (the subscribed channels).
    @MainActor func syncYouTube(rotate: Bool = false) async {
        guard prefs.googleClient != nil else { return }
        youtubeBusy = true
        defer { youtubeBusy = false }
        guard let token = await YouTubeSession.accessToken(for: profile.id) else {
            youtubeError = "YouTube session expired. Pair again in Profile."
            return
        }
        do {
            let feeds = try await Innertube.browse(
                id: "FEsubscriptions", accessToken: token)
            var videos: [Entry] = []
            var channels: [Entry] = []
            for row in feeds.flatMap(\.items) {
                guard let entry = Decode.entry(row) else { continue }
                if entry.kind == .video {
                    videos.append(entry)
                    if let channel = entry.creator { channels.append(channel) }
                } else if entry.kind == .channel {
                    channels.append(entry)
                }
            }
            youtubeError = nil
            youtubeVideos = videos.unique()
            youtubeChannels = channels.unique()
            if let account = try? await TVPairing.accounts(accessToken: token),
                let mine = account.first(where: { $0.identityToken.isEmpty })
            {
                profile.youtubeChannel = Entry(
                    kind: .channel, key: "me", title: mine.name,
                    image: secureURL(mine.photo ?? ""))
            }
        } catch {
            youtubeError = error.localizedDescription
        }
    }

    /// A page of subscription videos for the subscriptions view.
    @MainActor func subscriptionsPage(next: String?) async throws -> Page {
        guard let token = await YouTubeSession.accessToken(for: profile.id) else {
            throw PairingError.poll("Pair again in Profile.")
        }
        let feeds = try await Innertube.browse(
            id: "FEsubscriptions", continuation: next, accessToken: token)
        let items = feeds.flatMap(\.items).compactMap(Decode.entry).unique()
        return Page(items: items, next: feeds.last?.continuation)
    }
}

// MARK: - Pairing account screen

struct YouTubeAccount: View {
    @Environment(Store.self) var store
    @State private var busy = false
    @State private var issue: String?
    @State private var pairing: TVPairing.DeviceCode?
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        Form {
            if store.prefs.googleClient != nil {
                Section {
                    ChannelIdentity(profile: store.profile)
                    if let error = store.youtubeError { Text(error).font(.footnote) }
                    Button("Refresh account") { Task { await store.syncYouTube() } }
                        .disabled(store.youtubeBusy)
                    Button("Disconnect YouTube", role: .destructive) {
                        do {
                            try Credentials.clear(store.profile.id, google: true)
                            store.prefs.googleClient = nil
                            store.clearConnectedFeed()
                            store.save()
                            issue = nil
                        } catch { issue = error.localizedDescription }
                    }
                } footer: {
                    Text(
                        "Your subscriptions appear in Following. Disconnect removes this profile's token from the Keychain."
                    )
                }
            } else if let pairing {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            Text(pairing.userCode)
                                .font(.system(size: 34, weight: .bold, design: .monospaced))
                                .textSelection(.enabled)
                            Link(destination: URL(string: pairing.verificationUrl)!) {
                                Label("Open \(pairing.verificationUrl)", systemImage: "safari")
                            }
                        }
                        Spacer()
                    }
                } header: {
                    Text("Enter this code at")
                } footer: {
                    Text(
                        "Open the link on this iPhone or any device, sign in with your Google account, and enter the code. This is the same TV pairing the Roku uses."
                    )
                }
                Section {
                    HStack {
                        if busy { ProgressView() }
                        Text("Waiting for YouTube…")
                    }
                    Button("Cancel", role: .destructive) {
                        pollTask?.cancel()
                        self.pairing = nil
                    }
                }
            } else {
                Section {
                    Button {
                        startPairing()
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text(busy ? "Contacting YouTube…" : "Pair with YouTube")
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }.disabled(busy)
                } header: {
                    Text("YouTube subscriptions")
                } footer: {
                    Text(
                        "Pairs this iPhone with your YouTube account using the YouTube TV code — the same flow HomePlay uses on Roku. Subscriptions show up in Following."
                    )
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
        }.navigationTitle("YouTube account")
            .onDisappear { pollTask?.cancel() }
    }

    func startPairing() {
        busy = true
        issue = nil
        let profileID = store.profile.id
        Task {
            defer { busy = false }
            do {
                let identity = try await TVPairing.clientIdentity()
                let code = try await TVPairing.deviceCode(clientId: identity.clientId)
                pairing = code
                pollTask = Task {
                    do {
                        let token = try await TVPairing.poll(identity: identity, device: code)
                        guard !Task.isCancelled, profileID == store.profile.id else { return }
                        let account = (try? await TVPairing.accounts(accessToken: token.accessToken))?
                            .first
                        try YouTubeSession.save(
                            profileID,
                            YouTubeSession.StoredToken(
                                accessToken: token.accessToken, refreshToken: token.refreshToken,
                                expires: token.expires, clientId: token.clientId,
                                clientSecret: token.clientSecret))
                        store.prefs.googleClient = account?.name ?? "YouTube"
                        if let account {
                            store.profile.youtubeChannel = Entry(
                                kind: .channel, key: "me", title: account.name,
                                image: secureURL(account.photo ?? ""))
                        }
                        store.clearConnectedFeed()
                        store.save()
                        pairing = nil
                        await store.syncYouTube()
                    } catch is CancellationError {
                        // user cancelled
                    } catch {
                        issue = error.localizedDescription
                        pairing = nil
                    }
                }
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}

// MARK: - Subscriptions view (now the real subscription feed)

struct YouTubeSubscriptions: View {
    @Environment(Store.self) var store
    @State private var page = Page()
    @State private var failure: String?
    @State private var busy = false
    @State private var revision = UUID()
    @State private var loaded: UUID?

    var body: some View {
        ScrollView {
            LazyVStack {
                ForEach(page.items) { Tile(item: $0) }
                if busy {
                    ProgressView()
                } else if let failure {
                    Retry(message: failure) { revision = UUID() }
                } else if page.next != nil {
                    Button("Load more") { revision = UUID() }
                } else if page.items.isEmpty {
                    Text("No subscriptions")
                }
            }.padding()
        }.navigationTitle("YouTube subscriptions").task(id: revision) {
            guard store.prefs.googleClient != nil, loaded != revision else { return }
            let request = revision
            busy = true
            failure = nil
            defer { busy = false }
            do {
                let result = try await store.subscriptionsPage(next: page.next)
                guard !Task.isCancelled, request == revision else { return }
                loaded = request
                page.items += result.items.unique(excluding: page.items)
                page.next = result.next
            } catch { failure = error.localizedDescription }
        }
    }
}

// MARK: - Identity row

struct ChannelIdentity: View {
    let profile: Profile
    var body: some View {
        HStack(spacing: 14) {
            Avatar(url: profile.youtubeChannel?.artwork, size: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.displayName).font(.headline)
                Text(
                    profile.preferences.googleClient == nil
                        ? "Not connected" : "Connected with YouTube TV")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
