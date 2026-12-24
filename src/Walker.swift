import Foundation

// Compatibility helpers for the app's JSON dictionary dialect.
extension Array where Element == JSON {
    func rows(_ index: Int) -> JSON { indices.contains(index) ? self[index] : [:] }
}
extension Dictionary where Key == String, Value == Any {
    func str(_ key1: String, _ key2: String) -> String { field(key1).str(key2) }
}

/// Response walker, the port of Playlet's NodesParser (via the proven
/// Android port). Walks raw Innertube JSON; when a key matching a known
/// renderer is found, its handler runs. Items are collected as rows in the
/// app's Decode.entry shape, with continuation tokens and channel headers.
final class Walker {
    let disableShorts: Bool

    init(disableShorts: Bool = false) {
        self.disableShorts = disableShorts
    }

    struct Feed {
        var title: String?
        var items: [JSON]
        var continuation: String?
        var chips: [(title: String, token: String, params: String?, selected: Bool)]
        var channelRow: JSON?
        var commentToken: String?
    }

    final class Ctx {
        var feeds: [Feed] = []
        private var currentTitle: String?
        private var currentItems: [JSON]?
        var continuation: String?
        var commentToken: String?
        var chips: [(title: String, token: String, params: String?, selected: Bool)] = []
        var channelRow: JSON?

        func startFeed(_ title: String?) {
            flush()
            currentTitle = title
            currentItems = []
        }
        func push(_ row: JSON) {
            if currentItems == nil { startFeed(nil) }
            currentItems?.append(row)
        }
        func flush() {
            if let items = currentItems {
                feeds.append(
                    Feed(
                        title: currentTitle, items: items, continuation: continuation,
                        chips: chips, channelRow: channelRow, commentToken: commentToken))
            }
            currentItems = nil
            currentTitle = nil
        }
        func result() -> [Feed] {
            flush()
            return feeds
        }
    }

    func feeds(from node: Any?) -> [Feed] {
        let ctx = Ctx()
        ctx.startFeed(nil)
        walk(node, ctx)
        return ctx.result()
    }

    /// Flat entry rows from a response (feeds joined, deduped by key).
    func entries(from node: Any?) -> [JSON] {
        let feeds = feeds(from: node)
        var seen = Set<String>()
        var out: [JSON] = []
        for row in feeds.flatMap(\.items) {
            let kind = row.str("type")
            let key = firstText(row.str("videoId"), row.str("playlistId"), row.str("authorId"))
            if key.isEmpty || !seen.insert(kind + ":" + key).inserted { continue }
            out.append(row)
        }
        return out
    }

    // MARK: - Walker

    private func walk(_ node: Any?, _ ctx: Ctx) {
        switch node {
        case let array as [Any]:
            for item in array { walk(item, ctx) }
        case let object as JSON:
            for (key, value) in object {
                if let handler = directives[key] {
                    handler(value, ctx)
                } else {
                    walk(value, ctx)
                }
            }
        default:
            break
        }
    }

