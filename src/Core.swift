import Foundation

enum Kind: String, Codable, CaseIterable {
    case video, channel, playlist
}

struct Entry: Codable, Identifiable, Hashable {
    var kind: Kind = .video
    var key: String
    var title: String
    var author = ""
    var channel = ""
    var image: URL?
    var avatar: URL?
    var views = ""
    var age = ""
    var duration = ""
    var live = false
    var shortForm: Bool?
    var upcomingLive: Bool?
    var id: String { kind.rawValue + ":" + key }

    var durationSeconds: Int? {
        let fields = duration.split(separator: ":", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { Int($0) }
        guard (2...3).contains(fields.count), fields.count == numbers.count,
            numbers.allSatisfy({ (0...100_000).contains($0) }),
            numbers.dropFirst().allSatisfy({ $0 < 60 })
        else { return nil }
        let total = numbers.reduce(0) { $0 * 60 + $1 }
        return total > 0 ? total : nil
    }

    var creator: Entry? {
        guard Self.valid(channel) else { return nil }
        return Entry(kind: .channel, key: channel, title: author, image: avatar, avatar: avatar)
    }
    var link: URL {
        let path: String
        switch kind {
        case .channel: path = "channel/" + key
        case .playlist: path = "playlist?list=" + key
        case .video: path = "watch?v=" + key
        }
        return URL(string: "https://www.youtube.com/" + path)!
    }
    var artwork: URL? {
        image ?? (kind == .video ? URL(string: "https://i.ytimg.com/vi/\(key)/hqdefault.jpg") : avatar)
    }
    static func valid(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 160
            && id.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }
    }
    static func pasted(_ text: String) -> Entry? {
        guard let u = URLComponents(string: text), let host = u.host?.lowercased(),
            ["youtu.be", "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"].contains(host)
        else { return nil }
        let parts = u.path.split(separator: "/")
        let query = u.queryItems ?? []
        let v = query.first { $0.name == "v" }?.value
        if let id = v
            ?? ((host == "youtu.be" || ["live", "shorts", "embed"].contains(String(parts.first ?? "")))
                ? parts.last.map(String.init) : nil),
            id.count == 11, valid(id)
        {
            return Entry(key: id, title: "YouTube video", shortForm: parts.first == "shorts" ? true : nil)
        }
        if let id = query.first(where: { $0.name == "list" })?.value, valid(id) {
            return Entry(kind: .playlist, key: id, title: "YouTube playlist")
        }
        if parts.first == "channel", parts.count == 2, valid(String(parts[1])) {
            return Entry(kind: .channel, key: String(parts[1]), title: "YouTube channel")
        }
        return nil
    }
}

extension Array where Element == Entry {
    func unique(excluding: [Entry] = []) -> [Entry] {
        var seen = Set(excluding.map(\.id))
        return filter { Entry.valid($0.key) && seen.insert($0.id).inserted }
    }
    func freshFirst(_ recent: [String]) -> [Entry] {
        let seen = Set(recent)
        return filter { !seen.contains($0.id) } + filter { seen.contains($0.id) }
    }
    mutating func toggle(_ entry: Entry) {
        if contains(where: { $0.id == entry.id }) { removeAll { $0.id == entry.id } } else { insert(entry, at: 0) }
    }
}

enum Discovery {
    static func ordered(_ items: [Entry], after recent: [String]) -> [Entry] {
        var ranks: [String: Int] = [:]
        for (index, id) in recent.enumerated() where ranks[id] == nil { ranks[id] = index }
        // Unseen first. When the source repeats, move the least recently shown to the top.
        return items.enumerated().sorted { left, right in
            let l = ranks[left.element.id] ?? Int.max
            let r = ranks[right.element.id] ?? Int.max
            return l == r ? left.offset < right.offset : l > r
        }.map(\.element)
    }

    static func personalized(uploads: [Entry], related: [Entry], watched: [Entry], recent: [String]) -> [Entry] {
        let hidden = Set(watched.map(\.id))
        let merged = (0..<max(uploads.count, related.count)).flatMap { index in
            Array(uploads.dropFirst(index).prefix(1)) + Array(related.dropFirst(index).prefix(1))
        }
        return ordered(merged.unique().filter { $0.kind == .video && !hidden.contains($0.id) }, after: recent)
    }

    static func sample(_ channels: [Entry], startingAt offset: Int) -> [Entry] {
        let count = min(8, channels.count)
        guard count > 0 else { return [] }
        let start = offset % channels.count
        return Array((channels.dropFirst(start) + channels.prefix(start)).prefix(count))
    }
}

