# TestFlight 0.1.2 (21): what to test and test record

Source: `main` after merging `release/0.1.2-21` (tag `0.1.2-21`). Previous build: 0.1.2 (20).

## Build record

| Field | Value |
| --- | --- |
| Marketing version / build | 0.1.2 (21) |
| Included PRs | #177-#191 (Search, mini player and Redesign screens), #193-#197 (bug fixes and notes) |
| Release notes | `release-notes/0.1.2-21.json`, `CHANGELOG.md` |

## What testers should try

1. **Podcasts on iPad (#161).** Open Podcasts from the tab bar. It should load without crashing. On iPhone, open it from More.
2. **Play after an interruption (#159, #137).** Play a song, take a call or play a video in another app, come back and tap Play.
3. **Mini player.** Swipe left or right to change songs.
4. **Redesign theme.** Choose it in Settings and check Search, album, playlist and artist pages, Downloads, Your Library's Downloaded filter, sign-in and Settings.
5. **Search.** Start a Similar search from the keyboard.
6. **Lyrics and loading (#123, #126).** Adjust lyric timing, and open an album in Search while it loads.

## Known issues / not in this build
- Automatic resume after another app's audio (#137) is unchanged.
- Library title overlapping the search field (#158): not reproduced, not fixed.
- #42, #98, #125, #162: waiting on device measurement or reporter information.
- New translations are machine-assisted and not native-reviewed.

## Verification record

| Check | Result |
| --- | --- |
| Unit tests (466, iPhone 17 simulator, iOS 27.0) | Pass |
| `DebugHarnessUITests` | 14 pass (run before the release-prep string and About changes) |
| `LyricsUITests` | 9 pass, 1 skipped (needs a staging server). `testModePickerSwitchesBetweenSyncedAndStatic` failed once and passed on rerun |
| `SimilarUITests` | 5 pass |
| Localization parity | Pass, 771 keys across 9 locales |
| Release build omits debug harness | Pass |
| #161 crash | Reproduced and confirmed fixed on an iPadOS 18.6 simulator |
| Physical device smoke test | **Not done** |