    private lazy var directives: [String: (Any, Ctx) -> Void] = {
        var map: [String: (Any, Ctx) -> Void] = [:]
        func add(_ name: String, _ handler: @escaping (Any, Ctx) -> Void) { map[name] = handler }

        // Containers
        add("twoColumnSearchResultsRenderer") { walk($0, $1) }
        add("singleColumnBrowseResultsRenderer") { walk($0, $1) }
        add("twoColumnBrowseResultsRenderer") { walk($0, $1) }
        add("twoColumnWatchNextResults") { walk($0, $1) }
        add("watchNextEndScreenRenderer") { walk($0, $1) }
        add("sectionListRenderer") { walk($0, $1) }
        add("sectionListContinuation") { walk($0, $1) }
        add("richSectionRenderer") { walk($0, $1) }
        add("itemSectionRenderer") { itemSection($0, $1) }
        add("richItemRenderer") { walk($0, $1) }
        add("richGridRenderer") { walk($0, $1) }
        add("gridRenderer") { gridRenderer($0, $1) }
        add("verticalListRenderer") { walk($0, $1) }
        add("horizontalListRenderer") { walk($0, $1) }
        add("horizontalListContinuation") { walk($0, $1) }
        add("expandedShelfContentsRenderer") { walk($0, $1) }
        add("channelFeaturedContentRenderer") { walk($0, $1) }
        add("playlistVideoListRenderer") { walk($0, $1) }
        add("playlistVideoListContinuation") { walk($0, $1) }
        add("appendContinuationItemsAction") { walk($0, $1) }
        add("reloadContinuationItemsCommand") { walk($0, $1) }
        add("gridContinuation") { walk($0, $1) }
        add("horizontalMovieListRenderer") { walk($0, $1) }
        add("tvBrowseRenderer") { walk($0, $1) }
        add("tvSurfaceContentRenderer") { walk($0, $1) }
        add("twoColumnRenderer") { twoColumn($0, $1) }
        add("shelfRenderer") { shelf($0, $1) }
        add("richShelfRenderer") { shelf($0, $1) }
        add("reelShelfRenderer") { shelf($0, $1) }
        add("continuationItemRenderer") { continuation($0, $1) }
        add("feedFilterChipBarRenderer") { chipBar($0, $1) }
        add("chipBarViewModel") { chipBarViewModel($0, $1) }
        add("tabRenderer") { tab($0, $1) }

        // Catch-all continuation shapes
        add("nextContinuationData") { node, ctx in
            if let token = (node as? JSON)?.str("continuation"), !token.isEmpty {
                ctx.continuation = token
            }
        }
        add("continuationCommand") { node, ctx in
            if let token = (node as? JSON)?.str("token"), !token.isEmpty {
                ctx.continuation = token
            }
        }

        // Items
        add("videoRenderer") { video($0, $1) }
        add("gridVideoRenderer") { video($0, $1) }
        add("compactVideoRenderer") { video($0, $1) }
        add("endScreenVideoRenderer") { video($0, $1) }
        add("playlistVideoRenderer") { playlistVideo($0, $1) }
        add("playlistPanelVideoRenderer") { playlistVideo($0, $1) }
        add("channelRenderer") { channel($0, $1) }
        add("gridChannelRenderer") { channel($0, $1) }
        add("playlistRenderer") { playlist($0, $1) }
        add("gridPlaylistRenderer") { playlist($0, $1) }
        add("radioRenderer") { playlist($0, $1) }
        add("compactRadioRenderer") { playlist($0, $1) }
        add("movieRenderer") { video($0, $1) }
        add("gridMovieRenderer") { video($0, $1) }
        add("compactMovieRenderer") { video($0, $1) }
        add("shortsLockupViewModel") { shorts($0, $1) }
        add("lockupViewModel") { lockup($0, $1) }
        add("tileRenderer") { tile($0, $1) }

        // Watch-page + channel headers
        add("videoOwnerRenderer") { videoOwner($0, $1) }
        add("videoSecondaryInfoRenderer") { _ in }
        add("commentsEntryPointHeaderRenderer") { _ in }
        add("c4TabbedHeaderRenderer") { c4Header($0, $1) }
        add("pageHeaderRenderer") { pageHeader($0, $1) }
        add("aboutChannelViewModel") { about($0, $1) }
        add("didYouMeanRenderer") { _ in }
        add("showingResultsForRenderer") { _ in }
        add("includingResultsForRenderer") { _ in }
        add("messageRenderer") { _ in }
        add("adSlotRenderer") { _ in }
        add("merchandiseShelfRenderer") { _ in }
        add("horizontalCardListRenderer") { _ in }
        add("alertRenderer") { _ in }
        add("alertWithButtonRenderer") { _ in }
        add("backgroundPromoRenderer") { _ in }
        add("feedNudgeRenderer") { _ in }
        add("recognitionShelfRenderer") { _ in }
        add("searchFrictionViewModel") { _ in }
        add("clickTrackingParams") { _ in }
        add("postRenderer") { _ in }
        add("hashtagTileRenderer") { _ in }
        add("expandableTabRenderer") { _ in }
        return map
    }()

