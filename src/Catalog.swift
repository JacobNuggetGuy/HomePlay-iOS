import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func field(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
    func rows(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
    func str(_ key: String) -> String {
        if let value = self[key] as? String { return value }
        if let n = self[key] as? NSNumber { return n.stringValue }
        let node = field(key)
        return node["simpleText"] as? String ?? node["content"] as? String
            ?? node.rows("runs").compactMap { $0["text"] as? String }.joined()
    }
    func art(_ key: String) -> URL? {
        let list = rows(key) + field(key).rows("thumbnails") + field(key).rows("sources")
        return secureURL(
            list.first(where: { (Int($0.str("width")) ?? 0) >= 320 })?.str("url") ?? list.last?.str("url") ?? str(key))
    }
}
func secureURL(_ raw: String, base: URL? = nil) -> URL? {
    guard !raw.isEmpty,
        let url = URL(string: raw.hasPrefix("//") ? "https:" + raw : raw, relativeTo: base)?.absoluteURL,
        url.scheme == "https", url.host != nil, url.user == nil, url.password == nil
    else { return nil }
    return url
}
func firstText(_ values: String...) -> String { values.first(where: { !$0.isEmpty }) ?? "" }

func hasShortsTag(_ title: String) -> Bool {
    title.range(of: "(?i)(?:^|[^[:alnum:]_])#shorts(?:$|[^[:alnum:]_])", options: .regularExpression) != nil
}

private func uploadAge(_ value: String) -> String {
    guard !value.isEmpty else { return "" }
    let date = try? Date.ISO8601FormatStyle().parse(value)
    return date?.formatted(.relative(presentation: .named)) ?? ""
}

private func viewCount(_ value: String) -> String {
    guard let count = Int(value), count >= 0 else { return "" }
    return count.formatted(.number.notation(.compactName)) + " views"
}

private func videoStats(_ values: [String]) -> (views: String, age: String) {
    let parts = values.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: "•·")) }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    let views =
        parts.first {
            let words = $0.lowercased()
            return words.hasSuffix(" views") || words.hasSuffix(" view") || words.contains(" watching")
        } ?? ""
    let age =
        parts.first {
            let words = $0.lowercased()
            return words.hasSuffix(" ago") || words.hasPrefix("streamed ") || words.hasPrefix("premiered ")
                || words.hasPrefix("published ") || words == "yesterday" || words == "today"
        } ?? ""
    return (views, age)
}

