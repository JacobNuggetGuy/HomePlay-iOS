import AVKit
import SwiftUI
import WebKit

@MainActor @Observable
final class Playback {
    let av = AVPlayer()
    weak var web: WKWebView?
    private(set) var invidiousPlayerURL: URL?
    var stream: Stream?
    private var attemptedStreams = Set<URL>()
    private var startupDeadline: ContinuousClock.Instant?
    private var failureReported = false
    private(set) var streamAttempt = UUID()
    private var wantsPlayback = false
    var position = 0.0
    var duration = 0.0
    var playing = false
    var ready = false
    var ended = false
    var error: String?
    private(set) var diagnostics: [String] = []
    func recordDiagnostic(_ message: String) {
        diagnostics.append(message)
        if diagnostics.count > 12 { diagnostics.removeFirst() }
    }
    var speed = 1.0
    var ranges: [ClosedRange<Double>] = []
    var lastSaved = 0.0
    var generation = UUID()
    var profileID: UUID?
    var started = false
    var video: Entry?
    var details: Details?
    var chapters: [Chapter] = []
    var notice: String?
    var sponsorStatus: String?
    var buffering = false
    var blocked = false
    var muted = false
    func toggleMute() {
        muted.toggle()
        av.isMuted = muted
        command(muted ? "mute()" : "unMute()")
    }
    func captionOptions(_ group: AVMediaSelectionGroup, _ option: AVMediaSelectionOption?) {
        av.currentItem?.select(option, in: group)
    }
    var subtitleGroup: AVMediaSelectionGroup?
    var native: Bool { stream != nil }
    var canFallBackAtStartup: Bool { wantsPlayback && !started }

    func switchToWebPlayer(invidiousURL: URL? = nil) {
        stop()
        stream = nil
        invidiousPlayerURL = invidiousURL
        ready = false
        playing = false
        buffering = true
        error = nil
    }

