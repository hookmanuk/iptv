# IPTV

A Flutter IPTV player for Windows, Android phones/tablets and Android TV. Sign in with Xtream Codes or import an M3U playlist from a URL or local file, then watch from a home screen of sideways-scrolling rows: your favourites, what you are part-way through, and what TMDB has trending and recommends. An Xtream login imports live channels, movies and TV series; the full catalogue — with search and category filters — is a button away. Everything plays fullscreen; direct stream URLs can also be added from the **+** menu.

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

Run  `flutter test --no-pub`. API tests use HTTP MockClient responses; login and series widget tests inject fake loaders. `test/favorite_reorder_test.dart` drives the favourites grid through each input: remote key events, Shift-arrow, the on-tile arrow buttons and a synthesised long-press drag. `test/home_rows_test.dart` covers the home rows — which row each list lands in, the kind filter over all of them, Browse All and the ✕ that closes the catalogue again, the heading scrolling away with the rows, and what opening a card shows for a film, a series and a live channel. `test/catalogue_test.dart` covers the Live/Movies/Series switch and the series drill-down, and `test/watch_progress_test.dart` covers resume selection, the tile menus, mark-all-previous, series watch counts, the info dialog, and retrying a failed stream. `IptvApp` takes a `playbackBuilder` so tests can stub the video surface — media_kit has no native player under a test binding — which is what lets the player's own controls, resume point and fading behaviour be tested. `test/settings_test.dart` covers the update flow with injected version-check, download and install steps, and the frame-rate calls against a mock method channel. `test/release_version_test.dart` guards `pubspec.yaml` and `release/version.json` against drifting apart. **The Android host code itself — display mode switching and the installer intent — has no automated coverage and must be checked on a device.** All example.com URLs and credentials are dummy fixtures; the tests do not authenticate with a real provider. Real-provider login and playback must be checked separately in the app — the test binding has no native player, so tests assert that opening a channel swaps the view in rather than that it plays.

## Home screen and favourites

The home screen is a stack of rows, each scrolling sideways through its own list: **Favourites**, then **In Progress**, then what TMDB has to offer — trending TV, films and documentaries, and then the same three recommended from what you have watched. Favourites lead, in the order you chose; starring a channel adds it to the end of that row, and the star on a row in the full channel list, or beside the player name, removes it again.

Only live channels can be starred. A film or a series is remembered by what has been watched of it, which is what In Progress carries, so a star on one would only be a second list saying the same thing. Since every favourite is a live channel, that row's cards are square badges rather than posters — shorter than the rest, and with no icons under the name, a star included: everything in the row is a favourite already.

In Progress is one queue rather than one per catalogue: films left part-way through and series with something watched of them sit in it together, most recently watched first. A series stands for itself there rather than for the episode it stopped on — what is left of one is an episode to pick, and its card opens on the one to watch next — and it leaves the queue once every episode is watched. Right at the end of a row does not drop the highlight onto the row below: the row gives a little and springs back, the way a list does at the end of a touchscreen flick, and the highlight stays where it was. A row with nothing in it is left out rather than shown empty — no documentary watched yet means no documentaries recommended, and no row. The rows ask TMDB for their lists as the app comes up, so they are filled by the time you reach them; one that fails says so and offers **Try again**.

The app's controls are the first thing in that scroll, in place of a title bar: the app's mark at the left, as tall as the two lines beside it, refresh, **Settings** and the **+** menu on the first of them, and **Browse All** with the kind filter on the second. They scroll off the top with the rows, so nothing stands over the content on a television screen.

**Browse All** and **All · Live · Movies · TV** share the line under them, at opposite ends of it, drawn to one height that neither the platform's own button padding nor its visual density has a say in, so they match each other and the mark's foot lands on theirs. The filter narrows the whole screen, not only the favourites: Movies leaves the film rows, TV the series rows, and Live only the favourites, which are the only live thing on the screen. It stands down while the catalogue is open beside the rows, which has its own Live/Movies/TV switch.

