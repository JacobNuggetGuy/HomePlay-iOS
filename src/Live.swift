import SwiftUI

struct LiveScreen: View {
    enum Topic: String, CaseIterable {
        case forYou = "For You"
        case gaming = "Gaming"
        case sports = "Sports"
        case music = "Music"
        case news = "News"

        var query: String {
            switch self {
            case .forYou: return "live streams"
            case .gaming: return "gaming livestream"
            case .sports: return "live sports"
            case .music: return "live music"
            case .news: return "live news"
            }
        }
    }

    @Environment(Store.self) var store
    @State private var topic = Topic.forYou
    @State private var items: [Entry] = []
    @State private var loading = true
    @State private var failure: String?
    @State private var revision = UUID()
    @State private var request = UUID()
    @State private var currentSource = ""

    private var followed: [Entry] { (store.youtubeChannels + store.follows).unique() }
    private var watched: [Entry] {
        store.prefs.history ? store.library.history.compactMap(\.creator).unique() : []
    }
    private var preferredChannels: [Entry] {
        guard topic == .forYou else { return [] }
        let candidates = Array(followed.prefix(1)) + Array(watched.prefix(2)) + Array(followed.prefix(2))
        return Array(candidates.unique().prefix(2))
    }

    private var source: String {
        "\(topic.rawValue)|\(store.prefs.server)|\(store.prefs.googleClient ?? "")"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Topic.allCases, id: \.self) { choice in
                            Button {
                                topic = choice
                            } label: {
                                Text(choice.rawValue)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                                    .foregroundStyle(topic == choice ? Color.black : Color.white)
                                    .background(topic == choice ? store.accent : .white.opacity(0.09), in: Capsule())
                            }.accessibilityAddTraits(topic == choice ? .isSelected : [])
                        }
                    }
                }.scrollIndicators(.hidden)
                if topic == .forYou {
                    Text("Live streams from your interests and across YouTube")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if loading { ProgressView("Finding live streams…") }
                if let failure {
                    Retry(message: failure) { revision = UUID() }
                } else if !loading && items.isEmpty {
                    ContentUnavailableView(
                        "No live streams found", systemImage: "dot.radiowaves.left.and.right",
                        description: Text("Try another topic or refresh in a moment."))
                }
                ForEach(items) { Tile(item: $0) }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(CanvasBackground())
        .navigationTitle("Live")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    revision = UUID()
                } label: {
                    Label("Refresh Live", systemImage: "arrow.clockwise")
                }.disabled(loading)
            }
        }
        .task(id: "\(source)|\(preferredChannels.map(\.id).joined(separator: ","))|\(revision)") { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let id = UUID()
        request = id
        if currentSource != source {
            items = []
            currentSource = source
        }
        let sourceAtStart = source
        let catalog = store.catalog
        let preferred = topic == .forYou ? (followed + watched).unique() : []
        let choices = preferredChannels
        let query = topic.query
        loading = true
        failure = nil
        defer { if request == id { loading = false } }

        async let channelStreams = streamsFromChannels(choices, catalog: catalog)
        do {
            let general = try await catalog.liveVideos(query)
            let suggested = await channelStreams
            guard id == request, source == sourceAtStart, !Task.isCancelled else { return }
            let preferredIDs = Set(preferred.map(\.key))
            let followed = general.filter { preferredIDs.contains($0.channel) }
            items = Array((suggested + followed + general).unique().prefix(48))
        } catch {
            let suggested = await channelStreams
            guard id == request, source == sourceAtStart, !Task.isCancelled else { return }
            if suggested.isEmpty {
                failure = error.localizedDescription
            } else {
                items = suggested
            }
        }
    }

    private func streamsFromChannels(_ channels: [Entry], catalog: Catalog) async -> [Entry] {
        var streams: [Entry] = []
        for channel in channels where !Task.isCancelled {
            if let results = try? await catalog.liveVideos(channel.title) {
                streams += results.filter { $0.channel == channel.key }.prefix(4)
            }
        }
        return streams
    }
}
