(() => {
    const video = document.querySelector("video");
    const label = document.querySelector("#status");
    const run = document.querySelector("#run");
    const retry = document.querySelector("#retry");
    const seek = document.querySelector("#seek");
    const manifest = new DOMParser().parseFromString(fixture.manifest, "application/xml");
    const tracks = Array.from(manifest.querySelectorAll("Representation"), representation => ({
        codec: representation.getAttribute("mimeType") + '; codecs="' + representation.getAttribute("codecs") + '"',
        segments: [
            representation.querySelector("Initialization").getAttribute("sourceURL"),
            ...Array.from(representation.querySelectorAll("SegmentURL"), node => node.getAttribute("media"))
        ]
    }));
    let player;
    let mode;
    let attempt = 0;
    let passed = false;
    let began = false;
    let target = null;
    let reachedTarget = false;
    let audioFailed = false;
    let urls = [];
    let watchdog;

    function status(state, message) {
        label.dataset.state = state;
        label.textContent = message;
        window.webkit?.messageHandlers.dashExperiment.postMessage({ state, message });
    }

    // These apply before attaching a ManagedMediaSource, including on Safari.
    video.disableRemotePlayback = true;
    video.setAttribute("x-webkit-airplay", "deny");
    video.muted = fixture.autoplay;

    const Source = window.ManagedMediaSource || window.MediaSource;
    const support = Source && tracks.length === 2 && tracks.every(track => Source.isTypeSupported(track.codec));
    if (!support) {
        status("unsupported", !Source
            ? "WebKit has no Media Source Extensions here."
            : "WebKit cannot use the test clip’s H.264 and AAC tracks through Media Source Extensions.");
        run.disabled = true;
        retry.disabled = true;
        return;
    }

    function failure(message) {
        if (!mode) return;
        clearTimeout(watchdog);
        status("error", mode + " — " + message);
        run.disabled = false;
        retry.disabled = false;
        seek.disabled = true;
    }

    function bytes(name) {
        const data = fixture.segments[name];
        if (!data) throw new Error("Missing bundled segment");
        return Uint8Array.from(atob(data), c => c.charCodeAt(0));
    }

    function begin(nextMode) {
        mode = null;
        if (player) player.destroy();
        player = null;
        video.pause();
        video.removeAttribute("src");
        video.load();
        urls.forEach(url => URL.revokeObjectURL(url));
        urls = [];
        mode = nextMode;
        passed = false;
        began = false;
        target = null;
        reachedTarget = false;
        audioFailed = false;
        seek.disabled = true;
        clearTimeout(watchdog);
        status("loading", "Starting " + mode + "…");
        run.disabled = true;
        retry.disabled = true;
        const current = ++attempt;
        watchdog = setTimeout(() => {
            if (attempt === current && !began) failure("No playable audio and video arrived.");
        }, 14000);
        return current;
    }

    function objectURL(data, type) {
        const url = URL.createObjectURL(new Blob([data], { type }));
        urls.push(url);
        return url;
    }

    function runDash() {
        const current = begin("dash.js");
        try {
            const copy = manifest.cloneNode(true);
            for (const element of copy.querySelectorAll("[sourceURL], [media]")) {
                const key = element.hasAttribute("sourceURL") ? "sourceURL" : "media";
                element.setAttribute(key, objectURL(bytes(element.getAttribute(key)), "video/mp4"));
            }
            const url = objectURL(new XMLSerializer().serializeToString(copy), "application/dash+xml");
            player = dashjs.MediaPlayer().create();
            player.on(dashjs.MediaPlayer.events.ERROR, event => {
                if (current === attempt) failure("Player error " + (event.error?.code ?? "unknown") + ".");
            });
            player.initialize(video, url, true);
        } catch {
            failure("Could not initialize the DASH player.");
        }
    }

    function runWebKit() {
        const current = begin("WebKit media source");
        try {
            const source = new Source();
            source.addEventListener("sourceopen", () => {
                if (current !== attempt) return;
                try {
                    const buffers = tracks.map(track => source.addSourceBuffer(track.codec));
                    let finished = 0;
                    for (const [index, track] of tracks.entries()) {
                        const buffer = buffers[index];
                        let position = 0;
                        function append() {
                            if (current !== attempt || source.readyState !== "open") return;
                            try {
                                if (position < track.segments.length) {
                                    buffer.appendBuffer(bytes(track.segments[position++]));
                                    return;
                                }
                                buffer.removeEventListener("updateend", append);
                                if (++finished === buffers.length) source.endOfStream();
                            } catch {
                                failure("Could not append a bundled DASH segment.");
                            }
                        }
                        buffer.addEventListener("error", () => {
                            if (current === attempt) failure("WebKit rejected a bundled DASH segment.");
                        });
                        buffer.addEventListener("updateend", append);
                        append();
                    }
                } catch {
                    failure("WebKit could not create an H.264 source buffer.");
                }
            }, { once: true });
            video.src = URL.createObjectURL(source);
            urls.push(video.src);
            video.play().catch(error => {
                if (current === attempt && error.name !== "AbortError" && !video.error) {
                    failure("WebKit rejected Play (" + error.name + ").");
                }
            });
        } catch {
            failure("Could not attach WebKit’s media source.");
        }
    }

    function testSeek() {
        if (!mode || !began || audioFailed) return;
        target = video.currentTime < 4 ? 5.1 : 1.1;
        reachedTarget = false;
        passed = false;
        clearTimeout(watchdog);
        status("seeking", "Seeking to " + target.toFixed(1) + " seconds…");
        const current = attempt;
        watchdog = setTimeout(() => {
            if (attempt === current && !passed) failure("Playback did not resume after the seek.");
        }, 7000);
        video.currentTime = target;
        video.play().catch(error => {
            if (attempt === current && error.name !== "AbortError") failure("Play failed after the seek.");
        });
    }

    video.addEventListener("seeked", () => {
        if (target !== null && Math.abs(video.currentTime - target) < 0.5) reachedTarget = true;
    });
    video.addEventListener("timeupdate", () => {
        if (!mode || label.dataset.state === "error") return;
        if (!began && video.currentTime >= 0.65) {
            began = true;
            clearTimeout(watchdog);
            seek.disabled = false;
            status("playing", "Playing. Listen for spoken digits, then tap Test seek.");
            if (fixture.autoplay) testSeek();
        }
        if (!passed && reachedTarget && target !== null && video.currentTime >= target + 0.4) {
            if (video.audioTracks && video.audioTracks.length === 0) {
                audioFailed = true;
                failure("Seek resumed, but WebKit reports no audio track.");
                return;
            }
            passed = true;
            clearTimeout(watchdog);
            const hasAudio = video.audioTracks?.length > 0 || video.webkitAudioDecodedByteCount > 0;
            status("passed", mode + " resumed after seeking to " + target.toFixed(1) + " seconds."
                + (hasAudio ? " Audio track detected." : " Check whether you hear digits."));
            run.disabled = false;
            retry.disabled = false;
        }
    });
    video.addEventListener("error", () => {
        if (video.error) failure("WebKit media error " + video.error.code + ".");
    });
    run.addEventListener("click", runDash);
    retry.addEventListener("click", runWebKit);
    seek.addEventListener("click", testSeek);
    status("ready", "Ready to test with " + Source.name + ".");
    if (fixture.autoplay) runDash();
})();