Every card is its artwork: a poster inset a twentieth of the card's width from its edges, with the name, the category and a line of icons — the score, whether it is a film or a series, and whether it is watched — under it. Two lines are kept for the name whether it needs them or not, and a shorter one is centred in that space, so the categories and the icons line up across a row instead of riding up and down with the length of each title. A live channel's logo is a square badge rather than a poster, so that one is fitted in the middle instead of filling the card, with the same margin around it that a poster has around itself. Cards are drawn at the largest size the window has room for, so a row and the heading above it always fit on the screen at once. Artwork is kept on disk once it has been fetched, so a television draws its home screen from the last run's pictures rather than downloading them all again on every start; the store is capped at 200 MB and the oldest is dropped as the app comes up.

Opening a card shows what it is rather than playing it outright. A film fills the screen with its details and a **Play** button, focused, so a remote's OK button starts it; a series shows the same details with its episodes beside them — the catalogue's own list, opened on the episode to watch next. Only a live channel plays straight away, having nothing worth describing. Back, or the arrow at the top left, returns to the rows, on the card that was opened — with its row still scrolled to where it was, so a card found part-way along one is where you left it rather than back at the head. The rows stay built beneath the details, so Back shows them at once rather than building every row and its artwork afresh; only where something was watched from the details are they brought up to date, a moment after they reappear. The same holds for the details the catalogue fills the pane beside it with: the rows stay built beneath them, so running down the catalogue never touches the rows, and crossing back to them shows them as they were. Closing the catalogue puts the heading's Browse All and filter back, so the rows are brought up to date a moment after they reappear. Starting a video keeps the rows behind the player exactly as they were last shown, so it rebuilds nothing. Opening a series lists its episodes again, and a list just as it was counts as no change, so it costs the rows nothing. Trending is matched against the whole catalogue, which stays the same from one build to the next, and fully watched series are left out afterwards, so the matching is done once.

The full catalogue — with search and the category filter — opens with the app and takes the focus, so a remote lands on something to choose from. **Show all channels on start** in Settings turns that off, leaving the home rows focused instead; it is on by default. **Browse All**, at the top left of the home screen, opens it on the category list, since asking for the catalogue is asking which part of it to look at; **Show All Media** does the same when you have no favourites yet. Left from the first card in any row opens it too, and lands on the list rather than on the category, being a move through the catalogue rather than a fresh start on it. It sits beside the rows on a wide window and covers the screen on a phone. Crossing either way takes a single press: the focus move asks for the frame it needs rather than waiting on one some other change happens to draw. Close it with the **✕** beside its Live/Movies/TV switch — or beside the back button inside a series — or with Back; either way **Browse All** comes back on the home screen.

Leaving the catalogue — into the player, into a series, or by hiding it — and coming back returns to the same row and the same scroll position. Starring a row never moves the selection off it.

On a window wide enough to show both, staying on a film, series or episode fills the pane beside the list with its details — the same panel the **Info** menu opens — in place of the home rows. It waits a moment before following, so running down a list with a remote does not ask the provider about every row on the way past. Live channels have no details worth a pane and leave the rows where they are, and Right steps out of the list to the favourites — the rows come back and the first favourite takes the highlight, since crossing over is a fresh start on it.

Inside it, **Live · Movies · Series** replace the old All/Favourites chips and pick which catalogue to browse; favourites have their own home screen, so the chips are no longer needed. Search and the category filter apply to whichever catalogue is showing. Movies and series come from an Xtream login — an M3U playlist only fills the Live list. Movies are ordered newest-first, using the date each reached the provider's catalogue.

Every card has a menu — the remote's menu button, a long press, or a right-click — offering **Reorder favourites**, starring or unstarring a live channel, marking a film watched or unwatched, dropping a recommendation, and **Info**.

Reordering is the one thing a row cannot do, since up and down mean nothing where there is only one row: choosing it turns the favourites back into the grid until you are done.

Once reorder mode is on, it works from every input:

| Input | How |
| --- | --- |
| TV remote | OK picks a tile up, the directional buttons move it, OK drops it. Back drops it too. |
| Keyboard | The same, plus Shift with an arrow key to move the focused tile without turning reorder mode on at all. |
| Touch | Drag a tile onto another, or tap the **‹ ›** buttons on each tile. |
| Mouse | The same drag and the same **‹ ›** buttons. |

Up and down move a tile by a whole row. The order is saved as you go; **Done** or Back leaves reorder mode before Back can close the app. On the home screen it takes four Backs, each within three seconds of the last, to ask about leaving the app, so a stray press or a remote's Back pressed out of habit asks nothing. Dragging is only armed inside reorder mode, so a long press elsewhere always means the menu.

Films and series can be favourited alongside channels, and a small badge marks which tiles are which. A favourited series opens its episode list rather than playing, and its tile shows how far through it you are — `3/6 watched` — for any series you have opened at least once.

### In Progress

Movies and Series both offer **In Progress**, which lists what was left part-way through: more than 5% seen and short of the 90% that counts as watched. Films stand for themselves; Series answers with **series**, not loose episodes — the same thing the home screen's own In Progress row shows, and for the same reason: what is left of a series is a list of episodes to pick from, so its row says how many of them are watched and opens on the one to watch next. A series leaves the list once every episode is watched. The most recently watched comes first.

Only series that have been opened at least once are watched for: those are the ones whose episodes the app has records of, so an episode of a series never opened on this device cannot appear.

### TMDB trending

When TMDB access is configured, the Movies and Series category menu includes **Trending this week**. It gathers TMDB's top hundred of the week — five pages of twenty for each of movies and series — and orders them by release or first air date, newest first. Only titles already available from the IPTV provider are listed, so every result remains playable. A title TMDB gives no date sorts last rather than being dropped.

Put a TMDB API Read Access Token in the ignored local file `assets/config/tmdb.env`; it is read automatically when the app starts:

```dotenv
TMDB_READ_ACCESS_TOKEN=your-token-here
```

The file is bundled into release builds but excluded from source control. `TMDB_API_KEY=your-key-here` is also supported when no read access token is supplied. Do not commit either value. A credential bundled into the app can ultimately be extracted, which is appropriate for this personal client but does not make a distributed client-side credential secret. Trending results are fetched once per media type during an app session, then kept. Matching ignores case, punctuation, ampersands, and a trailing release year.

Build-time `--dart-define` values remain an optional fallback for CI. `release/publish.ps1` reads them from the `TMDB_READ_ACCESS_TOKEN` or `TMDB_API_KEY` environment variable, or accepts `-TmdbReadAccessToken` and `-TmdbApiKey` parameters. Values in `assets/config/tmdb.env` take precedence.

### TMDB recommendations

Movies and Series include **Recommended** immediately below Trending. No user login is required. The app uses the title and release year of up to ten recently watched movies or progressed series, resolves each through TMDB search, and asks TMDB for its direct recommendations.

Only released, unwatched recommendations that confidently match something playable in the current IPTV catalogue are displayed, ordered newest-first. The initial implementation deliberately does not fill gaps with generic discovery or popularity results. A provider does not need to include TMDB IDs in its catalogue.

Each recommendation row shows TMDB's score out of ten beside its category, the same star Trending puts on a row, since the recommendation carries it. A provider's own score always wins where the catalogue supplied one, and a title TMDB scored not at all shows no star.

Each recommendation row shows its TMDB priority beneath the title. A title recommended from several watched sources is identified by its match count and best position, and receives higher priority than a single-source result when release dates tie.

The Recommended view defaults to **Newest** and includes a sort selector for **Most recommended**, which puts repeated direct recommendations first before comparing their TMDB positions. The selected order is remembered across app exits.

Recommended uses the same TMDB credential as Trending. TMDB is told nothing of what has been watched beyond the titles it is asked about; watch history is shared only with the app's own sync service, below.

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

Each episode row shows a progress bar, and finished ones a tick. An episode's menu — menu button, long press, or right-click — marks it watched or unwatched, or **Mark all up to here as watched** for catching up on a series in one go; each moves the resume point accordingly. Progress is capped at 20,000 items and remembered episode lists at 200 series, oldest dropped first.