    // MARK: - Containers

    private func shelf(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let title = o.str("title")
        ctx.startFeed(title.isEmpty ? nil : title)
        walk(node, ctx)
        ctx.startFeed(nil)
    }

    private func continuation(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        if let token = o.field("continuationEndpoint").field("continuationCommand").str("token"),
            !token.isEmpty
        {
            ctx.continuation = token
        }
        if let token = o.field("button").field("buttonRenderer").field("command")
            .field("continuationCommand").str("token"), !token.isEmpty
        {
            ctx.continuation = token
        }
        walk(node, ctx)
    }

    /// TV grids carry their token in continuations[0].nextContinuationData.
    private func gridRenderer(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        if let token = o.rows("continuations").first?.field("nextContinuationData")
            .str("continuation"), !token.isEmpty
        {
            ctx.continuation = token
        }
        walk(node, ctx)
    }

    private func twoColumn(_ node: Any, _ ctx: Ctx) {
        // TV playlists: videos live in the right column
        if let o = node as? JSON, let right = o["rightColumn"] {
            walk(right, ctx)
        }
    }

    private func tab(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let selected = o["selected"] as? Bool ?? false
        let title = o.str("title")
        let params = o.field("endpoint").field("browseEndpoint").str("params")
        if !title.isEmpty, !params.isEmpty {
            ctx.chips.append((title, "", params, selected))
        }
        if selected, let content = o["content"] { walk(content, ctx) }
    }

    private func itemSection(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        if o.str("sectionIdentifier") == "comment-item-section" {
            for item in o.rows("contents") {
                if let token = item.field("continuationItemRenderer")
                    .field("continuationEndpoint").field("continuationCommand").str("token"),
                    !token.isEmpty
                {
                    ctx.commentToken = token
                }
            }
        }
        walk(node, ctx)
    }

    private func chipBar(_ node: Any, _ ctx: Ctx) {
        for chip in (node as? JSON ?? [:]).rows("contents") {
            let o = chip.field("chipCloudChipRenderer")
            let title = o.str("text")
            let token = o.field("navigationEndpoint").field("continuationCommand").str("token")
            if !title.isEmpty, !token.isEmpty {
                ctx.chips.append((title, token, nil, o["isSelected"] as? Bool ?? false))
            }
        }
    }

    private func chipBarViewModel(_ node: Any, _ ctx: Ctx) {
        for chip in (node as? JSON ?? [:]).rows("chips") {
            let o = chip.field("chipViewModel")
            let title = o.str("text")
            let token = o.field("commandContext").field("onTap").field("innertubeCommand")
                .field("continuationCommand").str("token")
            if let title, let token, !title.isEmpty, !token.isEmpty {
                ctx.chips.append((title, token, nil, false))
            }
        }
    }

    // MARK: - Item renderers

    private func timeStatus(_ o: JSON) -> (short: Bool, live: Bool, upcoming: Bool) {
        for overlay in o.rows("thumbnailOverlays") {
            let tsr = overlay.field("thumbnailOverlayTimeStatusRenderer")
            let style = tsr.str("style")
            if style == "SHORTS" { return (true, false, false) }
            if style == "LIVE" { return (false, true, false) }
            if style == "UPCOMING" { return (false, false, true) }
        }
        return (false, false, false)
    }

    private func authorFromByline(_ o: JSON) -> (String, String) {
        for key in ["ownerText", "shortBylineText", "longBylineText"] {
            let node = o[key]
            if node is JSON {
                let name = (node as? JSON)?.str("simpleText")
                    ?? ((node as? JSON)?["runs"] as? [JSON])?.first?.str("text") ?? ""
                let id = ((node as? JSON)?["runs"] as? [JSON])?.first?
                    .field("navigationEndpoint").field("browseEndpoint").str("browseId") ?? ""
                if !name.isEmpty, !id.isEmpty { return (name, id) }
            }
        }
        return ("", "")
    }

