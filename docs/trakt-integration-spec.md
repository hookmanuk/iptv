# Trakt Integration Specification

## Status

Planning specification. This document does not describe an implemented feature.

## Objective

Integrate authenticated Trakt accounts with the IPTV application so that:

- Movies and series can be recommended from the user's Trakt profile.
- Recommendations are limited to released media available in the user's current IPTV catalogue.
- Watched state is merged in both directions when the user first connects Trakt.
- Future movies and episodes watched in the application are marked watched on Trakt.

The integration must work comfortably with a television remote, including on Amazon Fire TV devices.

## User-facing terminology

- Use **Trakt** when referring to the external service.
- Use **Recommended** for the catalogue category.
- A movie may be watched.
- Television watched state is recorded per episode. A single watched episode must not mark an entire series watched.
- “IPTV catalogue” means the playable movies and series supplied by the user's currently configured IPTV provider.

## Recommended category

Add a category named **Recommended** immediately below **Trending**.

The category must be present in both relevant areas:

- Movies: displays Trakt movie recommendations.
- Series: displays Trakt show recommendations, resolved to series in the IPTV catalogue.

Movies and shows must not be mixed into one recommendation feed.

The category remains visible when Trakt is not connected. Its content changes according to the connection and loading state described below.

## Logged-out experience

When the user selects **Recommended** without a connected Trakt account, display a sign-in panel in the left sidebar where the media results would normally appear.

The panel must contain:

- A prominent **Connect to Trakt** button.
- A short explanation that Trakt requires a free account.
- A clear statement that Trakt tracks what the user watches and uses that activity to recommend media.

Suggested copy:

> Get personalised recommendations with Trakt.
>
> Trakt is a free service that tracks the movies and episodes you watch and recommends other things you may enjoy. You will need to create or sign in to a free Trakt account.

The button must be reachable and operable using a television remote.

## Authentication

### Required flow

Use Trakt's OAuth device-code flow because the application runs on television devices.

The connection flow is:

1. Request a device code from Trakt.
2. Display the verification URL and user code at a readable television size.
3. Poll at the interval returned by Trakt while the user authorises the application on another device.
4. Stop polling when authorisation succeeds, the code expires, the user cancels, or Trakt returns a terminal error.
5. Store the access token, refresh token, expiry information, and connected account identity.
6. Start the initial two-way watched-state sync.

The UI must provide clear states for waiting, successful connection, expiration, cancellation, and retry.

### Token handling

- Store OAuth tokens using platform-secure storage rather than ordinary preferences.
- Refresh access tokens before or after expiry as required by Trakt.
- Treat a returned refresh token as the new authoritative refresh token and save the new token pair atomically.
- Do not leave a half-updated token pair if persistence fails.
- On disconnect, remove all locally stored Trakt credentials and cached private account data.
- Reconnecting after disconnect is treated as a new initial connection and runs the initial sync again.

### Client-secret consideration

A client secret embedded in a distributed APK can be extracted. The preferred production design is a small authentication service that retains the Trakt client secret and performs sensitive token exchanges. If this application remains privately distributed, embedding the credential may be accepted as a documented risk, but it must not be considered secret.

## Initial two-way watched-state sync

### Trigger

Run the initial sync immediately after the first successful login. Run it again after a disconnect and subsequent reconnect.

Do not expose recommendations as fully loaded until the initial watched-state merge has completed or entered a recoverable error state. This prevents already-watched titles from briefly appearing as recommendations.

### Merge policy

The initial sync is a non-destructive union:

> If a movie or episode is watched either locally or on Trakt, it becomes watched on both sides.

The sync must never remove watched history from either side.

### Sequence

1. Download the user's complete watched-movie history from Trakt.
2. Download the user's complete watched-show or episode history from Trakt.
3. Follow Trakt pagination until every page has been retrieved.
4. Resolve Trakt movies and episodes against local catalogue and library records.
5. Mark confidently matched Trakt movies as watched locally.
6. Mark confidently matched Trakt episodes as watched locally.
7. Build the union of the Trakt watched set and the application's local watched set.
8. Upload locally watched movies missing from Trakt.
9. Upload locally watched episodes missing from Trakt.
10. Persist the reconciled local state and the completion status of the initial sync.
11. Refresh visible watched indicators and load recommendations using the combined watched state.