### Info

**Info** on any tile or row opens what the app knows — type, category, and how far through you are — then fills in the provider's own description: plot, year, genre, runtime, rating, director and cast, with the poster where one is supplied. An **episode's** own description is kept back, wherever it would appear, because it gives away what happens in the episode about to be watched; **Show episode descriptions** in Settings turns them on. It comes from `get_vod_info` for a film and `get_series_info` for a series, fetched only when the dialog opens. On an episode, Info describes the series it belongs to. A provider that supplies nothing says so rather than showing an empty panel.

### The player

Playback is always fullscreen, on every platform. The controls fade out after four seconds and come back on any key, tap or pointer movement; the first press after they fade only brings them back, so nothing is triggered by accident. With the controls up, Escape or Back puts them away; with the picture clear, it closes the player straight away. A failed stream keeps its controls up, so there Back closes the player at once.

Android sends Back twice: once as the key is pressed, and again, as a Back of its own, when a release nobody claimed reaches it. The player claims the release, so one press is one Back. Left unclaimed, the second arrived after the player had closed and took the viewer out of the series they had just returned to, into the whole TV catalogue.

Leaving the player does not take it down. The stream is stopped and let go of — the provider's connection and the decoder with it — and the player is hidden where it is, with the screen behind it, which was kept built all along; the next video opens in the same player. Destroying the native view and releasing its decoder made Android's main thread wait on the codec, which held Back up for over a second on a Fire TV. The local `better_native_video_player` has a `stop` for this: unlike a pause, it closes the stream, which a provider allowing one connection at a time needs before the next channel can open.

Nothing is drawn over the picture while it is clear: on Android the video is a native surface, and every frame Flutter draws over it is drawn on the thread that delivers the remote's keys, so the hidden bar is not rebuilt as the clock moves. For the same reason nothing is synced while something plays, and the position is written at most every fifteen seconds while it plays and once more as it stops, or as the app goes into the background.

A progress bar sits above the buttons, with the time elapsed on its left and the time left to run — as `-1:26:55` — on its right. It follows the player's own position, so it keeps its own clock rather than the five-second one the library's resume point is saved on. A live stream reports no length, so it carries no bar.

The bar is its own focus stop: up from any button goes to it and down goes back to the button it was reached from. Both are answered outright rather than left to directional traversal, which decides by what overlaps what — the close button sits out beyond the track's right edge, so up from it found nothing above and dropped the focus altogether. Left and right scrub it — a hundredth of the stream a press, never less than fifteen seconds, so crossing a film takes the same number of presses whatever its length — and holding a direction repeats. The seek waits 700ms for the presses to stop, so a scrub across a film is one seek rather than one per press; OK goes there without waiting, and moving off the bar commits wherever it was left. The bar takes the focus ring and a thicker track while it holds it.

Dragging or tapping the bar seeks, and both clocks follow the drag rather than waiting for the stream to arrive — the bar holds where it was put until the player reports getting there, so a seek never reads as having been refused.

Left and right belong to whichever is on screen: with the control bar up they move between its buttons, which is a remote's only way to reach them, and with the picture clear they skip 30 seconds back and forward. Skipping leaves the bar down, so the next press skips again.

The screen is held awake for as long as the player is open, since a television's own sleep timer counts button presses rather than playback.

On Android, playback uses AndroidX Media3/ExoPlayer with a native `SurfaceView`. Video and audio therefore use the Fire TV's native codec pipeline, including Dolby audio negotiation, while embedded subtitle tracks remain selectable from the app's subtitle button. Windows continues to use media_kit.

The bar opens with the play/pause button focused, so a remote's OK pauses rather than closing the player, and its left and right have somewhere to go from the moment it appears; controls brought up by a tap or by the player opening take the focus onto the buttons at the first direction pressed.