    private func video(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let videoId = o.str("videoId")
        guard !videoId.isEmpty else { return }
        let (author, authorId) = authorFromByline(o)
        let status = timeStatus(o)
        if status.short, disableShorts { return }
        var row: JSON = [
            "type": "video", "videoId": videoId, "title": o.str("title"),
            "author": author, "authorId": authorId,
            "lengthText": o.str("lengthText"),
        ]
        if status.short { row["shortForm"] = true }
        if !author.isEmpty { row["author"] = author }
        if !authorId.isEmpty { row["authorId"] = authorId }
        let views = firstText(o.str("shortViewCountText"), o.str("viewCountText"))
        if !views.isEmpty { row["viewCountText"] = views }
        let published = o.str("publishedTimeText")
        if !published.isEmpty { row["publishedText"] = published }
        if status.live || o.rows("badges").contains(where: { $0.field("metadataBadgeRenderer").str("icon") == "LIVE" }) {
            row["liveNow"] = true
        }
        if status.upcoming {
            row["isUpcoming"] = true
            if let start = o.field("upcomingEventData").str("startTime"), let seconds = Double(start) {
                row["premiereTimestamp"] = seconds
            }
        }
        let thumbs = o.field("thumbnail").rows("thumbnails")
        if !thumbs.isEmpty { row["videoThumbnails"] = thumbs }
        let avatar = o.field("channelThumbnailSupportedRenderers")
            .field("channelThumbnailWithLinkRenderer").field("thumbnail").rows("thumbnails")
        if !avatar.isEmpty { row["authorThumbnails"] = avatar }
        ctx.push(row)
    }

    private func playlistVideo(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let videoId = o.str("videoId")
        guard !videoId.isEmpty else { return }
        let (author, authorId) = authorFromByline(o)
        var row: JSON = [
            "type": "video", "videoId": videoId, "title": o.str("title"),
            "author": author, "authorId": authorId, "lengthText": o.str("lengthText"),
        ]
        let views = o.str("videoInfo")
        if !views.isEmpty { row["viewCountText"] = views }
        if let author, !author.isEmpty { row["author"] = author }
        if let authorId, !authorId.isEmpty { row["authorId"] = authorId }
        let thumbs = o.field("thumbnail").rows("thumbnails")
        if !thumbs.isEmpty { row["videoThumbnails"] = thumbs }
        ctx.push(row)
    }

    private func channel(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let channelId = o.str("channelId")
        guard !channelId.isEmpty else { return }
        var subCount = o.str("subscriberCountText")
        var handle: String?
        let canonical = o.field("navigationEndpoint").field("browseEndpoint").str("canonicalBaseUrl")
        if canonical.hasPrefix("/@") {
            handle = String(canonical.dropFirst())
        } else if subCount.hasPrefix("@") {
            handle = subCount
            subCount = ""
        }
        var row: JSON = [
            "type": "channel", "authorId": channelId, "title": o.str("title"),
            "subCountText": subCount,
        ]
        if let handle { row["channelHandle"] = handle }
        let videos = o.str("videoCountText")
        if !videos.isEmpty { row["videoCountText"] = videos }
        let avatar = o.field("thumbnail").rows("thumbnails")
        if !avatar.isEmpty { row["authorThumbnails"] = avatar }
        ctx.push(row)
    }

    private func playlist(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let playlistId = o.str("playlistId")
        guard !playlistId.isEmpty else { return }
        let (author, authorId) = authorFromByline(o)
        var row: JSON = [
            "type": "playlist", "playlistId": playlistId, "title": o.str("title"),
            "author": author, "authorId": authorId,
        ]
        var countText = ""
        for overlay in o.rows("thumbnailOverlays") {
            let text = overlay.field("thumbnailOverlayBottomPanelRenderer").str("text")
            if !text.isEmpty { countText = text; break }
        }
        if countText.isEmpty { countText = o.str("videoCountText") }
        if !countText.isEmpty { row["videoCountText"] = countText }
        if let count = Int(o.str("videoCount")) { row["videoCount"] = count }
        if let thumb = o.rows("thumbnails").first?.rows("thumbnails").first?.str("url"),
            !thumb.isEmpty
        {
            row["playlistThumbnail"] = thumb
        }
        ctx.push(row)
    }