enum Decode {
    static func entry(_ row: JSON) -> Entry? {
        let video = row.str("videoId")
        let playlist = row.str("playlistId")
        let kind: Kind = !video.isEmpty ? .video : (!playlist.isEmpty ? .playlist : .channel)
        let owner = firstText(row.str("authorId"), row.str("channelId"))
        let channel = Entry.valid(owner) ? owner : ""
        let key = firstText(video, playlist, channel)
        let name = row.str("author")
        guard Entry.valid(key) else { return nil }
        let seconds = Double(row.str("lengthSeconds")) ?? 0
        let stats = videoStats((row["lines"] as? [String] ?? []) + [row.str("shortViewCountText")])
        let views = firstText(row.str("viewCountText"), stats.views, viewCount(row.str("viewCount")))
        let published = Double(row.str("published")).flatMap { epoch in
            epoch.isFinite && epoch > 0 ? Date(timeIntervalSince1970: epoch) : nil
        }
        let age = firstText(
            row.str("publishedText"), stats.age, published?.formatted(.relative(presentation: .named)) ?? "")
        let short: Bool? =
            row.str("type") == "short" || hasShortsTag(row.str("title"))
            ? true : row["isShort"] as? Bool
        let avatar = row.art("authorThumbnails")
        let image = kind == .channel ? avatar : (row.art("videoThumbnails") ?? row.art("playlistThumbnail"))
        return Entry(
            kind: kind, key: key, title: firstText(row.str("title"), name), author: name, channel: channel,
            image: image, avatar: avatar, views: views, age: age,
            duration: seconds > 0 ? clock(seconds) : row.str("lengthText"), live: row["liveNow"] as? Bool == true,
            shortForm: short,
            upcomingLive: row["isUpcoming"] as? Bool == true)
    }
    static func page(_ raw: Any) throws -> Page {
        if let a = raw as? [JSON] { return Page(items: a.compactMap(entry).unique()) }
        guard let o = raw as? JSON, let list = (o["videos"] ?? o["items"] ?? o["latestVideos"]) as? [JSON] else {
            throw Problem.format
        }
        return Page(
            items: list.compactMap(entry).unique(), next: o["continuation"] as? String, summary: o.str("description"))
    }
    static func details(_ json: JSON, base: URL, fallback: Entry, source: Stream.Source = .unspecified) -> Details {
        var streams: [Stream] = []
        let hlsSource: Stream.Source =
            source == .invidiousProxy || source == .invidiousDirect
            ? .invidiousPlaylist : source
        let hls = secureURL(json.str("hlsUrl"), base: base).map {
            Stream(label: "Auto (HLS)", url: $0, format: "HLS", source: hlsSource)
        }
        let live = json["liveNow"] as? Bool ?? fallback.live
        if live, let hls { streams.append(hls) }
        // Only muxed video and audio are usable here. Adaptive video-only tracks would play silently.
        for row in json.rows("formatStreams") where row.str("type").contains("video/mp4") {
            guard let url = secureURL(row.str("url"), base: base) else { continue }
            let label = firstText(row.str("qualityLabel"), row.str("resolution"), row.str("quality"), "MP4")
            if !streams.contains(where: { $0.url == url }) {
                streams.append(Stream(label: label, url: url, format: "MP4", source: source))
            }
        }
        if !live, let hls, !streams.contains(where: { $0.url == hls.url }) { streams.append(hls) }
        var item = entry(json).flatMap { $0.id == fallback.id ? $0 : nil } ?? fallback
        if fallback.live && json["liveNow"] == nil { item.live = true }
        if fallback.shortForm == true { item.shortForm = true }
        return Details(
            video: item,
            description: json.str("description"),
            related: json.rows("recommendedVideos").compactMap(entry).unique(excluding: [fallback]), streams: streams)
    }
}

