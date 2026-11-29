const assert = require('node:assert/strict');
const { generateKeyPairSync, sign, webcrypto } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const entry = path.resolve(__dirname, '../supabase/functions/invox-api/index.ts');
const source = fs.readFileSync(entry, 'utf8').replace(/^import .*;\r?\n/, '').replace(/export /g, '');
const runtime = { crypto: webcrypto, Request, Response, Headers, URL, TextEncoder, TextDecoder, Uint8Array, AbortSignal, btoa, atob };
vm.runInNewContext(source + '\nglobalThis.createApi = createHandler;', runtime);

const EPIC_ISSUER = 'https://api.epicgames.dev/epic/oauth/v2';
const EPIC_SUBJECT = 'ab1f86d911d74f4aa8399849e9ca9aa5';
const DESKTOP_CLIENT = 'invox-fixture-desktop';
const ANDROID_CLIENT = 'invox-fixture-android';
const FIXTURE_EPOCH = Date.parse('2026-11-29T14:00:00Z');

function makeKey(kid) {
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  return { privateKey, jwk: { ...publicKey.export({ format: 'jwk' }), alg: 'RS256', use: 'sig', kid } };
}

function epicFixture() {
  const key = makeKey('epic-signing-key');
  const state = { milliseconds: FIXTURE_EPOCH, available: true, keys: [key.jwk], requests: 0 };
  const dependencies = {
    epicClientIds: `${DESKTOP_CLIENT}, ${ANDROID_CLIENT}`,
    now: () => new Date(state.milliseconds).toISOString(),
    async fetchEpicJwks(url, init) {
      assert.equal(url, `${EPIC_ISSUER}/.well-known/jwks.json`);
      assert.equal(init.redirect, 'error');
      assert(init.signal instanceof AbortSignal);
      assert.equal(init.headers.Accept, 'application/json');
      state.requests++;
      return Response.json({ keys: state.keys }, { status: state.available ? 200 : 503 });
    },
  };
  function token(claims = {}, header = {}, signingKey = key) {
    const now = Math.floor(state.milliseconds / 1000);
    const encode = value => Buffer.from(JSON.stringify(value), 'utf8').toString('base64url');
    const input = `${encode({ alg: 'RS256', kid: signingKey.jwk.kid, t: 'id_token', ...header })}.${encode({
      iss: EPIC_ISSUER, aud: DESKTOP_CLIENT, sub: EPIC_SUBJECT, iat: now - 10, exp: now + 3600,
      dn: 'Fã do INVOX', email: 'identidade-nao-persistida@example.test', ...claims,
    })}`;
    return `${input}.${sign('RSA-SHA256', Buffer.from(input), signingKey.privateKey).toString('base64url')}`;
  }
  return { state, dependencies, token };
}

module.exports = { createApi: runtime.createApi, epicFixture, makeKey, EPIC_ISSUER, EPIC_SUBJECT, ANDROID_CLIENT };
