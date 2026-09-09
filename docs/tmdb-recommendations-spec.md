# TMDB Recommendations Specification

## Purpose

Add a **Recommended** category immediately below Trending for Movies and TV without requiring a user account or login.

## Source data

- The application's local watched state is authoritative.
- Watched movie titles and release years are movie recommendation seeds.
- Titles and first-air years of series with progress in at least one remembered episode are TV recommendation seeds.
- Use at most the ten most recent eligible seeds per media type.
- Resolve each seed to an exact title/year match through TMDB search; provider-supplied TMDB IDs are not required.
- Request only TMDB's direct `/movie/{id}/recommendations` and `/tv/{id}/recommendations` results.
- Do not supplement an empty or short result with Discover, Trending, Popular, or other generic media.

## Filtering and ordering

For Movies and TV independently:

1. Combine and deduplicate the direct recommendations returned for the seeds.
2. Exclude unreleased media.
3. Exclude locally watched movies and fully watched series.
4. Exclude media that cannot be confidently matched to the current IPTV catalogue.
5. Prefer exact TMDB ID matching; permit a unique normalized title and compatible year fallback.
6. Count how many direct recommendation feeds contain each title and retain its best one-based position.
7. Order matches by release or first-air date, newest first. For equal dates, prefer more matching feeds, then the best and combined TMDB positions.

## User interface

- The category is available whenever browsing Movies or TV.
- Loading and retry states follow the existing Trending presentation.
- With no eligible history, ask the viewer to watch a movie or episode first.
- If TMDB returns no playable matches, explain that no direct recommendations are currently available in the IPTV library.
- Replace a recommendation row's normal category subtitle with its aggregate TMDB priority. Show its position for one match, or the number of matches and best position when several source feeds recommend it.
- Show a sort selector within Recommended. Default to **Newest**; offer **Most recommended**, ordered by matching-feed count, best TMDB position, combined position, then release date. Persist the chosen option and restore it when the app is next opened.
- There are no account, login, synchronization, connect, or disconnect controls.

## Privacy and storage

- Do not upload watched state, IPTV URLs, provider credentials, or provider category names.
- Recommendation requests disclose only the TMDB IDs used as seeds.
- Watched progress remains in the application's existing local storage.
- Recommendation results may be retained in memory for the app session and invalidated after watched state or catalogue changes.

## Credentials and attribution

Recommended uses the existing TMDB application credential configured for Trending. The application must retain TMDB's required attribution. TMDB user authentication is not used.
