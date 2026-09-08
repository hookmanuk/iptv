# Tuner IPTV

A Flutter IPTV player for Windows, Android phones/tablets and Android TV. Sign in with Xtream Codes or import an M3U playlist from a URL or local file, search channels, filter categories, save favourites, and play HTTP/HTTPS streams with fullscreen controls. Direct stream URLs can also be added from the **+** menu.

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

Run  `flutter test --no-pub`. API tests use HTTP MockClient responses and login widget tests inject a fake importer. All example.com URLs and credentials are dummy fixtures; the tests do not authenticate with a real provider. Real-provider login and playback must be checked separately in the app.

## Behaviour and scope

- Importing a playlist replaces the current channel list. Favourites matching the new URLs are retained.
- Playlist URLs may contain provider credentials. Channels and their playback headers are saved locally in application preferences, without encryption. There is no Tuner backend, Tuner account, telemetry, or cloud sync.
- No channel subscription or playlist is bundled. Supply your own sources.
- Supports extended M3U names, groups, logos, relative network URLs, and VLC user-agent/referrer directives. Channel URLs must use HTTP or HTTPS. HLS manifests should be opened using **Open stream**, rather than imported as channel lists.
- HTTP is enabled on Android for providers using unencrypted streams.
- The same responsive interface is used on Windows, touch devices and Android TV. Touch targets are at least 52 px; TV remotes and keyboards can move focus with the directional buttons and activate the focused control with OK/Enter. The focused channel has a bright outline, and Back closes the player before leaving the app.
- Playlist imports are limited to 10 MB. EPG, catch-up, recording, DRM and Android TV remote-specific navigation are not part of this initial version.

Playback uses [media_kit](https://pub.dev/packages/media_kit) and its native video libraries. Provider availability and codec support determine which streams play.

## Xtream Codes login

Choose **Xtream Codes login** on the empty library screen or in the **+** menu. Enter your provider's HTTP/HTTPS server URL (including its port), username and password, then select **Sign in and import**.

The app authenticates through `player_api.php`, fetches `get_live_categories` and `get_live_streams`, and imports live channels with their names, categories and logos. It uses TS streams when allowed, or HLS for HLS-only accounts. Server subpaths and pasted `player_api.php` URLs are supported.

Successful imports replace the current library and retain favourites with matching stream URLs. Failed or cancelled logins leave it intact. Movies, series and EPG are not imported. Sign in again to refresh the channel list.

Xtream playback URLs contain your username and password and are stored in the existing local application preferences without encryption. The login form is not retained separately, and errors never display raw provider responses or request URLs.

## Git

This is a local Git repository. No remote is configured. Build outputs, SDK paths and signing keys are excluded from version control.
