(() => {
    const video = document.querySelector("video");
    const label = document.querySelector("#status");
    const run = document.querySelector("#run");
    const retry = document.querySelector("#retry");
    const manifest = new DOMParser().parseFromString(fixture.manifest, "application/xml");
    const representation = manifest.querySelector("Representation");
    const codec = representation
        ? representation.getAttribute("mimeType") + '; codecs="' + representation.getAttribute("codecs") + '"'
        : null;
    let mediaSource;
    let player;
    let mode;
    let attempt = 0;
    let passed = false;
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
    video.muted = true;

    const Source = window.ManagedMediaSource || window.MediaSource;
    const support = Source && codec && Source.isTypeSupported(codec);
    if (!support) {
        status("unsupported", !Source
            ? "WebKit has no Media Source Extensions here."
            : "WebKit does not support the test clip’s H.264 profile through Media Source Extensions.");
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
        clearTimeout(watchdog);
        status("loading", "Starting " + mode + "…");
        run.disabled = true;
        retry.disabled = true;
        const current = ++attempt;
        watchdog = setTimeout(() => {
            if (attempt === current && !passed) failure("Playback did not reach the third segment.");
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
            mediaSource = new Source();
            const source = mediaSource;
            source.addEventListener("sourceopen", () => {
                if (current !== attempt) return;
                try {
                    const buffer = source.addSourceBuffer(codec);
                    const init = representation.querySelector("Initialization").getAttribute("sourceURL");
                    const names = [init, ...Array.from(representation.querySelectorAll("SegmentURL"), node => node.getAttribute("media"))];
                    let position = 0;
                    function append() {
                        if (current !== attempt || source.readyState !== "open") return;
                        try {
                            if (position < names.length) {
                                buffer.appendBuffer(bytes(names[position++]));
                            } else {
                                source.endOfStream();
                            }
                        } catch {
                            failure("Could not append a bundled DASH segment.");
                        }
                    }
                    buffer.addEventListener("error", () => {
                        if (current === attempt) failure("WebKit rejected a bundled DASH segment.");
                    });
                    buffer.addEventListener("updateend", append);
                    append();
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

    video.addEventListener("timeupdate", () => {
        if (!passed && mode && video.currentTime >= 4.1) {
            passed = true;
            clearTimeout(watchdog);
            status("passed", mode + " played across all three segments.");
            run.disabled = false;
            retry.disabled = false;
        }
    });
    video.addEventListener("error", () => {
        if (video.error) failure("WebKit media error " + video.error.code + ".");
    });
    run.addEventListener("click", runDash);
    retry.addEventListener("click", runWebKit);
    status("ready", "Ready to test with " + Source.name + ".");
    if (fixture.autoplay) runDash();
})();
