# IPTV

A Flutter IPTV player for Windows, Android phones/tablets and Android TV. Sign in with Xtream Codes or import an M3U playlist from a URL or local file, then watch from a home screen of favourite tiles you arrange yourself. An Xtream login imports live channels, movies and TV series; the full catalogue — with search and category filters — is a button away. Everything plays fullscreen; direct stream URLs can also be added from the **+** menu.

## Downloader code

3113109

## Run

```powershell
flutter pub get
flutter run -d windows
# With an Android device or emulator connected:
flutter run -d <android-device-id>
```

## Verify and build

```powershell
flutter analyze
flutter test
flutter build windows --release
flutter build apk --release
```

Windows builds require Visual Studio's Desktop development with C++ workload. Android builds require the Android SDK and accepted SDK licences; use `flutter doctor -v` to check the machine.

Windows output: `build/windows/x64/runner/Release/` (distribute the whole folder, including DLLs and data). Android output: `build/app/outputs/flutter-apk/app-release.apk`.

The generated Android release configuration uses the development signing key. Configure a private release keystore before publishing or distributing production releases.

## Automated tests

Run  `flutter test --no-pub`. API tests use HTTP MockClient responses; login and series widget tests inject fake loaders. `test/favorite_reorder_test.dart` drives the favourites grid through each input: remote key events, Shift-arrow, the on-tile arrow buttons and a synthesised long-press drag. `test/catalogue_test.dart` covers the Live/Movies/Series switch and the series drill-down, and `test/watch_progress_test.dart` covers resume selection, the tile menus, mark-all-previous, series watch counts, the info dialog, and retrying a failed stream. `IptvApp` takes a `playbackBuilder` so tests can stub the video surface — media_kit has no native player under a test binding — which is what lets the player's own controls, resume point and fading behaviour be tested. `test/settings_test.dart` covers the update flow with injected version-check, download and install steps, and the frame-rate calls against a mock method channel. `test/release_version_test.dart` guards `pubspec.yaml` and `release/version.json` against drifting apart. **The Android host code itself — display mode switching and the installer intent — has no automated coverage and must be checked on a device.** All example.com URLs and credentials are dummy fixtures; the tests do not authenticate with a real provider. Real-provider login and playback must be checked separately in the app — the test binding has no native player, so tests assert that opening a channel swaps the view in rather than that it plays.

## Home screen and favourites

Favourites are the home screen. They appear as a grid of logo-and-name tiles, in an order you choose, and the first tile holds focus when the app opens so a remote can start watching with two presses. Starring a channel adds it to the end of the grid; the star on a tile, on a row in the full channel list, or beside the player name removes it again.

The full catalogue — with search and the category filter — is still there, but hidden by default. Open it with the list button in the title bar, or with **Show All Media** when you have no favourites yet. It sits beside the grid on a wide window and covers the screen on a phone. Close it with the **✕** beside the catalogue buttons, the title bar button, or Back.

Inside it, **Live · Movies · Series** replace the old All/Favourites chips and pick which catalogue to browse; favourites have their own home screen, so the chips are no longer needed. Search and the category filter apply to whichever catalogue is showing. Movies and series come from an Xtream login — an M3U playlist only fills the Live list. Movies are ordered newest-first, using the date each reached the provider's catalogue.

Every tile has a menu — the remote's menu button, a long press, or a right-click — offering **Reorder favourites**, removing the favourite, marking a film watched or unwatched, and **Info**.

Once reorder mode is on, it works from every input:

| Input | How |
| --- | --- |
| TV remote | OK picks a tile up, the directional buttons move it, OK drops it. Back drops it too. |
| Keyboard | The same, plus Shift with an arrow key to move the focused tile without turning reorder mode on at all. |
| Touch | Drag a tile onto another, or tap the **‹ ›** buttons on each tile. |
| Mouse | The same drag and the same **‹ ›** buttons. |

Up and down move a tile by a whole row. The order is saved as you go; **Done** or Back leaves reorder mode before Back closes the app. Dragging is only armed inside reorder mode, so a long press elsewhere always means the menu.

Films and series can be favourited alongside channels, and a small badge marks which tiles are which. A favourited series opens its episode list rather than playing, and its tile shows how far through it you are — `3/6 watched` — for any series you have opened at least once.

### TMDB trending

When TMDB access is configured, the Movies and Series category menu includes **Trending this week**. It follows TMDB's weekly ranking but only shows matching titles already available from the IPTV provider, so every result remains playable.

Put a TMDB API Read Access Token in the ignored local file `assets/config/tmdb.env`; it is read automatically when the app starts:

```dotenv
TMDB_READ_ACCESS_TOKEN=your-token-here
```

