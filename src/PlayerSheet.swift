import AVKit
import SwiftUI

struct PlayerSheet: View {
    @Environment(Store.self) var store
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @State private var session = Playback()
    @State private var revision = UUID()
    @State private var detent: PresentationDetent = .large
    @State private var path: [Entry] = []
    @State private var description = false
    @State private var showRoku = false
    @State private var casting = false
    @State private var wide = false
    let mini = PresentationDetent.height(268)
    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if let entry = store.now {
                    header(entry)
                    if let current = session.video, current.id == entry.id {
                        video(current)
                        if wide && detent == .large { controls(current).padding(.horizontal) }
                        if detent == .large && !wide {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 16) {
                                    if session.details != nil && (session.native || !session.blocked) {
                                        controls(current)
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
        .presentationDetents([mini, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: mini))
        .presentationDragIndicator(.visible)
        .task(id: "\(store.selection)|\(revision)") { await load() }
        .task(id: session.native ? session.generation : nil) {
            let current = session
            guard let video = current.video, store.prefs.sponsor, !store.prefs.server.isEmpty else { return }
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
                if store.prefs.autoplay || !store.queue.isEmpty, let next { store.play(next) } else { detent = .large }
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
    func header(_ entry: Entry) -> some View {
        HStack(spacing: 16) {
            Button {
                wide = false
                detent = detent == mini ? .large : mini
            } label: {
                Image(systemName: detent == mini ? "chevron.up" : "chevron.down").frame(width: 36, height: 36)
            }.accessibilityLabel(detent == mini ? "Expand player" : "Minimize player")
            Text(session.ended ? "Playback finished" : entry.author.isEmpty ? "HomePlay" : entry.author)
                .font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer()
            if detent == mini {
                Button {
                    session.toggle()
                } label: {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill")
                }
            }
            if detent == .large && !session.blocked {
                Button {
                    wide.toggle()
                } label: {
                    Image(
                        systemName: wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .accessibilityLabel(wide ? "Show details" : "Expand video")
            }
            Menu {
                if !store.prefs.roku.isEmpty
                    && Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") != nil
                {
                    Button("Play on Roku") { cast(entry, false) }
                    Button("Add to Roku queue") { cast(entry, true) }
                }
                Button("Set up Roku") { showRoku = true }
            } label: {
                Label("Roku", systemImage: "tv").labelStyle(.iconOnly).frame(width: 40, height: 44)
            }.disabled(casting)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 40, height: 40)
            }.accessibilityLabel("Close player")
        }.padding(.horizontal).padding(.top, 10)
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
                detent = .large
                old.notice = queue ? "Added to Roku queue" : "Sent to Roku"
            } catch {
                wide = false
                detent = .large
                old.notice = "Check that HomePlay is open on the same Wi-Fi. " + error.localizedDescription
            }
        }
    }
    @ViewBuilder func video(_ item: Entry) -> some View {
        let small = detent == mini
        HStack {
            ZStack {
                Color.black
                if session.native {
                    NativeVideo(player: session.av).id(session.generation)
                } else if session.blocked {
                    Art(url: item.artwork)
                } else if session.details != nil {
                    EmbeddedVideo(key: item.key, playback: session).id(session.generation)
                } else {
                    ProgressView()
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(minHeight: small ? 200 : 115, maxHeight: small ? 206 : wide ? .infinity : 320).clipped()
        }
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
        Text(item.title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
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
    @ViewBuilder func controls(_ item: Entry) -> some View {
        @Bindable var model = store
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
        HStack {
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
            }
        }.font(.subheadline)
    }
    func load() async {
        guard let entry = store.now else { return }
        session.record(store)
        session.stop()
        wide = false
        path = []
        detent = .large
        description = false
        let current = Playback()
        current.profileID = store.profile.id
        current.video = entry
        current.speed = store.prefs.speed
        current.position = store.start
        session = current
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let api = store.catalog
        if api.server.isEmpty { current.details = Details(video: entry) }
        do {
            let details = try await api.details(entry)
            guard !Task.isCancelled else { return }
            current.video = details.video
            current.details = details
            current.chapters = details.chapters
            if let first = details.streams.first { current.open(first) }

        } catch {
            guard !Task.isCancelled else { return }
            current.details = Details(video: entry)
            current.notice = "Video details unavailable. \(error.localizedDescription)"
        }
        if !api.server.isEmpty && !current.native && store.prefs.nativeOnly == true {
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