    func setSpeed(_ value: Double) {
        speed = value
        av.defaultRate = Float(value)
        if native && playing {
            av.rate = Float(value)
        } else if invidiousPlayerURL != nil {
            web?.evaluateJavaScript(
                "document.querySelector('video') && (document.querySelector('video').playbackRate = \(value))")
        } else {
            command("setPlaybackRate(\(value))")
        }
    }
    func command(_ call: String) {
        web?.evaluateJavaScript("if(window.player && player.getPlayerState){player.\(call);}", completionHandler: nil)
    }
    func toggle() {
        if ended {
            seek(0)
            resume()
            return
        }
        if native ? wantsPlayback : playing { pause() } else { resume() }
    }
    func pause() {
        if native {
            wantsPlayback = false
            startupDeadline = nil
            buffering = false
            av.pause()
        } else if invidiousPlayerURL != nil {
            web?.evaluateJavaScript("document.querySelector('video')?.pause()")
        } else {
            command("pauseVideo()")
        }
    }
    func resume() {
        if native {
            wantsPlayback = true
            if !ready || !started { startupDeadline = ContinuousClock.now.advanced(by: .seconds(10)) }
            av.playImmediately(atRate: Float(speed))
        } else {
            command("playVideo()")
        }
    }
    func seek(_ value: Double) {
        guard value.isFinite else { return }
        position = min(duration > 0 ? duration : value, max(0, value))
        ended = false
        if native {
            av.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        } else {
            command("seekTo(\(position), true)")
        }
    }
    func open(_ source: Stream, autoplay: Bool? = nil) {
        let keepPlaying = autoplay ?? (wantsPlayback || stream == nil)
        pause()
        stream = source
        attemptedStreams.insert(source.url)
        streamAttempt = UUID()
        failureReported = false
        ready = false
        buffering = keepPlaying
        error = nil
        ended = false
        let item = AVPlayerItem(url: source.url)
        subtitleGroup = nil
        av.replaceCurrentItem(with: item)
        Task { [weak self] in
            let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            if self?.av.currentItem === item { self?.subtitleGroup = group }
        }
        av.defaultRate = Float(speed)
        if position > 0 { seek(position) }
        if keepPlaying { resume() }
    }
    func nextStream(from candidates: [Stream], limit: Int) -> Stream? {
        guard wantsPlayback, !started, attemptedStreams.count < limit else { return nil }
        return candidates.first { !attemptedStreams.contains($0.url) }
    }
    func stop() {
        pause()
        av.replaceCurrentItem(with: nil)
        web?.stopLoading()
        web = nil
        generation = UUID()
    }
    func record(_ store: Store) {
        guard let video, profileID == store.profile.id, started, store.prefs.history else { return }
        store.library.record(video, time: position, length: duration, remember: store.prefs.remember, finished: ended)
        lastSaved = position
    }
    func tick(_ store: Store) -> String? {
        if native, let item = av.currentItem {
            if failureReported { return nil }
            let nowPlaying = av.timeControlStatus == .playing
            let timedOut = !nowPlaying && startupDeadline.map { ContinuousClock.now >= $0 } == true
            if item.status == .failed || timedOut {
                failureReported = true
                startupDeadline = nil
                av.pause()
                ready = false
                playing = false
                buffering = false
                let events = item.errorLog()?.events ?? []
                let event = events.last
                let statuses = events.reversed().map(\.errorStatusCode)
                let http = statuses.first(where: { (400...599).contains($0) })
                let playerError = (item.error ?? av.error).map { $0 as NSError }
                var codes = PlaybackReport.codes(from: playerError)
                if let event {
                    let value = PlaybackReport.code(domain: event.errorDomain, value: event.errorStatusCode)
                    if !codes.contains(value) { codes.append(value) }
                }
                if let http { codes.append("HTTP \(http)") }
                let source = stream?.source.rawValue ?? Stream.Source.unspecified.rawValue
                let format = stream?.format ?? "Media"
                let reason = timedOut ? "Startup timed out" : "Stream failed"
                recordDiagnostic(
                    "\(source) (\(format)) — \(reason). "
                        + (codes.isEmpty ? "iOS provided no error code." : codes.joined(separator: " · ")))
                if let http {
                    return "The media server returned HTTP \(http) while opening the stream."
                }
                return timedOut
                    ? "The media stream didn’t start in time."
                    : "The player couldn’t open the media stream."
            }
            if nowPlaying { startupDeadline = nil }
            ready = item.status == .readyToPlay
            buffering = av.timeControlStatus == .waitingToPlayAtSpecifiedRate
            playing = nowPlaying
            let t = av.currentTime().seconds
            let length = item.duration.seconds
            if ready && t.isFinite && t >= 0 { position = t }
            if length.isFinite && length > 0 { duration = length }
            if playing, let skip = ranges.first(where: { $0.contains(position) && position < $0.upperBound - 0.1 }) {
                seek(skip.upperBound)
                sponsorStatus = "Sponsor skipped"
            }
        }
        if playing { started = true }
        if abs(position - lastSaved) >= 10 { record(store) }
        return nil
    }
}

struct NativeVideo: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let view = AVPlayerViewController()
        view.showsPlaybackControls = false
        view.player = player
        view.allowsPictureInPicturePlayback = true
        return view
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player = nil
    }
}

struct InvidiousVideo: UIViewRepresentable {
    let url: URL
    let playback: Playback

