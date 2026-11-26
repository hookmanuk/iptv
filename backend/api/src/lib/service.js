'use strict';

// The four calls, kept apart from Azure Functions and from Cosmos so that
// they can be tested against an in-memory store. See docs/user-sync-spec.md.

const {
  ITERATIONS,
  hashPassword,
  verifyPassword,
  issueToken,
  readToken,
} = require('./auth');
const { StoreConflict } = require('./store');

const MAX_FAILURES = 10;
const LOCKOUT_MS = 15 * 60 * 1000;
const MAX_USERNAME = 128;
const MAX_PASSWORD = 256;

/** Small enough that a push finishes well inside a managed Function's 45s. */
const MAX_CHANGES = 500;

/** Cosmos allows 2 MB a document; a long series' episode list is the biggest. */
const MAX_DATA_CHARS = 512 * 1024;
const PAGE_SIZE = 200;
const WRITE_CONCURRENCY = 8;
const WRITE_ATTEMPTS = 3;

/**
 * `<type>:<key>`. Cosmos ids may not hold `/ \ ? #`; the type leads so that a
 * record says what it is, and the client chooses the types.
 */
const RECORD_ID = /^([a-z][A-Za-z]{0,31}):[^/\\?#]{1,200}$/;

class HttpError extends Error {
  constructor(status, message, headers = {}) {
    super(message);
    this.status = status;
    this.headers = headers;
  }
}

function createService({
  store,
  secret,
  now = Date.now,
  iterations = ITERATIONS,
}) {
  if (typeof secret !== 'string' || secret.length < 32) {
    throw new Error('TOKEN_SECRET must be at least 32 characters.');
  }

  function grant(user) {
    return issueToken(user, secret, now());
  }

  function authorise(token) {
    const user = readToken(token, secret, now());
    if (user == null) throw new HttpError(401, 'Sign in again.');
    return user;
  }

  /**
   * Registers the password on a username's first contact, and checks it on
   * every one after. Ten wrong passwords in a row lock the username for a
   * quarter of an hour, so the endpoint cannot be used to guess one.
   */
  async function session(body) {
    const username = text(body?.username, 'username', MAX_USERNAME);
    const password = text(body?.password, 'password', MAX_PASSWORD);
    let auth = await store.getAuth(username);
    if (auth == null) {
      try {
        await store.createAuth({
          user: username,
          ...(await hashPassword(password, iterations)),
          failures: 0,
          lockedUntil: 0,
        });
        return grant(username);
      } catch (error) {
        // Two devices signing in at once: the other got there first.
        if (!(error instanceof StoreConflict)) throw error;
        auth = await store.getAuth(username);
      }
    }
    const wait = auth.lockedUntil - now();
    if (wait > 0) {
      throw new HttpError(429, 'Too many attempts. Try again later.', {
        'Retry-After': String(Math.ceil(wait / 1000)),
      });
    }
    if (await verifyPassword(password, auth)) {
      if (auth.failures > 0) await store.putAuth({ ...auth, failures: 0 });
      return grant(username);
    }
    const failures = auth.failures + 1;
    const locked = failures >= MAX_FAILURES;
    await store.putAuth({
      ...auth,
      failures: locked ? 0 : failures,
      lockedUntil: locked ? now() + LOCKOUT_MS : auth.lockedUntil,
    });
    throw new HttpError(401, 'Wrong username or password.');
  }

  /** Replaces the stored hash after the provider's password has changed. */
  async function changePassword(token, body) {
    const user = authorise(token);
    const password = text(body?.password, 'password', MAX_PASSWORD);
    await store.putAuth({
      user,
      ...(await hashPassword(password, iterations)),
      failures: 0,
      lockedUntil: 0,
    });
    return grant(user);
  }

  /**
   * What changed at or after `since`, a Cosmos `_ts` in seconds. Records
   * from the cursor's own second come back again on the next pull; applying
   * one twice changes nothing, and it means none written in that second are
   * missed. A full answer may span pages, fetched with `page`.
   */
  async function pull(token, query) {
    const user = authorise(token);
    const since = Number.parseInt(query?.since ?? '0', 10);
    if (!Number.isSafeInteger(since) || since < 0) {
      throw new HttpError(400, 'since must be a whole number of seconds.');
    }
    const page = query?.page || null;
    const result = await store.changesSince(user, since, page, PAGE_SIZE);
    let cursor = since;
    const changes = result.docs.map((doc) => {
      if (doc._ts > cursor) cursor = doc._ts;
      return {
        id: doc.id,
        type: doc.type,
        data: doc.data ?? null,
        updatedAt: doc.updatedAt,
        deleted: doc.deleted === true,
      };
    });
    return { changes, cursor, page: result.continuation ?? null };
  }

  /**
   * Stores each change only if it is newer than what is stored, so the last
   * writer wins record by record. A change from the future is taken as
   * happening now, so a device with its clock wrong cannot pin a record.
   */
  async function push(token, body) {
    const user = authorise(token);
    const changes = body?.changes;
    if (!Array.isArray(changes) || changes.length > MAX_CHANGES) {
      throw new HttpError(
        400,
        `changes must be a list of at most ${MAX_CHANGES}.`,
      );
    }
    const at = now();
    const newest = new Map();
    for (const change of changes) {
      const doc = toDoc(user, change, at);
      const seen = newest.get(doc.id);
      if (seen == null || doc.updatedAt > seen.updatedAt) newest.set(doc.id, doc);
    }
    const docs = [...newest.values()];
    const versions = await store.versions(
      user,
      docs.map((doc) => doc.id),
    );
    let stored = 0;
    let stale = 0;
    await eachLimited(docs, WRITE_CONCURRENCY, async (doc) => {
      let version = versions.get(doc.id) ?? null;
      for (let attempt = 1; ; attempt++) {
        if (version != null && version.updatedAt >= doc.updatedAt) {
          stale++;
          return;
        }
        try {
          if (version == null) {
            await store.createRecord(doc);
          } else {
            await store.replaceRecord(doc, version.etag);
          }
          stored++;
          return;
        } catch (error) {
          // Another device wrote it between the read and this write.
          if (!(error instanceof StoreConflict) || attempt >= WRITE_ATTEMPTS) {
            throw error;
          }
          version = await store.version(user, doc.id);
        }
      }
    });
    return { stored, stale };
  }

  return { session, changePassword, pull, push };
}

function text(value, name, max) {
  if (typeof value !== 'string' || value.length === 0 || value.length > max) {
    throw new HttpError(400, `${name} is missing or too long.`);
  }
  return value;
}

function toDoc(user, change, now) {
  const id = change?.id;
  const match = typeof id === 'string' ? RECORD_ID.exec(id) : null;
  if (match == null || match[1] !== change.type) {
    throw new HttpError(400, `Not a record id for its type: ${id}`);
  }
  const updatedAt = change.updatedAt;
  if (!Number.isSafeInteger(updatedAt) || updatedAt <= 0) {
    throw new HttpError(400, `updatedAt must be milliseconds: ${id}`);
  }
  const deleted = change.deleted === true;
  const data = deleted ? null : (change.data ?? null);
  if (JSON.stringify(data).length > MAX_DATA_CHARS) {
    throw new HttpError(413, `Record too large: ${id}`);
  }
  return {
    id,
    user,
    type: change.type,
    data,
    updatedAt: Math.min(updatedAt, now),
    deleted,
  };
}

async function eachLimited(items, limit, task) {
  let next = 0;
  const workers = Array.from(
    { length: Math.min(limit, items.length) },
    async () => {
      while (next < items.length) await task(items[next++]);
    },
  );
  await Promise.all(workers);
}

module.exports = { createService, HttpError, MAX_CHANGES, MAX_FAILURES };
