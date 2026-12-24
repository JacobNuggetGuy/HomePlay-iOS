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
    @State private var showDiagnostics = false
    @State private var showSources = false
    @State private var sourceBeforeSetup = ""
    @State private var embeddedSelection: UUID?
    @State private var preferInvidiousPlayer = false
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
                                    if !session.blocked { options(current) }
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
        .sheet(
            isPresented: $showSources,
            onDismiss: {
                if sourceBeforeSetup != sourceConfiguration { retryDirect() }
            }
        ) {
            NavigationStack {
                SourceSettings().toolbar { Button("Cancel") { showSources = false } }
            }
        }
        .sheet(isPresented: $showDiagnostics) {
            PlaybackDetailsSheet(report: diagnosticReport)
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
    private var diagnosticReport: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Dev"
        let videoID = session.video.map { Entry.valid($0.key) ? $0.key : "Unavailable" } ?? "Unavailable"
        let lines = session.diagnostics.isEmpty ? ["No additional error codes were reported."] : session.diagnostics
        return (["HomePlay \(version) · iOS \(UIDevice.current.systemVersion)", "Video ID \(videoID)", ""] + lines)
            .joined(separator: "\n")
    }
    private var sourceConfiguration: String {
        "\(store.prefs.server)|\(store.prefs.roku)|\(store.prefs.rokuStreams == true)"
    }
    private func configureSources() {
        sourceBeforeSetup = sourceConfiguration
        showSources = true
    }
    private func retryDirect() {
        store.start = session.position
        embeddedSelection = nil
        revision = UUID()
    }
    private func playEmbedded(invidious: Bool = false) {
        store.start = session.position
        preferInvidiousPlayer = invidious
        embeddedSelection = store.selection
        revision = UUID()
    }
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
            if mini && session.native {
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
                } else if let url = session.invidiousPlayerURL {
                    InvidiousVideo(url: url, playback: session).id(session.generation)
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
        if session.buffering && session.error == nil {
            ProgressView().controlSize(.small).accessibilityLabel("Loading video")
        }
        if let error = session.error {
            Text(error).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Retry") { retryDirect() }
                if session.native || session.blocked || session.invidiousPlayerURL != nil {
                    Button("Use YouTube player") { playEmbedded() }
                }
                Link("Open in YouTube", destination: item.link)
            }.buttonStyle(.bordered)
        }
        if session.error != nil || (!session.native && !session.diagnostics.isEmpty) {
            Button {
                showDiagnostics = true
            } label: {
                Label("Playback details", systemImage: "info.circle")
            }.buttonStyle(.bordered)
            if let url = store.catalog.invidiousWatchURL(for: item) {
                if session.invidiousPlayerURL == nil {
                    Button("Use Invidious player") { playEmbedded(invidious: true) }.buttonStyle(.bordered)
                }
                Link("Open Invidious in browser", destination: url).font(.footnote)
            }
        }
        if session.native, let status = session.sponsorStatus { Label(status, systemImage: "shield").font(.caption) }
        if let notice = session.notice { Text(notice).font(.footnote).foregroundStyle(store.accent) }
        if !session.native {
            if !session.blocked {
                Label(
                    session.invidiousPlayerURL == nil ? "YouTube player" : "Invidious player",
                    systemImage: "play.rectangle"
                )
                .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Set up direct playback") { configureSources() }.font(.footnote)
        }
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
                if session.error != nil { retryDirect() } else { session.toggle() }
            } label: {
                Label(
                    session.ended ? "Replay" : (session.playing || session.buffering) ? "Pause" : "Play",
                    systemImage: session.ended
                        ? "arrow.counterclockwise" : (session.playing || session.buffering) ? "pause.fill" : "play.fill"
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
            Toggle("Autoplay", isOn: $model.profile.preferences.autoplay).fixedSize()
            Spacer()
            if session.native && !chapters.isEmpty && !item.live {
                Menu("Chapters") {
                    ForEach(chapters, id: \.time) { chapter in
                        Button(clock(Double(chapter.time)) + "  " + chapter.title) {
                            session.seek(Double(chapter.time))
                        }
                    }
                }
            }
        }.font(.subheadline)
    }
    func playbackMenu(_ item: Entry) -> some View {
        Menu {
            Button(session.muted ? "Unmute" : "Mute") { session.toggleMute() }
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
        let forceEmbed = embeddedSelection == store.selection
        let requiresDirect = store.prefs.nativeOnly == true && !forceEmbed
        if forceEmbed && preferInvidiousPlayer,
            let url = api.invidiousEmbedURL(for: entry, start: current.position)
        {
            current.switchToWebPlayer(invidiousURL: url)
            current.recordDiagnostic("Invidious player — Selected for this video.")
        }
        let hasRokuAddress = store.prefs.rokuStreams == true && !store.prefs.roku.isEmpty
        let canUseLocalNetwork = Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") != nil
        let useRoku = !forceEmbed && hasRokuAddress && canUseLocalNetwork
        let address = store.prefs.roku
        if api.server.isEmpty && !useRoku && !requiresDirect { current.details = Details(video: entry) }

        // The Roku backend, ported natively: TV client through the decipher
        // service, with iOS-client HLS for native AVPlayer playback. Primary
        // source; Invidious, the local Roku and the web player stay fallbacks.
        var innertubeDetails: Details?
        if !forceEmbed {
            do {
                let json = try await Innertube.details(for: entry)
                var decoded = Decode.details(
                    json, base: URL(string: "https://www.youtube.com")!, fallback: entry)
                // HLS first: native adaptive playback, then deciphered MP4s.
                decoded.streams.sort { left, _ in left.format == "HLS" }
                if decoded.streams.isEmpty {
                    current.recordDiagnostic("HomePlay backend — no compatible stream in the response.")
                } else {
                    current.recordDiagnostic(
                        "HomePlay backend — \(decoded.streams.count) native streams (HLS + MP4).")
                }
                innertubeDetails = decoded
            } catch {
                current.recordDiagnostic("HomePlay backend — \(error.localizedDescription)")
            }
        }

        async let roku = directRokuStreams(
            using: api, address: useRoku ? address : nil, video: entry, playback: current)
        let metadata: Details?
        var lookupError: String?
        if let innertubeDetails, !innertubeDetails.streams.isEmpty {
            metadata = innertubeDetails
        } else {
            do {
                metadata = try await api.details(entry)
                if !api.server.isEmpty && !forceEmbed {
                    current.recordDiagnostic("Invidious proxy lookup — \(metadata?.streams.count ?? 0) compatible links.")
                }
            } catch {
                metadata = nil
                if !api.server.isEmpty && !forceEmbed {
                    lookupError = error.localizedDescription
                    recordLookupFailure(error, for: current, stage: "Invidious proxy lookup")
                }
            }
        }
        let fromRoku = (innertubeDetails?.streams.isEmpty == false) ? [] : await roku
        guard !Task.isCancelled else { return }

        var details = metadata ?? Details(video: entry)
        var seen = Set<URL>()
        details.streams = forceEmbed ? [] : (fromRoku + details.streams).filter { seen.insert($0.url).inserted }
        var canRequestDirectLinks = !forceEmbed && !api.server.isEmpty && metadata != nil
        if details.streams.isEmpty && canRequestDirectLinks {
            canRequestDirectLinks = false
            details.streams = await invidiousDirectLinks(using: api, video: entry, playback: current)
        }
        guard !Task.isCancelled else { return }
        current.video = details.video
        current.chapters = details.chapters
        if let stream = details.streams.first {
            current.open(stream)
        } else {
            if requiresDirect {
                current.blocked = true
                current.error =
                    "This video has no compatible direct stream. You can retry or use the YouTube player for this video."
            }
            if !forceEmbed {
                if let lookupError {
                    current.notice = "Invidious video lookup failed. \(lookupError)"
                } else if useRoku {
                    current.notice =
                        "No compatible Roku stream. Check that HomePlay is open on the Roku and both devices are on the same Wi-Fi."
                } else if hasRokuAddress && !canUseLocalNetwork {
                    current.notice = "This build lacks the local network permission needed for Roku streams."
                } else if !api.server.isEmpty {
                    current.notice = "Invidious provided video details without a playable MP4 or HLS stream."
                }
            }
        }
        current.details = details
        if current.blocked { return }
        if !forceEmbed && details.streams.isEmpty, let url = api.invidiousEmbedURL(for: entry, start: current.position)
        {
            current.switchToWebPlayer(invidiousURL: url)
            current.recordDiagnostic("Invidious player — No compatible direct stream.")
        }

        var ticks = 0
        var attemptLimit = canRequestDirectLinks ? 2 : 3
        var candidates = details.streams
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            if let failure = current.tick(store) {
                if let alternate = current.nextStream(from: candidates, limit: attemptLimit) {
                    current.open(alternate, autoplay: true)
                    continue
                }
                if canRequestDirectLinks && !current.started {
                    canRequestDirectLinks = false
                    let attempt = current.streamAttempt
                    current.buffering = true
                    current.notice = "Trying another media link from Invidious…"
                    let links = await invidiousDirectLinks(using: api, video: entry, playback: current)
                    guard !Task.isCancelled else { return }
                    current.notice = nil
                    seen = Set(details.streams.map(\.url))
                    let fresh = links.filter { seen.insert($0.url).inserted }
                    details.streams += fresh
                    current.details = details
                    candidates = fresh
                    attemptLimit += 2
                    guard current.streamAttempt == attempt else { continue }
                    if let alternate = current.nextStream(from: fresh, limit: attemptLimit) {
                        current.open(alternate, autoplay: true)
                        continue
                    }
                    current.buffering = false
                }
                var message = failure
                if let stream = current.stream, stream.source == .invidiousPlaylist, !current.started {
                    let attempt = current.streamAttempt
                    current.buffering = true
                    current.notice = "Checking the Invidious playlist…"
                    if let check = await checkPlaylist(stream, playback: current) {
                        switch check {
                        case .http, .unexpectedContent: message = check.summary
                        case .playlist: break
                        }
                    }
                    guard !Task.isCancelled else { return }
                    current.notice = nil
                    guard current.streamAttempt == attempt else { continue }
                    current.buffering = false
                }
                if !requiresDirect && current.canFallBackAtStartup,
                    let url = api.invidiousEmbedURL(for: entry, start: current.position)
                {
                    current.recordDiagnostic("Invidious player — Used after direct playback failed.")
                    current.switchToWebPlayer(invidiousURL: url)
                    current.notice = message + " Switched to the Invidious player."
                    wide = false
                    mini = false
                    ticks = 0
                    continue
                }
                current.error = message
            }
            ticks += 1
            if ticks == 32 && !current.native && !current.ready && current.error == nil {
                let name = current.invidiousPlayerURL == nil ? "YouTube" : "Invidious"
                current.recordDiagnostic("\(name) player — Startup timed out.")
                current.error = "The \(name) player hasn’t started. Try Play or choose another source."
            }
        }
    }
    private func checkPlaylist(_ stream: Stream, playback: Playback) async -> PlaylistResponse? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 5
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let probe = URLSession(configuration: configuration)
        defer { probe.invalidateAndCancel() }
        do {
            let request = URLRequest(url: stream.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            let (bytes, response) = try await probe.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            var prefix = Data()
            if (200...299).contains(http.statusCode) {
                for try await byte in bytes {
                    prefix.append(byte)
                    if prefix.count >= 64 { break }
                }
            }
            try Task.checkCancellation()
            let check = PlaylistResponse(status: http.statusCode, prefix: prefix)
            playback.recordDiagnostic(check.summary)
            return check
        } catch {
            recordLookupFailure(error, for: playback, stage: "HLS playlist check")
            return nil
        }
    }

    private func recordLookupFailure(_ error: Error, for playback: Playback, stage: String) {
        guard !Task.isCancelled else { return }
        let details =
            (error as? HTTPFailure).map { "HTTP \($0.code)" }
            ?? PlaybackReport.codes(from: error as NSError).joined(separator: " · ")
        playback.recordDiagnostic("\(stage) — \(details).")
    }

    private func invidiousDirectLinks(using catalog: Catalog, video: Entry, playback: Playback) async -> [Stream] {
        do {
            let links = try await catalog.details(video, proxyMedia: false).streams
            try Task.checkCancellation()
            playback.recordDiagnostic("Invidious direct lookup — \(links.count) compatible links.")
            return links.map { link in
                let label = link.source == .invidiousPlaylist ? link.label : link.label + " · Direct"
                return Stream(label: label, url: link.url, format: link.format, source: link.source)
            }
        } catch {
            recordLookupFailure(error, for: playback, stage: "Invidious direct lookup")
            return []
        }
    }
    private func directRokuStreams(using catalog: Catalog, address: String?, video: Entry, playback: Playback) async
        -> [Stream]
    {
        guard let address else { return [] }
        do {
            let streams = try await catalog.rokuStreams(for: video, address: address)
            try Task.checkCancellation()
            playback.recordDiagnostic("Roku lookup — \(streams.count) compatible links.")
            return streams
        } catch {
            recordLookupFailure(error, for: playback, stage: "Roku lookup")
            return []
        }
    }

}

private struct PlaybackDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    let report: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Share this report to help diagnose playback. It includes error codes and the video ID.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text(report)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button {
                            UIPasteboard.general.string = report
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        ShareLink(item: report)
                    }.buttonStyle(.bordered)
                }.padding()
            }
            .navigationTitle("Playback details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
