# Performance changes in 0.5.29

The investigation found catalogue work on the UI isolate and repeated during
navigation, serial network waits during refresh, and unnecessary startup work.
No Fire Stick timing was captured in this workspace.

| Area | Change |
| --- | --- |
| Startup | Draw a loading screen immediately, read credentials alongside preferences, and decode/validate the saved catalogue on a worker isolate. Initialize media_kit only when desktop playback needs it; Android uses the native player. |
| Refresh | Download the six independent catalogue endpoints concurrently after authentication. Keep optional movie/series failures isolated and preserve catalogue order. Buffer responses as bytes and encode large saved catalogues on a worker isolate. |
| Sidebar and Back | Reuse channel indexes, categories, trending matches, home row data and browser filters. Avoid building the sidebar when it is closed or hidden by details. Invalidate cached views on catalogue, settings, recommendation and watch-history changes. |
| Card movement | Show focus immediately without an animated blurred shadow. Reduce horizontal prefetch from 1,200 to 400 logical pixels and ignore stale scroll callbacks after focus moves away. Replace synchronous artwork existence checks with asynchronous file operations. |

The saved library format is unchanged. Catalogue downloads still depend on the
provider and network. Refresh still waits for episode lists associated with watch
history; this change does not skip those updates.

## Repeatable host check

```powershell
flutter test --no-pub test/catalogue_benchmark_test.dart --dart-define=IPTV_BENCHMARK=true
```

On the development Windows host, 200 repeated lookups over 50,000 synthetic
channels took 2,025,146 microseconds using the previous scan/build approach and
107 microseconds using warmed caches. This intentionally isolates repeated
catalogue work; it excludes first-use index construction, rendering, startup,
storage, and network traffic. It is not an end-to-end speedup claim.

## Fire Stick validation

Compare the previous release and this release on the same device and catalogue.
Use release builds for user-visible timing and a profile build for frame traces;
debug builds are not representative of release performance.

1. Measure five force-stopped launches, recording both the first visible frame
   and the time until cards can be navigated. Keep artwork cache state the same.
2. Refresh the same catalogue three times and record time until the refresh
   indicator stops. Navigate while each refresh is running.
3. Move across at least 30 cards, including beyond the initial viewport. Move
   left into the sidebar, open details and press Back, and repeat after playback.
   Confirm focus and scroll position are preserved.
4. In Flutter's profile timeline, inspect UI and raster frame durations during
   these operations. At 60 Hz the frame budget is roughly 16.7 ms. Record device
   model, catalogue size, build mode, display rate and network with the results.

Regression coverage includes asynchronous restore and save ordering, malformed
saved data, cache invalidation, concurrent provider requests, remote movement,
and focus/scroll restoration after Back.
