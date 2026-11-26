'use strict';

// Passwords are checked, never kept: the store holds a salted PBKDF2 hash,
// and a sign-in hands back a signed token so that the password crosses the
// wire once per device rather than with every sync.

const crypto = require('node:crypto');
const { promisify } = require('node:util');

const pbkdf2 = promisify(crypto.pbkdf2);

/** OWASP's figure for PBKDF2-HMAC-SHA256. */
const ITERATIONS = 600000;
const HASH_BYTES = 32;
const TOKEN_LIFETIME_MS = 90 * 24 * 60 * 60 * 1000;

async function hashPassword(password, iterations = ITERATIONS) {
  const salt = crypto.randomBytes(16);
  const hash = await pbkdf2(password, salt, iterations, HASH_BYTES, 'sha256');
  return {
    salt: salt.toString('base64'),
    iterations,
    hash: hash.toString('base64'),
  };
}

async function verifyPassword(password, stored) {
  const expected = Buffer.from(stored.hash, 'base64');
  const actual = await pbkdf2(
    password,
    Buffer.from(stored.salt, 'base64'),
    stored.iterations,
    expected.length,
    'sha256',
  );
  return crypto.timingSafeEqual(actual, expected);
}

function sign(payload, secret) {
  return crypto.createHmac('sha256', secret).update(payload).digest('base64url');
}

function issueToken(user, secret, now) {
  const expiresAt = now + TOKEN_LIFETIME_MS;
  const payload = Buffer.from(JSON.stringify({ u: user, exp: expiresAt }))
    .toString('base64url');
  return { token: `${payload}.${sign(payload, secret)}`, expiresAt };
}

/** The user a token was issued to, or null for one forged, mangled or old. */
function readToken(token, secret, now) {
  if (typeof token !== 'string') return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const [payload, signature] = parts;
  const expected = Buffer.from(sign(payload, secret));
  const given = Buffer.from(signature);
  if (given.length !== expected.length) return null;
  if (!crypto.timingSafeEqual(given, expected)) return null;
  try {
    const { u, exp } = JSON.parse(Buffer.from(payload, 'base64url').toString());
    return typeof u === 'string' && typeof exp === 'number' && exp > now
      ? u
      : null;
  } catch {
    return null;
  }
}

module.exports = {
  ITERATIONS,
  TOKEN_LIFETIME_MS,
  hashPassword,
  verifyPassword,
  issueToken,
  readToken,
};