Downloading must happen before uploading so that existing Trakt history is known and redundant history writes can be avoided.

### Movies

- A watched movie on Trakt becomes watched in the application when confidently matched.
- A locally watched movie missing from Trakt is added to Trakt history.
- If Trakt supplies a watched timestamp and the local model can preserve it, retain the most recent meaningful timestamp.

### Television

- Watched state is synchronised per episode.
- A Trakt-watched episode becomes watched locally when the series, season, and episode can be confidently identified.
- A locally watched episode missing from Trakt is added to Trakt history.
- Importing one or more watched episodes must not directly mark the entire series watched.
- Series completion is derived using the application's normal rule after episode states have been updated.
- Specials must follow the application's existing inclusion or exclusion policy for series completion.

### Unmatched history

- Do not discard Trakt history that cannot currently be matched to the IPTV catalogue.
- Do not create a speculative local watched record from an ambiguous title.
- Retain enough external identity information to retry matching when the IPTV catalogue is refreshed or changed.
- An unmatched Trakt item remains watched on Trakt and requires no remote modification.

### Retry and idempotency

- The initial sync must be safe to restart after interruption.
- Repeating the sync must not create duplicate history entries.
- Record progress in a way that distinguishes “never started,” “in progress,” “completed,” and “failed but retryable.”
- Network errors must retain local watched information for a later retry.
- Authentication failures must initiate token refresh or ask the user to reconnect, as appropriate.

## Watched-state updates after playback

### Qualification threshold

- A movie qualifies as watched when its current playback position reaches at least 50% of its known duration.
- A television episode qualifies independently when its current playback position reaches at least 50% of its known duration.
- Reaching 50% of one episode does not mark the series or other episodes watched.
- Content without a reliable positive duration cannot qualify through the percentage rule until its duration is known.

The threshold is based on playback position. Seeking to or beyond 50% therefore qualifies unless a later product decision changes the requirement to actual elapsed viewing time.

### Commit timing

Do not submit watched state to Trakt while the playback screen remains active solely because the threshold has been crossed.

Instead:

1. Detect that playback has reached at least 50%.
2. Store a durable pending-watched event for the movie or episode.
3. When the user exits playback and returns to the main UI, mark the item watched locally.
4. Submit the watched event to Trakt.
5. Remove the pending event only after the local update is durable and the Trakt update has succeeded, or retain a separate remote-pending state until Trakt succeeds.

If the user drops below 50% because of a later backward seek, qualification remains based on the maximum playback position reached during that playback session.

### Offline and failure behaviour

- The local watched state must still be updated when the device is offline.
- Failed Trakt writes must enter a durable retry queue.
- Retry when connectivity returns, the app starts, the main UI is resumed, a manual sync is requested, or another safe sync opportunity occurs.
- Deduplicate queued events by media identity.
- Do not show a blocking error every time a background retry fails.
- Surface a concise account or sync warning in Settings when failures remain unresolved.

## Media identity and matching

Reliable identity matching is required for both watched-state writes and recommendation availability checks.

### Match priority

Use the strongest available identity in this order:

1. Exact TMDB ID.
2. Exact IMDb ID.
3. Exact Trakt ID from a previously stored mapping.
4. Normalised title plus release year for movies.
5. Normalised series title, series year, season number, and episode number for episodes.

Provider-specific stream IDs identify playable IPTV items but do not by themselves identify the equivalent Trakt item.

### Match confidence

- External-ID matches are high confidence.
- Title and year matches are acceptable only when they resolve to one unambiguous candidate.
- Title-only matches may be used to display an item only when unique and strongly supported by metadata.
- Title-only or ambiguous matches must never be used for writing watched state to Trakt.
- Normalisation may remove provider prefixes, quality markers, punctuation differences, and harmless whitespace, but must not ignore genuinely distinguishing title information.

### Stored mappings

Persist successful Trakt-to-IPTV mappings so repeated recommendation loads and syncs do not repeat expensive searches. Invalidate or revalidate mappings when the provider account or catalogue changes, when a stream is removed, or when an external ID changes.

## Recommendation retrieval

### Endpoints and ordering

