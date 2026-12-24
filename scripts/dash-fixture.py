#!/usr/bin/env python3
"""Create the self-contained web player used only by the DASH experiment."""
import base64
import json
from pathlib import Path
import sys

assets = Path(__file__).resolve().parent.parent / "assets" / "DASHExperiment"
fixture = {
    "manifest": (assets / "sample.mpd").read_text(),
    "segments": {
        segment.name: base64.b64encode(segment.read_bytes()).decode("ascii")
        for segment in sorted(assets.glob("*.m4s"))
    },
    "autoplay": False,
}
script = (assets / "dash.min.js").read_text().split("//# sourceMappingURL=")[0]
player = (assets / "demo.js").read_text()
payload = json.dumps(fixture, separators=(",", ":")).replace("<", "\\u003c")
html = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src blob:; media-src blob:">
<title>HomePlay DASH experiment</title>
<style>
body {{margin:0;background:#0e1520;color:#fff;font:16px system-ui,sans-serif}}
video {{display:block;width:100%;aspect-ratio:16/9;background:#000}}
p {{margin:.75rem .9rem}}
button {{margin:.2rem .4rem .6rem .8rem;min-height:44px;font:inherit}}
</style></head><body>
<video playsinline controls disableremoteplayback x-webkit-airplay="deny" aria-label="DASH sample with spoken digits"></video>
<p id="status" data-state="loading" role="status">Loading the DASH sample…</p>
<button id="run" type="button">Start DASH test</button>
<button id="retry" type="button">Test WebKit directly</button>
<button id="seek" type="button" disabled>Test seek</button>
<script>{script}</script><script>const fixture = {payload};\n{player}</script>
</body></html>"""
Path(sys.argv[1]).write_text(html)