    private func shorts(_ node: Any, _ ctx: Ctx) {
        if disableShorts { return }
        let o = node as? JSON ?? [:]
        let videoId = o.str("entityId").replacingOccurrences(of: "shorts-shelf-item-", with: "")
        guard !videoId.isEmpty else { return }
        var row: JSON = [
            "type": "video", "videoId": videoId, "title": o.str("overlayMetadata"),
            "shortForm": true,
        ]
        let sources = o.field("thumbnail").rows("sources")
        if !sources.isEmpty { row["videoThumbnails"] = sources }
        ctx.push(row)
    }

    /// New-style lockupViewModel (modern TV and web responses).
    private func lockup(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let contentId = o.str("contentId")
        guard !contentId.isEmpty else { return }
        let contentType = o.str("contentType")
        switch contentType {
        case "TILE_CONTENT_TYPE_VIDEO", "VIDEO", "":
            let meta = o.field("metadata").field("lockupMetadataViewModel")
            let title = meta.str("title")
            let badge = o.field("contentImage").field("thumbnailViewModel").rows("overlays")
                .first?.field("thumbnailOverlayBadgeViewModel").rows("thumbnailBadges")
                .first?.field("thumbnailBadgeViewModel").str("badgeText")
            if badge?.contains("Shorts") == true, disableShorts { return }
            var row: JSON = ["type": "video", "videoId": contentId, "title": title]
            let sources = o.field("contentImage").field("thumbnailViewModel").rows("sources")
                + o.field("contentImage").field("thumbnailViewModel").field("image").rows("sources")
            if !sources.isEmpty { row["videoThumbnails"] = sources }
            ctx.push(row)
        case "PLAYLIST":
            let meta = o.field("metadata").field("lockupMetadataViewModel")
            var row: JSON = [
                "type": "playlist", "playlistId": contentId, "title": meta.str("title"),
            ]
            let sources = o.field("contentImage").field("thumbnailViewModel").field("image")
                .rows("sources")
            if let first = sources.first?.str("url") { row["playlistThumbnail"] = first }
            ctx.push(row)
        default:
            break
        }
    }

    // MARK: - TV tiles (the Roku's Discover layout)

    private func tileAuthorId(_ o: JSON) -> String? {
        for item in o.field("onLongPressCommand").field("showMenuCommand").field("menu")
            .field("menuRenderer").rows("items")
        {
            let id = item.field("menuNavigationItemRenderer")
                .field("navigationEndpoint").field("browseEndpoint").str("browseId")
            if id.hasPrefix("UC") { return id }
        }
        return nil
    }

    private func tileThumbnails(_ o: JSON, videoId: String) -> [JSON] {
        let thumbs = o.field("header").field("tileHeaderRenderer").field("thumbnail").rows("thumbnails")
        if !thumbs.isEmpty { return thumbs }
        return [[
            "url": "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg", "width": 480, "height": 360,
        ] as Any]
    }

