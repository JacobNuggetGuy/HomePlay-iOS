import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private final class MediaFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let client,
            let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let mode = parameters.first(where: { $0.name == "local" })?.value
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        precondition(url.host == "invidious.example.test" && url.path == "/api/v1/videos/a1234567890")
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        precondition(mode == "true" || mode == "false")
        let video: JSON = [
            "videoId": "a1234567890", "title": "Fixture",
            "hlsUrl": "/api/manifest/hls_playlist/sample",
            "formatStreams": [
                [
                    "type": "video/mp4",
                    "url": mode == "true" ? "/videoplayback" : "https://media.example.test/video.mp4",
                ]
            ],
        ]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: video))
        client.urlProtocolDidFinishLoading(self)
    }
}

@main struct Checks {
    static func main() async throws {
        let a = Entry(key: "a1234567890", title: "Aurora")
        let b = Entry(key: "b1234567890", title: "Tides")
        var profile = Profile(name: "Test")
        profile.library.record(a, time: 20, length: 200, remember: true)
        precondition(profile.library.continuing == [a])
        profile.library.record(b, time: 2, length: 200, remember: true)
        precondition(profile.library.continuing == [a])
        precondition(profile.library.history == [b, a])
        profile.library.bookmarks.toggle(b)
        profile.library.react(a, like: true)
        profile.library.react(a, like: false)
        precondition(profile.library.likes.isEmpty && profile.library.dislikes == [a])
        profile.library.search("Bunny")
        profile.library.search("bunny")
        precondition(profile.library.searches == ["bunny"])
        let data = try JSONEncoder().encode(profile)
        let saved = try JSONDecoder().decode(Profile.self, from: data)
        precondition(saved.library.resume[a.id]?.time == 20 && saved.library.bookmarks == [b])
        profile.library.record(a, time: 200, length: 200, remember: true, finished: true)
        precondition(profile.library.continuing.isEmpty)
        precondition([a, b, a].unique().freshFirst([a.id]) == [b, a])
        precondition(Entry.pasted("https://youtu.be/a1234567890?t=11")?.id == a.id)
        precondition(Entry.pasted("https://youtube.com.attacker.com/watch?v=a1234567890") == nil)
        precondition(!Entry.valid("../abc"))
        precondition(clock(3721) == "1:02:01")
        precondition(Chapter.parse("0:00 One\n1:90 Wrong\n0:50 New\n00:03 Old").map(\.time) == [0, 50])
        precondition((try? Server.local("192.168.0.1:8888"))?.port == 8888)
        precondition((try? Server.local("192.168.0.1@host")) == nil)
        precondition((try? Server.local(" http://192.168.1.25:8888/ "))?.host == "192.168.1.25")
        precondition((try? Server.local("http://192.168.1.25:8888/other")) == nil)
        precondition((try? Server.local("8.8.8.8")) == nil)
        precondition((try? Server.url("https://user:pass@host")) == nil)
        let row: JSON = [
            "videoId": a.key, "title": a.title, "lengthSeconds": 90, "author": "Creator", "viewCount": 312,
        ]
        let page = try Decode.page(["videos": [row, row], "continuation": "next"])
        precondition(page.items.first?.duration == "1:30" && page.items.count == 1 && page.next == "next")
        let details = Decode.details(
            [
                "formatStreams": [["type": "video/mp4", "url": "/file"], ["type": "video/webm", "url": "/no"]],
                "recommendedVideos": [row],
            ], base: try Server.url("https://example.com"), fallback: a)
        precondition(
            details.streams.map(\.url.absoluteString) == ["https://example.com/file"] && details.related.isEmpty)
        let media: JSON = [
            "videoId": a.key, "title": a.title, "hlsUrl": "/manifest.m3u8",
            "formatStreams": [
                ["type": "video/mp4", "url": "/combined.mp4", "qualityLabel": "360p"],
                ["type": "video/mp4", "url": "/alternative.mp4", "qualityLabel": "360p"],
                ["type": "video/mp4", "url": "/combined.mp4", "qualityLabel": "360p"],
            ],
            "adaptiveFormats": [["type": "video/mp4", "url": "/silent.mp4"]],
        ]
        let base = try Server.url("https://example.com")
        let vod = Decode.details(media, base: base, fallback: a)
        precondition(vod.streams.map(\.url.lastPathComponent) == ["combined.mp4", "alternative.mp4", "manifest.m3u8"])
        var broadcast = media
        broadcast["liveNow"] = true
        precondition(
            Decode.details(broadcast, base: base, fallback: a).streams.first?.url.lastPathComponent == "manifest.m3u8")
        let reported = NSError(
            domain: "AVFoundationErrorDomain", code: -11800,
            userInfo: [
                NSLocalizedDescriptionKey: "Failed at https://media.example.test/file?token=secret",
                NSUnderlyingErrorKey: NSError(domain: "https://example.test/private", code: -1),
            ])
        precondition(PlaybackReport.codes(from: reported) == ["AVFoundationErrorDomain code -11800", "Error code -1"])
        precondition(PlaybackReport.codes(from: nil).isEmpty)
        let proxyMedia = Decode.details(media, base: base, fallback: a, source: .invidiousProxy)
        precondition(proxyMedia.streams.first?.format == "MP4" && proxyMedia.streams.first?.source == .invidiousProxy)
        let modern: JSON = [
            "contentId": b.key, "metadata": ["lockupMetadataViewModel": ["title": ["content": b.title]]],
        ]
        let classic: JSON = ["videoId": a.key, "title": ["runs": [["text": a.title]]]]
        let web = try PublicFeed.parse([
            "contents": [["videoRenderer": classic], ["lockupViewModel": modern], ["videoRenderer": classic]]
        ])
        precondition(web.items.map(\.key) == [a.key, b.key])
        let short = PublicFeed.renderer([
            "videoId": "short123", "title": "A clip",
            "thumbnailOverlays": [["thumbnailOverlayTimeStatusRenderer": ["style": "SHORTS"]]],
        ])!
        let live = PublicFeed.lockup([
            "contentId": "live123", "metadata": ["lockupMetadataViewModel": ["title": "Live topic"]],
            "contentImage": [
                "thumbnailViewModel": [
                    "overlays": [
                        [
                            "thumbnailBadgeViewModel": [
                                "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE", "text": "LIVE",
                            ]
                        ]
                    ]
                ]
            ],
        ])!
        let upcoming = Decode.entry(["videoId": "upcoming1", "title": "Next week", "isUpcoming": true])!
        let shortDuration = Decode.entry(["videoId": "ordinary1", "title": "Trailer", "lengthSeconds": 30])!
        precondition(short.shortForm == true && live.live && upcoming.upcomingLive == true)
        var filters = saved.preferences
        filters.hideHomeLive = true
        precondition(!filters.allowsHome(short) && !filters.allowsHome(live) && !filters.allowsHome(upcoming))
        precondition(!filters.allowsHome(shortDuration))
        var verifiedTrailer = shortDuration
        verifiedTrailer.shortForm = false
        precondition(filters.allowsHome(verifiedTrailer))
        precondition(!filters.allowsHome(a))
        precondition(YouTubeData.duration("PT1H42M3S") == 6123)
        filters.hideHomeShorts = false
        precondition(filters.allowsHome(short))
        let enriched = YouTubeData.videoMetadata(
            [
                "items": [
                    ["id": a.key, "snippet": ["liveBroadcastContent": "live"]],
                    ["id": b.key, "snippet": ["liveBroadcastContent": "upcoming", "description": "#Shorts"]],
                ]
            ], for: [a, b])
        precondition(enriched[0].live && enriched[1].upcomingLive == true && enriched[1].shortForm == true)
        // The keys were absent in saved profiles and videos created before this release.
        let legacy = try JSONDecoder().decode(
            Entry.self,
            from: Data(
                #"{"kind":"video","key":"old1","title":"Old","author":"","channel":"","views":"","age":"","duration":"","live":false}"#
                    .utf8))
        precondition(legacy.shortForm == nil && legacy.upcomingLive == nil)
        let currentLockup: JSON = [
            "contentId": a.key,
            "metadata": [
                "lockupMetadataViewModel": [
                    "title": ["content": "Channel upload"],
                    "metadata": [
                        "contentMetadataViewModel": [
                            "metadataRows": [
                                ["metadataParts": [["text": ["content": "82K views • 22 hours ago"]]]]
                            ]
                        ]
                    ],
                ]
            ],
        ]
        let result = PublicFeed.lockup(currentLockup)!
        precondition(result.views == "82K views" && result.age == "22 hours ago" && result.author.isEmpty)
        var vertical = currentLockup
        vertical["rendererContext"] = [
            "commandContext": ["onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": a.key]]]]
        ]
        precondition(PublicFeed.lockup(vertical)?.shortForm == true)
        let poster: JSON = ["image": ["sources": [["width": 1024, "url": "https://example.com/banner.jpg"]]]]
        let channelPage: JSON = [
            "header": [
                "pageHeaderRenderer": [
                    "content": [
                        "pageHeaderViewModel": ["banner": ["imageBannerViewModel": poster]]
                    ]
                ]
            ]
        ]
        precondition(PublicFeed.channelBanner(channelPage)?.lastPathComponent == "banner.jpg")
        precondition(PublicFeed.channelBanner(["header": [:]]) == nil)
        let metadata = YouTubeData.videoMetadata(
            [
                "items": [
                    ["id": a.key, "contentDetails": ["duration": "PT2M50S"]],
                    [
                        "id": b.key, "contentDetails": ["duration": "PT11M59S"],
                        "statistics": ["viewCount": "82056"], "snippet": ["publishedAt": "2025-05-20T00:00:00Z"],
                    ],
                ]
            ], for: [a, b])
        precondition(!Preferences().allowsHome(metadata[0]) && Preferences().allowsHome(metadata[1]))
        precondition(!metadata[1].views.isEmpty && !metadata[1].age.isEmpty)
        let denied = Data(#"{"error":{"details":[{"reason":"SERVICE_DISABLED"}]}}"#.utf8)
        precondition(YouTubeFailure(403, denied).localizedDescription.contains("enable YouTube Data API"))
        let quota = Data(#"{"error":{"errors":[{"reason":"quotaExceeded"}]}}"#.utf8)
        precondition(YouTubeFailure(403, quota).localizedDescription.contains("limit"))
        let identity: JSON = [
            "id": "UCmine123",
            "snippet": [
                "title": "My channel", "customUrl": "@mychannel",
                "resourceId": ["channelId": "UCother123"],
                "thumbnails": ["medium": ["url": "https://example.com/me.png"]],
            ],
        ]
        let mine = YouTubeData.channel(identity, mine: true)!
        precondition(mine.key == "UCmine123" && mine.avatar?.lastPathComponent == "me.png")
        precondition(YouTubeData.channel(identity, mine: false)?.key == "UCother123")
        let uploads: JSON = [
            "items": [
                [
                    "snippet": [
                        "resourceId": ["videoId": a.key], "title": "Clip",
                        "thumbnails": ["high": ["url": "https://example.com/image.jpg"]],
                    ]
                ], ["snippet": ["title": "Private"]],
            ]
        ]
        let clips = YouTubeData.uploads(uploads, channel: mine)
        precondition(clips.count == 1 && clips[0].1.channel == mine.key && clips[0].1.avatar == mine.avatar)
        let c = Entry(key: "c1234567890", title: "Related video")
        precondition(Discovery.ordered([a, b, c], after: [a.id, b.id]) == [c, b, a])
        precondition(
            Discovery.personalized(uploads: [a, b], related: [b, c], watched: [a], recent: [b.id]) == [c, b])
        let channels = (0..<12).map { Entry(kind: .channel, key: "UC\($0)", title: "Channel \($0)") }
        let rotated = Discovery.sample(channels, startingAt: 8)
        precondition(rotated.count == 8 && rotated.first == channels[8] && rotated.last == channels[3])
        precondition(PlaylistResponse(status: 403, prefix: Data()) == .http(403))
        precondition(PlaylistResponse(status: 200, prefix: Data("<html>denied</html>".utf8)) == .unexpectedContent)
        precondition(PlaylistResponse(status: 200, prefix: Data("\u{FEFF}#EXTM3U\n#EXT-X-VERSION:3".utf8)) == .playlist)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MediaFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let catalog = Catalog(server: "https://invidious.example.test", session: session)
        let proxied = try await catalog.details(a)
        let direct = try await catalog.details(a, proxyMedia: false)
        precondition(proxied.streams.map(\.source) == [.invidiousProxy, .invidiousPlaylist])
        precondition(direct.streams.map(\.source) == [.invidiousDirect, .invidiousPlaylist])
        precondition(proxied.streams[1].url == direct.streams[1].url)
        precondition(
            catalog.invidiousWatchURL(for: a)?.absoluteString == "https://invidious.example.test/watch?v=a1234567890")
        let embed = catalog.invidiousEmbedURL(for: a, start: 29)!
        precondition(embed.absoluteString == "https://invidious.example.test/embed/a1234567890?autoplay=1&start=29")
        precondition(catalog.invidiousEmbedURL(for: Entry(key: "bad/../id00", title: ""), start: 0) == nil)
        var game = Hop()
        game.jump()
        for _ in 0..<36 { game.tick() }
        game.jump()
        for _ in 0..<6 { game.tick() }
        precondition(game.height > 0 && game.active)
        print("HomePlay core checks passed.")
    }
}
