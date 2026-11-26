# User Sync Specification

## Purpose

Keep each viewer's progress, favourites and preferences per user, and carry them between devices signed in with the same Xtream login. The service must run on free tiers only.

This replaces the earlier rule that watch history stays entirely local (README, TMDB recommendations spec). TMDB itself still receives nothing beyond what it does today.

## Identity and access

- A user is identified by their **Xtream username**, used as it is: no hashing, no lowercasing.
- Access is checked against the **Xtream password**, which the server never stores in plain text.
  - On a username's first contact, the server stores a salted, slow hash of the password (PBKDF2 or similar) and returns a token.
  - A later device sends the same username and password. A matching hash returns a token; anything else returns 401.
  - A device that still holds a valid token can replace the stored hash after the password changes.
  - If every device loses its token at the same time as the password changes, the hash document is reset by hand in Cosmos.
- Tokens are HMAC-signed with a server-side secret, carry the username and an expiry of 90 days, and are sent in the `X-Sync-Token` header on every sync call. The password is sent only when a token is issued.
- Ten wrong passwords in a row lock the username for 15 minutes, so the endpoint cannot be used to guess a password.
- The server never calls the IPTV provider. Providers commonly block datacenter IP addresses, and the password hash makes the call unnecessary.
- M3U and direct-stream libraries have no username and are never synced.

## Hosting

| Part | Service | Free allowance |
|---|---|---|
| API | Azure Static Web Apps, Free plan, managed Functions (HTTP) | Included in the plan, with no separate storage account |
| Store | Azure Cosmos DB, free tier | 1000 RU/s and 25 GB, permanently |

These settings are required to keep it free:

- Choose **Apply free tier discount** when creating the Cosmos account. It cannot be added later, and a subscription gets only one free account.
- Provision throughput on the database (shared), fixed at 1000 RU/s or less. Leave autoscale and geo-redundancy off.
- Add a £1 budget alert on the subscription.
- Deploy with `swa deploy`. No GitHub Actions are needed.

The expected load is a household's devices and a few MB of data. Writing one progress record costs about 10 RU, a small fraction of the allowance.

## What is synced

| Synced per user | Stays on the device |
|---|---|
| Watch progress (`progress.v1`) | Catalogue and artwork cache, which can be downloaded again |
| Favourites, in order (`favorites.v1`) | Refresh rates (`display.v1`, `settings.appRefreshRate`), which belong to the television |
| Series episode lists (`series.channels.v1`), which In Progress and watched counts need | TMDB caches (`tmdb.details.v1`, `recommendations.cache.v1`) |
| Recently viewed live channels (`recent.live.v1`) | Card size (`settings.cardFontSize`), which belongs to the screen |
| Upcoming (`upcoming.v1`) | The Xtream account, including its password |
| Dismissed recommendations (`recommendations.dismissed.v1`) | Category selections (`settings.category.*`) |
| Subtitle choices (`subtitles.v1`) | |
| Settings: `browserOnStart`, `showEpisodePlots`, `hideWatchedSeries`, `recommendationSort` | |

## Portable keys

Local records are keyed by stream URL, and an Xtream URL carries the server, username and password (`host/movie/<user>/<pass>/123.mkv`). If those URLs were synced as keys, passwords would be uploaded, and the keys would break when the provider changes host or the password changes.

The cloud uses portable keys instead, and the client translates between them and local URLs at the sync boundary:

| Item | Key |
|---|---|
| Film | `movie:<stream_id>` |
| Episode | `episode:<episode_id>` |
| Series | `series:<series_id>` |
| Live channel | `live:<stream_id>` |

A local record whose URL cannot be mapped to a portable key is not synced.

## Storage layout

- Two Cosmos containers, `records` and `auth`, both partitioned on `/user` and sharing the database's 1000 RU/s. Every query stays inside one partition.
- Only `_ts` is indexed (and `id`, which Cosmos always indexes), so each write costs as little as possible.
- One document per record, never one document per collection: 20,000 progress entries would come close to Cosmos's 2 MB document limit.