// Public metadata only. The YouTube player itself stays inside its supported embed.
enum PublicFeed {
    static func walk(_ value: Any, _ visit: (String, JSON) -> Bool) {
        if let rows = value as? [Any] { for row in rows { walk(row, visit) } }
        if let object = value as? JSON {
            for (key, child) in object {
                if let node = child as? JSON, visit(key, node) { continue }
                if child is JSON || child is [Any] { walk(child, visit) }
            }
        }
    }
    static func renderer(_ row: JSON) -> Entry? {
        let by = ["ownerText", "longBylineText", "shortBylineText"].first { !row.str($0).isEmpty } ?? "byline"
        let owner =
            row.field(by).rows("runs").first?.field("navigationEndpoint").field("browseEndpoint").str("browseId") ?? ""
        let candidate = firstText(row.str("channelId"), owner)
        let channel = Entry.valid(candidate) ? candidate : ""
        let key = firstText(row.str("videoId"), row.str("playlistId"), row.str("channelId"))
        guard Entry.valid(key), !row.str("title").isEmpty else { return nil }
        let kind: Kind = !row.str("videoId").isEmpty ? .video : (row.str("playlistId").isEmpty ? .channel : .playlist)
        let avatar =
            row.field("channelThumbnailSupportedRenderers").field("channelThumbnailWithLinkRenderer").art("thumbnail")
            ?? row.art("channelThumbnail")
        let styles =
            row.rows("badges").map { $0.field("metadataBadgeRenderer").str("style") }
            + row.rows("thumbnailOverlays").map { $0.field("thumbnailOverlayTimeStatusRenderer").str("style") }
        let live = styles.contains { $0 == "LIVE" || $0.contains("LIVE_NOW") }
        let short =
            styles.contains("SHORTS") || row.field("navigationEndpoint")["reelWatchEndpoint"] != nil
            || hasShortsTag(row.str("title"))
        return Entry(
            kind: kind, key: key, title: row.str("title"), author: row.str(by), channel: channel,
            image: row.art("thumbnail") ?? row.rows("thumbnails").first?.art("thumbnails"), avatar: avatar,
            views: firstText(row.str("shortViewCountText"), row.str("viewCountText"), row.str("subscriberCountText")),
            age: row.str("publishedTimeText"), duration: row.str("lengthText"), live: live,
            shortForm: short ? true : nil,
            upcomingLive: row["upcomingEventData"] != nil || styles.contains { $0.contains("UPCOMING") })
    }
    static func lockup(_ n: JSON) -> Entry? {
        let key = n.str("contentId")
        let meta = n.field("metadata").field("lockupMetadataViewModel")
        let title = meta.str("title")
        guard Entry.valid(key), !title.isEmpty else { return nil }
        let rows = meta.field("metadata").field("contentMetadataViewModel").rows("metadataRows")
        let parts = rows.flatMap { $0.rows("metadataParts").map { $0.str("text") } }
        let stats = videoStats(parts)
        let lead = parts.first ?? ""
        let leadingStats = videoStats([lead])
        let artist = leadingStats.views.isEmpty && leadingStats.age.isEmpty ? lead : ""
        var channel = ""
        var duration = ""
        var live = false
        var upcoming = false
        var short = n.str("contentType").contains("SHORT") || hasShortsTag(title)
        walk(meta) { k, v in
            if k == "browseEndpoint", v.str("browseId").hasPrefix("UC"), Entry.valid(v.str("browseId")) {
                channel = v.str("browseId")
            }
            return false
        }
        walk(n.field("contentImage")) { k, v in
            if k == "reelWatchEndpoint" { short = true }
            if k == "thumbnailBadgeViewModel" {
                let text = v.str("text")
                let style = v.str("badgeStyle")
                live = live || text.uppercased() == "LIVE" || style.contains("LIVE")
                upcoming = upcoming || style.contains("UPCOMING")
                short = short || style.contains("SHORTS")
                if text.contains(":") { duration = text }
            }
            return false
        }
        // The tap target can identify a Short even on a lockup labeled as a video.
        if n.field("rendererContext").field("commandContext").field("onTap").field("innertubeCommand")[
            "reelWatchEndpoint"] != nil
        {
            short = true
        }
        let image = n.field("contentImage").field("thumbnailViewModel").art("image")
        let avatar = meta.field("image").field("decoratedAvatarViewModel").field("avatar").field("avatarViewModel").art(
            "image")
        return Entry(
            kind: n.str("contentType").contains("PLAYLIST") ? .playlist : .video, key: key, title: title,
            author: artist, channel: channel, image: image, avatar: avatar, views: stats.views,
            age: stats.age, duration: duration, live: live && !upcoming,
            shortForm: short ? true : nil, upcomingLive: upcoming)
    }
    static func short(_ n: JSON) -> Entry? {
        let key = firstText(
            n.str("videoId"), n.field("onTap").field("innertubeCommand").field("reelWatchEndpoint").str("videoId"))
        let title = firstText(
            n.str("headline"), n.field("overlayMetadata").str("primaryText"), n.str("accessibilityText"))
        guard Entry.valid(key), !title.isEmpty else { return nil }
        return Entry(key: key, title: title, image: n.art("thumbnail"), shortForm: true)
    }
    static func parse(_ raw: JSON) throws -> Page {
        guard
            raw["contents"] != nil || raw["onResponseReceivedActions"] != nil
                || raw["onResponseReceivedCommands"] != nil
        else { throw Problem.format }
        var result = Page()
        let types = [
            "videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "channelRenderer", "playlistRenderer",
            "playlistVideoRenderer", "gridPlaylistRenderer",
        ]
        walk(raw) { key, node in
            if ["adSlotRenderer", "promotedSparklesWebRenderer", "shelfRendererAd"].contains(key) {
                return true
            }
            if key == "continuationItemRenderer" {
                result.next = node.field("continuationEndpoint").field("continuationCommand")["token"] as? String
                return true
            }
            if key == "shortsLockupViewModel" || key == "reelItemRenderer" {
                if let item = short(node) { result.items.append(item) }
                return true
            }
            if key == "lockupViewModel" || types.contains(key) {
                if let item = key == "lockupViewModel" ? lockup(node) : renderer(node) { result.items.append(item) }
                return true
            }
            return false
        }
        result.items = result.items.unique()
        return result
    }
    static func channelBanner(_ raw: JSON) -> URL? {
        let header = raw.field("header")
        return header.field("pageHeaderRenderer").field("content").field("pageHeaderViewModel")
            .field("banner").field("imageBannerViewModel").art("image")
            ?? header.field("c4TabbedHeaderRenderer").art("banner")
            ?? header.field("carouselHeaderRenderer").art("banner")
    }
    static func details(_ raw: JSON, _ fallback: Entry) throws -> Details {
        var result = Details(video: fallback)
        result.related = try parse(raw).items.filter { $0.kind == .video && $0.key != fallback.key }
        walk(raw) { k, n in
            if k == "videoPrimaryInfoRenderer" {
                result.video.title = firstText(n.str("title"), fallback.title)
                result.video.views = firstText(
                    n.field("viewCount").field("videoViewCountRenderer").str("viewCount"), fallback.views)
                result.video.age = firstText(n.str("relativeDateText"), n.str("dateText"), fallback.age)
            }
            if k == "videoSecondaryInfoRenderer" {
                result.description = firstText(n.str("attributedDescription"), n.str("description"))
                let owner = n.field("owner").field("videoOwnerRenderer")
                result.video.author = firstText(owner.str("title"), fallback.author)
                result.video.avatar = owner.art("thumbnail") ?? fallback.avatar
                result.video.channel = firstText(
                    owner.field("navigationEndpoint").field("browseEndpoint").str("browseId"), fallback.channel)
            }
            return false
        }
        return result
    }
}