- Use Trakt movie recommendations for the Movies category.
- Use Trakt show recommendations for the Series category.
- Request up to 100 results so that enough candidates may remain after IPTV availability filtering.
- Preserve Trakt's recommendation order after filtering.
- Do not re-sort primarily by popularity or rating because that would discard the personalised ranking.

### Required filters

Apply all of the following:

#### Released media only

- Constrain results to media released or first aired no later than the current date.
- Validate release or first-air dates locally after retrieval.
- Exclude future-dated media.
- Exclude undated media unless another reliable field confirms that it has already been released.
- Compare dates using a consistent timezone and date-only rule so releases are not incorrectly excluded around midnight.

#### Exclude watched media

- Send Trakt's `ignore_watched` recommendation option.
- Also filter against the application's reconciled local watched set.
- Include watched events still pending upload so recently watched media does not reappear while offline.
- For shows, exclude a recommended series when it is considered fully watched by the application's normal completion rule. Partially watched series may remain recommended unless a later product decision excludes any series with watched episodes.

#### IPTV availability only

- Match every recommendation against the current IPTV catalogue.
- Movies must resolve to a playable movie entry.
- Shows must resolve to a playable series containing usable episode data.
- Discard recommendations without a confident catalogue match.
- Trakt's `watchnow` service filters must not be used as a substitute; those refer to conventional streaming services and do not describe the user's IPTV catalogue.

### Recommendation refresh

- Load recommendations after the initial two-way sync.
- Cache successful matched results for a limited period, initially 12 hours.
- Allow a manual refresh.
- Refresh after a provider catalogue change, successful watched-state sync, Trakt reconnection, or cache expiry.
- A refresh failure should retain and display a previously successful cache with an unobtrusive stale-state indication.
- Do not cache OAuth tokens or private Trakt payloads in an unprotected general-purpose cache.

### No-match behaviour

It is valid for Trakt to return recommendations while none can be matched to the IPTV catalogue. Display:

> Trakt has recommendations for you, but none are currently available in your IPTV library.

Do not fill the category using weak or ambiguous title matches merely to produce more results.

## UI states

The Recommended category must support:

1. **Not connected** — explanation and **Connect to Trakt** button.
2. **Waiting for authorisation** — device code, verification URL, expiry feedback, and cancel action.
3. **Initial sync** — “Syncing your watched history…” with non-blocking progress feedback.
4. **Loading recommendations** — normal loading presentation.
5. **Loaded** — matched, released, unwatched recommendations in Trakt order.
6. **No catalogue matches** — explanatory empty state.
7. **Recoverable failure** — concise error and retry action.
8. **Authentication expired** — reconnect action without deleting local watched state.

Changing between Movies and Series must show the corresponding recommendation set and must not restart authentication.

## Trakt settings

Add a Trakt section to application settings containing:

- Connection status.
- Connected Trakt username or display name.
- **Connect to Trakt** when disconnected.
- Last successful watched sync time.
- Last successful recommendation refresh time.
- Pending watched-upload count when non-zero.
- **Sync now** action.
- **Refresh recommendations** action.
- **Disconnect Trakt** action.
- A concise error or reconnect message when appropriate.

Disconnecting Trakt must not clear the application's local watched state.

## Data that must be persisted

The implementation will require persisted representations for:

- Trakt connection and account identity.
- Secure OAuth token material and expiry.
- Initial-sync status.
- Last successful sync and recommendation refresh timestamps.
- External IDs used for media matching.
- Confirmed Trakt-to-IPTV mappings.
- Unmatched Trakt history candidates for later rematching.
- Pending watched uploads.
- Cached matched movie recommendations.
- Cached matched show recommendations.

Exact storage classes and schema are implementation decisions, but upgrades must preserve existing local watched state.

## Error handling

- Distinguish network, authentication, rate-limit, malformed-response, storage, and matching failures.
- Respect Trakt retry and rate-limit headers.
- Never loop aggressively during device authorisation or background retry.
- A failure to load recommendations must not affect ordinary IPTV browsing or playback.
- A failure to upload watched state must not undo the local watched state.
- A failure during the initial merge must be retryable and must not repeat already completed remote writes unnecessarily.
- Log identifiers and error categories useful for diagnosis, but never log OAuth tokens, the client secret, IPTV credentials, or full authentication responses.

