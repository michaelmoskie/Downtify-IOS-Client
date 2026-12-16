# TestFlight 0.1.2 (22): what to test and test record

Source: `main` after merging `release/0.1.2-22` (tag `0.1.2-22`). Previous build: 0.1.2 (21).

## Build record

| Field | Value |
| --- | --- |
| Marketing version / build | 0.1.2 (22) |
| Included changes | #199 (catalog search trigger), #201 (On This Device grouping), #136 (rest of a library album), #163 (artwork disk cache), #202 (iAmp theme, balance, Search in every theme; PR #203) |
| Release notes | `release-notes/0.1.2-22.json`, `CHANGELOG.md` |

## What testers should try

1. **iAmp theme (#202).** In Settings, choose iAmp. Play a song and open Now Playing:
   - Check the LED clock, the spectrum analyzer (tap it to switch to the oscilloscope or turn it off), volume, balance and the transport buttons.
   - Use the EQ and PL buttons to show or hide the equalizer and playlist windows.
   - Drag the equalizer bands and try a preset.
   - In the playlist window, tap a song to select it, double-tap to play it, and try the ADD, REM, SEL and MISC menus.
   - Then look around the other screens.
2. **Balance.** In Settings → Playback, move Balance left and right with headphones on, then tap Center.
3. **Search (#199).** Short queries filter your library right away. The catalog search starts when you press Search or type more than three letters. Before you type, Search shows Browse tiles and suggestions in every theme.
4. **On This Device (#201).** Open Downloads → On This Device and switch between Songs, Artists, Albums and Playlists. Try it offline as well.
5. **Rest of an album (#136).** Open an album in your library that's missing some songs. Check "Rest of this album", Play Full Album and Add Missing.
6. **Saved covers (#163).** Browse some albums, then turn on Airplane Mode or relaunch the app. Covers you've seen should still appear.

## Known issues / not in this build
- iAmp: navigation bar titles and the More list keep the system font, and Greek text uses the system font.
- Automatic resume after another app's audio (#137) is unchanged.
- New translations are machine-assisted and not native-reviewed.

## Verification record

| Check | Result |
| --- | --- |
| Unit tests (`DowntifyTests`, 499, iPhone 17 simulator, iOS 27.0, signed) | Pass |
| iAmp, Redesign and catalog Now Playing UI tests | Pass (run on PR #203) |
| Localization parity | Pass, 804 keys across 9 locales |
| iAmp player, equalizer, playlist and Search | Checked by hand in the simulator and on an iPhone (debug build) |
| iPad, VoiceOver end to end, Reduce Motion | **Not checked** |
