import SwiftUI

@main
struct HomePlayApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                #if targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("--dash-smoke-test") {
                        NavigationStack { DASHExperiment(smokeTest: true) }
                    } else {
                        Root()
                    }
                #else
                    Root()
                #endif
            }.environment(store)
                .onChange(of: phase) { _, phase in
                    if phase != .active { store.save() }
                }
        }
    }
}

@Observable @MainActor
final class Store {
    private(set) var others: [Profile] = []
    var profile: Profile { didSet { scheduleSave() } }
    var library: Library {
        get { profile.library }
        set { profile.library = newValue }
    }
    var prefs: Preferences {
        get { profile.preferences }
        set { profile.preferences = newValue }
    }
    var accent: Color { Palette.color(prefs.accent) }
    var catalog: Catalog { Catalog(server: prefs.server) }
    var youtubeChannels: [Entry] = []
    var youtubeVideos: [Entry] = []
    var youtubeError: String?
    var youtubeBusy = false
    var youtubeOffset = 0
    var googleRequest = UUID()
    func clearConnectedFeed() {
        googleRequest = UUID()
        youtubeOffset = 0
        youtubeChannels = []
        youtubeVideos = []
        youtubeError = nil
        youtubeBusy = false
        profile.youtubeChannel = nil
    }
    var account: Account?
    var remoteChannels: [Entry] = []
    var remoteFailure: String?
    var follows: [Entry] { account == nil ? library.subscriptions : remoteChannels }
    func restoreAccount() {
        remoteChannels = []
        remoteFailure = nil
        account = Credentials.read(profile.id, server: prefs.server).map { Account(server: prefs.server, token: $0) }
    }
    func disconnect() throws {
        try Credentials.clear(profile.id)
        account = nil
        remoteChannels = []
        remoteFailure = nil
    }
    func syncFollows() async {
        guard let account else { return }
        let id = profile.id
        do {
            let channels = try await account.entries("subscriptions")
            guard profile.id == id, self.account?.token == account.token else { return }
            remoteChannels = channels
            remoteFailure = nil
        } catch { if !Task.isCancelled && id == profile.id { remoteFailure = error.localizedDescription } }
    }
    var tab = 0
    var query = ""
    var now: Entry?
    var queue: [Entry] = []
    var back: [Entry] = []
    var start = 0.0
    var selection = UUID()
    var error: String?
    var custom: UIImage?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var writable = true
    private static var root: URL {
        URL.applicationSupportDirectory.appendingPathComponent("HomePlay", isDirectory: true)
    }
    private static var file: URL { root.appendingPathComponent("library.json") }
    private var iconFile: URL { Self.root.appendingPathComponent(profile.id.uuidString + ".png") }

    init() {
        var saved: [Profile] = []
        do {
            try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: Self.file.path) {
                saved = try JSONDecoder().decode([Profile].self, from: Data(contentsOf: Self.file))
            }
        } catch {
            writable = false
            self.error = "Couldn’t read the library. Saving is disabled to protect your existing data."
        }
        profile = saved.first ?? Profile(name: "Guest")
        others = Array(saved.dropFirst())
        custom = UIImage(contentsOfFile: iconFile.path)
        restoreAccount()
    }
    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.save()
        }
    }
    func save() {
        saving?.cancel()
        guard writable else { return }
        do { try JSONEncoder().encode([profile] + others).write(to: Self.file, options: .atomic) } catch {
            self.error = "Couldn’t save changes. Check available iPhone storage."
        }
    }
    func use(_ new: Profile) {
        guard new.id != profile.id else { return }
        now = nil
        back = []
        queue = []
        query = ""
        tab = 0
        others.removeAll { $0.id == new.id }
        others.append(profile)
        profile = new
        youtubeOffset = 0
        youtubeChannels = []
        youtubeVideos = []
        youtubeError = nil
        youtubeBusy = false
        googleRequest = UUID()
        custom = UIImage(contentsOfFile: iconFile.path)
        restoreAccount()
        save()
    }
    func remove(_ other: Profile) {
        guard other.id != profile.id else { return }
        do {
            try Credentials.clear(other.id)
            try Credentials.clear(other.id, google: true)
        } catch {
            self.error = error.localizedDescription
            return
        }
        others.removeAll { $0.id == other.id }
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(other.id.uuidString + ".png"))
        save()
    }
    func setIcon(_ image: UIImage?) throws {
        if let image {
            guard let data = image.pngData() else { throw Problem.format }
            try data.write(to: iconFile, options: .atomic)
        } else if FileManager.default.fileExists(atPath: iconFile.path) {
            try FileManager.default.removeItem(at: iconFile)
        }
        custom = image
        prefs.bar.icon = image == nil ? "Circle" : "Custom"
    }
    func play(_ item: Entry, startOver: Bool = false, rest: [Entry]? = nil) {
        guard item.kind == .video else { return }
        if let old = now, old.id != item.id { back = Array(([old] + back).prefix(60)) }
        if let rest { queue = rest.unique() }
        queue.removeAll { $0.id == item.id }
        start = startOver || !prefs.history || !prefs.remember || item.live ? 0 : library.resume[item.id]?.time ?? 0
        selection = UUID()
        now = item
    }
    func previous() {
        guard let first = back.first else { return }
        back.removeFirst()
        if let old = now { queue.insert(old, at: 0) }
        start = prefs.history && prefs.remember && !first.live ? library.resume[first.id]?.time ?? 0 : 0
        selection = UUID()
        now = first
    }
    func search(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        query = text
        tab = 1
        if prefs.searchHistory { library.search(text) }
    }
}

