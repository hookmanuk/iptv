'use strict';

const assert = require('node:assert/strict');
const { describe, it, beforeEach } = require('node:test');
const { createService, MAX_CHANGES, MAX_FAILURES } = require('../src/lib/service');
const { MemoryStore, StoreConflict } = require('../src/lib/store');
const { TOKEN_LIFETIME_MS } = require('../src/lib/auth');

const SECRET = 'a-test-secret-that-is-long-enough-for-hmac';
const MINUTE = 60 * 1000;

function setUp() {
  const clock = { now: Date.UTC(2026, 10, 25, 12) };
  const tick = () => clock.now;
  const store = new MemoryStore({ clock: tick });
  // Real PBKDF2, but far fewer rounds, so the suite stays quick.
  const service = createService({ store, secret: SECRET, now: tick, iterations: 1000 });
  return { clock, store, service };
}

async function rejects(promise, status) {
  await assert.rejects(promise, (error) => error.status === status);
}

function change(id, updatedAt, data = { value: id }, extra = {}) {
  return { id, type: id.split(':')[0], updatedAt, data, ...extra };
}

describe('sessions', () => {
  let clock, store, service;
  beforeEach(() => ({ clock, store, service } = setUp()));

  it('registers a password on first contact and checks it after', async () => {
    const first = await service.session({ username: 'alice', password: 'one' });
    assert.ok(first.token);
    assert.equal(first.expiresAt, clock.now + TOKEN_LIFETIME_MS);
    const auth = await store.getAuth('alice');
    assert.notEqual(auth.hash, 'one');
    assert.ok(!JSON.stringify(auth).includes('"one"'));

    assert.ok((await service.session({ username: 'alice', password: 'one' })).token);
    await rejects(service.session({ username: 'alice', password: 'two' }), 401);
  });

  it('keeps usernames exactly as given', async () => {
    await service.session({ username: 'Alice', password: 'one' });
    await service.session({ username: 'alice', password: 'two' });
    assert.ok(await store.getAuth('Alice'));
    assert.ok(await store.getAuth('alice'));
  });

  it('locks a username after repeated wrong passwords', async () => {
    await service.session({ username: 'alice', password: 'one' });
    for (let i = 0; i < MAX_FAILURES; i++) {
      await rejects(service.session({ username: 'alice', password: 'guess' }), 401);
    }
    // Locked: even the right password is turned away for now.
    await rejects(service.session({ username: 'alice', password: 'one' }), 429);
    clock.now += 16 * MINUTE;
    assert.ok((await service.session({ username: 'alice', password: 'one' })).token);
  });

  it('a right password clears the count of wrong ones', async () => {
    await service.session({ username: 'alice', password: 'one' });
    for (let i = 0; i < MAX_FAILURES - 1; i++) {
      await rejects(service.session({ username: 'alice', password: 'guess' }), 401);
    }
    await service.session({ username: 'alice', password: 'one' });
    await rejects(service.session({ username: 'alice', password: 'guess' }), 401);
    assert.ok((await service.session({ username: 'alice', password: 'one' })).token);
  });

  it('two devices signing in at once both get in', async () => {
    const racing = new MemoryStore();
    const getAuth = racing.getAuth.bind(racing);
    // Both read "no user" before either has written one.
    racing.getAuth = async (user) => {
      const auth = await getAuth(user);
      await new Promise((resolve) => setImmediate(resolve));
      return auth;
    };
    const both = createService({ store: racing, secret: SECRET, iterations: 1000 });
    const results = await Promise.all([
      both.session({ username: 'alice', password: 'one' }),
      both.session({ username: 'alice', password: 'one' }),
    ]);
    assert.ok(results.every((result) => result.token));
  });

  it('a device with a token can change the password', async () => {
    const { token } = await service.session({ username: 'alice', password: 'one' });
    assert.ok((await service.changePassword(token, { password: 'two' })).token);
    await rejects(service.session({ username: 'alice', password: 'one' }), 401);
    assert.ok((await service.session({ username: 'alice', password: 'two' })).token);
  });

  it('refuses missing credentials', async () => {
    await rejects(service.session({ username: 'alice' }), 400);
    await rejects(service.session({ password: 'one' }), 400);
    await rejects(service.session(undefined), 400);
  });

  it('refuses a forged, mangled or expired token', async () => {
    const { token } = await service.session({ username: 'alice', password: 'one' });
    const [payload] = token.split('.');
    const forged = `${Buffer.from(JSON.stringify({ u: 'bob', exp: clock.now * 2 })).toString('base64url')}.${token.split('.')[1]}`;
    await rejects(service.pull(forged, {}), 401);
    await rejects(service.pull(`${payload}.`, {}), 401);
    await rejects(service.pull('nonsense', {}), 401);
    await rejects(service.pull(null, {}), 401);
    clock.now += TOKEN_LIFETIME_MS;
    await rejects(service.pull(token, {}), 401);
  });

  it('will not start without a real secret', () => {
    assert.throws(() => createService({ store: new MemoryStore(), secret: 'short' }));
  });
});