struct HTTPFailure: LocalizedError {
    let code: Int
    var errorDescription: String? { "Request failed (HTTP \(code)). Try again or change the video source." }
}
struct Catalog {
    let server: String
    var session: URLSession = .shared
    private func send(_ request: URLRequest, timeout: TimeInterval = 15) async throws -> Data {
        var req = request
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: req)
        try Task.checkCancellation()
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw HTTPFailure(code: code) }
        guard data.count <= 12_000_000 else { throw Problem.format }
        return data
    }
    private func api(_ endpoint: String, _ args: [String: String] = [:], timeout: TimeInterval = 15) async throws -> Any
    {
        let url = try Server.url(server).appendingPathComponent("api/v1/" + endpoint)
        let data = try await send(
            URLRequest(url: url.appending(queryItems: args.map { URLQueryItem(name: $0.key, value: $0.value) })),
            timeout: timeout)
        return try JSONSerialization.jsonObject(with: data)
    }
    private func web(_ endpoint: String, _ params: JSON) async throws -> JSON {
        var body = params
        let version = "2.20260612.01.00"
        body["context"] = [
            "client": [
                "clientName": "WEB", "clientVersion": version, "hl": "en",
                "gl": Locale.current.region?.identifier ?? "US",
            ]
        ]
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        guard let raw = try await JSONSerialization.jsonObject(with: send(request)) as? JSON else {
            throw Problem.format
        }
        return raw
    }
    func search(
        _ query: String, kind: Kind? = nil, sort: String = "relevance", next: String? = nil, liveOnly: Bool = false
    ) async throws -> Page {
        if server.isEmpty {
            var body: JSON = ["query": query]
            var bytes: [UInt8] = sort == "date" ? [8, 2] : (sort == "views" ? [8, 3] : [])
            if liveOnly {
                bytes += [18, 4, 16, 1, 64, 1]
            } else if let kind {
                bytes += [18, 2, 16, kind == .video ? 1 : (kind == .channel ? 2 : 3)]
            }
            if !bytes.isEmpty { body["params"] = Data(bytes).base64EncodedString() }
            if let next { body = ["continuation": next] }
            return try await PublicFeed.parse(web("search", body))
        }
        var args = ["q": query, "sort": sort, "type": kind?.rawValue ?? "all", "page": next ?? "1"]
        if liveOnly { args["features"] = "live" }
        var result = try await Decode.page(api("search", args))
        if !result.items.isEmpty { result.next = String((Int(next ?? "1") ?? 1) + 1) }
        return result
    }
    func liveVideos(_ query: String) async throws -> [Entry] {
        try await search(query, kind: .video, liveOnly: true).items.filter { $0.kind == .video && $0.live }
    }
    func shelf(_ shelf: Shelf) async throws -> Page {
        if shelf == .discover {
            if server.isEmpty {
                if let feed = try? await PublicFeed.parse(web("browse", ["browseId": "FEwhat_to_watch"])),
                    !feed.items.isEmpty
                {
                    var page = feed
                    page.next = feed.next.map { "browse:" + $0 }
                    return page
                }
            } else if let feed = try? await Decode.page(api("popular")), !feed.items.isEmpty {
                return feed
            }
        }
        try Task.checkCancellation()
        return try await search(shelf.query, kind: .video)
    }
    func refreshedDiscover(after recent: [String], preferences: Preferences = Preferences()) async throws -> Page {
        var page = try await shelf(.discover)
        let seen = Set(recent)
        var requested: Set<String> = []
        // Ask for at most two extra pages when the first page mostly repeats.
        while requested.count < 2, let token = page.next, !token.isEmpty,
            page.items.filter({ $0.kind == .video && preferences.allowsHome($0) && !seen.contains($0.id) }).count < 8,
            requested.insert(token).inserted
        {
            do {
                let next = try await more(.discover, token: token)
                page.items += next.items.unique(excluding: page.items)
                page.next = next.next.flatMap { requested.contains($0) || $0.isEmpty ? nil : $0 }
            } catch {
                try Task.checkCancellation()
                break
            }
        }
        if page.next == nil && requested.isEmpty,
            page.items.filter({ $0.kind == .video && preferences.allowsHome($0) && !seen.contains($0.id) }).count < 8
        {
            // Some providers supply a fixed popular list without a continuation.
            if let newer = try? await search(Shelf.discover.query, kind: .video, sort: "date") {
                page.items += newer.items.unique(excluding: page.items)
                page.next = newer.next
            }
            try Task.checkCancellation()
        }
        return page
    }
    func more(_ shelf: Shelf, token: String) async throws -> Page {
        if token.hasPrefix("browse:") {
            var page = try await PublicFeed.parse(web("browse", ["continuation": String(token.dropFirst(7))]))
            page.next = page.next.map { "browse:" + $0 }
            return page
        }
        return try await search(shelf.query, kind: .video, next: token)
    }
    func listing(_ item: Entry, popular: Bool = false, next: String? = nil, includeBanner: Bool = false) async throws
        -> Page
    {
        guard Entry.valid(item.key) else { throw Problem.format }
        let channel = item.kind == .channel
        var page: Page
        if server.isEmpty {
            var body: JSON =
                channel ? ["browseId": item.key, "params": "EgZ2aWRlb3PyBgQKAjoA"] : ["browseId": "VL" + item.key]
            if let next { body = ["continuation": next] }
            let raw = try await web("browse", body)
            page = try PublicFeed.parse(raw)
            if channel && includeBanner && next == nil {
                page.banner = PublicFeed.channelBanner(raw)
                page.summary = raw.field("metadata").field("channelMetadataRenderer").str("description")
            }
        } else {
            var args = channel ? ["sort_by": popular ? "popular" : "newest"] : [:]
            args["continuation"] = next
            async let info = channel && includeBanner && next == nil ? channelInfo(item.key) : nil
            page = try await Decode.page(api(channel ? "channels/\(item.key)/videos" : "playlists/\(item.key)", args))
            if let details = await info {
                page.banner = details.banner
                page.summary = firstText(details.summary, page.summary)
            }
        }
        if channel {
            for index in page.items.indices where page.items[index].kind == .video {
                page.items[index].channel = item.key
                page.items[index].author = item.title
                page.items[index].avatar = item.artwork ?? page.items[index].avatar
            }
        }
        return page
    }
    private func channelInfo(_ key: String) async -> (banner: URL?, summary: String)? {
        guard let channel = try? await api("channels/" + key, timeout: 5) as? JSON else { return nil }
        return (channel.art("authorBanners"), channel.str("description"))
    }
    func details(_ item: Entry, proxyMedia: Bool = true) async throws -> Details {
        guard Entry.valid(item.key) else { throw Problem.format }
        if server.isEmpty { return try await PublicFeed.details(web("next", ["videoId": item.key]), item) }
        guard
            let raw = try await api(
                "videos/" + item.key, ["local": proxyMedia ? "true" : "false"], timeout: proxyMedia ? 15 : 8
            ) as? JSON, raw.str("videoId") == item.key
        else { throw Problem.format }
        return try Decode.details(
            raw, base: Server.url(server), fallback: item,
            source: proxyMedia ? .invidiousProxy : .invidiousDirect)
    }
    func invidiousEmbedURL(for item: Entry, start: Double) -> URL? {
        guard item.kind == .video, item.key.count == 11, Entry.valid(item.key), let base = try? Server.url(server)
        else { return nil }
        let seconds = start.isFinite && start >= 0 && start < 1_000_000_000 ? Int(start) : 0
        return base.appendingPathComponent("embed").appendingPathComponent(item.key).appending(queryItems: [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "start", value: String(seconds)),
        ])
    }
    func invidiousWatchURL(for item: Entry) -> URL? {
        guard item.kind == .video, Entry.valid(item.key), let base = try? Server.url(server) else { return nil }
        return base.appendingPathComponent("watch").appending(queryItems: [URLQueryItem(name: "v", value: item.key)])
    }
    func rokuStreams(for item: Entry, address: String) async throws -> [Stream] {
        guard Entry.valid(item.key) else { throw Problem.format }
        let base = try Server.local(address)
        let url = base.appendingPathComponent("playlet-invidious-backend/api/v1/videos/" + item.key)
        let data = try await send(URLRequest(url: url))
        guard let json = try JSONSerialization.jsonObject(with: data) as? JSON, json.str("videoId") == item.key else {
            throw Problem.format
        }
        return Decode.details(json, base: base, fallback: item, source: .roku).streams.filter { stream in
            guard let host = stream.url.host?.lowercased() else { return false }
            return host == "googlevideo.com" || host.hasSuffix(".googlevideo.com")
        }
    }
    func cast(_ item: Entry, to address: String, time: Double, queue: Bool) async throws {
        guard time.isFinite, time >= 0, time < 1_000_000_000, Entry.valid(item.key) else { throw Problem.format }
        var req = URLRequest(
            url: try Server.local(address).appendingPathComponent(queue ? "api/queue" : "api/queue/play"))
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Playlet")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "video", "videoId": item.key, "title": item.title, "author": item.author, "timestamp": Int(time),
        ])
        _ = try await send(req)
    }
    func sponsorRanges(_ key: String) async throws -> [ClosedRange<Double>] {
        let url = URL(string: "https://sponsor.ajay.app/api/skipSegments")!.appending(queryItems: [
            URLQueryItem(name: "videoID", value: key)
        ])
        let rows = try await JSONSerialization.jsonObject(with: send(URLRequest(url: url))) as? [JSON] ?? []
        return rows.compactMap { row in
            guard row.str("category") == "sponsor", let pair = row["segment"] as? [Double], pair.count == 2,
                pair[0] >= 0, pair[1] > pair[0]
            else { return nil }
            return pair[0]...pair[1]
        }
    }
}

