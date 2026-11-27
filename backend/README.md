# Sync backend

The per-user sync service described in [docs/user-sync-spec.md](../docs/user-sync-spec.md). It is an Azure Static Web App (Free plan) whose managed Functions are the API, with Azure Cosmos DB (free tier) behind it. Both are free permanently.

## Set up

You need the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) and Node.js 20 or later.

```powershell
az login
cd backend
.\provision.ps1 -BudgetEmail you@example.com
.\deploy.ps1
```

`provision.ps1` is safe to run again. It stops before creating anything that would be billed:

- if this subscription's one free-tier Cosmos account is already in use;
- if Azure does not confirm the new account as free tier;
- if the Static Web App is not on the Free plan.

It also keeps the existing token secret, so running it again does not sign devices out.

**The budget only warns. It does not stop spending.** It counts only the `iptv-sync` resource group, not the rest of the subscription. It emails you when that group's charges pass 1% of the amount (the first penny on the default of 1) and again at 100%.

## Staying free

- Keep the database at **1000 RU/s**, set on the database and shared by its containers. Leave autoscale off.
- Don't give a container throughput of its own.
- Don't add regions to the Cosmos account.
- Don't move the Static Web App off the Free plan.

## API

The token goes in the `X-Sync-Token` header. Static Web Apps keeps `Authorization` for its own sign-in.

| Call | Body or query | Answer |
|---|---|---|
| `POST /api/session` | `{username, password}` | `{token, expiresAt}`. Registers the password on first contact. Answers 401 for a wrong password, and 429 after ten wrong passwords in a row (locked for 15 minutes). |
| `POST /api/session/password` | `{password}`, with a token | `{token, expiresAt}`. Replaces the stored hash. |
| `GET /api/sync` | `?since=<seconds>&page=<page>` | `{changes, cursor, page}`. Keep asking with `page` until it is null, then store `cursor` as the next `since`. |
| `POST /api/sync` | `{changes: [{id, type, data, updatedAt, deleted}]}` | `{stored, stale}`. Takes up to 500 changes, and stores only those newer than what is stored. |

A record `id` is `<type>:<key>`, for example `progress:movie:202`, and cannot contain `/ \ ? #`.

## Test

```powershell
cd backend\api
npm test
```

The tests run the service against an in-memory store. Cosmos itself, and the deployed site, must be checked against the real service.

## Resetting a user

If every device has lost its token and the password has changed, delete that user's document from the `auth` container in the portal's Data Explorer. Their next sign-in registers the new password. Their records are kept.