Where a stream carries more than one audio track, the English one is chosen automatically — read from the track's language code (`en`, `eng`, `en-US`) or from its name — and the subtitle button turns on the English subtitle track rather than whichever came first. A commentary, described or hearing-impaired track is only taken when English is on offer nowhere else. Captions that take playback down with them — a track the decoder cannot handle — are switched off again and the stream is picked up where it stopped, with the subtitle button left dead for the rest of it rather than offering a track that has already failed.

A failed stream keeps its controls up rather than fading them away, and OK retries it from wherever focus happens to be — the Retry button on the overlay cannot be reached by a remote.

## Catch Up

**Catch Up** is the fourth catalogue on the sidebar's switch, after Live, Movies and TV. It lists the live channels your provider keeps an archive of — those it flags `tv_archive` in `get_live_streams` — under the provider's own live categories, with the category filter and search working as they do on Live. Each row says how far back its archive reaches: `7 days of catch-up`.

Opening a channel replaces the list with what its archive can replay, newest first, fetched from the provider's `get_simple_data_table` as it opens. Each programme names the day and the slot it went out in, in the device's own time. Only programmes that have finished and that the provider marks `has_archive` are listed — anything still on air, or that the provider no longer holds, would only fail to play. A failed load offers **Try again**; Back returns to the channel list.

A programme plays from the provider's `timeshift` path: its running time in whole minutes, rounded up, its start as `YYYY-MM-DD:HH-MM`, and the channel's id. The start is taken from the listing's own `start` field rather than converted from its timestamp, since the timeshift endpoint reads it in the server's time zone, which the listing already speaks. It is a recording rather than a live stream, so it has a progress bar and can be scrubbed, and its position is remembered for resuming. Programmes are not stored in the library and cannot be starred; the channel itself can be, as on Live.

The archive flag arrives with the catalogue, so a library imported before this existed shows no catch-up channels until it is next refreshed — which happens on its own once a day, or straight away with the refresh button. M3U playlists carry no archive information and never fill this list.

## Frame rate matching on Fire TV and Android TV

A 50fps stream on a 60Hz display repeats frames unevenly, which shows as judder on panning shots. Fire TV's "match original frame rate" only works if the app asks for the change, so the app does.

When playback starts, the stream's frame rate is read and mapped onto one of two television refresh-rate families: 25/50fps uses 50Hz, while 23.976/24, 29.97/30 and 59.94/60fps use 60Hz. Film playback therefore never switches the display to 24Hz. **Only the refresh rate changes; the resolution never does.** Other source rates leave the display alone. Closing the player hands the choice back to the system.

Where the rate comes from depends on what can answer, cheapest first:

1. **The provider's catalogue.** Xtream panels ffprobe what they host, so an episode carries its rate from the series listing at no cost at all, and a film is worth one `get_vod_info` request. This is metadata, not video: it opens no second connection to the stream.
2. **The HLS playlist**, when the stream is one. A master playlist may declare `FRAME-RATE` for each variant; the highest is taken, since that is the variant a fast connection settles on. A few kilobytes of text, no video.
3. **media_kit**, on Windows, which reads `container-fps` from the stream it already has open.
4. **An assumption**, for live channels only: 50fps. Broadcast television here is 25 or 50, and nothing else can answer for a live channel. **Assume 50Hz for live channels** in Settings turns this off; it is on by default. Films and episodes are never assumed at, since their rates genuinely vary.

Reading the rate out of the stream's own header was tried and dropped. MPEG-TS has no container-level frame rate — it lives in the H.264 SPS's VUI timing information, which encoders may omit — so it answered for roughly one stream in five, and every attempt cost a **second connection to the provider**, which an account limited to one stream refuses while that stream is playing. The sources above cost nothing and cover more.

Only a real answer is remembered, so a retry never asks the provider twice while a changed setting takes effect at once.

The control bar says what happened, beside the title: `50fps · 50Hz` when the display was moved to match, `50fps` when the rate was known but the display had no mode for it, `≈50fps · 50Hz` when the rate was assumed rather than read, and nothing at all when the rate could not be worked out.