```json
{
  "id": "progress:movie:123",
  "user": "<xtream username>",
  "type": "progress",
  "data": { "position": 812000, "duration": 6120000 },
  "updatedAt": 1795600000000,
  "deleted": false
}
```

- Lists are stored **one record per item, never as one document holding the whole list**, so that two devices' changes combine rather than one list replacing the other:

  | List | Record | Order |
  |---|---|---|
  | Favourites | `favorite:live:101`, holding its position | By position. Moving a channel rewrites only its own record, with a position between its new neighbours (fractional indexing), so two devices reordering different channels combine. Ties go by key. |
  | Recently viewed | `recentLive:live:101`, holding when it was watched | Newest first, the 20 newest across all devices |
  | Upcoming | `upcoming:<tmdb key>` | When it was added |
  | Dismissed recommendations | `dismissed:<key>` | None |

- Settings cannot be combined, since each is one value. Each setting is its own record (`setting:browserOnStart`), and the most recent change wins.
- The password hash is stored as one document per user in the `auth` container, so a sync call can never read or overwrite it.

## API

| Call | Purpose |
|---|---|
| `POST /api/session` `{username, password}` | Registers the hash on first contact, or checks it, then returns a token |
| `POST /api/session/password` `{password}` with a token | Replaces the stored hash after a password change |
| `GET /api/sync?since=<cursor>` | Returns documents changed after the cursor (Cosmos `_ts`), and a new cursor |
| `POST /api/sync` `{changes: [...]}` | Upserts each change only if its `updatedAt` is newer than the stored one |

- Conflicts are resolved per record, and the last writer wins. Because every item is its own record, two devices with different data end up with the union of both. Only a change to the **same** item competes, and the newer one wins.
- A device's first sync pushes everything it holds and then pulls, so two devices that were used apart are combined.
- Deletes, such as an unstarred channel or a title marked unwatched, are written as tombstones (`deleted: true`) so that other devices receive them.
- The server clamps an `updatedAt` from the future to its own time, so that a device with a wrong clock cannot pin a record.

## Client

- The client works offline first: local storage remains the source of truth, and the app behaves exactly as it does today when the service cannot be reached.
- A new `lib/sync.dart` holds the HTTP client, the token and a **persisted outbox**.
- The `Library` save paths add each change to the outbox. `Library.applyRemote()` merges pulled changes without adding them back to it.
- **Push:** after 30 s without further changes, when the player closes, and when the app goes to the background. Playback still saves progress locally every few seconds, but that saving does not trigger a push.
- **Pull:** on start-up after the library loads, when the app returns to the foreground, and when the home screen is opened.

## Per-user local storage

- Synced keys are prefixed with the user (`u.<username>.progress.v1`), so that each Xtream login on a shared device sees its own data.
- A one-off migration moves the current global keys under the account that is signed in at the time.
  - The history recorded before users existed belongs to the **first** Xtream login the device sees. That is the signed-in account on an existing install, or the first sign-in after using a playlist. A marker (`users.legacyAdopted.v1`) makes sure no later login inherits it too.
  - The migration writes the data from memory and removes the shared keys only once those writes have landed. A save that is still in flight at that moment is therefore kept.
- Signing in with a different Xtream login switches to that user's keys.

## Phases

1. **Local only:** portable keys, per-user prefixes and the migration. No cloud is needed.
2. **Backend:** the Static Web App, Cosmos, the four calls and the budget alert.
3. **Sync progress and favourites.**
4. **Sync the rest:** episode lists, recently viewed, upcoming, dismissed recommendations, subtitles and settings.

## Testing

- Sync client tests use `MockClient`, as the existing API tests do: push and pull, the outbox kept across restarts, last-writer-wins merges, tombstones, and 401 handling.
- Portable key tests cover each URL shape, and confirm that no password reaches a synced payload.
- Migration tests confirm that existing global keys arrive intact under the signed-in user.
- The backend and Cosmos setup have no automated coverage and must be checked against the deployed service.
