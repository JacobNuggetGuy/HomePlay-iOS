(function () {
    const video = document.querySelector("video");
    const label = document.querySelector("#status");
    let ready = false;
    function status(state, message) {
        label.dataset.state = state;
        label.textContent = message;
        window.webkit?.messageHandlers.dashExperiment.postMessage({ state, message });
    }

    // On iPhone, the managed media source is allowed with remote playback off.
    video.disableRemotePlayback = true;
    if (!window.ManagedMediaSource && !window.MediaSource) {
        status("unsupported", "This browser does not offer Media Source Extensions.");
        return;
    }

    try {
        // Every object URL is built from the bundled, unencrypted fixture.
        const manifest = new DOMParser().parseFromString(fixture.manifest, "application/xml");
        for (const [name, content] of Object.entries(fixture.segments)) {
            const bytes = Uint8Array.from(atob(content), c => c.charCodeAt(0));
            const source = URL.createObjectURL(new Blob([bytes], { type: "video/mp4" }));
            for (const element of manifest.querySelectorAll("[sourceURL], [media]")) {
                for (const key of ["sourceURL", "media"]) {
                    if (element.getAttribute(key) === name) element.setAttribute(key, source);
                }
            }
        }
        const xml = new XMLSerializer().serializeToString(manifest);
        const url = URL.createObjectURL(new Blob([xml], { type: "application/dash+xml" }));
        const player = dashjs.MediaPlayer().create();
        player.on(dashjs.MediaPlayer.events.ERROR, event => {
            status("error", "DASH playback error " + (event.error?.code ?? "unknown") + ".");
        });
        video.addEventListener("canplay", () => {
            if (!ready && label.dataset.state === "loading") status("ready", "Ready. Tap Play to test DASH.");
        });
        video.addEventListener("timeupdate", () => {
            if (!ready && video.currentTime >= 4.1) {
                ready = true;
                status("passed", "DASH played across all three segments.");
            }
        });
        video.addEventListener("error", () => {
            status("error", "The video could not play (media error " + (video.error?.code ?? "unknown") + ").");
        });
        player.initialize(video, url, false);
        if (fixture.autoplay) video.addEventListener("canplay", () => video.play().catch(() => {}), { once: true });
    } catch (error) {
        status("error", "Could not start the DASH player.");
    }
})();