    func makeCoordinator() -> EmbeddedVideo.Bridge { EmbeddedVideo.Bridge(playback, invidiousURL: url) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let world = WKContentWorld.defaultClient
        let controller = config.userContentController
        controller.add(context.coordinator, contentWorld: world, name: "watch")
        // Observe ordinary HTML media events. The instance handles its own
        // media requests, backend selection and playback controls.
        controller.addUserScript(
            WKUserScript(
                source: """
                    (() => {
                      let last = 0;
                      const send = (event) => {
                        const video = event.target;
                        if (!(video instanceof HTMLVideoElement)) return;
                        if (event.type === 'timeupdate') {
                          if (performance.now() - last < 750) return;
                          last = performance.now();
                        }
                        window.webkit.messageHandlers.watch.postMessage({
                          ready: video.readyState > 0 || event.type === 'playing',
                          state: video.ended ? 0 : video.paused ? 2 : (event.type === 'waiting' || video.readyState < 3) ? 3 : 1,
                          time: Number.isFinite(video.currentTime) ? video.currentTime : 0,
                          duration: Number.isFinite(video.duration) ? video.duration : 0
                        });
                      };
                      for (const name of ['loadedmetadata', 'playing', 'pause', 'ended', 'waiting', 'timeupdate']) {
                        document.addEventListener(name, send, true);
                      }
                    })();
                    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        playback.web = view
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: EmbeddedVideo.Bridge) {
        uiView.configuration.userContentController.removeScriptMessageHandler(
            forName: "watch", contentWorld: .defaultClient)
        uiView.navigationDelegate = nil
        uiView.stopLoading()
        uiView.loadHTMLString("", baseURL: nil)
    }
}

struct EmbeddedVideo: UIViewRepresentable {
    let key: String
    let playback: Playback
    func makeCoordinator() -> Bridge { Bridge(playback) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "watch")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        playback.web = view
        guard Entry.valid(key), key.count == 11 else {
            playback.error = "Invalid video ID."
            return view
        }
        let origin = "https://" + (Bundle.main.bundleIdentifier ?? "com.jacobnuggetguy.homeplay").lowercased()
        let html = """
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>html,body,#player{margin:0;width:100%;height:100%;background:black}</style>
            <div id="player"></div><script>
            var player, timer;
            const report = data => window.webkit.messageHandlers.watch.postMessage(data);
            function onYouTubeIframeAPIReady(){
              player=new YT.Player('player',{videoId:'\(key)',width:'100%',height:'100%',
                playerVars:{playsinline:1,controls:1,fs:0,autoplay:1,start:\(Int(playback.position)),origin:'\(origin)'},
                events:{
                  onReady:()=>{report({ready:true});player.playVideo();},
                  onError:e=>report({error:e.data}),
                  onStateChange:e=>{
                    const send=()=>report({state:e.data,time:player.getCurrentTime()||0,duration:player.getDuration()||0});
                    clearInterval(timer); send(); if(e.data===1)timer=setInterval(send,1000);
                  }
                }});
            }
            </script><script src="https://www.youtube.com/iframe_api"></script>
            """
        view.loadHTMLString(html, baseURL: URL(string: origin + "/"))
        return view
    }
    func updateUIView(_ webView: WKWebView, context: Context) {}
    static func dismantleUIView(_ webView: WKWebView, coordinator: Bridge) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "watch")
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }
    @MainActor final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var session: Playback?
        let invidiousURL: URL?
        init(_ session: Playback, invidiousURL: URL? = nil) {
            self.session = session
            self.invidiousURL = invidiousURL
        }

        func matchesInstance(_ url: URL?) -> Bool {
            guard let origin = invidiousURL, let url else { return false }
            return url.scheme == "https" && url.host?.lowercased() == origin.host?.lowercased()
                && (url.port ?? 443) == (origin.port ?? 443) && url.user == nil && url.password == nil
        }
        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            guard let s = session, !s.native, s.web === message.webView, message.frameInfo.isMainFrame,
                let payload = message.body as? JSON
            else { return }
            if invidiousURL != nil && !matchesInstance(message.frameInfo.request.url) { return }
            if payload["ready"] as? Bool == true && !s.ready {
                s.ready = true
                s.error = nil
                s.setSpeed(s.speed)
                if s.muted && invidiousURL == nil { s.command("mute()") }
            }
            if invidiousURL == nil, let code = payload["error"] as? Int {
                s.recordDiagnostic("YouTube embed — Player error \(code).")
                s.error = "YouTube couldn’t embed this video (\(code)). Open it in YouTube instead."
            }
            if let state = payload["state"] as? Int {
                s.buffering = state == 3
                s.playing = state == 1
                if state == 1 {
                    s.started = true
                    s.ended = false
                }
                if let value = payload["time"] as? Double, value.isFinite && value >= 0 { s.position = value }
                if let value = payload["duration"] as? Double, value.isFinite && value > 0 { s.duration = value }
                if state == 0 && s.started { s.ended = true }
            }
        }
        func webView(
            _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if invidiousURL != nil, response.isForMainFrame,
                let http = response.response as? HTTPURLResponse, http.statusCode >= 400,
                let s = session, s.web === webView
            {
                s.buffering = false
                s.recordDiagnostic("Invidious player — HTTP \(http.statusCode).")
                s.error = "The Invidious player returned HTTP \(http.statusCode)."
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if invidiousURL != nil && (action.targetFrame == nil || action.targetFrame?.isMainFrame == true)
                && !matchesInstance(action.request.url)
            {
                decisionHandler(.cancel)
            } else if invidiousURL == nil && action.targetFrame?.isMainFrame == true
                && action.navigationType == .linkActivated
            {
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
