# From Roku to iPhone

The reference checkout was HomePlay 0.48.26, commit `150ce512` on `homeplay-library`. Its changelog lists 0.46.0 but no 0.46.26. This repository starts its own release line at 0.1.0. It does not modify the Roku application, include the discontinued music tab or transfer existing Roku credentials.

## Behavior map

| Area | iPhone implementation | Differences and limits |
| --- | --- | --- |
| Navigation | Home, Search, Following and Library in a system TabView. Each tab has its own navigation stack. The profile button opens Settings. | Liquid Glass is supplied by iOS 26 with a modern SDK. Roku focus, keyboard and TV remote hints become touch, native text entry and VoiceOver actions. |
| Home | Reorder or hide seven shelves, pull to refresh, filter by topic, keep up to 90 recent feed IDs and prefer unseen items. Discover can request another page three cards before the end. | Feed order and freshness depend on upstream results. Up to 100 items per paginated shelf. No claim of Google personalization. |
| Search | Video, creator and playlist filters, sort by relevance, date or views, local suggestions and pasted links. Exact creator matches can promote the latest three videos. | Up to 200 results. Public metadata uses an unofficial interface that can change. The server must implement a filter for it to work. |
| Following | Local channel list, YouTube channel identity and subscription uploads, or a connected Invidious feed. | Up to three uploads per channel for the first ten local follows. All followed channels remain accessible. Latest and Popular sorting is offered on Invidious channels. |
| Library | Bookmarks, Watch Later, playlists, queue, reactions, search history and watch history. Save from a card menu or the player. | Local data stays per profile. Queue and previous-video stack are session-only. No import of Roku registry data. |
| Playback | Embedded YouTube player or AVPlayer for HLS and muxed MP4 from Invidious or an open HomePlay Roku app. Speed, jump, replay, queue, up next, related videos, channel links, descriptions and chapter recognition from timestamps. | HomePlay supplies controls. YouTube restrictions still apply. Speed, captions, audio options and native picture in picture depend on provider, stream and OS. No DASH-only track assembly, DRM workaround, downloading or guaranteed background playback. |
| Resume | Ten-second checkpoints, pause and exit. Keep up to 200 history entries and display up to 16 resume points. | Skip live video, clips of 30 seconds or less, the first ten seconds and final five seconds. Playlists and explicit queues advance even with recommendation autoplay off. |
| Personalization | Fifteen accents, three themes, reduced filter motion, live scrubber preview, 2–16 pt thickness, 14–60 pt icons, ten styles and a custom PNG. | Files replaces the Roku phone pairing step. A single PNG is limited to 1 MiB and 1024 × 1024, reduced to a 180 px thumbnail before saving. Resetting the style retains the imported image for reuse. |
| Extras | Optional SponsorBlock sponsor skipping on native streams, send or queue a video on HomePlay for Roku, and a touch version of Bunny Hop. | No TV-code pairing, phone-hosted remote server, synced YouTube reactions. No notification bell. |
| Accounts | Local profile switching and optional Invidious API token connection over HTTPS. | Token must be issued by the selected server. Follow and unfollow affect the connected Invidious account. Feed and playlist access are read-only. History, reactions, custom playlists and preferences remain local. |

## Connections

See [Google publishing](google.md) to configure Google sign-in once per build. Create an iOS OAuth client in Google Cloud for the signed bundle ID (default `com.jacobnuggetguy.homeplay`), enable YouTube Data API v3 and add your Google account as a consent-screen test user if required. HomePlay uses the system browser with PKCE, requests youtube.readonly, and stores the refresh token separately in device-only Keychain. Disconnect in Settings to delete it. Revoke permissions in Google Account to invalidate the grant.

The default path requires no credentials. Public browse, search and related metadata follow the Playlet web-client request conventions. YouTube can return different response layouts, throttle traffic or decline to embed a video. The **Open in YouTube** link remains available. External servers are optional.

To connect an Invidious server, enter its base HTTPS URL under **Video source & Roku**. Use the server root without `/api/v1`. Save, then choose **Invidious account** to supply an existing API token. Access requires GET on subscriptions, feed and playlists including playlist details, plus POST and DELETE on subscriptions for changes. HomePlay validates the subscription list before saving a profile-specific token in device-only Keychain storage. Authenticated requests reject redirects. Disconnect locally before revoking a token on the server.

For local playback handoff, open HomePlay on the Roku and enter its private IPv4 address and port as shown on Remote. The app submits a video ID, author, title and current timestamp to the same queue endpoints as the web remote. It never sends the Invidious token to the TV. The endpoint lacks transport encryption and device authentication. Use a trusted LAN only. BuildBox templates that omit the local-network usage declaration hide this option.

## Source map

- `src/Core.swift` defines profile storage models, resume rules, ordering, timestamps, links and game logic.
- `src/Catalog.swift` normalizes the two service formats into one set of entries, pages and playback details. Network requests run asynchronously.
- `src/HomePlay.swift`, `Browse.swift` and `Library.swift` contain app state, shared cards, navigation, settings and the library. Profile writes are debounced and atomic.
- `src/Account.swift` owns Keychain and authenticated Invidious requests.
- `src/Playback.swift` and `PlayerSheet.swift` manage WebKit, AVKit and the queue. `Progress.swift` and `Scrubbers.swift` share the settings preview and player rail.
- `scripts/` runs core checks, packages the device build and smoke-tests the simulator. `Tests/` stays outside the BuildBox source archive.

## Device checklist

1. Sign and install the IPA with BuildBox. Launch on iOS 17 and iOS 26. Check the tab bar, text scaling, VoiceOver, portrait and landscape.
2. Load Home, change topic and section order, page through results, search for a creator and try a copied video link.
3. Test an embeddable video, a denied embed, a native MP4 and a live HLS stream. Check caption availability, speed changes, seeking, end-of-video behavior, minimization, interruption and retry.
4. Save to Watch Later, add to a playlist, quit partway through playback and relaunch. Switch profiles and verify that libraries, custom icons and credentials stay separate.
5. Import a transparent PNG, cancel a replacement, reject an oversized image, restart and reset. Try Bunny Hop with networking disabled.
6. Connect a test Invidious account and verify subscription actions, revoked-token errors and disconnect. Send and queue a video on a Roku over trusted Wi-Fi.

A successful simulator job checks launch and process survival. It does not exercise these interactions.
