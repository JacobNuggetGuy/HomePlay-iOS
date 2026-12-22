import SwiftUI

struct RowShelf: View {
    let title: String
    let items: [Entry]
    var body: some View {
        if !items.isEmpty {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { Tile(item: $0, compact: true).frame(width: 258) }
                }.scrollTargetLayout()
            }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
        }
    }
}

struct Retry: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t load videos", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.bordered)
        }
    }
}

struct Home: View {
    @Environment(Store.self) var store
    @State private var feeds: [Shelf: Page] = [:]
    @State private var revision = UUID()
    @State private var loading = true
    @State private var failure: String?
    @State private var bunny = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var filter: Shelf?
    @State private var paging = false
    @State private var pageError: String?
    var shelves: [Shelf] { store.prefs.shelves.filter { !store.prefs.hidden.contains($0) } }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 19) {
                ScrollView(.horizontal) {
                    HStack {
                        chip("All", nil)
                        ForEach(shelves.filter { $0 != .resume && $0 != .following }, id: \.self) {
                            chip($0.rawValue, $0)
                        }
                    }
                }.scrollIndicators(.hidden)
                if loading && feeds.isEmpty { ProgressView().frame(maxWidth: .infinity).padding() }
                ForEach(shelves.filter { filter == nil || filter == $0 }, id: \.self) { shelf in
                    if shelf == .resume {
                        RowShelf(title: shelf.rawValue, items: store.library.continuing)
                    } else if shelf == .following {
                        if store.prefs.googleClient != nil {
                            RowShelf(title: "From your subscriptions", items: store.youtubeVideos)
                            if store.youtubeBusy && store.youtubeVideos.isEmpty {
                                ProgressView("Loading your subscriptions…")
                            }
                            if let error = store.youtubeError {
                                Text(error).font(.footnote)
                                Button("Retry YouTube sync") { Task { await store.syncYouTube() } }
                            }
                        }
                        CreatorRail()
                    } else if let feed = feeds[shelf], !feed.items.isEmpty {
                        if shelf == .discover || filter != nil {
                            if filter == nil { Text(shelf.rawValue).font(.title3.bold()) }
                            ForEach(filter == nil ? Array(feed.items.prefix(4)) : feed.items) { item in
                                Tile(item: item).padding(.bottom, 6)
                                    .onAppear {
                                        if item.id == feed.items.suffix(3).first?.id, feed.next != nil, filter != nil {
                                            Task { await more(shelf) }
                                        }
                                    }
                            }
                            if filter != nil && feed.next != nil && feed.items.count < 100 {
                                if let pageError { Text(pageError).font(.footnote) }
                                Button(paging ? "Loading…" : "Show more") { Task { await more(shelf) } }.disabled(
                                    paging)
                            }
                        } else {
                            RowShelf(title: shelf.rawValue, items: feed.items)
                        }
                    }
                }
                if filter == nil, let discovery = feeds[.discover], shelves.contains(.discover),
                    discovery.items.count > 4
                {
                    Text("More to explore").font(.title3.bold())
                    ForEach(Array(discovery.items.dropFirst(4))) { item in
                        Tile(item: item)
                            .onAppear {
                                if item.id == discovery.items.suffix(3).first?.id, discovery.next != nil,
                                    discovery.items.count < 100
                                {
                                    Task { await more(.discover) }
                                }
                            }
                    }
                    if discovery.next != nil && discovery.items.count < 100 {
                        if let pageError { Text(pageError).font(.footnote) }
                        Button(paging ? "Loading…" : "Show more") { Task { await more(.discover) } }.disabled(
                            paging || loading)
                    }
                }
                if !loading {
                    if let failure {
                        Retry(message: failure) { revision = UUID() }
                    } else if let filter, feeds[filter]?.items.isEmpty != false {
                        ContentUnavailableView("No videos here", systemImage: "play.rectangle")
                    }
                    HStack {
                        Button {
                            revision = UUID()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        Spacer()
                        Button {
                            bunny = true
                        } label: {
                            Label("Bunny Hop", systemImage: "hare.fill")
                        }
                    }.buttonStyle(.bordered)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(CanvasBackground()).toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 7) {
                    Image(systemName: "house.fill").foregroundStyle(store.accent).overlay {
                        Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(.black).offset(y: 2)
                    }
                    Text("HomePlay").font(.title2.bold()).tracking(-0.7)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $bunny) { BunnyHop() }
        .task(id: revision) {
            if lastLoaded != revision { await refresh() }
        }
        .onChange(of: store.prefs.server) { _, _ in
            feeds.removeAll()
            revision = UUID()
        }
        .onChange(of: shelves) { _, _ in
            filter = nil
            revision = UUID()
        }
        .refreshable {
            async let sync: Void = store.syncYouTube()
            await refresh()
            await sync
        }
    }
    func chip(_ label: String, _ shelf: Shelf?) -> some View {
        Button {
            withAnimation(reduceMotion || store.prefs.reducedMotion ? nil : .easeOut(duration: 0.18)) { filter = shelf }
            pageError = nil
        } label: {
            Text(label).font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 38)
                .foregroundStyle(filter == shelf ? Color.black : Color.white)
                .background(filter == shelf ? store.accent : Color.white.opacity(0.09), in: Capsule())
        }.accessibilityAddTraits(filter == shelf ? .isSelected : [])
    }
    @State private var request = UUID()
    @State private var lastLoaded: UUID?
    func refresh() async {
        let id = UUID()
        request = id
        failure = nil
        pageError = nil
        loading = true
        var new: [Shelf: Page] = [:]
        var seen: [Entry] = []
        var errorText: String?
        let recent = store.library.recent
        for shelf in shelves where shelf != .resume && shelf != .following {
            do {
                var page = try await store.catalog.shelf(shelf)
                guard request == id, !Task.isCancelled else { return }
                let unique = page.items.filter { $0.kind == .video }.unique(excluding: seen)
                let batch = unique.freshFirst(recent)
                page.items = Array(batch.prefix(40))
                seen += page.items
                new[shelf] = page
                feeds[shelf] = page
            } catch {
                if Task.isCancelled || request != id { return }
                errorText = error.localizedDescription
                if let network = error as? URLError, network.code == .notConnectedToInternet { break }
            }
        }
        guard request == id, !Task.isCancelled else { return }
        if !seen.isEmpty {
            feeds = new
            store.library.recent = Array(seen.map(\.id).prefix(90))
        } else {
            failure = errorText ?? (new.isEmpty ? nil : "The source returned no playable videos.")
        }
        loading = false
        lastLoaded = revision
    }
    func more(_ shelf: Shelf) async {
        guard !paging, !loading, var page = feeds[shelf], page.items.count < 100, let next = page.next else { return }
        let old = request
        paging = true
        pageError = nil
        defer { paging = false }
        do {
            let more = try await store.catalog.more(shelf, token: next)
            guard old == request else { return }
            let items = more.items.filter { $0.kind == .video }.unique(excluding: feeds.values.flatMap(\.items))
            page.items += items.prefix(max(0, 100 - page.items.count))
            page.next = items.isEmpty || more.next == next ? nil : more.next
            feeds[shelf] = page
        } catch { pageError = error.localizedDescription }
    }
}
struct CreatorRail: View {
    @Environment(Store.self) var store
    var body: some View {
        if !store.follows.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 15) {
                    ForEach(store.follows) { channel in
                        NavigationLink(value: channel) {
                            VStack {
                                Avatar(url: channel.artwork, size: 62)
                                Text(channel.title).lineLimit(1).font(.caption)
                            }.frame(width: 86)
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }
}
struct Following: View {
    @Environment(Store.self) var store
    @State private var videos: [Entry] = []
    @State private var error: String?
    @State private var busy = false
    @State private var revision = UUID()
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if store.prefs.googleClient != nil {
                    NavigationLink {
                        YouTubeSubscriptions()
                    } label: {
                        Label("All YouTube subscriptions", systemImage: "play.rectangle.fill")
                    }
                    if store.youtubeBusy { ProgressView("Syncing YouTube…") }
                    if let error = store.youtubeError {
                        Text(error)
                        Button("Retry YouTube sync") { Task { await store.syncYouTube() } }
                    }
                    ScrollView(.horizontal) {
                        LazyHStack {
                            ForEach(store.youtubeChannels) { channel in
                                NavigationLink(value: channel) {
                                    VStack {
                                        Avatar(url: channel.artwork, size: 60)
                                        Text(channel.title).font(.caption).lineLimit(1)
                                    }.frame(width: 90)
                                }
                            }
                        }
                    }
                    if !store.youtubeBusy && store.youtubeError == nil && store.youtubeChannels.isEmpty {
                        Text("No subscriptions on this YouTube channel.").foregroundStyle(.secondary)
                    }
                    ForEach(store.youtubeVideos) { Tile(item: $0) }
                    if !store.follows.isEmpty { Text("Other follows").font(.headline) }
                }
                CreatorRail()
                if let failure = store.remoteFailure {
                    Retry(message: failure) { Task { await store.syncFollows() } }
                } else if store.follows.isEmpty && store.prefs.googleClient == nil {
                    ContentUnavailableView(
                        "Follow your favorite channels", systemImage: "person.2",
                        description: Text(
                            "Choose Follow on a video or channel. Your subscriptions stay in this profile."))
                } else {
                    if busy { ProgressView() }
                    ForEach(videos) { Tile(item: $0) }
                    if let error {
                        Retry(message: error) { revision = UUID() }
                    } else if videos.isEmpty && !busy && store.prefs.googleClient == nil {
                        Text("No recent uploads found.")
                    }
                }
            }.padding()
        }.background(CanvasBackground()).navigationTitle("Following")
            .task(id: revision) { await load() }
            .onChange(of: store.follows) { _, _ in revision = UUID() }
            .onChange(of: store.prefs.server) { _, _ in revision = UUID() }
            .onChange(of: store.account != nil) { _, _ in revision = UUID() }
            .refreshable {
                await store.syncYouTube()
                await load()
            }
    }
    func load() async {
        busy = true
        error = nil
        videos = []
        if let account = store.account {
            do {
                let latest = try await account.entries("feed")
                try Task.checkCancellation()
                videos = latest.filter { $0.kind == .video }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            busy = false
            return
        }
        for channel in store.follows.prefix(10) {
            do {
                let page = try await store.catalog.listing(channel)
                guard !Task.isCancelled else { return }
                videos += page.items.filter { $0.kind == .video }.unique(excluding: videos).prefix(3)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        busy = false
    }
}
struct FollowButton: View {
    @Environment(Store.self) var store
    let channel: Entry
    @State private var busy = false
    @State private var failure: String?
    var body: some View {
        let followed = store.follows.contains { $0.id == channel.id }
        Button(followed ? "Following" : "Follow") {
            if let account = store.account {
                if let error = store.remoteFailure {
                    failure = error
                    return
                }
                busy = true
                let profile = store.profile.id
                Task {
                    defer { busy = false }
                    do {
                        try await account.change(channel, remove: followed)
                        guard store.profile.id == profile && account.token == store.account?.token else { return }
                        store.remoteChannels.removeAll { $0.id == channel.id }
                        if !followed { store.remoteChannels.insert(channel, at: 0) }
                    } catch { failure = error.localizedDescription }
                }
            } else {
                store.library.subscriptions.toggle(channel)
            }
        }.font(.subheadline.bold()).buttonStyle(.bordered).buttonBorderShape(.capsule)
            .disabled(busy)
            .accessibilityHint(store.account == nil ? "Saved on this device" : "Changes your Invidious subscriptions")
            .alert(
                "Subscription failed", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(failure ?? "")
            }
    }
}
struct SearchScreen: View {
    @Environment(Store.self) var store
    @State private var draft = ""
    @State private var sort = "relevance"
    @State private var kind: Kind?
    @State private var revision = UUID()
    var body: some View {
        Group {
            if store.query.isEmpty {
                List {
                    if !store.library.searches.isEmpty {
                        Section("Recent searches") {
                            ForEach(store.library.searches, id: \.self) { value in
                                Button {
                                    submit(value)
                                } label: {
                                    Label(value, systemImage: "clock.arrow.circlepath")
                                }
                            }.onDelete { store.library.searches.remove(atOffsets: $0) }
                        }
                    } else {
                        ContentUnavailableView(
                            "Find a video", systemImage: "magnifyingglass",
                            description: Text("Search by title or creator, or paste a YouTube link."))
                    }
                }.scrollContentBackground(.hidden)
            } else {
                Results(query: store.query, sort: sort, kind: kind)
                    .id("\(store.query)|\(sort)|\(kind?.rawValue ?? "")|\(store.prefs.server)|\(revision)")
            }
        }.background(CanvasBackground()).navigationTitle("Search")
            .searchable(text: $draft, prompt: "Videos, channels or a YouTube URL")
            .searchSuggestions {
                ForEach(
                    store.library.searches.filter { draft.isEmpty || $0.localizedCaseInsensitiveContains(draft) }
                        .prefix(5), id: \.self
                ) { past in
                    Label(past, systemImage: "clock.arrow.circlepath").searchCompletion(past)
                }
            }
            .onSubmit(of: .search) { submit(draft) }
            .onAppear { draft = store.query }
            .onChange(of: store.query) { _, new in draft = new }
            .onChange(of: draft) { _, new in if new.isEmpty { store.query = "" } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Type", selection: $kind) {
                            Text("All").tag(Kind?.none)
                            ForEach(Kind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                        }
                        Picker("Sort", selection: $sort) {
                            Text("Relevance").tag("relevance")
                            Text("Latest").tag("date")
                            Text("Views").tag("views")
                        }
                    } label: {
                        Label("Filters", systemImage: "slider.horizontal.3")
                    }
                }
            }
    }
    func submit(_ value: String) {
        store.search(value)
        revision = UUID()
    }
}
struct Listing: View {
    @Environment(Store.self) var store
    let item: Entry
    @State private var popular = false
    var body: some View {
        Results(item: item, popular: popular).id("\(item.id)|\(popular)|\(store.prefs.server)")
            .background(CanvasBackground()).navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if item.kind == .channel && !store.prefs.server.isEmpty {
                            Picker("Sort", selection: $popular) {
                                Text("Latest").tag(false)
                                Text("Popular").tag(true)
                            }
                        }
                        SaveMenu(item: item)
                    } label: {
                        Label("Options", systemImage: "ellipsis.circle")
                    }
                }
            }
    }
}

