# Tuner IPTV

A Flutter IPTV player for Windows and Android. Import an M3U playlist from a URL or local file, search channels, filter categories, save favourites, and play HTTP/HTTPS streams with fullscreen controls. Direct stream URLs can also be added from the **+** menu.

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

## Behaviour and scope

- Importing a playlist replaces the current channel list. Favourites matching the new URLs are retained.
- Playlist URLs may contain provider credentials. Channels and their playback headers are saved locally in application preferences, without encryption. There is no server, account, telemetry, or cloud sync.
- No channel subscription or playlist is bundled. Supply your own sources.
- Supports extended M3U names, groups, logos, relative network URLs, and VLC user-agent/referrer directives. Channel URLs must use HTTP or HTTPS. HLS manifests should be opened using **Open stream**, rather than imported as channel lists.
- HTTP is enabled on Android for providers using unencrypted streams.
- Playlist imports are limited to 10 MB. EPG, Xtream login, catch-up, recording, DRM and Android TV remote-specific navigation are not part of this initial version.

Playback uses [media_kit](https://pub.dev/packages/media_kit) and its native video libraries. Provider availability and codec support determine which streams play.

## Git

This is a local Git repository. No remote is configured. Build outputs, SDK paths and signing keys are excluded from version control.
