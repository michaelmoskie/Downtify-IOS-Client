# Changelog

Historical record of Downtify iOS releases (version 0.1.2), newest first. Each build lists the user-facing notes shipped to TestFlight (from `release-notes/`), followed by the notable changes behind them. Issue numbers refer to the project issue tracker.

Builds 0.1.2-7 and earlier predate the curated release notes; their entries are reconstructed from git history.

## 0.1.2 (22) — 2026-12-15

Release notes:
- New iAmp theme: a classic desktop-player look with an LED clock, a live spectrum analyzer, an equalizer window and a playlist window
- Balance: shift playback left or right in Settings → Playback
- Search looks the same in every theme, with Browse tiles, suggestions and cover art
- Catalog search starts when you press Search or type more than three letters
- On This Device can be browsed by artist, album and playlist
- Library albums show the rest of the album, with Play Full Album and Add Missing
- Covers you've seen are saved, so they appear again offline and after a restart

Changes:
- iAmp bundled theme (`themes/iamp.json`), the `"iamp"` screen style and `iamp…` named colors; bundled Pixelify Sans and DSEG7 Classic fonts (OFL). Now Playing is a classic main window with stacked equalizer and playlist windows (#202; PR #203)
- Spectrum analysis of the played audio (FFT on the audio tap, only while a visualizer is on screen) and a constant-power balance control saved with playback settings (#202; PR #203)
- Search uses the redesigned layout in every theme; the `search` screen style no longer changes anything (PR #203)
- Server catalog search waits for Search or more than three letters or digits; shorter queries cancel a search in flight. Library results still filter on every keystroke (#199)
- On This Device groups downloads into Songs, Artists, Albums and Playlists from synced metadata, with Unknown groups and cached playlist membership for offline use. Each song is still stored once (#201)
- Library album pages load the full catalog album: "Rest of this album", Play Full Album and Add Missing, with stronger catalog-to-library track matching (#136)
- Bounded on-disk artwork cache (150 MB, 5,000 images, per server) for library, catalog, chart, podcast and Lock Screen covers; cleared with the app cache (#163)

Contributors:
- Michael Moskie (@michaelmoskie)

## 0.1.2 (21) — 2026-12-12

Release notes:
- Swipe the mini player left or right to change songs
- Artwork tints now follow the cover's main color
- A Similar search can now be started from the keyboard
- Redesign theme: a new teal color replaces the green
- Redesign theme: Search shows cover art, song recommendations and suggestion shelves
- Redesign theme: the mini player takes its color from the cover and has a like button
- Redesign theme: album, playlist and artist pages have new headers
- Redesign theme: Downloads has a new look, and Your Library can show only downloaded music
- Redesign theme: signing in takes two steps, and Settings shows your account
- Redesign theme: Downloads is on Home, and pages from the menu open in the current tab
- Fixed: opening Podcasts could crash on iPad or stay on "Checking connection"
- Fixed: Play could do nothing after another app or a call interrupted playback
- Fixed: loading indicators in Search are centered
- Fixed: the lyrics timing value no longer wraps

Changes:
- Cover-hue artwork tints, cover art, recommendations and suggestion shelves in Search, Similar keyboard submit and new Browse tiles (#170, #166, #167, #164, #165; PRs #177-#181)
- Mini player swipe, cover-tinted card and like button (#168, #169; PRs #182, #183)
- Collection headers, Downloads, two-step sign-in, Settings account, Downloaded filter and on-device marks, drawer and Home navigation (#171-#176; PRs #184-#189)
- Redesign theme colors changed from green to teal; saved copies of the earlier bundled theme are upgraded and edited themes are left alone (PR #190)
- UI test fixes, animations off in the test harness and `scripts/test_fast.sh` (PRs #189, #191)
- Lyrics offset no longer wraps (#123; PR #193)
- Search album and artist loading indicators are centered (#126; PR #194)
- iPad navigation bar crash when opening Podcasts (#161; PR #195)
- Play recovers when iOS never reports the end of an interruption (#159, #137; PR #196). Automatic resume after another app's audio is unchanged.

Not in this build: the Now Playing layout and server-down banner from #88.

Contributors:
- Ahmet Yunus BAYRAM (@AhmetYunusBAYRAM): the features above are ported from their redesign in #88
- Michael Moskie (@michaelmoskie)
- David "kinkshaming" Mann (@kinkshaming): localization

## 0.1.2 (20) — 2026-12-05

Release notes:
- Share a song: tap Share in a song's menu or in Now Playing, and a friend on your server can tap the link to open the app and play it
- Server setup now shows a specific, plain-language reason when it can't connect, and a Copy details button for bug reports
- Paste a pairing link or a browser-style address (including https upgrades) straight into the server field, or tap the new Paste button
- Scanning a QR code that points to an address your phone can't reach now tells you so
- Playback that stops because the connection dropped now retries by itself and resumes when you're back online
- Album and artist pages opened from Now Playing keep play/pause and next controls on screen
- The library no longer hammers your server with retries while you're offline
- Songs no longer leave behind hidden download files that count toward storage
- Crossfade releases the old song only after the next one reaches full volume
- German is back, including the new connection messages (translations are still being reviewed)

Changes:
- Share a song: new `downtify://track?sid=<serverID>&id=<trackID>` link, a Share action in the library song menu, search menu and Now Playing, and an app-level handler that plays the linked song once signed in to the same server (wrong server or missing song shows an alert); the scheme is registered in Info.plist
- Everything in build 19, unchanged

Not in this build: #125 (waiting on reporter data), #137 and #42 (need on-device repro), CarPlay (#70).

Contributors:
- Michael Moskie (@michaelmoskie)

## 0.1.2 (19) — 2026-12-04

Release notes:
- Server setup now shows a specific, plain-language reason when it can't connect, and a Copy details button for bug reports
- Paste a pairing link or a browser-style address (including https upgrades) straight into the server field, or tap the new Paste button
- Scanning a QR code that points to an address your phone can't reach now tells you so
- Playback that stops because the connection dropped now retries by itself and resumes when you're back online
- Album and artist pages opened from Now Playing keep play/pause and next controls on screen
- The library no longer hammers your server with retries while you're offline
- Songs no longer leave behind hidden download files that count toward storage
- Crossfade releases the old song only after the next one reaches full volume
- German is back, including the new connection messages (translations are still being reviewed)

Changes:
- Specific, localized setup errors, Copy details, Paste button, pasted-link parsing, same-host https upgrade for the unauthenticated probe, reworded redirect error, and unreachable-QR-address explanation (#129, #130, #132; PRs #142-#147)
- Retry network-failed playback after 2 s, 5 s and 15 s, only while the network path is available; pausing or a successful position update resets it. Podcasts are excluded (#141, PR #148)
- On opening the download store, delete offline media files that no download record refers to (#128, PR #149)
- Pin a transport bar (play/pause, next, retry) to album and artist pages inside Now Playing (#135, PR #150)
- Skip library fetch retries while the network path is unsatisfied (#139, PR #151)
- Restore German (de.lproj) and translate the 21 connection-error strings added since it was removed (#115, PR #152)
- Fade fix: release the faded song only once the next reaches full volume (#120, PR #121)
- Design note for custom request headers, docs only (#122, PR #153)
- Localize the About page release notes in all 9 locales, translate the 51 previously missing strings (equalizer, autoplay, Discover, themes) and wrap the autoplay ternary in String(localized:); the parity script now also checks the newest release notes; README lists languages and the new setup features

Not in this build: #125 (waiting on reporter data), #137 and #42 (need on-device repro), CarPlay (#70).

Contributors:
- Michael Moskie (@michaelmoskie)

## 0.1.2 (18) — 2026-11-30

Release notes:
- Connect to your own server over HTTP using any hostname, not only IP addresses and .local names
- If your server's HTTPS certificate isn't trusted, the app now tells you why and how to trust it
- Thank you to the testers who reported and verified these server connection fixes

Changes:
- Allow HTTP to user-hosted servers on any hostname: App Transport Security previously blocked http:// servers on normal hostnames (NSURLErrorDomain -1022) before any request was sent, so sign-in showed "Could not reach this server". HTTP still needs your consent before credentials are sent, and a blocked insecure connection now has its own message (#103, #109)
- Explain HTTPS failures: an untrusted, self-signed, expired or not-yet-valid certificate shows how to install and fully trust its certificate authority, and a failed secure connection suggests checking the port or using http:// (#103, #114)
- Contract tests for the App Transport Security settings and the new connection errors (#103)

Released from #119.

Contributors:
- Michael Moskie (@michaelmoskie)

Testers:
- michivonah (@michivonah): reported #103 and confirmed builds 16 and 17 sign in over HTTP with a hostname, by pairing code and QR code
- kinkshaming (@kinkshaming): verified #103 behind their own reverse proxy, found that self-hosted HTTPS still failed, and confirmed the certificate guidance in build 17

## 0.1.2 (15) — 2026-11-26

Release notes:
- Tap a downloaded song to play it right away
- Add a catalog song to your library straight from Now Playing
- Shuffle your whole library with Shuffle Library
- On iPad, Now Playing opens beside your library in wide windows

Changes:
- Play a ready download by tapping its row; its separate actions menu keeps Play and device-management controls (#97)
- Request Add to Library for eligible catalog songs directly from Now Playing; show request status and enable library-dependent actions after library sync confirms the song (#100)
- Localize the new Now Playing library-request messages and add fixture coverage for Downloads row playback and library-request states (#97, #100)
- Tap Shuffle Library to play the full music library in random order from either theme. Now Playing shows Shuffle as on, and turning it off keeps the current song playing (#104)
- On iPad, open Now Playing beside the app in wide windows so you can browse while controlling playback; narrow windows use a sheet (#99)

Released from #106.

Contributors:
- Michael Moskie (@michaelmoskie)

## 0.1.2 (14) — 2026-11-25

Release notes:
- Choose a theme in Settings › Appearance: Original, Redesign, or one you import from Files
- Shape the sound with a six-band Equalizer and 20 presets in Settings › Playback
- Autoplay keeps the music going with similar songs when your queue ends
- Crossfade blends each song into the next, up to 12 seconds
- Home can show a Discover card, your artists, and songs downloaded to this device

Changes:
- Runtime themes: data-only JSON themes for colors, card shape and spacing, shelf layout, navigation, font and per-screen layouts, with bundled Original and Redesign themes and import/export from Files; Settings › Appearance splits into Color mode and Theme, and invalid files are rejected without changing the current theme (#89)
- Redesigned screen styles a theme can switch on per screen: drawer navigation with a profile menu, inline profile header, quick-access tiles, a combined library list with filter chips, album and playlist pages tinted from the artwork, a redesigned Now Playing and compact mini player, and chips for Search and Discover (#89)
- Six-band Equalizer (60 Hz–15 kHz, ±12 dB) with a draggable curve and 20 presets, applied in the existing audio tap together with loudness normalization; not applied over AirPlay. Every color follows the theme, with optional equalizer accent, handle and grid colors; fixes white handles that were invisible on the light-mode card (#90, ported from #88)
- Autoplay (on by default): when the last song in the queue starts, similar songs are fetched and appended so playback continues; skipped with repeat, podcasts, or when off, and library-only servers use library songs only (#91, ported from #88)
- Crossfade (0–12 s, off by default) with equal-power fades; consecutive tracks of one album stay gapless and very short songs are not overlapped (#91, ported from #88)
- Autoplay and Crossfade controls follow the theme; Now Playing › Up Next says when Autoplay will continue, and the Play Queue gets an Autoplay card with a switch (#91)
- Covers only a few pixels wide fall back to the artwork placeholder (#91, ported from #88)
- Home sections from #88: a Discover card that opens For You, a Your artists shelf, and a Downloaded to this device card with a play button; themes can order or hide them with new optional homeSections keys, and older theme files show all three (#92)
- Real-audio tests: tones rendered through the playback audio tap check equalizer boosts, cuts, bypass and live changes; the real playback engine is checked for crossfade overlap and release; end-to-end tests cover crossfade and Autoplay with the real engine and controller (#91)
- Theme authoring guide (docs/RUNTIME_THEMES.md) with example themes and a test that keeps them valid; theme tests for equalizer colors and Home sections (#90, #92, #93)
- Turkish translations for the Equalizer, Autoplay, Crossfade and Home text; theme settings text and other languages show English for now (#90, #91, #92)

Released from #95.

Contributors:
- Ahmet Yunus BAYRAM (@AhmetYunusBAYRAM), first contribution: the Equalizer, Autoplay, Crossfade and Home sections come from their redesign in #88
- Michael Moskie (@michaelmoskie)

## 0.1.2 (13) — 2026-11-24

Release notes:
- Translate lyrics into your device's language on iOS 18 and later
- Dragging songs in Up Next now moves them smoothly and drops them exactly where you let go
- More of the app is translated in every supported language

Changes:
- Translate lyrics into the device language on iOS 18 and later, with a toggle back to the original; the choice is remembered, and iOS 17 is unchanged (#74)
- Localize the lyrics translation strings in all locales (#74)
- Fix queue reorder drop placement: drag location and row frames were measured in different coordinate spaces, so drops resolved to the first slot (#84)
- The dragged queue row lifts and follows the finger while other rows slide aside to open a gap; the drop commits exactly what is shown, and Reduce Motion drops the spring (#84)
- Clear queue drag state when the gesture is cancelled or the queue changes mid-drag, so scrolling no longer stays locked (#84)
- Add a close button to the network debug overlay; add unit tests for lyrics translation and queue drag placement, and a drag-down queue UI test in the check script (#74, #84)

## 0.1.2 (12) — 2026-11-21

Release notes:
- Add songs to the front of your queue with Play next, and drag upcoming songs to reorder them
- Tap a synced lyric line in Now Playing to jump to it, and switch between synced and plain lyrics
- Similar keeps loading more songs as you scroll
- Rows near the bottom of screens no longer hide behind the player
- More of the app is translated in every supported language

Changes:
- Add Play next to Library and catalog song menus, inserting songs at the front of the upcoming queue (#67)
- Reorder upcoming queue songs with left-side drag handles and an insertion indicator; VoiceOver gets Move up / Move down actions (#68)
- Localize Play next and queue reorder strings in all locales (#67, #68)
- Keep bottom rows clear of the playback dock, including at accessibility text sizes, on More, About, admin Trash, podcast lists and catalog artist/album pages (#45)
- Extend the debug harness with configurable fixture tracks and a queue order probe; add simulator UI tests, docs and check-script scenarios for Play next and queue reorder
- Tap a timed lyric line in Now Playing to seek to it, switch between synced and static lyrics when both exist, and reset a track's saved lyric timing in one tap; lyrics requests now use the app transport so debug fixtures and staging guards apply (#71)
- Similar results load more as you near the end of the list, seeded from unused recent results, with duplicate and repeated-seed protection, retry on failure and a visible loading and end state (#72)
- Localize the lyric seek, display mode, reset and Similar load-more strings in all locales (#71, #72)
- Extend the debug harness with fixture lyrics and fixture Similar pages (real song titles, one-shot page failure); add simulator UI tests and unit tests for lyric seek, display modes, timing reset and Similar load-more, and include them in the check script (#71, #72)

## 0.1.2 (11) — 2026-11-21

Release notes:
- Now Playing has clear Like, Up Next and Add to Playlist buttons
- Tap the artist or album in Now Playing to open the full artist or album page, including catalog music you don't own yet
- Album artwork now shows on the lock screen and in Control Center
- Catalog artists in Search show their photos
- More of the app is translated in every supported language

Changes:
- Open artist and album pages from Now Playing (#43)
- Make Like, Up Next and Add to Playlist discoverable in Now Playing (#57)
- Show album artwork on the lock screen and in Control Center (#44)
- Show artwork in Catalog Artists search results (#47)
- Localize string-literal ternaries outside Now Playing and add a guard against new ones (ported from #59)
- Localize Now Playing navigation hints flagged by the ternary guard

## 0.1.2 (10) — 2026-11-20

Release notes:
- Songs you already own now show as In Library, and adding them again no longer creates duplicate versions
- The currently playing song is highlighted in song and album lists
- The network debug overlay is now translated in every supported language

Changes:
- Show owned songs as In Library and stop adding duplicate versions (#27)
- Highlight the currently playing song in song and album lists, with a UI regression test (#46)
- Fix localization parity for the network debug overlay
- Add a debug-only harness for repeatable simulator tests (#48)
- Add Add to Library request capture and server trace to issue 27 findings (docs)

## 0.1.2 (9) — 2026-11-17

Release notes:
- Add to Library and Add to Device now clearly distinguish server downloads from offline copies on your phone
- See storage usage and clear app data while keeping your sign-in
- Playback can recover from temporary stream failures and keep the current song's quality when the network changes
- The network debug overlay shows queue and cache readiness and can be resized and moved
- Network diagnostics and the concurrent request limit are now in Settings

Changes:
- Add to Library / Add to Device wording and actions across catalog search, Discover, artist albums, podcasts, Downloads and library menus; localized (#25)
- Show In Library on library-matched catalog rows and on albums already fully in the library, including track-count lookup for owned-looking albums; rows update after Add to Library (#25)
- Offer Add to Device on catalog rows that are in the library (#25)
- Add a Storage section in More with storage usage by category and Clear App Cache and Saved Data, keeping the login (#26)
- Improve playback recovery and network diagnostics; keep bounded skipping for unplayable catalog tracks
- Translate the playback quality setting

## 0.1.2 (8) — 2026-11-16

Release notes:
- Dismiss the keyboard in Search and Finder by tapping outside the field, pressing Done, or scrolling
- Playback on slow or unstable connections now builds a short startup buffer sized to your measured server speed
- Background preloading no longer crowds out album artwork and playback requests: concurrent requests default to 4 and can be changed in More > Diagnostics
- Network debug overlay now shows the effective audio delivery rate
- Likes and playlist favorites made while offline are queued and sent when the connection returns, with pending status in More
- Playlist editing: duplicate-aware add and remove controls, conflict recovery, and localized feedback

Changes:
- Dismiss keyboard from search fields (#17)
- Adapt playback buffering to server throughput
- Add curated release notes and bump build number

## 0.1.2 (7) — 2026-11-13 (TestFlight)

- Finish playlist editing integration (#14)
- Prepare TestFlight 0.1.2 build 7

## 0.1.2 (6) — 2026-11-12

- Prioritize playback and improve album browsing (#11)
- Resolve YouTube Music catalog results by song ID (#10)
- Buffer/Queue (#9)
- Preload the current song and five upcoming songs for offline playback (#8)
- Add TestFlight beta installation instructions (#7)
- Keep final list actions clear of the playback dock (#6)
- Make the About page public (#5)
- Integrate catalog discovery, library search and playlist editing (#4)

## Initial — 2026-11-06

- Initial clean repository snapshot
- Correct About screen license information
- Update About page project links (#1)
