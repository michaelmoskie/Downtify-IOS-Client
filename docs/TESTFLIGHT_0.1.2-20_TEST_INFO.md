# TestFlight 0.1.2 (20): what to test and test record

Source: `release/0.1.2-20` plus the prep PR (build bump, notes). Previous build: 0.1.2 (19).

## Build record

| Field | Value |
| --- | --- |
| Marketing version / build | 0.1.2 (20) |
| Source | `release/0.1.2-20` (tag `0.1.2-20` after upload) |
| Included PRs | everything in build 19, plus share-a-song |
| Release notes | `release-notes/0.1.2-20.json`, `CHANGELOG.md` |

## What testers should try

0. **Share a song (new in 20).** In a song's menu and in Now Playing tap Share and send the link to a friend on the same server. Tapping it should open Downtify and play that song, also when the app was closed. On a different server or for a song not in the library, expect an alert. Tap the link in Safari or Notes if a chat app doesn't make `downtify://` links tappable.
1. **Server setup errors (#129/#130/#132).** Enter a wrong address, a wrong port, an HTTP address that needs consent, a bad pairing code. Each should give a specific message, and "Copy details" should copy text without your server address. Paste a pairing link or `music.example.com`-style address, and tap the new Paste button. Scan a QR code that points to an address your phone can't reach: expect an explanation.
2. **Playback retry (#141).** Play a song, then turn on airplane mode mid-song, wait, turn it off. Expect playback to retry (about 2 s, 5 s, 15 s) and resume once the network is back; pausing cancels it.
3. **Now Playing pages (#135).** Open Now Playing, tap the album or artist, and confirm play/pause and next stay on screen at the bottom.
4. **Offline library (#139).** With airplane mode on, pull to refresh the library. It should fail quickly with no repeated attempts, and sync normally once you're online.
5. **Download storage (#128).** Delete downloads, then check Settings storage usage matches the Downloads list.
6. **Crossfade (#120).** Turn on crossfade with two tracks; the first should not cut out early.
7. **About page and German (#115).** Settings > About shows "What's new in this build" in your language. **German:** Set the phone language to German; check Start, Library, Search, Settings and the setup error messages. Report wrong or awkward wording.

## Known issues / not in this build
- #125 (edit playlists): waiting on reporter data.
- #137 (resume after interruption) and #42 (background battery): need a device repro, not addressed.
- #70 CarPlay: out of scope.
- #122 custom headers: design note only, no feature.
- All non-English translations added in this build (German, plus the 51 previously missing strings and the About notes in every locale) are machine-assisted and not native-reviewed. The localization parity script now passes for all 9 locales.
- Two fixture UI tests already fail on the base: `testRedesignThemeNavigation` and `SimilarUITests.testExtensionDoesNotInterruptPlayback` ("first page never loaded").

## Verification record

| Check | Result |
| --- | --- |
| Unit tests (454, iPhone 18 Pro simulator) | Pass |
| Release build omits debug harness (`scripts/verify_release_omits_debug_hooks.sh Release`) | Pass |
| Fixture UI tests (29, iPhone 18 Pro simulator) | 26 pass, 2 skipped, 1 test fails with 3 assertion failures: `testRedesignThemeNavigation` and `SimilarUITests.testExtensionDoesNotInterruptPlayback` fail identically on the pre-change base (`fdab645`), so neither comes from this build; both still need a fix |
| Localization parity (`scripts/check_localization_parity.py`) | Pass, 731 keys across 9 locales |
| Simulator checks | #135 transport bar, #141 retry, #139 offline fetch, #115 German confirmed |
| Physical device smoke test | **Not done.** No hardware was used for this build; sign-in, library sync, playback and offline playback on a real iPhone remain unverified. #128 was verified by unit test only (the harness wipes the offline folder on launch). |
