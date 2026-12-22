import SwiftUI

struct RowShelf: View {
    let title: String
    let items: [Entry]
    var body: some View {
        if !items.isEmpty {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:14) {
                    ForEach(items) { Tile(item:$0,compact:true).frame(width:258) }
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
            Label("Couldn’t load videos",systemImage:"wifi.exclamationmark")
        } description: { Text(message) } actions: {
            Button("Try again",action:retry).buttonStyle(.bordered)
        }
    }
}

struct Home: View {
    @Environment(Store.self) var store
    @State private var feeds: [Shelf:Page] = [:]
    @State private var revision = UUID()
    @State private var loading = true
    @State private var failure: String?
    @State private var bunny = false
    @State private var filter: Shelf?
    @State private var paging = false
    @State private var pageError: String?
    var shelves: [Shelf] { store.prefs.shelves.filter { !store.prefs.hidden.contains($0) } }
    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:19) {
                ScrollView(.horizontal) {
                    HStack {
                        chip("All",nil)
                        ForEach(shelves.filter { $0 != .resume && $0 != .following },id:\.self) { chip($0.rawValue,$0) }
                    }
                }.scrollIndicators(.hidden)
                if loading && feeds.isEmpty { ProgressView().frame(maxWidth:.infinity).padding() }
                ForEach(shelves.filter { filter == nil || filter == $0 },id:\.self) { shelf in
                    if shelf == .resume {
                        RowShelf(title:shelf.rawValue,items:store.library.continuing)
                    } else if shelf == .following {
                        CreatorRail()
                    } else if let feed = feeds[shelf], !feed.items.isEmpty {
                        if shelf == .discover || filter != nil {
                            if filter == nil { Text(shelf.rawValue).font(.title3.bold()) }
                            ForEach(feed.items) { item in
                                Tile(item:item).padding(.bottom,6)
                                    .onAppear {
                                        if item.id == feed.items.suffix(3).first?.id, feed.next != nil, filter != nil {
                                            Task { await more(shelf) }
                                        }
                                    }
                            }
                            if feed.next != nil && feed.items.count < 100 {
                                if let pageError { Text(pageError).font(.footnote) }
                                Button(paging ? "Loading…":"Show more") { Task { await more(shelf) } }.disabled(paging)
                            }
                        } else { RowShelf(title:shelf.rawValue,items:feed.items) }
                    }
                }
                if !loading {
                    if let failure { Retry(message:failure) { revision = UUID() } }
                    else if let filter, feeds[filter]?.items.isEmpty != false {
                        ContentUnavailableView("No videos here",systemImage:"play.rectangle")
                    }
                    HStack {
                        Button { revision = UUID() } label: { Label("Refresh",systemImage:"arrow.clockwise") }
                        Spacer()
                        Button { bunny = true } label: { Label("Bunny Hop",systemImage:"hare.fill") }
                    }.buttonStyle(.bordered)
                }
            }.padding(.horizontal,16).padding(.vertical,10)
        }
        .background(CanvasBackground()).toolbar {
            ToolbarItem(placement:.topBarLeading) {
                HStack(spacing:7) {
                    Image(systemName:"play.house.fill").foregroundStyle(store.accent)
                    Text("HomePlay").font(.title2.bold()).tracking(-0.7)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented:$bunny) { BunnyHop() }
        .task(id:revision) { await refresh() }
        .onChange(of:store.prefs.server) { _,_ in feeds.removeAll(); revision = UUID() }
        .onChange(of:shelves) { _,_ in filter = nil; revision = UUID() }
        .refreshable { await refresh() }
    }
    func chip(_ label: String,_ shelf: Shelf?) -> some View {
        Button { filter = shelf; pageError = nil } label: {
            Text(label).font(.subheadline.weight(.semibold)).padding(.horizontal,15).frame(minHeight:38)
                .foregroundStyle(filter == shelf ? Color.black:Color.white)
                .background(filter == shelf ? store.accent:Color.white.opacity(0.09),in:Capsule())
        }.accessibilityAddTraits(filter == shelf ? .isSelected:[])
    }
    @State private var request = UUID()
    func refresh() async {
        let id = UUID()
        request = id
        failure = nil; pageError = nil; loading = true
        var new: [Shelf:Page] = [:]
        var seen: [Entry] = []
        var errorText: String?
        let recent = store.library.recent
        for shelf in shelves where shelf != .resume && shelf != .following {
            do {
                var page = try await store.catalog.shelf(shelf)
                guard request == id, !Task.isCancelled else { return }
                let batch = page.items.filter { $0.kind == .video }.unique(excluding:seen).freshFirst(recent)
                page.items = Array(batch.prefix(shelf == .discover ? 12:20))
                seen += page.items
                new[shelf] = page
                feeds[shelf] = page
            } catch { errorText = error.localizedDescription }
        }
        guard request == id, !Task.isCancelled else { return }
        if !seen.isEmpty {
            feeds = new
            store.library.recent = Array(seen.map(\.id).prefix(90))
        } else { failure = errorText ?? (new.isEmpty ? nil:"The source returned no playable videos.") }
        loading = false
    }
    func more(_ shelf: Shelf) async {
        guard !paging, !loading, var page = feeds[shelf], let next = page.next else { return }
        let old = request
        paging = true; pageError = nil
        defer { paging = false }
        do {
            let more = try await store.catalog.more(shelf,token:next)
            guard old == request else { return }
            let items = more.items.filter { $0.kind == .video }.unique(excluding:page.items)
            page.items += items.prefix(max(0,100-page.items.count))
            page.next = items.isEmpty || more.next == next ? nil : more.next
            feeds[shelf] = page
        } catch { pageError = error.localizedDescription }
    }
}
struct CreatorRail: View {
    @Environment(Store.self) var store
    var body: some View {
        if !store.library.subscriptions.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing:15) {
                    ForEach(store.library.subscriptions) { channel in
                        NavigationLink(value:channel) {
                            VStack { Avatar(url:channel.artwork,size:62); Text(channel.title).lineLimit(1).font(.caption) }.frame(width:86)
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
            LazyVStack(alignment:.leading,spacing:20) {
                CreatorRail()
                if store.library.subscriptions.isEmpty {
                    ContentUnavailableView("Follow your favorite channels",systemImage:"person.2",description:Text("Choose Follow on a video or channel. Your subscriptions stay in this profile."))
                } else {
                    if busy { ProgressView() }
                    ForEach(videos) { Tile(item:$0) }
                    if let error { Retry(message:error) { revision = UUID() } }
                    else if videos.isEmpty && !busy { Text("No recent uploads found.") }
                }
            }.padding()
        }.background(CanvasBackground()).navigationTitle("Following")
            .task(id:revision) { await load() }
            .onChange(of:store.library.subscriptions) { _,_ in revision = UUID() }
            .onChange(of:store.prefs.server) { _,_ in revision = UUID() }
            .refreshable { await load() }
    }
    func load() async {
        busy = true; error = nil; videos = []
        for channel in store.library.subscriptions.prefix(10) {
            do {
                let page = try await store.catalog.listing(channel)
                guard !Task.isCancelled else { return }
                videos += page.items.filter { $0.kind == .video }.unique(excluding:videos).prefix(3)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        busy = false
    }
}
struct FollowButton: View {
    @Environment(Store.self) var store
    let channel: Entry
    var body: some View {
        let followed = store.library.subscriptions.contains { $0.id == channel.id }
        Button(followed ? "Following":"Follow") {
            store.library.subscriptions.toggle(channel)
        }.font(.subheadline.bold()).buttonStyle(.bordered).buttonBorderShape(.capsule)
            .accessibilityHint("Saved in this HomePlay profile")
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
                            ForEach(store.library.searches,id:\.self) { value in
                                Button { submit(value) } label: { Label(value,systemImage:"clock.arrow.circlepath") }
                            }.onDelete { store.library.searches.remove(atOffsets:$0) }
                        }
                    } else {
                        ContentUnavailableView("Find a video",systemImage:"magnifyingglass",description:Text("Search by title or creator, or paste a YouTube link."))
                    }
                }.scrollContentBackground(.hidden)
            } else {
                Results(query:store.query,sort:sort,kind:kind)
                    .id("\(store.query)|\(sort)|\(kind?.rawValue ?? "")|\(store.prefs.server)|\(revision)")
            }
        }.background(CanvasBackground()).navigationTitle("Search")
            .searchable(text:$draft,prompt:"Videos, channels or a YouTube URL")
            .onSubmit(of:.search) { submit(draft) }
            .onAppear { draft = store.query }
            .onChange(of:store.query) { _,new in draft = new }
            .onChange(of:draft) { _,new in if new.isEmpty { store.query = "" } }
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Menu {
                        Picker("Type",selection:$kind) {
                            Text("All").tag(Kind?.none)
                            ForEach(Kind.allCases,id:\.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                        }
                        Picker("Sort",selection:$sort) {
                            Text("Relevance").tag("relevance"); Text("Latest").tag("date"); Text("Views").tag("views")
                        }
                    } label: { Label("Filters",systemImage:"slider.horizontal.3") }
                }
            }
    }
    func submit(_ value: String) { store.search(value); revision = UUID() }
}
struct Listing: View {
    @Environment(Store.self) var store
    let item: Entry
    @State private var popular = false
    var body: some View {
        Results(item:item,popular:popular).id("\(item.id)|\(popular)|\(store.prefs.server)")
            .background(CanvasBackground()).navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Menu {
                        if item.kind == .channel && !store.prefs.server.isEmpty {
                            Picker("Sort",selection:$popular) { Text("Latest").tag(false); Text("Popular").tag(true) }
                        }
                        SaveMenu(item:item)
                    } label: { Label("Options",systemImage:"ellipsis.circle") }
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
            LazyVStack(alignment:.leading,spacing:20) {
                if let item {
                    if item.kind == .channel {
                        HStack { Avatar(url:item.artwork,size:60); Text(item.title).font(.headline); Spacer(); FollowButton(channel:item) }
                    }
                    if !page.summary.isEmpty { DisclosureGroup("About") { Text(page.summary).textSelection(.enabled) } }
                    let videos = page.items.filter { $0.kind == .video }
                    if let first = videos.first, videos.count > 1 {
                        Button { store.play(first,rest:Array(videos.dropFirst())) } label: {
                            Label("Play loaded videos",systemImage:"play.fill")
                        }.buttonStyle(.bordered)
                    }
                }
                ForEach(page.items) { entry in Tile(item:entry) }
                if busy { ProgressView().frame(maxWidth:.infinity) }
                else if let failure { Retry(message:failure) { revision = UUID() } }
                else if page.items.isEmpty { ContentUnavailableView("No results",systemImage:"magnifyingglass") }
                else if page.next != nil && page.items.count < 200 { Button("Load more") { revision = UUID() } }
            }.padding()
        }.task(id:revision) { await fetch() }
    }
    func fetch() async {
        busy = true; failure = nil
        defer { busy = false }
        do {
            var incoming: Page
            if let item { incoming = try await store.catalog.listing(item,popular:popular,next:page.next) }
            else if let link = Entry.pasted(query) { incoming = Page(items:[link]) }
            else {
                incoming = try await store.catalog.search(query,kind:kind,sort:sort,next:page.next)
                if page.items.isEmpty, kind == nil, sort == "relevance",
                    let match = incoming.items.first(where:{ $0.kind == .channel && $0.title.caseInsensitiveCompare(query) == .orderedSame }) {
                    let latest = try? await store.catalog.listing(match)
                    incoming.items = [match] + Array((latest?.items ?? []).filter { $0.kind == .video }.prefix(3)) + incoming.items
                }
            }
            try Task.checkCancellation()
            let more = incoming.items.unique(excluding:page.items)
            if page.items.isEmpty { page.summary = incoming.summary }
            page.items += more.prefix(max(0,200-page.items.count))
            page.next = more.isEmpty || incoming.next == page.next ? nil:incoming.next
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