    private func tile(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let contentType = o.str("contentType")
        if contentType.isEmpty {
            // Skip promo / kids / news tiles
            let browseId = o.field("onSelectCommand").field("browseEndpoint").str("browseId")
            if browseId == "FEtopics_news" || browseId == "FEtopics_music" { return }
            return
        }
        switch contentType {
        case "TILE_CONTENT_TYPE_VIDEO":
            let videoId = o.str("contentId")
            guard !videoId.isEmpty else { return }
            var lengthText = ""
            var live = false
            var upcoming = false
            for overlay in o.field("header").field("tileHeaderRenderer").rows("thumbnailOverlays") {
                let tsr = overlay.field("thumbnailOverlayTimeStatusRenderer")
                let style = tsr.str("style")
                if style == "SHORTS", disableShorts { return }
                if style == "LIVE" { live = true }
                if style == "UPCOMING" { upcoming = true }
                let text = tsr.str("text")
                if !text.isEmpty { lengthText = text }
            }
            if live || upcoming { lengthText = "" }
            if lengthText.isEmpty {
                lengthText = o.field("header").field("trackTileHeaderRenderer").str("duration")
            }
            var row: JSON = [
                "type": "video", "videoId": videoId,
                "title": o.field("metadata").field("tileMetadataRenderer").str("title"),
                "lengthText": lengthText,
            ]
            if live { row["liveNow"] = true }
            if upcoming { row["isUpcoming"] = true }
            if let authorId = tileAuthorId(o) { row["authorId"] = authorId }
            // Detail line: views + published (port of the lines[1] logic)
            if !live, !upcoming {
                let items = o.field("metadata").field("tileMetadataRenderer").rows("lines")
                    .rows(1).field("lineRenderer").rows("items")
                let texts = items.compactMap { $0.str("lineItemRenderer", "text") }
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0 != "•" && $0 != "·" }
                if texts.count == 2 {
                    row["viewCountText"] = texts[0]
                    row["publishedText"] = texts[1]
                }
            }
            row["videoThumbnails"] = tileThumbnails(o, videoId: videoId)
            ctx.push(row)
        case "TILE_CONTENT_TYPE_SHORTS":
            if disableShorts { return }
            let videoId = o.str("contentId")
            guard !videoId.isEmpty else { return }
            var title = o.field("metadata").field("tileMetadataRenderer").str("title")
            if title.isEmpty {
                for overlay in o.field("header").field("tileHeaderRenderer").rows("thumbnailOverlays") {
                    let text = overlay.field("tileMetadataRenderer").str("title")
                    if !text.isEmpty { title = text; break }
                }
            }
            var row: JSON = ["type": "video", "videoId": videoId, "title": title, "shortForm": true]
            if let authorId = tileAuthorId(o) { row["authorId"] = authorId }
            row["videoThumbnails"] = tileThumbnails(o, videoId: videoId)
            ctx.push(row)
        case "TILE_CONTENT_TYPE_PLAYLIST":
            let playlistId = o.str("contentId")
            guard !playlistId.isEmpty else { return }
            var row: JSON = [
                "type": "playlist", "playlistId": playlistId,
                "title": o.field("metadata").field("tileMetadataRenderer").str("title"),
            ]
            var countText = ""
            for overlay in o.field("header").field("tileHeaderRenderer").rows("thumbnailOverlays") {
                let text = overlay.field("thumbnailOverlayBottomPanelRenderer").str("text")
                if !text.isEmpty { countText = text; break }
            }
            if !countText.isEmpty { row["videoCountText"] = countText }
            if let thumb = o.field("header").field("tileHeaderRenderer").field("thumbnail")
                .rows("thumbnails").first?.str("url")
            {
                row["playlistThumbnail"] = thumb
            }
            ctx.push(row)
        case "TILE_CONTENT_TYPE_CHANNEL":
            let channelId = o.str("contentId")
            guard !channelId.isEmpty else { return }
            var row: JSON = [
                "type": "channel", "authorId": channelId,
                "title": o.field("metadata").field("tileMetadataRenderer").str("title"),
            ]
            let avatar = o.field("header").field("tileHeaderRenderer").field("avatar").rows("thumbnails")
            if !avatar.isEmpty {
                row["authorThumbnails"] = avatar
            } else if !o.field("header").field("tileHeaderRenderer").field("thumbnail")
                .rows("thumbnails").isEmpty
            {
                row["authorThumbnails"] = o.field("header").field("tileHeaderRenderer")
                    .field("thumbnail").rows("thumbnails")
            }
            ctx.push(row)
        default:
            break
        }
    }

    // MARK: - Headers

    private func videoOwner(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        var row: JSON = [
            "type": "channel", "authorId": o.field("navigationEndpoint").field("browseEndpoint")
                .str("browseId"),
            "title": o.str("title"),
        ]
        let subs = firstText(o.str("subscriptionCountText"), o.str("subscriberCountText"))
        if !subs.isEmpty { row["subCountText"] = subs }
        let avatar = o.field("thumbnail").rows("thumbnails")
        if !avatar.isEmpty { row["authorThumbnails"] = avatar }
        ctx.channelRow = row
    }

    private func c4Header(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        var row: JSON = ["type": "channel", "title": o.str("title")]
        let subs = o.str("subscriberCountText")
        if !subs.isEmpty { row["subCountText"] = subs }
        let avatar = o.field("avatar").rows("thumbnails")
        if !avatar.isEmpty { row["authorThumbnails"] = avatar }
        let banner = o.field("banner").rows("thumbnails").first?.str("url")
        if let banner { row["banner"] = banner }
        ctx.channelRow = row
    }

    private func pageHeader(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        let viewModel = o.field("content").field("pageHeaderViewModel")
        let title = firstText(o.field("pageTitle").str("content"), viewModel.str("title"))
        let avatar = viewModel.field("image").field("decoratedAvatarViewModel")
            .field("avatarViewModel").field("image").rows("sources")
            + viewModel.field("image").field("avatarViewModel").field("image").rows("sources")
        var meta: [String] = []
        for line in viewModel.field("metadata").field("contentMetadataViewModel").rows("metadataRows") {
            for part in line.rows("metadataParts") {
                let text = part.field("text").str("content")
                if !text.isEmpty { meta.append(text) }
            }
        }
        var row: JSON = ["type": "channel", "title": title]
        if let handle = meta.first(where: { $0.hasPrefix("@") }) { row["channelHandle"] = handle }
        if let subs = meta.first(where: { $0.lowercased().contains("subscriber") }) {
            row["subCountText"] = subs
        }
        if let videos = meta.first(where: { $0.lowercased().contains("video") && !$0.hasPrefix("@") }) {
            row["videoCountText"] = videos
        }
        if !avatar.isEmpty { row["authorThumbnails"] = avatar }
        let description = viewModel.field("description").field("descriptionPreviewViewModel")
            .field("description").str("content")
        if !description.isEmpty { row["description"] = description }
        let banner = viewModel.field("banner").field("imageBannerViewModel").field("image")
            .rows("sources").first?.str("url")
        if let banner { row["banner"] = banner }
        ctx.channelRow = row
    }

    private func about(_ node: Any, _ ctx: Ctx) {
        let o = node as? JSON ?? [:]
        var existing = ctx.channelRow ?? [:]
        if let description = o["description"] as? String, !description.isEmpty {
            existing["description"] = description
        }
        if let subs = o["subscriberCountText"] as? String, !subs.isEmpty {
            existing["subCountText"] = subs
        }
        if let videos = o["videoCountText"] as? String, !videos.isEmpty {
            existing["videoCountText"] = videos
        }
        ctx.channelRow = existing
    }
}

