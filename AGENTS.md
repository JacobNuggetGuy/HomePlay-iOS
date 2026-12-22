# HomePlay for iPhone

- Bump the iOS version once per completed change set, including bug fixes. Keep Info.plist, the in-app version, README and CHANGELOG.md in sync. Leave the separate Roku version alone.
- Work on a development branch. Keep BuildBox imports self-contained in src/ with a single Swift entry point. Do not commit tokens, certificates or signing profiles.
- Review the diff for regressions, playback lifecycle, data protection, accessibility, navigation and performance. Fix in-scope problems and report unrelated issues separately.
- Run scripts/check.sh and the relevant macOS build and simulator checks. Report old and new versions, implementation, review fixes, verification and any untested device flows.