struct Page {
    var items: [Entry] = []
    var next: String?
    var summary = ""
    var banner: URL?
}
struct Stream: Hashable {
    enum Source: String {
        case unspecified = "Direct playback"
        case invidiousProxy = "Invidious proxy"
        case invidiousDirect = "Invidious direct link"
        case invidiousPlaylist = "Invidious HLS playlist"
        case roku = "Roku"
    }

    let label: String
    let url: URL
    var format = "Media"
    var source = Source.unspecified
}

enum PlaybackReport {
    // Share error codes only. NSError descriptions, userInfo and player logs
    // can contain signed stream links or other request details.
    static func code(domain: String?, value: Int) -> String {
        guard let domain, domain.range(of: "^[A-Za-z][A-Za-z0-9._-]{0,63}$", options: .regularExpression) != nil
        else { return "Error code \(value)" }
        return "\(domain) code \(value)"
    }

    static func codes(from error: NSError?) -> [String] {
        var current = error
        var result: [String] = []
        for _ in 0..<4 {
            guard let next = current else { break }
            let value = code(domain: next.domain, value: next.code)
            if !result.contains(value) { result.append(value) }
            current = next.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return result
    }
}
enum PlaylistResponse: Equatable {
    case http(Int)
    case playlist
    case unexpectedContent