// MARK: - Innertube browse / search (feeds through the same backend)

extension Innertube {
    static func search(
        query: String, filters: [String: Any]? = nil, continuation: String? = nil
    ) async throws -> (items: [JSON], continuation: String?) {
        var body: JSON = [
            "context": context("WEB", session: .blank, visitor: false)
        ]
        if let continuation, !continuation.isEmpty {
            body["continuation"] = continuation
        } else {
            body["query"] = query
            if let filters, let params = SearchFilters.encode(filters) {
                body["params"] = params
            }
        }
        let response = try await Http.post(
            "https://www.youtube.com/youtubei/v1/search?prettyPrint=false&alt=json", body,
            headers: headers(client: "WEB"))
        let feeds = Walker(disableShorts: false).feeds(from: response)
        let items = feeds.flatMap { $0.items }
        return (items, feeds.last?.continuation)
    }

    static func suggestions(_ query: String) async throws -> [String] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let text = try await String(
            decoding: Http.get(
                "https://suggestqueries.google.com/complete/search?hl=en&gl=US&ds=yt&client=youtube&xssi=t&oe=UTF&q=\(encoded)",
                headers: ["User-Agent": webUA]), as: UTF8.self)
        let cleaned = text.replacingOccurrences(of: ")]}'", with: "")
        guard let data = cleaned.data(using: .utf8),
            let parsed = try JSONSerialization.jsonObject(with: data) as? [Any],
            parsed.count >= 2,
            let list = parsed[1] as? [[Any]]
        else { return [] }
        return list.compactMap { $0.first as? String }
    }

    /// Browse with continuation-only requests (never with browseId together).
    static func browse(
        id: String, params: String? = nil, continuation: String? = nil, client: String = "WEB",
        accessToken: String? = nil
    ) async throws -> [Walker.Feed] {
        var body: JSON = [
            "context": context(client, session: .blank, visitor: false, accessToken: accessToken)
        ]
        if let continuation, !continuation.isEmpty {
            body["continuation"] = continuation
        } else {
            body["browseId"] = id
            if let params, !params.isEmpty { body["params"] = params }
        }
        var requestHeaders = headers(client: client)
        if let accessToken, !accessToken.isEmpty {
            requestHeaders["Authorization"] = "Bearer \(accessToken)"
        }
        let response = try await Http.post(
            "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false&alt=json", body,
            headers: requestHeaders)
        return Walker(disableShorts: false).feeds(from: response)
    }
}