struct YouTubeFailure: LocalizedError {
    let status: Int
    let reason: String
    init(_ status: Int, _ body: Data) {
        self.status = status
        let root = (try? JSONSerialization.jsonObject(with: body)) as? JSON ?? [:]
        let error = root.field("error")
        let reasons = (error.rows("details") + error.rows("errors")).map { $0.str("reason") }
        reason = reasons.first { !$0.isEmpty } ?? error.str("status")
    }
    var errorDescription: String? {
        let help: String
        switch reason {
        case "accessNotConfigured", "SERVICE_DISABLED":
            help =
                "The app owner needs to enable YouTube Data API v3 in HomePlay’s Google Cloud project. Wait a few minutes and retry."
        case "quotaExceeded", "dailyLimitExceeded", "rateLimitExceeded", "RATE_LIMIT_EXCEEDED":
            help = "YouTube’s request limit has been reached. Try again later."
        case "insufficientPermissions", "ACCESS_TOKEN_SCOPE_INSUFFICIENT", "authError":
            help = "Reconnect YouTube in Settings and allow read access to your subscriptions."
        case "youtubeSignupRequired", "channelNotFound":
            help = "Choose a Google account with a YouTube channel."
        case "API_KEY_IOS_APP_BLOCKED":
            help = "Check that the signed app’s bundle ID matches its Google Cloud registration."
        default:
            help =
                status == 401
                ? "Reconnect YouTube in Settings."
                : "YouTube declined the request. Check API access and account permissions."
        }
        let safe = reason.range(of: "^[A-Za-z0-9_]{1,64}$", options: .regularExpression) != nil ? " · " + reason : ""
        return "\(help) (HTTP \(status)\(safe))"
    }
}
enum YouTubeData {
    static func channel(_ item: JSON, mine: Bool) -> Entry? {
        let s = item.field("snippet")
        let key = mine ? item.str("id") : s.field("resourceId").str("channelId")
        guard Entry.valid(key), !s.str("title").isEmpty else { return nil }
        let images = s.field("thumbnails")
        let photo = secureURL(firstText(images.field("medium").str("url"), images.field("default").str("url")))
        return Entry(
            kind: .channel, key: key, title: s.str("title"), author: s.str("customUrl"), image: photo, avatar: photo)
    }
    static func videoMetadata(_ response: JSON, for videos: [Entry]) -> [Entry] {
        let metadata = response.rows("items").reduce(into: [String: JSON]()) { result, item in
            result[item.str("id")] = item
        }
        return videos.map { entry in
            guard let item = metadata[entry.key] else { return entry }
            let snippet = item.field("snippet")
            var video = entry
            video.live = snippet.str("liveBroadcastContent") == "live"
            video.upcomingLive = snippet.str("liveBroadcastContent") == "upcoming"
            if hasShortsTag(String(snippet.str("description").prefix(500))) { video.shortForm = true }
            if let length = duration(item.field("contentDetails").str("duration")), length > 0 {
                video.duration = clock(length)
            }
            video.views = firstText(viewCount(item.field("statistics").str("viewCount")), entry.views)
            video.age = firstText(uploadAge(snippet.str("publishedAt")), entry.age)
            return video
        }
    }
    static func duration(_ iso: String) -> Double? {
        guard iso.hasPrefix("PT"), iso.count > 2 else { return nil }
        var amount = ""
        var total = 0.0
        for character in iso.dropFirst(2) {
            if character.isASCII && character.isNumber {
                amount.append(character)
                continue
            }
            guard let number = Double(amount), number.isFinite else { return nil }
            switch character {
            case "H": total += number * 3600
            case "M": total += number * 60
            case "S": total += number
            default: return nil
            }
            amount = ""
        }
        return amount.isEmpty && total < 1_000_000_000 ? total : nil
    }
    static func uploads(_ response: JSON, channel: Entry) -> [(String, Entry)] {
        response.rows("items").compactMap { item in
            let s = item.field("snippet")
            let key = s.field("resourceId").str("videoId")
            guard Entry.valid(key), !s.str("title").isEmpty, !s.field("thumbnails").isEmpty else { return nil }
            return (
                s.str("publishedAt"),
                Entry(
                    key: key, title: s.str("title"), author: channel.title, channel: channel.key,
                    image: secureURL(s.field("thumbnails").field("high").str("url")), avatar: channel.artwork,
                    age: uploadAge(
                        firstText(item.field("contentDetails").str("videoPublishedAt"), s.str("publishedAt"))),
                    shortForm: hasShortsTag(s.str("title")) ? true : nil)
            )
        }
    }
}