## Privacy and user expectations

- Explain before login that watched movies and episodes will be sent to Trakt.
- Connecting Trakt constitutes enabling watched-state synchronisation; it must not happen silently.
- Disconnecting stops future Trakt reads and writes.
- Local watched state remains available after disconnect.
- Do not send IPTV stream URLs, provider credentials, or provider category names to Trakt.
- Send only the media identity and watched-history fields needed by the Trakt API.

## Out of scope for the first version

- Scrobbling continuous playback progress to Trakt.
- Trakt ratings entry from the application.
- Trakt comments or social features.
- Editing Trakt watchlists or collections.
- Importing arbitrary Trakt lists as IPTV categories.
- Replacing the IPTV catalogue with Trakt or conventional streaming availability.
- Automatically marking partially watched series as entirely watched.
- Removing watched history from either Trakt or the application.

## Acceptance criteria

### Category and login

- **Recommended** appears directly below **Trending** in Movies and Series.
- Selecting it while logged out shows the explanatory Trakt panel in the left sidebar.
- The login control is usable with a Fire TV remote.
- Successful device authentication transitions into initial watched synchronisation.

### Initial sync

- A movie watched only on Trakt becomes watched locally after a confident match.
- A movie watched only locally becomes watched on Trakt.
- An episode watched only on Trakt becomes watched locally after a confident match.
- An episode watched only locally becomes watched on Trakt.
- Items watched on both sides do not generate harmful duplicate updates.
- Unmatched or ambiguous items are not incorrectly marked.
- No watched record is removed from either side.
- All pages of a large Trakt watched history are processed.

### Playback updates

- Exiting a movie below 50% does not mark it watched.
- Exiting a movie after reaching 50% marks it watched locally and on Trakt.
- Exiting an episode below 50% does not mark it watched.
- Exiting an episode after reaching 50% marks only that episode watched locally and on Trakt.
- Offline qualifying playback updates local state and uploads successfully after connectivity returns.
- Repeated exits do not create uncontrolled duplicate history events.

### Recommendations

- Movie and series recommendations use their respective Trakt feeds.
- Future and unreleased items are absent.
- Items watched locally, on Trakt, or pending upload are absent.
- Items unavailable in the current IPTV catalogue are absent.
- Available results retain Trakt's relative recommendation order.
- An empty matched result displays the intended explanatory message.
- Recommendation failure does not prevent normal catalogue use.

### Account lifecycle

- Expired access tokens can be refreshed without user intervention when possible.
- Disconnect removes Trakt credentials and stops synchronisation.
- Disconnect does not remove local watched state.
- Reconnecting performs a new safe two-way initial merge.

## Implementation phases

1. **Authentication and secure account state**
   - Device-code UI, token lifecycle, settings status, and disconnect.
2. **Identity resolution and two-way initial sync**
   - Paginated Trakt history retrieval, catalogue matching, local import, remote upload, and retry behaviour.
3. **Playback watched-event integration**
   - 50% qualification, return-to-main-UI commit, durable queue, and Trakt submission.
4. **Recommended category**
   - Logged-out panel, movie/show retrieval, released/watched/catalogue filters, caching, and empty states.
5. **Hardening**
   - Rate limiting, interrupted-sync recovery, catalogue changes, token failures, telemetry hygiene, and Fire TV focus testing.

## Reference documentation

- Trakt authentication: <https://docs.trakt.tv/docs/authentication-oauth>
- Trakt authentication endpoints: <https://docs.trakt.tv/reference/auth>
- Trakt recommendation contract: <https://github.com/trakt/trakt-api/blob/master/projects/api/src/contracts/recommendations/index.ts>
- Trakt media-filter contract: <https://github.com/trakt/trakt-api/blob/master/projects/api/src/contracts/_internal/request/mediaFilterParamsSchema.ts>
- Trakt watched-filter contract: <https://raw.githubusercontent.com/trakt/trakt-api/master/projects/api/src/contracts/_internal/request/ignoreQuerySchema.ts>
- Trakt watched pagination announcement: <https://github.com/trakt/trakt-api/discussions/775>
