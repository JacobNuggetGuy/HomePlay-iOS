<p align="center">
  <img src="docs/cover.png" alt="HomePlay for iPhone. Illustration of a sunset, bunny scrubber and four-tab navigation." width="100%">
</p>

<h1 align="center">HomePlay for iPhone</h1>

<p align="center">
  <a href="https://github.com/JacobNuggetGuy/HomePlay-iOS/actions/workflows/build-ipa.yml"><img alt="Build IPA" src="https://github.com/JacobNuggetGuy/HomePlay-iOS/actions/workflows/build-ipa.yml/badge.svg?branch=main"></a>
  <img alt="iOS 17 or later" src="https://img.shields.io/badge/iOS-17%2B-142633?logo=apple">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-native-142633?logo=swift">
  <a href="LICENSE"><img alt="AGPL 3.0" src="https://img.shields.io/badge/license-AGPL--3.0-70ead7"></a>
</p>

<p align="center">
  <b>A familiar video library, built for your pocket.</b><br>
  <a href="#install-with-buildbox">Install</a> · <a href="#make-it-yours">Make it yours</a> · <a href="docs/PORT.md">Roku comparison</a> · <a href="CHANGELOG.md">What's new</a>
</p>

HomePlay brings the [Roku project](https://github.com/JacobNuggetGuy/HomePlay) to iPhone with native SwiftUI navigation, custom playback controls and a library for each person who uses the phone. Built against the iOS 26 SDK, the system tab bar adopts Liquid Glass on iOS 26. Older phones use their native tab bar.

**1.3.7 · DASH prerelease.** This is an independent client. Public feeds and embedded playback depend on YouTube availability. Read the [compatibility notes](docs/PORT.md) before installing.

| Home | Search | Following | Library |
| --- | --- | --- | --- |
| Pick the order of your shelves and pick up an unfinished video. | Find a creator, filter by type or paste a link. | Keep up with channels locally or connect Invidious. | Organize bookmarks, Watch Later, queues and personal playlists. |

## Install with BuildBox

**From this repo** · On your iPhone, sign in to GitHub and open [Build IPA](https://github.com/JacobNuggetGuy/HomePlay-iOS/actions/workflows/build-ipa.yml). Choose a successful **main** run, or use **Run workflow** on main to build your own copy.

1. Under **Artifacts**, download **app-ipa**. Open the downloaded ZIP in Files to extract `HomePlay-unsigned.ipa`.
2. In [BuildBox](https://github.com/mikevillarroel/buildbox-ios), open **Sign → Import IPA** and choose that IPA.
3. Use your own signing identity and compatible provisioning profile, then sign and install. Keep the same bundle ID and identity for updates.

**Compile in BuildBox instead** · Download **buildbox-source** from the same run. Unzip the outer GitHub artifact once. Import the inner `HomePlay-source.zip` in **Compile**, then sign the result. This archive contains just the Swift files. Importing the entire repository would also compile the test runner. BuildBox may generate its own bundle ID, icon, version and privacy declarations. Use the repository build for HomePlay branding, landscape support and local Roku access.

Keep certificates, profiles and passwords on your device. This repo needs no signing secrets.

## Make it yours

| Try this | Where to find it |
| --- | --- |
| Turn the progress marker into a bunny, a moon or your own PNG | Profile → Progress bar |
| Adjust the played and remaining colors, thickness and marker size | Drag the live preview in Progress bar |
| Change your accent or switch to OLED black | Profile → Appearance |
| Build a playlist | Library → Create playlist, then use a video's options menu |
| Switch people without mixing histories | Profile → local profile name |
| Send a video to the TV | Profile → Video source & Roku, then the TV button in the player |
| Jump over obstacles offline | Profile → Bunny Hop or the bottom of Home |

## Playback and privacy

- **[1.3.7 DASH test 2](docs/v1.3.7-dash.2.md)** adds a second offline test path to distinguish a dash.js failure from a WebKit media-source failure.
- **Built-in source** uses public metadata and the YouTube iframe player inside a nonpersistent web view. Additional HomePlay controls expand below the video. YouTube restrictions and advertising still apply. Availability can change. YouTube receives playback, image and metadata requests.
- **Optional Invidious** uses an HTTPS instance you trust. AVKit plays compatible muxed MP4 or HLS streams when supplied. Otherwise HomePlay can use the YouTube embed. A connected Invidious API token stays in the device Keychain. See [Google setup](docs/google.md) for separate read-only Google subscription access.
- **Your library** lives in Application Support. Reactions stay local. The app sends subscriptions to Invidious only when connected. Optional SponsorBlock requests include a video ID. Local Roku control uses HTTP on your trusted LAN.
- No analytics SDK, cloud account requirement, bundled API keys or third-party Swift dependencies.

## Develop

```sh
scripts/check.sh       # Swift 6.2, Linux or macOS
scripts/build.sh       # macOS and Xcode 26, unsigned iPhone IPA + source ZIP
scripts/simulator.sh   # macOS with an installed iPhone simulator
```

The build uses Apple's command-line tools directly, following the [BuildBox compilation model](https://github.com/mikevillarroel/buildbox-ios/releases/tag/v2.0.0). The Actions workflow also captures a simulator launch screenshot. See [architecture and testing](docs/PORT.md) for the implementation map and device checklist.

## Credits

Adapted from HomePlay for Roku 0.48.26 and [Playlet](https://github.com/iBicha/playlet) by iBicha and contributors. HomePlay mark, palette, scrubber assets, Bunny Hop behavior and service conventions come from the Roku project. Thanks to [Invidious](https://invidious.io/), [SponsorBlock](https://sponsor.ajay.app/) and [BuildBox](https://github.com/mikevillarroel/buildbox-ios). Distributed under the [GNU Affero General Public License v3.0](LICENSE). Retain the notices and provide the corresponding source when distributing builds.

HomePlay is independent of YouTube, Google, Apple and Roku. The banner is original concept artwork.
