import AuthenticationServices
import CryptoKit
import SwiftUI

enum GoogleError: String, LocalizedError {
    case invalid = "Enter the iOS client ID for this app from Google Cloud."
    case callback = "Sign-in could not be verified. Try again."
    case token = "Google couldn’t connect your account. Try again or contact the app developer."
    case session = "Couldn’t open Google sign-in."
    case expired = "YouTube access expired. Disconnect and sign in again."
    var errorDescription: String? { rawValue }
}

@MainActor final class GoogleLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var auth: ASWebAuthenticationSession?
    private let window: UIWindow
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }

    func authorize(client: String) async throws -> String {
        guard
            client.range(of: "^[0-9]+-[A-Za-z0-9_-]+[.]apps[.]googleusercontent[.]com$", options: .regularExpression)
                != nil
        else { throw GoogleError.invalid }
        let scheme = client.split(separator: ".").reversed().joined(separator: ".")
        let redirect = scheme + ":/oauth2redirect"
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(
                of: "=", with: "")
        let params = [
            "client_id": client, "redirect_uri": redirect, "response_type": "code", "state": state,
            "scope": "https://www.googleapis.com/auth/youtube.readonly", "prompt": "consent",
            "code_challenge": challenge, "code_challenge_method": "S256",
        ]
        let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!.appending(
            queryItems: params.map { URLQueryItem(name: $0.key, value: $0.value) })
        defer { auth = nil }
        let result: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { value, error in
                if let value {
                    continuation.resume(returning: value)
                } else {
                    continuation.resume(throwing: error ?? GoogleError.callback)
                }
            }
            session.presentationContextProvider = self
            auth = session
            if !session.start() { continuation.resume(throwing: GoogleError.session) }
        }
        guard result.scheme == scheme, result.path == "/oauth2redirect",
            let items = URLComponents(url: result, resolvingAgainstBaseURL: false)?.queryItems,
            items.first(where: { $0.name == "state" })?.value == state,
            let code = items.first(where: { $0.name == "code" })?.value
        else { throw GoogleError.callback }
        let data = try await Self.tokens([
            "client_id": client, "grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
            "code_verifier": verifier,
        ])
        guard let refresh = data["refresh_token"] as? String else { throw GoogleError.token }
        return refresh
    }
    static func tokens(_ fields: [String: String]) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await send(request)
        guard response.statusCode == 200, let json = try JSONSerialization.jsonObject(with: data) as? JSON else {
            throw GoogleError.token
        }
        return json
    }
    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GoogleError.session }
        return (data, http)
    }
    static func channels(client: String, id: UUID, page: String?) async throws -> Page {
        guard let refresh = Credentials.read(id, server: client, google: true) else { throw GoogleError.expired }
        let reply = try await tokens(["client_id": client, "grant_type": "refresh_token", "refresh_token": refresh])
        guard let access = reply["access_token"] as? String else { throw GoogleError.expired }
        var params = ["part": "snippet", "mine": "true", "maxResults": "50", "order": "alphabetical"]
        params["pageToken"] = page
        var request = URLRequest(
            url: URL(string: "https://www.googleapis.com/youtube/v3/subscriptions")!.appending(
                queryItems: params.map { URLQueryItem(name: $0.key, value: $0.value) }))
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw HTTPFailure(code: response.statusCode) }
        guard let root = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Problem.format }
        let entries = root.rows("items").map { item in
            let s = item.field("snippet")
            return Entry(
                kind: .channel, key: s.field("resourceId").str("channelId"), title: s.str("title"),
                image: secureURL(s.field("thumbnails").field("medium").str("url")))
        }
        return Page(items: entries.unique(), next: root["nextPageToken"] as? String)
    }
}

struct YouTubeAccount: View {
    @Environment(Store.self) var store
    private let configuredID = (Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    @State private var client = ""
    @State private var busy = false
    @State private var issue: String?
    var body: some View {
        Form {
            if store.prefs.googleClient != nil {
                Section {
                    NavigationLink("View YouTube subscriptions") { YouTubeSubscriptions() }
                    Button("Disconnect YouTube", role: .destructive) {
                        do {
                            try Credentials.clear(store.profile.id, google: true)
                            store.prefs.googleClient = nil
                            store.save()
                            issue = nil
                        } catch { issue = error.localizedDescription }
                    }
                    Link(
                        "Manage Google permissions",
                        destination: URL(string: "https://myaccount.google.com/connections")!)
                } footer: {
                    Text(
                        "Find YouTube subscriptions in Following. Disconnect removes this profile’s token from Keychain. Revoke access separately with Google."
                    )
                }
            } else {
                Section {
                    if configuredID.isEmpty {
                        Text(
                            "YouTube sign-in isn’t set up in this build. You can still watch videos and follow channels on this iPhone."
                        )
                        DisclosureGroup("Advanced setup for self-built apps") {
                            Text(
                                "Use a Google iOS client for \(Bundle.main.bundleIdentifier ?? "this app") with YouTube Data API v3 enabled."
                            )
                            TextField("Public iOS client ID", text: $client).textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            signIn
                        }
                    } else {
                        signIn
                    }
                } header: {
                    Text("YouTube subscriptions")
                } footer: {
                    Text(
                        "Google opens on this iPhone. HomePlay can read your subscriptions. It won’t change your YouTube likes or follows."
                    )
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            Section {
                Link(destination: URL(string: "https://yt.be/activate")!) {
                    Label("Enter a code from your TV", systemImage: "tv")
                }
            } header: {
                Text("Sign in on Roku")
            } footer: {
                Text(
                    "Open YouTube sign-in on your Roku first. Enter the code shown on your TV on Google’s website. This connects the TV only."
                )
            }
        }.navigationTitle("YouTube account")
    }
    var signIn: some View {
        Button {
            login()
        } label: {
            HStack {
                if busy { ProgressView() }
                Text(busy ? "Connecting…" : "Sign in with Google")
            }.frame(maxWidth: .infinity, minHeight: 44)
        }.disabled(busy || (configuredID.isEmpty && client.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }
    func login() {
        guard
            let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: {
                $0.activationState == .foregroundActive
            })?.keyWindow
        else {
            issue = GoogleError.session.localizedDescription
            return
        }
        let id = store.profile.id
        let value = configuredID.isEmpty ? client.trimmingCharacters(in: .whitespacesAndNewlines) : configuredID
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                let token = try await GoogleLogin(window: window).authorize(client: value)
                guard store.profile.id == id else { return }
                try Credentials.clear(id, google: true)
                try Credentials.save(id, server: value, token: token, google: true)
                store.prefs.googleClient = value
                store.save()
            } catch ASWebAuthenticationSessionError.canceledLogin {
                issue = nil
            } catch { issue = error.localizedDescription }
        }
    }
}
struct YouTubeSubscriptions: View {
    @Environment(Store.self) var store
    @State private var page = Page()
    @State private var failure: String?
    @State private var busy = false
    @State private var revision = UUID()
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
            guard let client = store.prefs.googleClient else { return }
            busy = true
            failure = nil
            defer { busy = false }
            do {
                let result = try await GoogleLogin.channels(client: client, id: store.profile.id, page: page.next)
                page.items += result.items.unique(excluding: page.items)
                page.next = result.next
            } catch { failure = error.localizedDescription }
        }
    }
}