    init(status: Int, prefix: Data) {
        if !(200...299).contains(status) {
            self = .http(status)
        } else {
            let text = String(decoding: prefix, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            self = text.split(whereSeparator: \.isNewline).first == "#EXTM3U" ? .playlist : .unexpectedContent
        }
    }

    var summary: String {
        switch self {
        case .http(let status): return "The HLS playlist request returned HTTP \(status)."
        case .playlist: return "The server returned an HLS playlist. A nested playlist or media segment may still fail."
        case .unexpectedContent: return "The server responded without an HLS playlist."
        }
    }
}

struct Details {
    var video: Entry
    var description = ""
    var related: [Entry] = []
    var streams: [Stream] = []
    var chapters: [Chapter] { Chapter.parse(description) }
}
struct Chapter: Hashable {
    let time: Int
    let title: String
    static func parse(_ description: String) -> [Chapter] {
        var chapters: [Chapter] = []
        for line in description.split(separator: "\n") {
            let words = line.split(separator: " ", maxSplits: 1)
            guard words.count == 2 else { continue }
            let parts = words[0].split(separator: ":", omittingEmptySubsequences: false)
            guard (2...3).contains(parts.count),
                parts.allSatisfy({ $0.count <= 3 && !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
                parts.dropFirst().allSatisfy({ (Int($0) ?? 60) < 60 })
            else { continue }
            let time = parts.reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            if time > (chapters.last?.time ?? -1) {
                chapters.append(Chapter(time: time, title: String(words[1])))
            }
        }
        return chapters
    }
}
func clock(_ value: Double) -> String {
    guard value.isFinite, value >= 0, value < 1_000_000_000 else { return "0:00" }
    let t = Int(value)
    return t >= 3600
        ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

struct Resume: Codable {
    var time: Double
    var length: Double
}
struct CollectionList: Codable, Identifiable {
    var id = UUID()
    var title: String
    var items: [Entry] = []
}
struct Library: Codable {
    var bookmarks: [Entry] = []
    var later: [Entry] = []
    var likes: [Entry] = []
    var dislikes: [Entry] = []
    var subscriptions: [Entry] = []
    var history: [Entry] = []
    var searches: [String] = []
    var lists: [CollectionList] = []
    var resume: [String: Resume] = [:]
    var recent: [String] = []
    var continuing: [Entry] { Array(history.filter { resume[$0.id] != nil }.prefix(16)) }

    mutating func record(_ entry: Entry, time: Double, length: Double, remember: Bool, finished: Bool = false) {
        guard time.isFinite, length.isFinite, time >= 0, length >= 0, time > 0 || finished else { return }
        history = Array(([entry] + history).unique().prefix(200))
        if finished || !remember || entry.live || length <= 30 || time < 10 || time >= length - 5 {
            resume[entry.id] = nil
        } else {
            resume[entry.id] = Resume(time: time, length: length)
        }
        let kept = Set(history.map(\.id))
        resume = resume.filter { kept.contains($0.key) }
    }
    mutating func search(_ text: String) {
        searches = [text] + searches.filter { $0.caseInsensitiveCompare(text) != .orderedSame }.prefix(39)
    }
    mutating func react(_ entry: Entry, like: Bool) {
        if like {
            dislikes.removeAll { $0.id == entry.id }
            likes.toggle(entry)
        } else {
            likes.removeAll { $0.id == entry.id }
            dislikes.toggle(entry)
        }
    }
}

enum Shelf: String, Codable, CaseIterable {
    case resume = "Continue watching"
    case discover = "Discover"
    case following = "Subscriptions"
    case
        gaming = "Gaming"
    case science = "Science"
    case sports = "Sports"
    case music = "Music performances"
    var query: String {
        switch self {
        case .discover: return "popular videos this week"
        case .science: return "science demonstrations"
        case .sports: return "sports highlights"
        default: return rawValue
        }
    }
}
struct Preferences: Codable {
    var accent = "Mint"
    var theme = "Midnight"
    var bar = Bar()
    var autoplay = false
    var remember = true
    var history = true
    var searchHistory = true
    var speed = 1.0
    var skip = 10.0
    var reducedMotion = false
    var shelves = Shelf.allCases
    var hidden: Set<Shelf> = []
    var server = ""
    var roku = ""
    var sponsor = false
    var nativeOnly: Bool?
    var googleClient: String?
    var rokuStreams: Bool?
    var hideHomeShorts: Bool?
    var hideHomeLive: Bool?

    func allowsHome(_ item: Entry) -> Bool {
        guard item.kind == .video else { return true }
        if item.live || item.upcomingLive == true { return hideHomeLive != true }
        guard hideHomeShorts != false else { return true }
        if let short = item.shortForm { return !short }
        // Some feeds return Shorts as ordinary uploads. Unknown duration or a
        // duration within the Shorts limit is insufficient for inclusion.
        return (item.durationSeconds ?? 0) > 180
    }
}
struct Bar: Codable {
    var played = "Accent"
    var track = "Slate"
    var thickness = 5.0
    var size = 24.0
    var icon = "Circle"
}
struct Profile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var library = Library()
    var preferences = Preferences()
    var youtubeChannel: Entry?
    var displayName: String { youtubeChannel?.title ?? (preferences.googleClient != nil ? "YouTube" : name) }
}
enum Problem: String, LocalizedError {
    case server = "Enter an HTTPS Invidious address without credentials, query or fragment."
    case format = "The service returned an unfamiliar response. Try another source in Settings."
    case unavailable = "This video is unavailable through the current source."
    case roku = "Enter the private IPv4 address and port shown on HomePlay’s Remote screen."
    var errorDescription: String? { rawValue }
}
struct Server {
    static func url(_ text: String) throws -> URL {
        guard let c = URLComponents(string: text), c.scheme == "https", let host = c.host, !host.isEmpty,
            c.user == nil, c.password == nil, c.query == nil, c.fragment == nil, let url = c.url
        else { throw Problem.server }
        return url
    }
    static func local(_ address: String) throws -> URL {
        let cleaned = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = cleaned.hasPrefix("http://") ? String(cleaned.dropFirst(7)) : cleaned
        let address = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        let parts = address.split(separator: ":", omittingEmptySubsequences: false)
        guard let host = parts.first, parts.count <= 2 else { throw Problem.roku }
        let nums = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard nums.count == 4, nums.map(String.init).joined(separator: ".") == String(host),
            nums[0] == 10 || (nums[0] == 192 && nums[1] == 168) || (nums[0] == 172 && (16...31).contains(nums[1])),
            let port = UInt16(parts.count == 2 ? String(parts[1]) : "8888"), port > 0,
            let url = URL(string: "http://\(host):\(port)")
        else { throw Problem.roku }
        return url
    }
}

struct Hop {
    var active = false
    var score = 0
    var height = 0.0
    var x = 350.0
    var velocity = 0.0
    var buffer = 0
    mutating func jump() {
        if !active { self = Hop(active: true) }
        if height <= 0 { velocity = 10 } else { buffer = 8 }
    }
    mutating func tick() {
        height = max(0, height + velocity)
        velocity -= 0.52
        if height == 0 {
            velocity = buffer > 0 ? 10 : 0
            buffer = 0
        }
        buffer = max(0, buffer - 1)
        x -= min(6, 3.5 + Double(score) * 0.12)
        if x < 72 && x > 22 && height < 24 { active = false }
        if x < -22 {
            x = Double.random(in: 335...440)
            score += 1
        }
    }
}
