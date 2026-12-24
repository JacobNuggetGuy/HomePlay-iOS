# HomePlay for iPhone

## 1.3.7 DASH test 3 · Build 15

- Add a licensed AAC speech track alongside the bundled DASH video.
- Add a seek test for both dash.js and direct WebKit playback. Report when video resumes across segment boundaries and whether the media engine reports audio.

## 1.3.7 DASH test 2 · Build 14

- Start the isolated DASH test with an explicit tap and set a dedicated web origin.
- Add a direct WebKit media-source test for the same bundled sample and show which engine path reports a failure.

## 1.3.7 DASH test · Build 13

- Add a standalone, offline DASH playback experiment for a bundled, unencrypted test video.

## 1.3.6 · Build 12

- Package the existing iPhone sign-in and playback features in a fresh GitHub release build.

## 1.3.5 · Build 11

- Use the selected Invidious instance’s web player when direct startup fails and fallback is allowed. Keep the YouTube player and browser link available as separate choices.

## 1.3.4 · Build 10

- Verify what the Invidious HLS endpoint returns after playback fails. Reports distinguish HTTP errors, non-playlist responses and valid manifests.
- Correct stream labels and recover with the embedded YouTube player when direct startup fails and fallback is allowed. Preserve the playback report.

## 1.3.3 · Build 9

- Add **Playback details** with a copyable report of source lookups, failed media attempts and available iOS error codes. Reports omit credentials and signed stream URLs.

## 1.3.2 · Build 8

- Retry compatible direct links from Invidious when proxied media can’t start. Prefer combined MP4 for recordings and HLS for live streams.
- Time out stalled startup attempts and distinguish video lookup failures from media errors. Show the HTTP status when the player reports it.

## 1.3.1 · Build 7

- Keep unclassified Shorts out of Home using upload duration and the source’s Shorts metadata.
- Recover more views and upload times on search and channel cards. Show channel banners when available.
- Keep a single set of transport controls in either player and explain how to restore direct playback when a source falls back.

## 1.3.0 · Build 6

- Add Home filters for Shorts and for live and upcoming streams.
- Add a Live tab with suggested streams and topic filters.
- Add toolbar refresh, update the selected feed and report when the source has no new results.
- Add a brief HomePlay startup animation that respects Reduce Motion.

## 1.2.1 · Build 5

- Personalize Discover with rotating YouTube subscription uploads and related videos from recent HomePlay viewing.
- Fetch more results on refresh when public Discover repeats. Prefer unfamiliar videos and retain the last available feed during errors.
- Group Settings by purpose and move fullscreen and playback settings onto the direct player.

## 1.2.0 · Build 4

- Display YouTube channel identities and recent subscription uploads. Preserve Google API failure reasons.
- Introduce full-screen player navigation and native on-video controls for direct streams. Add optional Roku stream lookup.

## 1.1.1 · Build 3

- Bundle the public Google iOS client ID, verify the callback scheme in the IPA and separate Roku activation from iPhone sign-in.
- Preserve existing accounts and move manual setup into Advanced. See [owner setup](docs/v1.1.1.md).

## 1.1.0 · Build 2

- Unified transport controls, direct-stream preference, SponsorBlock status and in-player Roku setup.
- Optional read-only YouTube subscriptions through system OAuth and device Keychain.
- Individually colored accent and progress swatches. See [setup and limitations](docs/v1.1.0.md).

## 0.1.0 · Build 1

First standalone iOS port, based on Roku 0.48.26. No change to the Roku version.

- Native tab navigation with Home, Search, Following and Library.
- Embedded YouTube playback, optional Invidious streams, related videos, queues, chapters, resume, custom seek controls and local Roku handoff.
- Profile libraries, local reactions, optional Invidious subscriptions, feed and playlist browsing.
- Three dark themes, fifteen accent choices, ten bundled scrubber styles, PNG import and offline Bunny Hop.
- Source-only BuildBox ZIP, unsigned iPhone build and simulator launch check.

See [port notes](docs/PORT.md) for features that still differ from Roku.
