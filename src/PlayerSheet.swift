import AVKit
import SwiftUI

struct PlayerSheet: View {
    @Environment(Store.self) var store
    @Environment(\.accessibilityVoiceOverEnabled) var voiceOver
    @Environment(\.scenePhase) var phase
    @State private var session = Playback()
    @State private var revision = UUID()
    @State private var mini = false
    @State private var revealed = true
    @State private var pulse = UUID()
    @State private var path: [Entry] = []
    @State private var description = false
    @State private var showRoku = false
    @State private var casting = false
    @State private var wide = false

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if let entry = store.now {
                    if mini || !session.native || session.video?.id != entry.id { header(entry) }
                    if let current = session.video, current.id == entry.id {
                        video(current)

                        if !mini && !wide {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 16) {
                                    if !session.blocked {
                                        options(current)
                                        if !session.native {
                                            DisclosureGroup("HomePlay controls") {
                                                timeline(current)
                                                transport(current)
                                            }
                                        }
                                    }
                                    info(current)
                                    if session.ended, let next {
                                        Text("Up next").font(.title2.bold())
                                        Tile(item: next)
                                    }
                                    if !store.queue.isEmpty { RowShelf(title: "Queue", items: store.queue) }
                                    if let related = session.details?.related, !related.isEmpty {
                                        Text("Related videos").font(.headline)
                                        ForEach(related) { Tile(item: $0) }
                                    }
                                }.padding()
                            }.id(current.id)
                        }
                    } else {
                        ProgressView().padding()
                    }
                }
            }.background(CanvasBackground()).navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: Entry.self) { Listing(item: $0) }
        }
        .frame(maxWidth: .infinity, maxHeight: mini ? 260 : .infinity)
        .background(Color.black.ignoresSafeArea())
        .padding(.bottom, mini ? 66 : 0)
        .statusBarHidden(wide)
        .onChange(of: session.error) { _, error in
            if error != nil {
                wide = false
                mini = false
                revealed = true
            }
        }
        .onChange(of: session.playing) { _, playing in
            if !playing { revealed = true }
            pulse = UUID()
        }
        .task(id: pulse) {
            guard session.playing && session.native && !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if session.playing && !voiceOver { revealed = false }
        }
        .task(id: "\(store.selection)|\(revision)") { await load() }
        .task(id: session.native ? session.generation : nil) {
            let current = session
            guard let video = current.video, store.prefs.sponsor else { return }
            // Only request segments after a compatible stream is selected.
            guard current.native else { return }
            guard !video.live else { return }
            do {
                current.ranges = try await store.catalog.sponsorRanges(video.key)
                current.sponsorStatus = current.ranges.isEmpty ? "No sponsors reported" : "SponsorBlock active"
            } catch let error as HTTPFailure where error.code == 404 {
                current.sponsorStatus = "No sponsors reported"
            } catch { if !Task.isCancelled { current.sponsorStatus = "SponsorBlock unavailable" } }
        }
        .onChange(of: path) { _, path in if !path.isEmpty { session.pause() } }
        .onChange(of: session.playing) { _, value in if !value { session.record(store) } }
        .onChange(of: session.ended) { _, value in
            if value {
                session.record(store)
                if store.prefs.autoplay || !store.queue.isEmpty, let next {
                    store.play(next)
                } else {
                    mini = false
                    wide = false
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { event in
            if let item = event.object as? AVPlayerItem, item === session.av.currentItem { session.ended = true }
        }
        .onChange(of: phase) { _, phase in if phase != .active { session.record(store) } }
        .onDisappear {
            session.record(store)
            session.stop()
        }
        .sheet(isPresented: $showRoku) {
            NavigationStack {
                SourceSettings(rokuOnly: true).toolbar { Button("Cancel") { showRoku = false } }
            }
        }
        .sheet(isPresented: $description) {
            NavigationStack {
                ScrollView { Text(session.details?.description ?? "").textSelection(.enabled).padding() }
                    .navigationTitle("Description").navigationBarTitleDisplayMode(.inline).toolbar {
                        Button("Done") { description = false }
                    }
            }
        }
    }
    var next: Entry? { store.queue.first ?? session.details?.related.first }
    func header(_ entry: Entry, overVideo: Bool = false) -> some View {
        HStack(spacing: 8) {
            Button {
                wide = false
                mini.toggle()
            } label: {
                Image(systemName: mini ? "chevron.up" : "chevron.down").frame(width: 44, height: 44)
            }.accessibilityLabel(mini ? "Expand player" : "Minimize player")
            Text(session.ended ? "Playback finished" : entry.author.isEmpty ? "HomePlay" : entry.author)
                .font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer()
            if mini {
                Button {
                    session.toggle()
                } label: {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill")
                }
            }
            if !overVideo && !mini && session.details != nil && !session.blocked {
                fullscreenButton
            }
            if overVideo { playbackMenu(entry) }
            Menu {
                if !store.prefs.roku.isEmpty
                    && Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") != nil
                {
                    Button("Play on Roku") { cast(entry, false) }
                    Button("Add to Roku queue") { cast(entry, true) }
                }
                Button("Set up Roku") { showRoku = true }
            } label: {
                Label("Roku", systemImage: "tv").labelStyle(.iconOnly).frame(width: 44, height: 44)
            }.disabled(casting)
            Button {
                store.now = nil
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("Close player")
        }.padding(.horizontal, overVideo ? 0 : 12).padding(.top, overVideo ? 2 : 10)
    }
    var fullscreenButton: some View {
        Button {
            revealed = true
            pulse = UUID()
            wide.toggle()
        } label: {
            Image(systemName: wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: 44, height: 44)
        }.accessibilityLabel(wide ? "Exit fullscreen" : "Enter fullscreen")
    }
    func cast(_ entry: Entry, _ queue: Bool) {
        casting = true
        let old = session
        Task {
            defer { casting = false }
            do {
                try await store.catalog.cast(entry, to: store.prefs.roku, time: old.position, queue: queue)
                if !queue { old.pause() }
                wide = false
                mini = false
                old.notice = queue ? "Added to Roku queue" : "Sent to Roku"
            } catch {
                wide = false
                mini = false
                old.notice = "Check that HomePlay is open on the same Wi-Fi. " + error.localizedDescription
            }
        }
    }
    @ViewBuilder func video(_ item: Entry) -> some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if session.native {
                    NativeVideo(player: session.av).id(session.generation)
                        .allowsHitTesting(false)
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        revealed.toggle()
                        pulse = UUID()
                    }.accessibilityHidden(true)
                    if !mini {
                        let active = revealed || voiceOver || !session.playing
                        LinearGradient(
                            colors: [.black.opacity(0.56), .clear, .black.opacity(0.8)], startPoint: .top,
                            endPoint: .bottom
                        ).opacity(active ? 1 : 0).allowsHitTesting(false)
                        VStack(spacing: 0) {
                            header(item, overVideo: true)
                            Spacer(minLength: 0)
                            transport(item)
                            Spacer(minLength: 0)
                            HStack(spacing: 8) {
                                if session.duration > 0 && !item.live {
                                    timeline(item)
                                } else {
                                    Spacer()
                                }
                                fullscreenButton
                            }
                        }.padding(.horizontal, 14).padding(.bottom, 6)
                            .foregroundStyle(.white)
                            .tint(.white)
                            .opacity(active ? 1 : 0)
                            .allowsHitTesting(active)
                            .accessibilityHidden(!active)
                            .simultaneousGesture(TapGesture().onEnded { pulse = UUID() })
                    }
                } else if session.blocked {
                    Art(url: item.artwork)
                } else if session.details != nil {
                    EmbeddedVideo(key: item.key, playback: session).id(session.generation)
                } else {
                    ProgressView()
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
        .frame(height: mini ? 204 : wide ? nil : max(200, min(320, UIScreen.main.bounds.width * 9 / 16)))
        .frame(maxHeight: wide ? .infinity : nil)
    }
    @ViewBuilder func info(_ item: Entry) -> some View {
        if let error = session.error {
            Text(error).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Retry") {
                    store.start = session.position
                    revision = UUID()
                }
                if session.native && store.prefs.nativeOnly != true {
                    Button("Use embed") {
                        wide = false
                        session.stop()
                        session.stream = nil
                        session.error = nil
                    }
                }
                Link("YouTube", destination: item.link)
            }.buttonStyle(.bordered)
        }
        if session.native, let status = session.sponsorStatus { Label(status, systemImage: "shield").font(.caption) }
        if let notice = session.notice { Text(notice).font(.footnote).foregroundStyle(store.accent) }
        if session.native || session.blocked {
            Text(item.title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
        } else {
            DisclosureGroup("Video title") { Text(item.title).textSelection(.enabled) }
        }
        Stats(item: item)
        if let creator = item.creator {
            HStack {
                NavigationLink(value: creator) {
                    HStack {
                        Avatar(url: item.avatar)
                        Text(item.author).font(.headline).lineLimit(2)
                    }
                }.buttonStyle(.plain)
                Spacer()
                FollowButton(channel: creator)
            }
        } else if !item.author.isEmpty {
            Text(item.author).font(.headline)
        }
        ScrollView(.horizontal) {
            HStack {
                if session.details?.description.isEmpty == false { Button("Description") { description = true } }
                let liked = store.library.likes.contains { $0.id == item.id }
                let disliked = store.library.dislikes.contains { $0.id == item.id }
                Button {
                    store.library.react(item, like: true)
                } label: {
                    Label("Like", systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                Button {
                    store.library.react(item, like: false)
                } label: {
                    Label("Dislike", systemImage: disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                }
                Menu {
                    SaveMenu(item: item)
                } label: {
                    Label(
                        "Save",
                        systemImage: store.library.bookmarks.contains { $0.id == item.id }
                            ? "bookmark.fill" : "bookmark")
                }
                ShareLink(item: item.link)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule)
        }.scrollIndicators(.hidden)
    }
    @ViewBuilder func timeline(_ item: Entry) -> some View {
        let chapters = session.chapters
        if session.duration > 0 && !item.live {
            VStack(spacing: 0) {
                ProgressRail(
                    fraction: session.position / session.duration,
                    marks: chapters.map { Double($0.time) / session.duration }.filter { $0 > 0 && $0 < 1 }
                ) {
                    session.seek($0 * session.duration)
                }
                HStack {
                    Text(clock(session.position))
                    Spacer()
                    Text("−" + clock(session.duration - session.position))
                }.font(.caption.monospacedDigit())
            }
        }
    }
    func transport(_ item: Entry) -> some View {
        HStack {
            Button {
                store.previous()
            } label: {
                Label("Previous", systemImage: "backward.end.fill")
            }.disabled(store.back.isEmpty)
            Spacer()
            if !item.live {
                Button {
                    session.seek(max(0, session.position - store.prefs.skip))
                } label: {
                    Label("Rewind", systemImage: "gobackward")
                }
                Spacer()
            }
            Button {
                session.toggle()
            } label: {
                Label(
                    session.ended ? "Replay" : session.playing ? "Pause" : "Play",
                    systemImage: session.ended ? "arrow.counterclockwise" : session.playing ? "pause.fill" : "play.fill"
                )
                .font(.title2).frame(width: 54, height: 54).foregroundStyle(.black).background(
                    store.accent, in: Circle())
            }
            Spacer()
            if !item.live {
                Button {
                    session.seek(session.position + store.prefs.skip)
                } label: {
                    Label("Forward", systemImage: "goforward")
                }
                Spacer()
            }
            Button {
                if let next { store.play(next) }
            } label: {
                Label("Next", systemImage: "forward.end.fill")
            }.disabled(next == nil)
        }.labelStyle(.iconOnly).font(.title3).padding(.horizontal, 12)
    }
    func options(_ item: Entry) -> some View {
        @Bindable var model = store
        let chapters = session.chapters
        return HStack {
            Button {
                session.toggleMute()
            } label: {
                Image(systemName: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }.accessibilityLabel(session.muted ? "Unmute" : "Mute")
            Toggle("Autoplay", isOn: $model.profile.preferences.autoplay).fixedSize()
            Spacer()
            if !chapters.isEmpty && !item.live {
                Menu("Chapters") {
                    ForEach(chapters, id: \.time) { chapter in
                        Button(clock(Double(chapter.time)) + "  " + chapter.title) {
                            session.seek(Double(chapter.time))
                        }
                    }
                }
            }
            if !session.native { playbackMenu(item) }
        }.font(.subheadline)
    }
    func playbackMenu(_ item: Entry) -> some View {
        Menu {
            if !item.live {
                Button("Start over") {
                    session.seek(0)
                    session.resume()
                }
                Menu("Speed") {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { value in
                        Button("\(value.formatted())×") { session.setSpeed(value) }
                    }
                }
            }
            if session.native, let group = session.subtitleGroup {
                Menu("Captions") {
                    Button("Off") { session.captionOptions(group, nil) }
                    ForEach(group.options, id: \.displayName) { track in
                        Button(track.displayName) { session.captionOptions(group, track) }
                    }
                }
            } else if !session.native {
                Button("Enable captions") { session.command("loadModule('captions')") }
                Button("Disable captions") { session.command("unloadModule('captions')") }
            }
            if let streams = session.details?.streams, !streams.isEmpty {
                Menu("Quality") {
                    ForEach(streams, id: \.self) { stream in Button(stream.label) { session.open(stream) } }
                }
            }
            Link("Open in YouTube", destination: item.link)
        } label: {
            Label("Playback settings", systemImage: "gearshape").labelStyle(.iconOnly).font(.title3)
                .frame(width: 44, height: 44)
        }
    }
    func load() async {
        guard let entry = store.now else { return }
        session.record(store)
        session.stop()
        revealed = true
        pulse = UUID()
        path = []
        mini = false
        description = false
        let current = Playback()
        wide = false
        current.profileID = store.profile.id
        current.video = entry
        current.speed = store.prefs.speed
        current.position = store.start
        session = current
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let api = store.catalog
        let useRoku =
            store.prefs.rokuStreams == true && !store.prefs.roku.isEmpty
            && Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") != nil
        let address = store.prefs.roku
        if api.server.isEmpty && !useRoku { current.details = Details(video: entry) }
        async let tv: [Stream]? = useRoku ? try? await api.rokuStreams(for: entry, address: address) : nil
        do {
            var details = try await api.details(entry)
            if let tv = await tv, !tv.isEmpty {
                details.streams = tv + details.streams
            } else if useRoku {
                current.notice = "No compatible Roku stream. Check that HomePlay is open on the TV."
            }
            guard !Task.isCancelled else { return }
            current.video = details.video
            current.details = details
            current.chapters = details.chapters
            if let first = details.streams.first { current.open(first) }

        } catch {
            guard !Task.isCancelled else { return }
            let streams = await tv ?? []
            guard !Task.isCancelled else { return }
            current.details = Details(video: entry, streams: streams)
            if let first = streams.first { current.open(first) }
            current.notice = "Video details unavailable. \(error.localizedDescription)"
        }
        if (!api.server.isEmpty || useRoku) && !current.native && store.prefs.nativeOnly == true {
            wide = false
            current.blocked = true
            current.error = "No playable direct stream. Try a different server or allow embedded playback."
            return
        }
        var ticks = 0
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            current.tick(store)
            ticks += 1
            if ticks == 32 && !current.ready && current.error == nil {
                current.error = "The player hasn’t connected. Check your network and retry."
            }
        }
    }
}