/// Search filter protobuf encoding, port of the Android ProtoEncoder.
/// SearchFilter message: sort_by = field 1, filters = field 2 (message).
enum SearchFilters {
    static func encode(_ filters: [String: Any]) -> String? {
        func varint(_ value: Int) -> [UInt8] {
            var v = UInt32(bitPattern: Int32(value))
            var out: [UInt8] = []
            while true {
                if v & 0x7F == 0 {
                    out.append(UInt8(v))
                    return out
                }
                out.append(UInt8(v & 0x7F) | 0x80)
                v >>= 7
            }
        }
        var message: [UInt8] = []
        var filterMessage: [UInt8] = []
        // Filters submessage: upload_date=1, type=2, duration=3, bools 4...26
        if let date = filters["date"] as? String,
            let value = ["hour": 1, "today": 2, "week": 3, "month": 4, "year": 5][date]
        {
            filterMessage += varint((1 << 3) | 0) + varint(value)
        }
        if let type = filters["type"] as? String,
            let value = ["video": 1, "channel": 2, "playlist": 3, "movie": 4][type]
        {
            filterMessage += varint((2 << 3) | 0) + varint(value)
        }
        if let duration = filters["duration"] as? String,
            let value = ["short": 1, "long": 2, "medium": 3][duration]
        {
            filterMessage += varint((3 << 3) | 0) + varint(value)
        }
        let featureFields = [
            "hd": 4, "subtitles": 5, "creative_commons": 6, "3d": 7, "live": 8,
            "purchased": 9, "4k": 14, "360": 15, "location": 23, "hdr": 25, "vr180": 26,
        ]
        if let features = filters["features"] as? [String] {
            for feature in features {
                if let fieldNumber = featureFields[feature] {
                    filterMessage += varint((fieldNumber << 3) | 0) + varint(1)
                }
            }
        }
        if !filterMessage.isEmpty {
            message += varint((2 << 3) | 2) + varint(filterMessage.count) + filterMessage
        }
        // sort_by lives on the outer SearchFilter message (field 1)
        if let sort = filters["sort"] as? String,
            let value = ["relevance": 0, "rating": 1, "date": 2, "views": 3][sort]
        {
            message += varint((1 << 3) | 0) + varint(value)
        }
        guard !message.isEmpty else { return nil }
        let base64 = Data(message).base64EncodedString()
        return base64.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    }
}