enum Palette {
    static let colors: [(String, UInt32)] = [
        ("Mint", 0x70ead7), ("Blue", 0x8dbdff), ("Peach", 0xffbb98), ("Lavender", 0xd4b8ff),
        ("Amber", 0xf2ca76), ("Rose", 0xf3a7bf), ("Lime", 0xbeea8f), ("Ice", 0xaee4f2),
        ("Coral", 0xff9b98), ("Ocean", 0x81d9ff), ("Orchid", 0xf0a8fa), ("Lemon", 0xf7e88d),
        ("Scarlet", 0xff4359), ("White", 0xffffff), ("Slate", 0x536478),
    ]
    static func color(_ name: String) -> Color {
        let n = colors.first { $0.0 == name }?.1 ?? colors[0].1
        return Color(red: Double(n >> 16) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }
}

struct CanvasBackground: View {
    @Environment(Store.self) var store
    var body: some View {
        let surface: Color =
            switch store.prefs.theme {
            case "OLED": .black
            case "Dusk": Color(red: 0.085, green: 0.062, blue: 0.13)
            default: Color(red: 0.053, green: 0.082, blue: 0.115)
            }
        LinearGradient(
            colors: [store.accent.opacity(store.prefs.theme == "OLED" ? 0 : 0.09), .clear], startPoint: .topLeading,
            endPoint: .center
        )
        .background(surface).ignoresSafeArea()
    }
}
struct StartupCover: View {
    @Environment(Store.self) var store
    @State private var settled = false
    var body: some View {
        ZStack {
            CanvasBackground()
            VStack(spacing: 18) {
                Image(systemName: "play.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 85, height: 85)
                    .background(store.accent, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
                    .scaleEffect(settled ? 1 : 0.78)
                    .rotationEffect(.degrees(settled ? 0 : -9))
                Text("HomePlay").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .opacity(settled ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.spring(response: 0.43, dampingFraction: 0.72)) { settled = true } }
    }
}

struct Root: View {
    @Environment(Store.self) var store
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var settings = false
    @State private var showStartup = true
    var body: some View {
        @Bindable var model = store
        TabView(selection: $model.tab) {
            stack { Home() }.tabItem { Label("Home", systemImage: "house.fill") }.tag(0)
            stack { SearchScreen() }.tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(1)
            stack { LiveScreen() }.tabItem { Label("Live", systemImage: "dot.radiowaves.left.and.right") }.tag(4)
            stack { Following() }.tabItem { Label("Following", systemImage: "rectangle.stack.fill") }.tag(2)
            stack { LibraryScreen() }.tabItem { Label("Library", systemImage: "books.vertical.fill") }.tag(3)
        }
        .id(store.profile.id)
        .task(id: store.profile.id) { await store.syncFollows() }
        .task(id: "\(store.profile.id)-\(store.prefs.googleClient ?? "")") { await store.syncYouTube() }
        .sheet(isPresented: $settings) { SettingsScreen() }
        .overlay(alignment: .bottom) {
            if store.now != nil { PlayerSheet() }
        }
        .overlay {
            if showStartup && !reduceMotion && !store.prefs.reducedMotion { StartupCover().transition(.opacity) }
        }
        .task {
            guard showStartup else { return }
            if !reduceMotion && !store.prefs.reducedMotion {
                try? await Task.sleep(for: .milliseconds(780))
                withAnimation(.easeOut(duration: 0.20)) { showStartup = false }
            } else {
                showStartup = false
            }
        }
        .tint(store.accent).preferredColorScheme(.dark)
        .alert("HomePlay", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
    func stack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            settings = true
                        } label: {
                            if let channel = store.profile.youtubeChannel {
                                Avatar(url: channel.artwork, size: 34)
                            } else {
                                Image(systemName: "person.crop.circle").font(.title2)
                            }
                        }.accessibilityLabel("\(store.profile.displayName), settings")
                    }
                }
                .navigationDestination(for: Entry.self) { item in Listing(item: item) }
        }
    }
}

struct Art: View {
    let url: URL?
    var avatar = false
    var body: some View {
        ZStack {
            Color.white.opacity(0.07)
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: avatar ? "person.fill" : "play.rectangle").foregroundStyle(.secondary)
                }
            }
        }.clipped().accessibilityHidden(true)
    }
}
struct Avatar: View {
    let url: URL?
    var size: CGFloat = 40
    var body: some View {
        Art(url: url, avatar: true).frame(width: size, height: size).clipShape(Circle())
    }
}
struct Stats: View {
    let item: Entry
    var body: some View {
        HStack(spacing: 10) {
            if !item.views.isEmpty { Label(item.views, systemImage: "eye") }
            if !item.age.isEmpty { Label(item.age, systemImage: "clock") }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
struct SaveMenu: View {
    @Environment(Store.self) var store
    let item: Entry
    var body: some View {
        let b = store.library.bookmarks.contains { $0.id == item.id }
        Button {
            store.library.bookmarks.toggle(item)
        } label: {
            Label(b ? "Remove bookmark" : "Bookmark", systemImage: b ? "bookmark.slash" : "bookmark")
        }
        if item.kind == .video {
            let later = store.library.later.contains { $0.id == item.id }
            Button {
                store.library.later.toggle(item)
            } label: {
                Label(later ? "Remove from Watch Later" : "Watch Later", systemImage: "clock")
            }
            if !store.library.lists.isEmpty {
                Menu("Playlists") {
                    ForEach(store.library.lists) { list in
                        Button {
                            if let i = store.library.lists.firstIndex(where: { $0.id == list.id }) {
                                store.library.lists[i].items.toggle(item)
                            }
                        } label: {
                            Label(
                                list.title, systemImage: list.items.contains { $0.id == item.id } ? "checkmark" : "plus"
                            )
                        }
                    }
                }
            }
            if item.id != store.now?.id {
                Button {
                    store.queue.toggle(item)
                } label: {
                    Label(
                        store.queue.contains { $0.id == item.id } ? "Remove from queue" : "Play next",
                        systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            }
            if store.library.resume[item.id] != nil {
                Button("Start over") {
                    store.library.resume[item.id] = nil
                    store.play(item, startOver: true)
                }
                Button("Remove from Continue watching") { store.library.resume[item.id] = nil }
            }
        }
        ShareLink(item: item.link)
    }
}
struct Card: View {
    @Environment(Store.self) var store
    let item: Entry
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.kind == .channel {
                HStack {
                    Avatar(url: item.artwork, size: 68)
                    Text(item.title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            } else {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay { Art(url: item.artwork) }
                    .overlay(alignment: .bottomTrailing) {
                        let badge =
                            item.live
                            ? "LIVE"
                            : item.upcomingLive == true
                                ? "Upcoming"
                                : item.kind == .playlist ? "Playlist" : item.shortForm == true ? "Short" : item.duration
                        if !badge.isEmpty {
                            Text(badge).font(.caption.bold().monospacedDigit()).padding(.horizontal, 7).padding(
                                .vertical, 4
                            )
                            .background(
                                item.live ? Color.red : Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 7)
                            ).padding(9)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let r = store.library.resume[item.id], r.length > 0 {
                            ProgressView(value: min(1, r.time / r.length)).background(.black.opacity(0.7))
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 16))
                HStack(alignment: .top, spacing: 10) {
                    Avatar(url: item.avatar, size: compact ? 28 : 38)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(compact ? .subheadline.bold() : .headline).lineLimit(compact ? 2 : 3)
                            .fixedSize(horizontal: false, vertical: true)
                        if !item.author.isEmpty {
                            Text(item.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Stats(item: item)
                    }
                    Spacer(minLength: 0)
                }.padding(.trailing, 29)
            }
        }.contentShape(Rectangle())
    }
}
struct Tile: View {
    @Environment(Store.self) var store
    let item: Entry
    var compact = false
    var body: some View {
        Group {
            if item.kind == .video {
                Button {
                    store.play(item)
                } label: {
                    Card(item: item, compact: compact)
                }
            } else {
                NavigationLink(value: item) { Card(item: item, compact: compact) }
            }
        }.buttonStyle(.plain)
            .contextMenu { SaveMenu(item: item) }
            .overlay(alignment: .bottomTrailing) {
                if item.kind != .channel {
                    Menu {
                        if let creator = item.creator { NavigationLink("View channel", value: creator) }
                        SaveMenu(item: item)
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 40, height: 44)
                    }
                    .foregroundStyle(.primary).accessibilityLabel("Options for \(item.title)")
                }
            }
    }
}
