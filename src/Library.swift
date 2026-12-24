import SwiftUI

struct LibraryScreen: View {
    @Environment(Store.self) var store
    @State private var newList = false
    @State private var title = ""
    var body: some View {
        List {
            if !store.library.continuing.isEmpty {
                RowShelf(title: "Continue watching", items: store.library.continuing).listRowBackground(Color.clear)
            }
            Section(store.profile.displayName) {
                link("Watch Later", "clock", \.later)
                link("Bookmarks", "bookmark", \.bookmarks)
                link("Liked videos", "hand.thumbsup", \.likes)
                link("Watch history", "clock.arrow.circlepath", \.history)
                NavigationLink {
                    List {
                        ForEach(store.library.searches, id: \.self) { value in
                            Button(value) { store.search(value) }
                        }.onDelete { store.library.searches.remove(atOffsets: $0) }
                    }.overlay {
                        if store.library.searches.isEmpty {
                            ContentUnavailableView("No recent searches", systemImage: "magnifyingglass")
                        }
                    }.navigationTitle("Search history")
                } label: {
                    Label("Search history", systemImage: "magnifyingglass")
                }
                if !store.library.dislikes.isEmpty { link("Disliked videos", "hand.thumbsdown", \.dislikes) }
                if !store.queue.isEmpty {
                    NavigationLink {
                        List {
                            ForEach(store.queue) { entry in Tile(item: entry) }
                                .onDelete { store.queue.remove(atOffsets: $0) }
                                .onMove { store.queue.move(fromOffsets: $0, toOffset: $1) }
                        }.navigationTitle("Queue").toolbar { EditButton() }
                    } label: {
                        Label("Queue", systemImage: "list.bullet")
                    }
                }
            }
            Section("Playlists") {
                if store.account != nil { NavigationLink("Invidious playlists") { ServerPlaylists() } }
                Button {
                    newList = true
                } label: {
                    Label("Create playlist", systemImage: "plus")
                }
                ForEach(store.library.lists) { list in
                    NavigationLink {
                        Saved(
                            title: list.title,
                            items: Binding(
                                get: { store.library.lists.first { $0.id == list.id }?.items ?? [] },
                                set: { entries in
                                    if let i = store.library.lists.firstIndex(where: { $0.id == list.id }) {
                                        store.library.lists[i].items = entries
                                    }
                                }))
                    } label: {
                        Label(list.title, systemImage: "list.and.film")
                    }
                }.onDelete { store.library.lists.remove(atOffsets: $0) }
            }
        }.scrollContentBackground(.hidden).background(CanvasBackground()).navigationTitle("Library")
            .alert("Create playlist", isPresented: $newList) {
                TextField("Playlist name", text: $title)
                Button("Create") {
                    store.library.lists.append(CollectionList(title: title))
                    title = ""
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) { title = "" }
            }
    }
    func link(_ title: String, _ symbol: String, _ key: WritableKeyPath<Library, [Entry]>) -> some View {
        NavigationLink {
            Saved(
                title: title,
                items: Binding(
                    get: { store.library[keyPath: key] },
                    set: { values in
                        store.library[keyPath: key] = values
                        if key == \.history {
                            store.library.resume = store.library.resume.filter { k, _ in values.contains { $0.id == k }
                            }
                        }
                    }))
        } label: {
            Label(title, systemImage: symbol)
        }
    }
}
struct Saved: View {
    @Environment(Store.self) var store
    let title: String
    @Binding var items: [Entry]
    var body: some View {
        List {
            let videos = items.filter { $0.kind == .video }
            if let first = videos.first, videos.count > 1 {
                Button {
                    store.play(first, rest: Array(videos.dropFirst()))
                } label: {
                    Label("Play all", systemImage: "play.fill")
                }
            }
            ForEach(items) { item in Tile(item: item).listRowBackground(Color.clear) }
                .onDelete { items.remove(atOffsets: $0) }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
        }.navigationTitle(title).toolbar { EditButton() }
            .overlay { if items.isEmpty { ContentUnavailableView("Nothing here yet", systemImage: "tray") } }
            .scrollContentBackground(.hidden).background(CanvasBackground())
    }
}

