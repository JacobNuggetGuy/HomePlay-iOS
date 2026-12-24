import Foundation

/// The Playlet backend, ported from the Roku app (via the proven Android
/// port): TV-client Innertube requests through the same decipher service,
/// with iOS-client HLS for native AVPlayer playback.
///
/// Playback chain (mirrors the Roku):
///   1. visitorData + livingRoomPoTokenId from youtube.com/tv
///   2. signature timestamp from the decipher service (a JSON NUMBER!)
///   3. /youtubei/v1/player with a TV client context (SABR retry included)
///   4. formats through /v2/decipher -> progressive MP4s for AVPlayer
///   5. iOS-client /player -> hlsManifestUrl for native adaptive playback
///   6. /youtubei/v1/next -> related videos
///
/// Sign-in uses the YouTube TV device pairing (client scraped from base.js,
/// /o/oauth2/device/code, token polling) — the same flow the Roku uses.

// MARK: - HTTP

enum InnertubeError: LocalizedError {
    case http(Int, String)
    case invalid(String)
    case playback(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let body): return "HTTP \(code): \(body.prefix(180))"
        case .invalid(let what): return "Unexpected response: \(what)"
        case .playback(let reason): return reason
        }
    }
}

enum Http {
    static func request(
        _ url: String, method: String = "GET", headers: [String: String] = [:],
        json body: JSON? = nil, form: [String: String]? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: url) else { throw InnertubeError.invalid("bad url") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var parts = URLComponents()
            parts.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpBody = parts.percentEncodedQuery?.data(using: .utf8)
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InnertubeError.invalid("no http response")
        }
        return (data, http)
    }

    static func get(_ url: String, headers: [String: String] = [:]) async throws -> Data {
        let (data, http) = try await request(url, headers: headers)
        guard (200..<300).contains(http.statusCode) else {
            throw InnertubeError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    /// POST JSON and decode the response as JSON.
    static func post(_ url: String, _ body: JSON, headers: [String: String] = [:]) async throws -> JSON {
        let (data, http) = try await request(url, method: "POST", headers: headers, json: body)
        guard (200..<300).contains(http.statusCode) else {
            throw InnertubeError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? JSON else {
            throw InnertubeError.invalid("expected json object")
        }
        return json
    }
}

// MARK: - Client constants (verified against live YouTube)

enum Innertube {
    static let decipherService = "https://playlet-v8556.ondigitalocean.app"
    static let tvUA =
        "Mozilla/5.0(SMART-TV; Linux; Tizen 4.0.0.2) AppleWebkit/605.1.15 (KHTML, like Gecko) SamsungBrowser/9.2 TV Safari/605.1.15"
    static let webUA =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36"
    static let iosUA = "com.google.ios.youtube/21.16.2 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X)"
    static let tvVersion = "7.20260611.00.00"
    static let tvDowngradedVersion = "5.20260114"
    static let webVersion = "2.20260612.01.00"
    static let iosVersion = "21.16.2"

    // MARK: Session data (visitorData + livingRoomPoTokenId from /tv)

    struct Session {
        let visitorData: String
        let livingRoomPoTokenId: String
        static let blank = Session(visitorData: "", livingRoomPoTokenId: "")
    }

    private static var cachedSession: Session?
    private static let sessionLock = NSLock()

    static func session(forceRefresh: Bool = false) async -> Session {
        sessionLock.lock()
        let cached = cachedSession
        sessionLock.unlock()
        if let cached, !forceRefresh { return cached }
        do {
            let text = try await String(
                decoding: Http.get(
                    "https://www.youtube.com/tv",
                    headers: ["User-Agent": tvUA, "Referer": "https://www.youtube.com/tv"]),
                as: UTF8.self)
            let visitor = Self.extract(text: text, key: "visitorData")
            let potId = Self.extract(text: text, key: "LIVING_ROOM_PO_TOKEN_ID")
            let fresh = Session(visitorData: visitor, livingRoomPoTokenId: potId)
            sessionLock.lock()
            cachedSession = fresh
            sessionLock.unlock()
            return fresh
        } catch {
            return cached ?? Session.blank
        }
    }

    /// Port of Innertube_ExtractEscapedJsonString with full escape decoding.
    private static func extract(text: String, key: String) -> String {
        guard let range = text.range(of: "\"\(key)\":\"([^\"]*)\"", options: .regularExpression) else {
            return ""
        }
        let raw = text[range].replacingOccurrences(of: "\"\(key)\":\"", with: "").dropLast()
        return decodeJSONEscapes(String(raw))
    }

    static func decodeJSONEscapes(_ value: String) -> String {
        guard value.contains("\\") else { return value }
        var result = ""
        var iterator = value.makeIterator()
        while let char = iterator.next() {
            if char != "\\" {
                result.append(char)
                continue
            }
            guard let next = iterator.next() else { break }
            switch next {
            case "u":
                var hex = ""
                for _ in 0..<4 { if let h = iterator.next() { hex.append(h) } }
                if let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) {
                    result.unicodeScalars.append(scalar)
                }
            case "/": result.append("/")
            case "\\": result.append("\\")
            case "\"": result.append("\"")
            default: result.append(next)
            }
        }
        return result
    }

    // MARK: Signature timestamp (a JSON NUMBER when sent back — critical)

    private static var cachedSts: Int?
    private static let stsLock = NSLock()

    static func signatureTimestamp() async throws -> Int {
        stsLock.lock()
        let cached = cachedSts
        stsLock.unlock()
        if let cached { return cached }
        let text = try await String(
            decoding: Http.get("\(decipherService)/v1/sts"), as: UTF8.self)
        guard let data = text.data(using: .utf8),
            let json = try JSONSerialization.jsonObject(with: data) as? JSON,
            let sts = (json["sts"] as? NSNumber)?.intValue ?? (json["sts"] as? String).flatMap(Int.init)
        else { throw InnertubeError.invalid("sts service") }
        stsLock.lock()
        cachedSts = sts
        stsLock.unlock()
        return sts
    }

    static func clearSignatureTimestamp() {
        stsLock.lock()
        cachedSts = nil
        stsLock.unlock()
    }

    // MARK: Contexts (port of Context.brs)

    static func headers(client: String) -> [String: String] {
        switch client {
        case "WEB":
            return [
                "accept": "*/*", "accept-language": "*", "User-Agent": webUA,
                "x-youtube-client-name": "1", "x-youtube-client-version": webVersion,
            ]
        case "IOS":
            return [
                "accept": "*/*", "accept-language": "*", "User-Agent": iosUA,
                "x-youtube-client-name": "5", "x-youtube-client-version": iosVersion,
            ]
        default:
            let version = client == "TV_DOWNGRADED" ? tvDowngradedVersion : tvVersion
            return [
                "accept": "*/*", "accept-language": "*", "User-Agent": tvUA,
                "x-youtube-client-name": "2", "x-youtube-client-version": version,
            ]
        }
    }

    static func context(
        _ client: String, session: Session, visitor: Bool = true, onBehalfOfUser: String? = nil,
        accessToken: String? = nil
    ) -> JSON {
        let useToken = !(accessToken ?? "").isEmpty
        var clientObject: JSON
        switch client {
        case "WEB":
            clientObject = [
                "hl": locale(), "gl": region(), "remoteHost": "", "screenDensityFloat": 1,
                "screenHeightPoints": 1440, "screenPixelDensity": 1, "screenWidthPoints": 2560,
                "clientName": "WEB", "clientVersion": webVersion, "osName": "Windows", "osVersion": "10.0",
                "platform": "DESKTOP", "clientFormFactor": "UNKNOWN_FORM_FACTOR",
                "userInterfaceTheme": "USER_INTERFACE_THEME_LIGHT", "timeZone": TimeZone.current.identifier,
                "originalUrl": "https://www.youtube.com", "deviceMake": "", "deviceModel": "",
                "browserName": "Chrome", "browserVersion": "147.0.0.0",
                "mainAppWebInfo": [
                    "graftUrl": "https://www.youtube.com",
                    "pwaInstallabilityStatus": "PWA_INSTALLABILITY_STATUS_UNKNOWN",
                    "webDisplayMode": "WEB_DISPLAY_MODE_BROWSER", "isWebNativeShareAvailable": true,
                ] as Any,
            ]
        case "IOS":
            clientObject = [
                "hl": locale(), "gl": region(), "remoteHost": "", "screenDensityFloat": 1,
                "screenHeightPoints": 1440, "screenPixelDensity": 1, "screenWidthPoints": 2560,
                "clientName": "iOS", "clientVersion": iosVersion, "osName": "iOS", "osVersion": "18.1",
                "platform": "MOBILE", "clientFormFactor": "UNKNOWN_FORM_FACTOR",
                "userInterfaceTheme": "USER_INTERFACE_THEME_LIGHT",
                "timeZone": TimeZone.current.identifier, "originalUrl": "https://www.youtube.com",
                "deviceMake": "Apple", "deviceModel": "iPhone16,2",
            ]
        default:
            let version = client == "TV_DOWNGRADED" ? tvDowngradedVersion : tvVersion
            var tvAppInfo: JSON = [
                "appQuality": "TV_APP_QUALITY_FULL_ANIMATION", "useStartPlaybackPreviewCommand": false,
                "hasSoftMicSupport": false, "hasHardMicSupport": false, "supportsNativeScrolling": false,
            ]
            if !session.livingRoomPoTokenId.isEmpty {
                tvAppInfo["livingRoomPoTokenId"] = session.livingRoomPoTokenId
            }
            clientObject = [
                "hl": locale(), "gl": region(), "remoteHost": "", "deviceMake": "Samsung",
                "deviceModel": "SmartTV", "userAgent": tvUA, "clientName": "TVHTML5",
                "clientVersion": version, "osName": "Tizen", "osVersion": "4.0.0.2",
                "originalUrl": "https://www.youtube.com/tv", "theme": "CLASSIC", "platform": "TV",
                "clientFormFactor": "UNKNOWN_FORM_FACTOR", "webpSupport": false,
                "tvAppInfo": tvAppInfo, "browserName": "SamsungBrowser", "browserVersion": "9.2",
                "screenHeightPoints": 1440, "screenWidthPoints": 2560, "screenPixelDensity": 2,
                "playerType": "UNIPLAYER", "connectionType": "CONN_CELLULAR_4G",
            ]
        }
        if visitor, !useToken, !session.visitorData.isEmpty {
            clientObject["visitorData"] = session.visitorData
        }
        var user: JSON = ["enableSafetyMode": false, "lockedSafetyMode": false]
        if let onBehalfOfUser, !onBehalfOfUser.isEmpty {
            user["onBehalfOfUser"] = onBehalfOfUser
        }
        return [
            "client": clientObject,
            "user": user,
            "request": ["useSsl": true, "internalExperimentFlags": [Any]()] as Any,
        ]
    }

    static func locale() -> String {
        var tag = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        if tag == "en-CA" || tag == "en-AU" { tag = "en-US" }
        return tag
    }

    static func region() -> String {
        let region = Locale.current.regionCode ?? "US"
        return region.count == 2 ? region : "US"
    }
}

// MARK: - Decipher service

extension Innertube {
    /// Port of Innertube_DecipherUrls: POST ciphered formats to the
    /// decipher service, return the formats with deciphered URLs.
    static func decipher(
        _ formats: [JSON], adaptiveFormats: [JSON], sts: Int, identity: String?
    ) async throws -> (formats: [JSON], adaptiveFormats: [JSON]) {
        func slim(_ list: [JSON]) -> [JSON] {
            list.map { row in
                var out: JSON = [:]
                for key in ["url", "cipher", "signatureCipher"] {
                    if let value = row[key] { out[key] = value }
                }
                return out
            }
        }
        var body: JSON = [
            // CRITICAL: sts must be a JSON NUMBER (same rule as the Roku).
            "sts": sts,
            "formats": slim(formats),
            "adaptiveFormats": slim(adaptiveFormats),
        ]
        if let identity, !identity.isEmpty { body["identity"] = identity }
        let response = try await Http.post(
            "\(decipherService)/v2/decipher", body,
            headers: ["Content-Type": "application/json"])
        if let code = response["code"] as? String, code == "STS_MISMATCH" {
            clearSignatureTimestamp()
            throw InnertubeError.invalid("signature timestamp rotated, retry")
        }
        guard let outFormats = response["formats"] as? [JSON],
            let outAdaptive = response["adaptiveFormats"] as? [JSON],
            outFormats.count == formats.count, outAdaptive.count == adaptiveFormats.count
        else { throw InnertubeError.invalid("decipher response") }
        func merge(_ original: [JSON], _ deciphered: [JSON]) -> [JSON] {
            original.enumerated().map { index, row in
                var merged = row
                if let url = deciphered[index]["url"] as? String {
                    merged["url"] = resetClientVersion(url)
                }
                return merged
            }
        }
        return (
            merge(formats, outFormats), merge(adaptiveFormats, outAdaptive)
        )
    }

    /// Port of Innertube_ResetUrlClientVersion.
    static func resetClientVersion(_ url: String) -> String {
        guard let components = URLComponents(string: url) else { return url }
        var items = components.queryItems ?? []
        guard let client = items.first(where: { $0.name == "c" })?.value else { return url }
        let cver: String?
        switch client {
        case "TVHTML5": cver = tvVersion
        case "IOS": cver = iosVersion
        case "WEB": cver = webVersion
        default: return url
        }
        if let index = items.firstIndex(where: { $0.name == "cver" }), let cver {
            items[index] = URLQueryItem(name: "cver", value: cver)
        }
        components.queryItems = items
        return components.url?.absoluteString ?? url
    }
}

// MARK: - Player chain (TV client + SABR retry + iOS HLS)

extension Innertube {
    struct PlayerResult {
        /// Invidious-shaped details JSON, ready for Decode.details().
        let details: JSON
    }

    /// Full video details, emitting the app's existing Invidious-shaped JSON:
    /// hlsUrl, formatStreams (deciphered progressive), recommendedVideos.
    static func details(
        for entry: Entry, accessToken: String? = nil, onBehalfOfUser: String? = nil
    ) async throws -> JSON {
        let session = await Innertube.session()
        let metadata = try await tvPlayerMetadata(
            entry.key, session: session, accessToken: accessToken, onBehalfOfUser: onBehalfOfUser)

        // Related videos via /next (WEB client)
        var recommended: [JSON] = []
        if let related = try? await relatedVideos(entry.key) {
            recommended = related
        }

        var details = metadata
        details["videoId"] = entry.key
        details["recommendedVideos"] = recommended

        // HLS: TV client gives live HLS; iOS client gives VOD HLS for AVPlayer.
        if let hls = metadata["hlsUrl"] as? String, !hls.isEmpty {
            details["hlsUrl"] = hls
        } else if let hls = try? await iosHlsManifest(entry.key) {
            details["hlsUrl"] = hls
        }
        return details
    }

    /// TV-client /player with the SABR downgrade retry. Returns the
    /// Invidious-shaped metadata (title, description, formatStreams...).
    static func tvPlayerMetadata(
        _ videoId: String, session: Session, accessToken: String? = nil, onBehalfOfUser: String? = nil
    ) async throws -> JSON {
        var client = "TV"
        var triedReload = false
        for _ in 0..<3 {
            let sts = try await signatureTimestamp()
            let useToken = !(accessToken ?? "").isEmpty
            var body: JSON = [
                "videoId": videoId,
                "context": context(
                    client, session: session, visitor: !useToken,
                    onBehalfOfUser: onBehalfOfUser, accessToken: accessToken),
                "cpn": nonce(),
                "playbackContext": [
                    "contentPlaybackContext": [
                        "vis": 0, "splay": false,
                        "referer": "https://www.youtube.com/tv#/watch?v=\(videoId)",
                        "currentUrl": "/watch?v=\(videoId)", "autonavState": "STATE_ON",
                        "autoCaptionsDefaultOn": false, "html5Preference": "HTML5_PREF_WANTS",
                        "lactMilliseconds": "-1", "signatureTimestamp": sts,
                        "isLivingRoomDeeplink": true,
                    ] as Any,
                ] as Any,
                "attestationRequest": ["omitBotguardData": true] as Any,
                "racyCheckOk": true, "contentCheckOk": true,
            ]
            var requestHeaders = headers(client: client)
            if !useToken, !session.visitorData.isEmpty {
                requestHeaders["x-goog-visitor-id"] = session.visitorData
            }
            if useToken {
                requestHeaders["Authorization"] = "Bearer \(accessToken!)"
            }
            let response = try await Http.post(
                "https://www.youtube.com/youtubei/v1/player?prettyPrint=false&alt=json", body,
                headers: requestHeaders)

            // SABR: TV client can withhold every format URL; retry downgraded.
            if client == "TV", isSabrLocked(response) {
                client = "TV_DOWNGRADED"
                continue
            }
            if let reason = playabilityError(response) {
                if reason == "STS_MISMATCH" {
                    clearSignatureTimestamp()
                    continue
                }
                if reason == "RELOAD_PAGE", !triedReload {
                    triedReload = true
                    clearSignatureTimestamp()
                    continue
                }
                throw InnertubeError.playback(reason)
            }

            // Decipher: only formats with a url/cipher/sigCipher field.
            let streaming = response.field("streamingData")
            var formats = streaming.rows("formats").filter { hasUrlField($0) }
            var adaptiveFormats = streaming.rows("adaptiveFormats").filter { hasUrlField($0) }
            do {
                let deciphered = try await decipher(
                    formats, adaptiveFormats: adaptiveFormats, sts: sts,
                    identity: session.livingRoomPoTokenId.isEmpty ? nil : session.livingRoomPoTokenId)
                formats = deciphered.formats
                adaptiveFormats = deciphered.adaptiveFormats
            } catch {
                // STS rotated server-side: refetch and retry the whole request.
                if "\(error.localizedDescription)".contains("signature timestamp rotated") {
                    continue
                }
                // URLs present without deciphering can still work (pot attached)
                if formats.isEmpty && adaptiveFormats.isEmpty { throw error }
            }

            // Emit the Invidious shape the app already decodes.
            var details: JSON = [:]
            let video = response.field("videoDetails")
            details["videoId"] = videoId
            details["title"] = video.str("title")
            details["author"] = video.str("author")
            details["authorId"] = video.str("channelId")
            details["description"] = video.str("shortDescription")
            details["lengthSeconds"] = video.str("lengthSeconds")
            details["viewCount"] = video.str("viewCount")
            if let published = response.field("microformat").field("playerMicroformatRenderer")
                .str("publishDate"), !published.isEmpty
            {
                details["published"] = isoDate(published)?.timeIntervalSince1970 ?? 0
                details["publishedText"] = published
            }
            details["liveNow"] = video["isLive"] as? Bool ?? false
            // Invidious-shaped muxed streams (the app's Decode layer expects
            // url/type/qualityLabel keys, not the raw Innertube mimeType rows).
            details["formatStreams"] = formats.compactMap { row -> JSON? in
                let url = row.str("url")
                guard !url.isEmpty else { return nil }
                var out: JSON = ["url": url, "type": row.str("mimeType")]
                let label = row.str("qualityLabel")
                if !label.isEmpty { out["qualityLabel"] = label }
                return out
            }
            if let hls = streaming.str("hlsManifestUrl"), !hls.isEmpty {
                details["hlsUrl"] = hls
            }
            details["adaptiveFormats"] = adaptiveFormats
            if let author = video.str("channelId"), !author.isEmpty {
                details["channel"] = author
            }
            return details
        }
        throw InnertubeError.playback("Too many player requests")
    }

    /// iOS-client /player -> hlsManifestUrl for native AVPlayer playback.
    static func iosHlsManifest(_ videoId: String) async throws -> String? {
        let body: JSON = [
            "videoId": videoId,
            "context": context("IOS", session: .blank, visitor: false),
            "contentCheckOk": true, "racyCheckOk": true,
        ]
        let response = try await Http.post(
            "https://www.youtube.com/youtubei/v1/player?prettyPrint=false&alt=json", body,
            headers: headers(client: "IOS"))
        if let reason = playabilityError(response) { throw InnertubeError.playback(reason) }
        let hls = response.field("streamingData").str("hlsManifestUrl")
        return hls.isEmpty ? nil : hls
    }

    // MARK: Helpers

    static func hasUrlField(_ row: JSON) -> Bool {
        let url = row.str("url"), cipher = row.str("cipher"), sig = row.str("signatureCipher")
        return !url.isEmpty || !cipher.isEmpty || !sig.isEmpty
    }

    static func isSabrLocked(_ response: JSON) -> Bool {
        let sabr = response.field("playerConfig").field("mediaCommonConfig").str("useServerDrivenAbr")
        guard sabr == "true" else { return false }
        let adaptive = response.field("streamingData").rows("adaptiveFormats")
        return !adaptive.contains { hasUrlField($0) }
    }

    static func playabilityError(_ response: JSON) -> String? {
        let status = response.field("playabilityStatus").str("status")
        if status.isEmpty || status == "OK" { return nil }
        let error = response.field("playabilityStatus")
        var lines = [error.str("reason"), error.str("reasonTitle")]
        let subreason = error.field("errorScreen").field("playerErrorMessageRenderer")
        let subText = subreason.str("subreason")
        if !subText.isEmpty { lines.append(subText) }
        lines = lines.filter { !$0.isEmpty }
        if lines.isEmpty { lines = ["Video not available (Unknown)"] }
        // Reload signal -> retry with fresh STS
        let signal = error.field("errorScreen").field("playerErrorMessageRenderer")
            .field("proceedButton").field("buttonRenderer").field("command")
            .field("signalAction").str("signal")
        if signal == "RELOAD_PAGE" { return "RELOAD_PAGE" }
        return lines.joined(separator: "\n")
    }

    static func nonce() -> String {
        let chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"
        return String((0..<16).compactMap { _ in chars.randomElement() })
    }

    static func isoDate(_ value: String) -> Date? {
        let iso = value.count == 10 ? value + "T00:00:00Z" : value
        return try? Date.ISO8601FormatStyle().parse(iso)
    }
}

// MARK: - Related videos (/next, WEB client)

extension Innertube {
    /// Related videos from /next, in the app's Entry-decode row shape.
    static func relatedVideos(_ videoId: String) async throws -> [JSON] {
        let body: JSON = [
            "context": context("WEB", session: .blank, visitor: false),
            "videoId": videoId,
        ]
        let response = try await Http.post(
            "https://www.youtube.com/youtubei/v1/next?prettyPrint=false&alt=json", body,
            headers: headers(client: "WEB"))
        let feeds = Walker(disableShorts: true).feeds(from: response)
        return feeds.flatMap { $0.items }
    }
}

// MARK: - TV device pairing (replaces redirect OAuth)

enum PairingError: LocalizedError {
    case identity, deviceCode(String), poll(String), accounts
    var errorDescription: String? {
        switch self {
        case .identity: return "Couldn't read the TV client identity from YouTube."
        case .deviceCode(let why): return "Pairing code failed: \(why)"
        case .poll(let why): return "Sign-in failed: \(why)"
        case .accounts: return "Couldn't load your YouTube accounts."
        }
    }
}

enum TVPairing {
    struct Identity { let clientId: String; let clientSecret: String }
    struct DeviceCode {
        let deviceCode: String
        let userCode: String
        let verificationUrl: String
        let intervalSeconds: Int
    }
    struct Account {
        let name: String
        let photo: String?
        let handle: String
        let identityToken: String
    }
    struct Token {
        let accessToken: String
        let refreshToken: String
        let expires: TimeInterval
        let clientId: String
        let clientSecret: String
    }

    /// Port of Innertube_GetClientIdentity: scrape the TV client id/secret
    /// from base.js — the same values the Roku uses.
    static func clientIdentity() async throws -> Identity {
        let page = try await String(
            decoding: Http.get(
                "https://www.youtube.com/tv",
                headers: [
                    "User-Agent": Innertube.tvUA, "Referer": "https://www.youtube.com/tv",
                    "Accept-Language": "en-US",
                ]), as: UTF8.self)
        guard
            let script = page.range(
                of: "<script\\s+id=\"base-js\"\\s+src=\"([^\"]+)\"[^>]*></script>",
                options: .regularExpression)
        else { throw PairingError.identity }
        let path = page[script].replacingOccurrences(
            of: "<script id=\"base-js\" src=\"", with: "").components(separator: "\"")[0]
        let base = try await String(
            decoding: Http.get(
                "https://www.youtube.com\(path)", headers: ["User-Agent": Innertube.tvUA]),
            as: UTF8.self)
        guard let match = base.range(
            of: "clientId:\"([^\"]+)\",[^\"']*?:\"([^\"]+)\"", options: .regularExpression)
        else { throw PairingError.identity }
        let parts = base[match]
            .replacingOccurrences(of: "clientId:\"", with: "")
            .components(separator: "\",")
        guard parts.count >= 2 else { throw PairingError.identity }
        let clientId = parts[0]
        let secret = parts[1].components(separator: ":\"").last?
            .replacingOccurrences(of: "\"", with: "") ?? ""
        return Identity(clientId: clientId, clientSecret: secret)
    }

    /// Port of Innertube_GetDeviceAndUserCode (snake_case response!).
    static func deviceCode(clientId: String) async throws -> DeviceCode {
        let body: JSON = [
            "client_id": clientId,
            "scope": "http://gdata.youtube.com https://www.googleapis.com/auth/youtube-paid-content",
            "device_id": UUID().uuidString, "device_model": "ytlr::",
        ]
        let response = try await Http.post(
            "https://www.youtube.com/o/oauth2/device/code", body)
        if let error = response["error"] as? String ?? response["error_code"] as? String {
            throw PairingError.deviceCode(error)
        }
        guard let device = response["device_code"] as? String else {
            throw PairingError.deviceCode("no device code")
        }
        return DeviceCode(
            deviceCode: device,
            userCode: response["user_code"] as? String ?? "",
            verificationUrl: response["verification_url"] as? String ?? "https://www.google.com/device",
            intervalSeconds: (response["interval"] as? NSNumber)?.intValue ?? 5)
    }

    /// Port of Innertube_PollForAccessToken (authorization_pending loop).
    static func poll(
        identity: Identity, device: DeviceCode
    ) async throws -> Token {
        let form = [
            "client_id": identity.clientId, "client_secret": identity.clientSecret,
            "code": device.deviceCode, "grant_type": "http://oauth.net/grant_type/device/1.0",
        ]
        while true {
            let (data, http) = try await Http.request(
                "https://www.youtube.com/o/oauth2/token", method: "POST", form: form)
            guard let json = try JSONSerialization.jsonObject(with: data) as? JSON else {
                throw PairingError.poll("invalid token response")
            }
            if http.statusCode == 200, let access = json["access_token"] as? String {
                let expires = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
                return Token(
                    accessToken: access, refreshToken: json["refresh_token"] as? String ?? "",
                    expires: Date().addingTimeInterval(expires - 60).timeIntervalSince1970,
                    clientId: identity.clientId, clientSecret: identity.clientSecret)
            }
            switch json["error"] as? String {
            case "authorization_pending":
                try await Task.sleep(for: .seconds(max(1, device.intervalSeconds)))
            case "slow_down":
                try await Task.sleep(for: .seconds(max(1, device.intervalSeconds) + 3))
            case "expired_token": throw PairingError.poll("The code expired. Try again.")
            case "access_denied": throw PairingError.poll("Sign-in was denied.")
            case let other: throw PairingError.poll(other ?? "unknown")
            default: throw PairingError.poll("unexpected response")
            }
        }
    }

    /// Port of Innertube_RefreshAccessToken.
    static func refresh(_ token: Token) async throws -> Token {
        let form = [
            "client_id": token.clientId, "client_secret": token.clientSecret,
            "refresh_token": token.refreshToken, "grant_type": "refresh_token",
        ]
        let (data, http) = try await Http.request(
            "https://www.youtube.com/o/oauth2/token", method: "POST", form: form)
        guard http.statusCode == 200,
            let json = try JSONSerialization.jsonObject(with: data) as? JSON,
            let access = json["access_token"] as? String
        else { throw PairingError.poll("Session expired. Sign in again.") }
        let expires = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return Token(
            accessToken: access, refreshToken: token.refreshToken,
            expires: Date().addingTimeInterval(expires - 60).timeIntervalSince1970,
            clientId: token.clientId, clientSecret: token.clientSecret)
    }

    /// Port of Innertube_ListAccounts (brand accounts / persona support).
    static func accounts(accessToken: String) async throws -> [Account] {
        let body: JSON = [
            "context": Innertube.context("TV", session: .blank, visitor: false),
            "accountReadMask": [
                "returnOwner": true, "returnBrandAccounts": true,
                "returnPersonaAccounts": true, "returnFamilyChildAccounts": true,
            ] as Any,
        ]
        let response = try await Http.post(
            "https://www.youtube.com/youtubei/v1/account/accounts_list?prettyPrint=false&alt=json",
            body, headers: ["Authorization": "Bearer \(accessToken)"])
        let contents = response.field("contents").rows(0).field("accountSectionListRenderer")
            .rows("contents").rows(0).field("accountItemSectionRenderer").rows("contents")
        guard !contents.isEmpty else { throw PairingError.accounts }
        var out: [Account] = []
        for row in contents {
            let item = row.field("accountItem")
            if item.isEmpty { continue }
            let selected = item["isSelected"] as? Bool ?? false
            var identityToken = ""
            if !selected {
                for supported in item.field("serviceEndpoint")
                    .field("selectActiveIdentityEndpoint").rows("supportedTokens") {
                    let pageId = supported.field("pageIdToken").str("pageId")
                    if !pageId.isEmpty { identityToken = pageId; break }
                }
            }
            out.append(Account(
                name: item.str("accountName"), photo: item.art("accountPhoto"),
                handle: item.str("channelHandle"), identityToken: identityToken))
        }
        return out
    }
}