describe('sync', () => {
  let clock, store, service, alice, bob;
  beforeEach(async () => {
    ({ clock, store, service } = setUp());
    alice = (await service.session({ username: 'alice', password: 'one' })).token;
    bob = (await service.session({ username: 'bob', password: 'two' })).token;
  });

  it('carries a change from one device to another', async () => {
    const at = clock.now;
    assert.deepEqual(
      await service.push(alice, { changes: [change('progress:movie:1', at, { position: 5 })] }),
      { stored: 1, stale: 0 },
    );
    const pulled = await service.pull(alice, { since: '0' });
    assert.deepEqual(pulled.changes, [
      { id: 'progress:movie:1', type: 'progress', data: { position: 5 }, updatedAt: at, deleted: false },
    ]);
    assert.equal(pulled.cursor, Math.floor(at / 1000));
    assert.equal(pulled.page, null);
  });

  it('keeps each user to their own records', async () => {
    await service.push(alice, { changes: [change('progress:movie:1', clock.now)] });
    assert.deepEqual((await service.pull(bob, {})).changes, []);
  });

  it('lets the newest change win, record by record', async () => {
    const at = clock.now - 10 * MINUTE;
    await service.push(alice, { changes: [change('progress:movie:1', at, { position: 5 })] });
    const older = await service.push(alice, {
      changes: [change('progress:movie:1', at - MINUTE, { position: 1 })],
    });
    const same = await service.push(alice, {
      changes: [change('progress:movie:1', at, { position: 2 })],
    });
    const newer = await service.push(alice, {
      changes: [change('progress:movie:1', at + MINUTE, { position: 9 })],
    });
    assert.deepEqual([older, same, newer], [
      { stored: 0, stale: 1 },
      { stored: 0, stale: 1 },
      { stored: 1, stale: 0 },
    ]);
    const [record] = (await service.pull(alice, {})).changes;
    assert.deepEqual(record.data, { position: 9 });
  });

  it('takes the newest of one id pushed twice in a batch', async () => {
    const at = clock.now - MINUTE;
    const result = await service.push(alice, {
      changes: [
        change('progress:movie:1', at + 1, { position: 9 }),
        change('progress:movie:1', at, { position: 1 }),
      ],
    });
    assert.deepEqual(result, { stored: 1, stale: 0 });
    assert.deepEqual((await service.pull(alice, {})).changes[0].data, { position: 9 });
  });

  it('carries a deletion as a tombstone', async () => {
    const at = clock.now - MINUTE;
    await service.push(alice, { changes: [change('progress:movie:1', at)] });
    await service.push(alice, {
      changes: [change('progress:movie:1', at + 1, { ignored: true }, { deleted: true })],
    });
    const [record] = (await service.pull(alice, {})).changes;
    assert.equal(record.deleted, true);
    assert.equal(record.data, null);
  });

  it('treats a change from the future as happening now', async () => {
    await service.push(alice, {
      changes: [change('progress:movie:1', clock.now + 365 * 24 * 60 * MINUTE)],
    });
    const [record] = (await service.pull(alice, {})).changes;
    assert.equal(record.updatedAt, clock.now);
    // So a later, honest change still beats it.
    clock.now += MINUTE;
    const result = await service.push(alice, { changes: [change('progress:movie:1', clock.now)] });
    assert.equal(result.stored, 1);
  });

  it('pulls only what changed since the cursor, from its second on', async () => {
    await service.push(alice, { changes: [change('progress:movie:1', clock.now)] });
    const { cursor } = await service.pull(alice, {});
    clock.now += MINUTE;
    await service.push(alice, { changes: [change('progress:movie:2', clock.now)] });
    const later = await service.pull(alice, { since: String(cursor) });
    // The cursor's own second comes back again; nothing before it does.
    assert.deepEqual(later.changes.map((record) => record.id), ['progress:movie:1', 'progress:movie:2']);
    const next = await service.pull(alice, { since: String(later.cursor) });
    assert.deepEqual(next.changes.map((record) => record.id), ['progress:movie:2']);
  });

  it('pages a large pull', async () => {
    const changes = [];
    for (let i = 0; i < MAX_CHANGES; i++) changes.push(change(`progress:movie:${i}`, clock.now));
    await service.push(alice, { changes });
    const seen = new Set();
    let page = null;
    let pages = 0;
    do {
      const result = await service.pull(alice, { since: '0', page });
      for (const record of result.changes) seen.add(record.id);
      page = result.page;
      pages++;
    } while (page != null);
    assert.equal(seen.size, MAX_CHANGES);
    assert.ok(pages > 1);
  });

  it('retries a write that lost a race to another device', async () => {
    await service.push(alice, { changes: [change('progress:movie:1', clock.now - 2 * MINUTE)] });
    const replace = store.replaceRecord.bind(store);
    let raced = false;
    store.replaceRecord = async (doc, etag) => {
      if (!raced) {
        raced = true;
        // Another device lands a newer write first.
        await replace({ ...doc, updatedAt: clock.now, data: { other: true } }, etag);
        throw new StoreConflict();
      }
      return replace(doc, etag);
    };
    const result = await service.push(alice, {
      changes: [change('progress:movie:1', clock.now - MINUTE)],
    });
    assert.deepEqual(result, { stored: 0, stale: 1 });
    assert.deepEqual((await service.pull(alice, {})).changes[0].data, { other: true });
  });

  it('refuses malformed changes', async () => {
    const at = clock.now;
    await rejects(service.push(alice, { changes: 'all' }), 400);
    await rejects(service.push(alice, { changes: new Array(MAX_CHANGES + 1).fill(change('a:1', at)) }), 400);
    await rejects(service.push(alice, { changes: [{ ...change('progress:1', at), type: 'favorites' }] }), 400);
    await rejects(service.push(alice, { changes: [change('progress:a/b', at)] }), 400);
    await rejects(service.push(alice, { changes: [change('Progress:1', at)] }), 400);
    await rejects(service.push(alice, { changes: [change('progress:1', 'now')] }), 400);
    await rejects(service.push(alice, { changes: [change('progress:1', at, 'x'.repeat(600 * 1024))] }), 413);
    await rejects(service.pull(alice, { since: '-1' }), 400);
  });
});
