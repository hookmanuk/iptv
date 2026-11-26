'use strict';

// Two containers in one database whose 1000 RU/s they share: `auth`, one
// password hash per user, and `records`, one document per synced record.
// Both are partitioned on /user, so every call stays inside one partition.

/** A write lost a race: the document exists, or changed since it was read. */
class StoreConflict extends Error {}

const AUTH_ID = 'auth';

class CosmosStore {
  constructor({ endpoint, key, database = 'iptv' }) {
    // Required here rather than at the top, so that tests never load the SDK.
    const { CosmosClient } = require('@azure/cosmos');
    const db = new CosmosClient({ endpoint, key }).database(database);
    this.auth = db.container('auth');
    this.records = db.container('records');
  }

  async getAuth(user) {
    const doc = await read(this.auth.item(AUTH_ID, user));
    if (doc == null) return null;
    const { id, _rid, _self, _etag, _attachments, _ts, ...auth } = doc;
    return auth;
  }

  async createAuth(auth) {
    await conflicts(() => this.auth.items.create({ id: AUTH_ID, ...auth }));
  }

  async putAuth(auth) {
    await this.auth.items.upsert({ id: AUTH_ID, ...auth });
  }

  /** What is stored of each of [ids], by id: when it changed and its etag. */
  async versions(user, ids) {
    const found = new Map();
    for (let start = 0; start < ids.length; start += 100) {
      const { resources } = await this.records.items
        .query(
          {
            query:
              'SELECT c.id, c.updatedAt, c._etag FROM c ' +
              'WHERE ARRAY_CONTAINS(@ids, c.id)',
            parameters: [{ name: '@ids', value: ids.slice(start, start + 100) }],
          },
          { partitionKey: user },
        )
        .fetchAll();
      for (const doc of resources) {
        found.set(doc.id, { updatedAt: doc.updatedAt, etag: doc._etag });
      }
    }
    return found;
  }

  async version(user, id) {
    const doc = await read(this.records.item(id, user));
    return doc == null ? null : { updatedAt: doc.updatedAt, etag: doc._etag };
  }

  async createRecord(doc) {
    await conflicts(() => this.records.items.create(doc));
  }

  async replaceRecord(doc, etag) {
    await conflicts(() =>
      this.records.item(doc.id, doc.user).replace(doc, {
        accessCondition: { type: 'IfMatch', condition: etag },
      }),
    );
  }

  async changesSince(user, since, continuation, limit) {
    const response = await this.records.items
      .query(
        {
          query:
            'SELECT c.id, c.type, c.data, c.updatedAt, c.deleted, c._ts ' +
            'FROM c WHERE c._ts >= @since ORDER BY c._ts',
          parameters: [{ name: '@since', value: since }],
        },
        {
          partitionKey: user,
          maxItemCount: limit,
          continuationToken: continuation ?? undefined,
        },
      )
      .fetchNext();
    return {
      docs: response.resources,
      continuation: response.continuationToken ?? null,
    };
  }
}

async function read(item) {
  try {
    const { resource } = await item.read();
    return resource ?? null;
  } catch (error) {
    if (statusOf(error) === 404) return null;
    throw error;
  }
}

async function conflicts(write) {
  try {
    await write();
  } catch (error) {
    // 404 too: a record replaced after it was deleted by hand.
    if ([404, 409, 412].includes(statusOf(error))) throw new StoreConflict();
    throw error;
  }
}

function statusOf(error) {
  return error?.code ?? error?.statusCode;
}

/** The same calls held in memory, for tests. */
class MemoryStore {
  constructor({ clock = Date.now } = {}) {
    this.clock = clock;
    this.authByUser = new Map();
    this.recordsByKey = new Map();
    this.nextEtag = 1;
  }

  async getAuth(user) {
    const auth = this.authByUser.get(user);
    return auth == null ? null : { ...auth };
  }

  async createAuth(auth) {
    if (this.authByUser.has(auth.user)) throw new StoreConflict();
    this.authByUser.set(auth.user, { ...auth });
  }

  async putAuth(auth) {
    this.authByUser.set(auth.user, { ...auth });
  }

  async versions(user, ids) {
    const found = new Map();
    for (const id of ids) {
      const version = await this.version(user, id);
      if (version != null) found.set(id, version);
    }
    return found;
  }

  async version(user, id) {
    const stored = this.recordsByKey.get(`${user}\n${id}`);
    return stored == null
      ? null
      : { updatedAt: stored.doc.updatedAt, etag: stored.etag };
  }

  async createRecord(doc) {
    const key = `${doc.user}\n${doc.id}`;
    if (this.recordsByKey.has(key)) throw new StoreConflict();
    this._write(key, doc);
  }

  async replaceRecord(doc, etag) {
    const key = `${doc.user}\n${doc.id}`;
    if (this.recordsByKey.get(key)?.etag !== etag) throw new StoreConflict();
    this._write(key, doc);
  }

  _write(key, doc) {
    this.recordsByKey.set(key, {
      doc: { ...doc },
      etag: String(this.nextEtag++),
      ts: Math.floor(this.clock() / 1000),
    });
  }

  async changesSince(user, since, continuation, limit) {
    const matching = [...this.recordsByKey.values()]
      .filter(({ doc, ts }) => doc.user === user && ts >= since)
      .sort((left, right) => left.ts - right.ts);
    const start = continuation == null ? 0 : Number(continuation);
    const end = start + limit;
    return {
      docs: matching
        .slice(start, end)
        .map(({ doc, ts }) => ({ ...doc, _ts: ts })),
      continuation: end < matching.length ? String(end) : null,
    };
  }
}

module.exports = { CosmosStore, MemoryStore, StoreConflict };