This needs Android 6 or newer, and a display that reports more than one mode. Where either is missing, nothing happens and playback is unaffected. On Fire TV, leave the system's **Display > Match original frame rate** setting on.

## Sync

What a viewer watched, starred and chose follows an Xtream login to every device signed in with it: watch progress, favourites and their order, the episodes of every series opened, recently viewed channels, Upcoming, dismissed recommendations, subtitle choices, and the settings **Show episode descriptions**, **Hide fully watched series**, **Show all channels on start** and the Recommended sort. The user is the Xtream username, and the service checks the Xtream password: it registers the password the first time a username signs in, keeping only a salted hash of it, and turns away anything else after that. Each device signs in once and keeps a token for 90 days. When the provider's password changes, the first device signed in with the new one passes it on with the token it already holds. M3U playlists have no user, and are never synced.

Every item is its own record — a film's progress, an episode's, a starred channel — and the newest change to each wins. So two devices with different histories end up with both, rather than one replacing the other; only a change to the same item competes. Clearing progress or unstarring a channel is carried as a deletion, and reaches the other devices the same way. Favourites keep their order by number rather than by place: moving a channel gives it a number between its new neighbours, so two devices reordering different channels both keep their moves. Recently viewed channels from two devices are merged in the order they were watched in, and a clear on one removes only what was put on before it. A setting is one value and cannot be combined, so the most recent change to it wins.

A device's first sync sends everything it already holds, but as older than anything changed on purpose: a choice made on another device, or a channel unstarred there, wins over what a device merely had when it joined.

A series' episodes travel with the facts In Progress needs — names, numbering, release dates, running times — so a series watched on one device is in progress on the others before it has been opened there, with the right episode to watch next. Descriptions, cast and artwork stay behind; they come from the provider as the series is opened, and an episode already listed on a device keeps its own. A list is sent when it is new or has new episodes in it, not every time a refresh lists it again, and one too long to send is left out rather than sent short.

Nothing waits on the service. Changes are kept on the device and sent half a minute after the last one, when the player closes, when the app goes into the background, and every ten minutes while it is open; what other devices changed is fetched at the same times. A change made offline is kept and sent once the service can be reached. **Settings** shows when this device last synced, or what stopped it, with **Sync now**.

Records name streams by the provider's own ids — `movie:202`, `live:101` — never by URL, since a stream URL carries the server and the password. Each record also carries what follows the password in its path, so another device can rebuild the URL for its own login, even for an episode of a series it has never opened.

Each login keeps its own history on a shared device, too: signing in with a different Xtream username switches to that user's progress, favourites and settings, and signing back in brings the first one's back. What a device recorded before users existed belongs to the first Xtream login it sees. The card size, refresh rates, category choices and caches belong to the device and its screen, and are shared.

**Upgrading keeps everything.** The first time a syncing version runs, before it moves anything under a user or syncs, it writes a copy of everything stored to `backups/preferences-before-sync.json` in the app's data folder (`%APPDATA%\com.iptvplayer\iptv` on Windows; the app's private storage on Android, which an update keeps and an uninstall clears). The copy is written once and never replaced, and `restorePreferences` in `lib/preferences_backup.dart` puts it back. Moving the history under the user writes it out again from memory, and drops the old keys only once that has landed, so an upgrade cut off part-way finishes on the next start. Three rules keep the first sync of two devices from losing anything either had:

- **Progress from before it was stamped** goes as older than anything that was, but the further through wins between two devices, so a film watched on one is never made unwatched by the other.
- **A record that matches something already recorded on a device** — the same film, recorded under an older server address or password — keeps that device's own entry rather than arriving as a second copy beside it.
- **An episode list with nothing new in it** never shortens a device's own.

A record the service will not take is left out rather than holding back everything after it. `test/upgrade_safety_test.dart` runs all of this over what 1.1.27 leaves behind, on one device and on two, and over a history as large as the app keeps: 20,000 progress entries and 200 series of episodes.

The one limit is the app's own: a device keeps at most 20,000 progress entries, so two devices whose histories together come to more keep the newest 20,000. The service keeps every one.