struct Results: View {
    @Environment(Store.self) var store
    var item: Entry? = nil
    var popular = false
    var query = ""
    var sort = "relevance"
    var kind: Kind? = nil
    @State private var page = Page()
    @State private var busy = false
    @State private var failure: String?
    @State private var revision = UUID()
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let item {
                    if item.kind == .channel {
                        HStack {
                            Avatar(url: item.artwork, size: 60)
                            Text(item.title).font(.headline)
                            Spacer()
                            FollowButton(channel: item)
                        }
                    }
                    if !page.summary.isEmpty { DisclosureGroup("About") { Text(page.summary).textSelection(.enabled) } }
                    let videos = page.items.filter { $0.kind == .video }
                    if let first = videos.first, videos.count > 1 {
                        Button {
                            store.play(first, rest: Array(videos.dropFirst()))
                        } label: {
                            Label("Play loaded videos", systemImage: "play.fill")
                        }.buttonStyle(.bordered)
                    }
                }
                ForEach(page.items) { entry in Tile(item: entry) }
                if busy {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let failure {
                    Retry(message: failure) { revision = UUID() }
                } else if page.items.isEmpty {
                    ContentUnavailableView("No results", systemImage: "magnifyingglass")
                } else if page.next != nil && page.items.count < 200 {
                    Button("Load more") { revision = UUID() }
                }
            }.padding()
        }.task(id: revision) {
            if pending != revision { await fetch() }
        }
    }
    @State private var pending: UUID?
    func fetch() async {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            var incoming: Page
            if let item {
                incoming = try await store.catalog.listing(item, popular: popular, next: page.next)
            } else if let link = Entry.pasted(query) {
                incoming = Page(items: [link])
            } else {
                incoming = try await store.catalog.search(query, kind: kind, sort: sort, next: page.next)
                if page.items.isEmpty, kind == nil, sort == "relevance",
                    let match = incoming.items.first(where: {
                        $0.kind == .channel && $0.title.caseInsensitiveCompare(query) == .orderedSame
                    })
                {
                    let latest = try? await store.catalog.listing(match)
                    incoming.items =
                        [match] + Array((latest?.items ?? []).filter { $0.kind == .video }.prefix(3)) + incoming.items
                }
            }
            try Task.checkCancellation()
            let more = incoming.items.unique(excluding: page.items)
            if page.items.isEmpty { page.summary = incoming.summary }
            page.items += more.prefix(max(0, 200 - page.items.count))
            page.next = more.isEmpty || incoming.next == page.next ? nil : incoming.next
            pending = revision
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