The file is bundled into release builds but excluded from source control. `TMDB_API_KEY=your-key-here` is also supported when no read access token is supplied. Do not commit either value. A credential bundled into the app can ultimately be extracted, which is appropriate for this personal client but does not make a distributed client-side credential secret. Trending results are fetched once per media type during an app session. Matching ignores case, punctuation, ampersands, and a trailing release year.

Build-time `--dart-define` values remain an optional fallback for CI. `release/publish.ps1` reads them from the `TMDB_READ_ACCESS_TOKEN` or `TMDB_API_KEY` environment variable, or accepts `-TmdbReadAccessToken` and `-TmdbApiKey` parameters. Values in `assets/config/tmdb.env` take precedence.

## Movies and series

An Xtream login imports live channels, movies and series in one pass. Live channels decide whether the login succeeded — a provider with no movie or series catalogue, or one that errors on those endpoints, still gives a working live import.

Series are folders, not streams. Selecting one opens its episodes, grouped by season and in order, fetched from the provider at that moment. Loading failures show a **Try again** button, and the back arrow returns to the series list without closing the browser.

A series row's star is its own focus stop, so a remote can favourite a series without opening it — selecting the row still opens the episodes. Starring an episode — from its row, its menu, or the player while it is playing — favourites **the whole series**, never the single episode. So the home grid holds series, films and channels, never loose episodes.

### Watch progress and resuming

Playback position is recorded every few seconds and once more when the player closes, under its own preferences key so a large catalogue is not rewritten each time. Live streams report no running time and are skipped.

An item counts as watched at 90%. Opening a favourited series jumps straight to its episode list, **scrolled to** the episode to watch next, which is focused and badged. Episode rows are a fixed height so that offset is exact — the list is lazy, and a row has to be scrolled into range before it exists to take focus:

- **Resume** — the last episode started, if it is under 90%. Playback picks up where it stopped.
- **Next up** — the episode after the last finished one.
- Neither, on the first episode, if the series has not been started.

Each episode row shows a progress bar, and finished ones a tick. An episode's menu — menu button, long press, or right-click — marks it watched or unwatched, or **Mark all up to here as watched** for catching up on a series in one go; each moves the resume point accordingly. Progress is capped at 500 items and remembered episode lists at 200 series, oldest dropped first.

### Info

**Info** on any tile or row opens what the app knows — type, category, and how far through you are — then fills in the provider's own description: plot, year, genre, runtime, rating, director and cast, with the poster where one is supplied. It comes from `get_vod_info` for a film and `get_series_info` for a series, fetched only when the dialog opens. On an episode, Info describes the series it belongs to. A provider that supplies nothing says so rather than showing an empty panel.

### The player

Playback is always fullscreen, on every platform. The controls fade out after four seconds and come back on any key, tap or pointer movement; the first press after they fade only brings them back, so nothing is triggered by accident. Escape or Back closes the player.

All video is decoded in software for consistent playback across devices and driver implementations. The decoded picture is still rendered through the GPU-backed video surface. This uses more CPU than hardware decoding, particularly for high-resolution video, but avoids hardware-codec corruption such as coloured blocks and frozen frames.

A failed stream keeps its controls up rather than fading them away, and OK retries it from wherever focus happens to be — the Retry button on the overlay cannot be reached by a remote.

## Frame rate matching on Fire TV and Android TV

A 50fps stream on a 60Hz display repeats frames unevenly, which shows as judder on panning shots. Fire TV's "match original frame rate" only works if the app asks for the change, so the app does.

When playback starts, the stream's frame rate is read from the player (`container-fps`) and mapped onto one of two television refresh-rate families: 25/50fps uses 50Hz, while 23.976/24, 29.97/30 and 59.94/60fps use 60Hz. Film playback therefore never switches the display to 24Hz. **Only the refresh rate changes; the resolution never does.** Other source rates leave the display alone. Closing the player hands the choice back to the system.

This needs Android 6 or newer, and a display that reports more than one mode. Where either is missing, nothing happens and playback is unaffected. On Fire TV, leave the system's **Display > Match original frame rate** setting on.

## Versioning and updates

**Bump `version:` in `pubspec.yaml` on every change, and update `release/version.json` to match.** `test/release_version_test.dart` fails if the two drift, because the published manifest is what tells installed copies that a newer build exists.

The `+n` build number is what decides whether an update is offered — it matches Android's versionCode. The `x.y.z` part is only ever displayed.

`release/version.json` is published beside the package:

```json
{ "version": "0.4.0", "build": 4, "notes": "What changed." }
```

**Settings** in the title bar shows the installed version and checks the manifest as it opens:

- A published build **newer** than the installed one is offered, with its notes.
- A build that is the same or older shows *This is the latest version* and offers **Check again** instead of a download, so the same package is never fetched twice.
- A check that fails still allows updating: a missing or unreachable manifest must not be able to block updates altogether.

Choosing **Update** downloads the package and hands it to the Android system installer, which asks you to confirm — nothing installs silently, and the device must be set to allow this app to install unknown apps. A download in progress can be cancelled, and a part-written package is deleted rather than left for the installer.

Updates are Android-only; on Windows the button is disabled, since the published artefact is an APK.

### Publishing a release

```powershell
flutter build apk --release
az storage blob upload --account-name hookmanstatic --container-name html --name iptv/app-release.apk --file build/app/outputs/flutter-apk/app-release.apk --content-type application/vnd.android.package-archive --overwrite --auth-mode key
az storage blob upload --account-name hookmanstatic --container-name html --name iptv/version.json --file release/version.json --content-type application/json --overwrite --auth-mode key
```

Upload the package first: a manifest that advertises a build the package does not yet contain sends devices to the old APK.

## Playback errors on slow devices

A TV stick can take many seconds to open a stream, and the player reports recoverable errors while it negotiates. A reported error is only surfaced if 15 seconds pass without playback starting — judged by the stream's position advancing, video dimensions arriving, or buffering completing. Once a stream has started, later hiccups do not raise the error panel. The video view supplies its own buffering indicator during startup; the player adds nothing over it.

## Search on a TV remote

Directional focus stops on the search box without opening the on-screen keyboard. OK/Enter — or a tap — starts editing and only then raises the keyboard. Done, Back or Escape finishes editing and leaves focus on the search box rather than jumping to the next control. On a desktop keyboard this means pressing Enter before typing.

The title bar controls sit in the same focus group as the content, so the directional buttons reach them from the grid or the channel list. The category dropdown draws the same focus outline as everything else, so a remote can see where it is on it.

## Behaviour and scope

- Importing a playlist replaces the current channel list. Favourites matching the new URLs are retained, in their existing order.
- Playlist URLs may contain provider credentials. Channels, their playback headers, watch progress, and — after an Xtream login — the provider server, username and password are saved locally in application preferences, without encryption. The login is stored because series episodes are fetched when you open a series, not at import. Importing an M3U playlist clears it. There is no backend, account, telemetry, or cloud sync.
- No channel subscription or playlist is bundled. Supply your own sources.
- Supports extended M3U names, groups, logos, relative network URLs, and VLC user-agent/referrer directives. Channel URLs must use HTTP or HTTPS. HLS manifests should be opened using **Open stream**, rather than imported as channel lists.
- HTTP is enabled on Android for providers using unencrypted streams.
- The launch screen is black on Android and Windows, so starting the app never flashes white before the dark interface appears.
- The same responsive interface is used on Windows, touch devices and Android TV. Touch targets are at least 52 px; TV remotes and keyboards can move focus with the directional buttons and activate the focused control with OK/Enter. The focused channel has a bright outline, and Back steps back through moving a tile, reorder mode, the player and the channel list before leaving the app.
- Playlist imports are limited to 10 MB. EPG, catch-up, recording, DRM and Android TV remote-specific navigation are not part of this initial version.

Playback uses [media_kit](https://pub.dev/packages/media_kit) and its native video libraries. Provider availability and codec support determine which streams play.

## Xtream Codes login

Choose **Xtream Codes login** on the empty library screen or in the **+** menu. Enter your provider's HTTP/HTTPS server URL (including its port), username and password, then select **Sign in and import**.

The app authenticates through `player_api.php`, then fetches `get_live_categories` and `get_live_streams` for channels, `get_vod_categories` and `get_vod_streams` for movies, and `get_series_categories` and `get_series` for series — importing each with its name, category and artwork. Live streams use TS when allowed, or HLS for HLS-only accounts; movies and episodes use the container extension the provider reports, falling back to `mp4`. Server subpaths and pasted `player_api.php` URLs are supported.

Only the live list decides whether a login succeeded. A provider without a movie or series catalogue, or one that errors on those endpoints, still imports its live channels.

Opening a series calls `get_series_info` for that series alone and lists its episodes; the whole catalogue is never expanded at import time.

Successful imports replace the current library and retain favourites with matching URLs, in their existing order. Failed or cancelled logins leave it intact. EPG is not imported. Sign in again to refresh the library.

Xtream playback URLs contain your username and password, and the login itself is saved so series episodes can be fetched later. Both are stored in the existing local application preferences without encryption. Errors never display raw provider responses or request URLs.

## Git

This is a local Git repository. No remote is configured. Build outputs, SDK paths and signing keys are excluded from version control.