struct SettingsScreen: View {
    @Environment(Store.self) var store
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var reset = false
    @State private var bunny = false
    var body: some View {
        @Bindable var model = store
        NavigationStack {
            Form {
                Section("Profile") {
                    NavigationLink {
                        List {
                            HStack {
                                ChannelIdentity(profile: store.profile)
                                Spacer()
                                Image(systemName: "checkmark.circle.fill")
                            }
                            ForEach(store.others) { other in
                                Button {
                                    store.use(other)
                                    dismiss()
                                } label: {
                                    ChannelIdentity(profile: other)
                                }
                            }.onDelete { offsets in
                                for other in offsets.map({ store.others[$0] }) { store.remove(other) }
                            }
                            TextField("New profile", text: $name)
                            Button("Create profile") {
                                store.use(Profile(name: name))
                                dismiss()
                            }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }.navigationTitle("Switch profile")
                    } label: {
                        ChannelIdentity(profile: store.profile)
                    }
                    NavigationLink {
                        YouTubeAccount()
                    } label: {
                        Label("YouTube account", systemImage: "play.rectangle")
                    }
                    if !store.prefs.server.isEmpty { NavigationLink("Invidious account") { AccountScreen() } }
                    NavigationLink {
                        SourceSettings()
                    } label: {
                        Label("Video source & Roku", systemImage: "tv")
                    }
                }
                Section("Preferences") {
                    NavigationLink {
                        Form {
                            Picker("Theme", selection: $model.profile.preferences.theme) {
                                ForEach(["Midnight", "OLED", "Dusk"], id: \.self) { Text($0) }
                            }
                            ColorChoice(title: "Accent", value: $model.profile.preferences.accent)
                            Toggle("Reduce motion", isOn: $model.profile.preferences.reducedMotion)
                        }.navigationTitle("Appearance")
                    } label: {
                        Label("Appearance", systemImage: "paintpalette")
                    }
                    NavigationLink {
                        HomeFeedSettings()
                    } label: {
                        Label("Home feed", systemImage: "rectangle.grid.1x2")
                    }
                    NavigationLink {
                        PlaybackSettings()
                    } label: {
                        Label("Playback", systemImage: "play.circle")
                    }
                    NavigationLink {
                        Form {
                            Section {
                                Toggle("Watch history", isOn: $model.profile.preferences.history)
                                Toggle("Search history", isOn: $model.profile.preferences.searchHistory)
                            } footer: {
                                Text(
                                    "When signed into YouTube, Discover can request related videos for up to two recently watched videos. Turn off watch history to exclude those suggestions."
                                )
                            }
                            Button("Clear watch and search history", role: .destructive) { reset = true }
                        }.navigationTitle("Privacy").confirmationDialog(
                            "Clear history and resume points?", isPresented: $reset
                        ) {
                            Button("Clear history", role: .destructive) {
                                store.library.history = []
                                store.library.searches = []
                                store.library.resume = [:]
                                store.library.recent = []
                            }
                        }
                    } label: {
                        Label("Privacy", systemImage: "hand.raised")
                    }
                }
                Section {
                    Button {
                        bunny = true
                    } label: {
                        Label("Bunny Hop", systemImage: "hare.fill")
                    }
                    NavigationLink {
                        DASHExperiment()
                    } label: {
                        Label("DASH playback test", systemImage: "film")
                    }
                    Link(
                        "HomePlay for iPhone · 1.3.7 DASH test 3",
                        destination: URL(string: "https://github.com/JacobNuggetGuy/HomePlay-iOS")!)
                    Link("Based on Playlet · AGPL v3", destination: URL(string: "https://github.com/iBicha/playlet")!)
                } header: {
                    Text("About")
                } footer: {
                    Text(
                        "Independent app. Likes and dislikes are local. Follows sync only with a connected Invidious account. YouTube subscription access is read-only."
                    )
                }
            }.navigationTitle("Settings").toolbar { Button("Done") { dismiss() } }
                .sheet(isPresented: $bunny) { BunnyHop() }
        }
    }
}

struct HomeFeedSettings: View {
    @Environment(Store.self) var store
    var body: some View {
        List {
            Section {
                Toggle(
                    "Hide Shorts",
                    isOn: Binding(
                        get: { store.prefs.hideHomeShorts != false }, set: { store.prefs.hideHomeShorts = $0 }))
                Toggle(
                    "Hide live and upcoming streams",
                    isOn: Binding(
                        get: { store.prefs.hideHomeLive == true }, set: { store.prefs.hideHomeLive = $0 }))
            } header: {
                Text("Content filters")
            } footer: {
                Text(
                    "With Hide Shorts on, Home also hides uploads of three minutes or less when the format is unknown. Some ordinary short videos may be hidden. Live streams remain available in the Live tab."
                )
            }
            Section("Sections") {
                ForEach(store.prefs.shelves, id: \.self) { shelf in
                    Toggle(
                        shelf.rawValue,
                        isOn: Binding(
                            get: { !store.prefs.hidden.contains(shelf) },
                            set: { visible in
                                if visible {
                                    store.prefs.hidden.remove(shelf)
                                } else {
                                    store.prefs.hidden.insert(shelf)
                                }
                            }))
                }.onMove { store.prefs.shelves.move(fromOffsets: $0, toOffset: $1) }
            }
        }.toolbar { EditButton() }.navigationTitle("Home feed")
    }
}