The service is an Azure Static Web App with Cosmos DB behind it, on free tiers only; see [backend/README.md](backend/README.md) and [docs/user-sync-spec.md](docs/user-sync-spec.md). `test/sync_test.dart` runs the client against a fake of the service's rules, and `backend/api` has the service's own tests. **The automated tests never reach the live service.** Progress and favourites were checked against it by hand, as two devices, when they were added; the Settings row and the syncs on going into and coming back from the background must be checked on a device.

## Versioning and updates

**Bump `version:` in `pubspec.yaml` on every change, and update `release/version.json` to match.** `test/release_version_test.dart` fails if the two drift, because the published manifest is what tells installed copies that a newer build exists.

The `+n` build number is what decides whether an update is offered — it matches Android's versionCode. The `x.y.z` part is only ever displayed.

`release/version.json` is published beside the package:

```json
{ "version": "0.4.0", "build": 4, "notes": "What changed." }
```

The heading carries the app's own mark rather than the word IPTV, and **Settings** shows the installed version and checks the manifest as it opens:

- A published build **newer** than the installed one is offered, with its notes.
- A build that is the same or older shows *This is the latest version* and offers **Check again** instead of a download, so the same package is never fetched twice.
- A check that fails still allows updating: a missing or unreachable manifest must not be able to block updates altogether.

Choosing **Update** downloads `app-release.zip`, unpacks the package out of it on the host, and hands that to the Android system installer, which asks you to confirm — nothing installs silently, and the device must be set to allow this app to install unknown apps. A download in progress can be cancelled, and a part-written archive is deleted rather than left behind.

The first press of **Update** on a device that has not yet allowed this app to install unknown apps opens that setting instead of the installer — Android refuses silently, which is what used to make the first press look like a dead button and the second one work. The downloaded package is kept, the panel says what the settings screen is for, and coming back to the app installs it without a second press or a second download. The **Install** button offers the same thing by hand. Releases are published zipped because an APK stores its native libraries uncompressed, so the archive is a good deal smaller to pull down; the plain APK is published as well, for copies installed before this existed.

Updates are Android-only; on Windows the button is disabled, since the published artefact is an APK.

### Publishing a release

```powershell
flutter build apk --release
Compress-Archive -Path build/app/outputs/flutter-apk/app-release.apk -DestinationPath build/app/outputs/flutter-apk/app-release.zip -CompressionLevel Optimal -Force
az storage blob upload --account-name hookmanstatic --container-name html --name iptv/app-release.zip --file build/app/outputs/flutter-apk/app-release.zip --content-type application/zip --overwrite --auth-mode key
az storage blob upload --account-name hookmanstatic --container-name html --name iptv/app-release.apk --file build/app/outputs/flutter-apk/app-release.apk --content-type application/vnd.android.package-archive --overwrite --auth-mode key
az storage blob upload --account-name hookmanstatic --container-name html --name iptv/version.json --file release/version.json --content-type application/json --overwrite --auth-mode key
```

`release/publish.ps1` does all of this in one go. Upload the packages first: a manifest that advertises a build they do not yet contain sends devices to the old one.

## Playback errors on slow devices

A TV stick can take many seconds to open a stream, and the player reports recoverable errors while it negotiates. A reported error is only surfaced if 15 seconds pass without playback starting — judged by the stream's position advancing, video dimensions arriving, or buffering completing. Once a stream has started, later hiccups do not raise the error panel. The video view supplies its own buffering indicator during startup; the player adds nothing over it.

## Search on a TV remote

Directional focus stops on the search box without opening the on-screen keyboard. OK/Enter — or a tap — starts editing and only then raises the keyboard. Done, Back or Escape finishes editing and leaves focus on the search box rather than jumping to the next control. On a desktop keyboard this means pressing Enter before typing.

The heading's controls sit in the same focus group as the content, so the directional buttons reach them from the rows below. Holding Up runs the highlight to the top row rather than carrying straight on into the heading, which takes a fresh press. The category dropdown draws the same focus outline as everything else, so a remote can see where it is on it.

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