struct PlaybackSettings: View {
    @Environment(Store.self) var store
    var body: some View {
        @Bindable var model = store
        Form {
            Section("Controls") {
                Toggle("Autoplay next", isOn: $model.profile.preferences.autoplay)
                Toggle("Remember position", isOn: $model.profile.preferences.remember)
                    .disabled(!store.prefs.history)
                Picker("Playback speed", selection: $model.profile.preferences.speed) {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { Text("\($0.formatted())×") }
                }
                Picker("Jump interval", selection: $model.profile.preferences.skip) {
                    ForEach([5.0, 10, 15, 30], id: \.self) { Text("\(Int($0)) seconds") }
                }
                NavigationLink("Progress bar") { BarSettings() }
            }
            Section {
                Toggle("SponsorBlock", isOn: $model.profile.preferences.sponsor)
                Toggle(
                    "Require a direct stream",
                    isOn: Binding(get: { store.prefs.nativeOnly == true }, set: { store.prefs.nativeOnly = $0 })
                )
            } header: {
                Text("Streaming")
            } footer: {
                Text(
                    "SponsorBlock receives video IDs to skip sponsors on compatible streams. Require a direct stream disables embedded fallback."
                )
            }
        }.navigationTitle("Playback")
    }
}

struct SourceSettings: View {
    var rokuOnly = false
    @Environment(Store.self) var store
    @Environment(\.dismiss) var dismiss
    @State private var server = ""
    @State private var roku = ""
    @State private var streams = false
    @State private var error: String?
    var body: some View {
        Form {
            if !rokuOnly {
                Section {
                    TextField("https://your.instance", text: $server).keyboardType(.URL)
                    Button("Use built-in source") { server = "" }
                } header: {
                    Text("Invidious server • optional")
                } footer: {
                    Text(
                        "Leave empty for public YouTube results and embedded playback. Your chosen server receives searches and video requests. Changing servers disconnects your account. Only use a server you trust."
                    )
                }
            }
            if Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") != nil {
                Section {
                    TextField("192.168.1.20:8888", text: $roku).keyboardType(.numbersAndPunctuation)
                    Toggle("Try direct streams from Roku", isOn: $streams).disabled(roku.isEmpty)
                } header: {
                    Text("HomePlay on Roku")
                } footer: {
                    Text(
                        "Enter the address shown under Remote. The phone and Roku must be on the same trusted Wi-Fi. Experimental direct playback asks the open Roku app for a compatible video URL. Video IDs and commands travel over local HTTP. Some streams only work on the TV."
                    )
                }
            } else {
                Text(
                    "Install the GitHub release IPA for local network access. The source-only BuildBox template omits the Roku permission."
                )
            }
            if let error { Text(error).foregroundStyle(.red) }
            Button("Save") {
                do {
                    let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !address.isEmpty { _ = try Server.url(address) }
                    if !roku.isEmpty { _ = try Server.local(roku) }
                    if address != store.prefs.server && store.account != nil { try store.disconnect() }
                    store.prefs.server = address
                    store.prefs.roku = roku
                    store.prefs.rokuStreams = streams && !roku.isEmpty
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        }.textInputAutocapitalization(.never).autocorrectionDisabled().navigationTitle("Connections")
            .onAppear {
                server = store.prefs.server
                roku = store.prefs.roku
                streams = store.prefs.rokuStreams == true
            }
    }
}

struct BunnyHop: View {
    @Environment(Store.self) var store
    @Environment(\.dismiss) var dismiss
    @State private var game = Hop()
    var body: some View {
        NavigationStack {
            VStack(spacing: 30) {
                Text("Score  \(game.score)").font(.title.bold().monospacedDigit())
                GeometryReader { g in
                    ZStack(alignment: .bottomLeading) {
                        Rectangle().fill(store.accent).frame(height: 4)
                        Image(systemName: "hare.fill").font(.system(size: 36)).foregroundStyle(store.accent)
                            .scaleEffect(x: -1, y: 1).offset(x: 38, y: -4 - game.height)
                        RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 21, height: 28).offset(x: game.x)
                    }.frame(maxHeight: .infinity, alignment: .bottom)
                }.frame(height: 180).clipped()
                Text(game.active ? "Tap to jump" : (game.score > 0 ? "Tap to play again" : "Tap to start")).font(
                    .headline)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                .onTapGesture { game.jump() }
                .accessibilityAction { game.jump() }
                .background(CanvasBackground()).navigationTitle("Bunny Hop").toolbar { Button("Done") { dismiss() } }
                .task(id: game.active) {
                    while game.active && !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(16)) } catch { break }
                        game.tick()
                    }
                }
        }
    }
}
