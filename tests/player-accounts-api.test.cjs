const assert = require('node:assert/strict');
const { webcrypto } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const entry = path.resolve(__dirname, '../supabase/functions/invox-api/index.ts');
const source = fs.readFileSync(entry, 'utf8').replace(/^import .*;\r?\n/, '').replace(/export /g, '');
const runtime = { crypto: webcrypto, Request, Response, Headers, URL, TextEncoder, TextDecoder, Uint8Array, btoa, atob };
vm.runInNewContext(source + '\nglobalThis.createApi = createHandler;', runtime);

const playerId = '10000000-0000-4000-8000-000000000001';
const adminId = '10000000-0000-4000-8000-000000000002';
const createdAt = '2026-11-28T15:00:00.000Z';
const banTime = '2026-11-28T16:00:00.000Z';
const profile = { id: playerId, displayName: 'Fã do INVOX', createdAt };
const asAdminRow = (bannedAt = null, banReason = null) => ({ ...profile, bannedAt, banReason });

// getUser is the verification boundary. These markers are accepted solely by the fake Auth service.
const token = (amr, sub = playerId) => `fixture.${Buffer.from(JSON.stringify({ sub, amr })).toString('base64url')}.signature`;
const playerUser = { id: playerId, email: 'private@example.test', user_metadata: { admin: true }, email_confirmed_at: createdAt };
const adminUser = { id: adminId, email: 'admin@example.test', email_confirmed_at: createdAt };
const oauth = token([{ method: 'oauth', timestamp: 0 }], adminId);
const refreshed = token(['oauth', 'token_refresh']);
const password = token([{ method: 'password', timestamp: 0 }]);

function harness() {
  const sessions = new Map([[oauth, playerUser], [refreshed, playerUser], [password, playerUser], ['admin', adminUser]]);
  const errors = new Map();
  const calls = [];
  const controls = { enabled: true, profileStatus: 'active', profile, adminError: null, rate: true, after: null };
  let player = asAdminRow();
  const handler = runtime.createApi({
    rateSecret: 'fixture',
    service: {
      auth: {
        async getUser(authToken) {
          calls.push(['auth', null]);
          return sessions.has(authToken) ? { data: { user: sessions.get(authToken) } }
            : { error: errors.get(authToken) || { status: 401, code: 'bad_jwt' } };
        },
      },
      from(table) {
        assert.equal(table, 'invox_admins');
        const filters = {};
        return {
          select() { return this; },
          eq(column, value) { filters[column] = value; return this; },
          async maybeSingle() {
            assert.equal(filters.enabled, true);
            const data = controls.enabled && filters.user_id === adminId
              ? { email: adminUser.email, username: 'admin', enabled: true, user_id: adminId } : null;
            return { data };
          },
        };
      },
      async rpc(name, args) {
        calls.push([name, args]);
        if (name === 'invox_take_rate_limit') return { data: controls.rate };
        if (name === 'invox_player_bootstrap') {
          assert.equal(args.p_user_id, playerId, 'Use the Auth-verified identity');
          return { data: { status: controls.profileStatus, account: { ...controls.profile, email: playerUser.email } } };
        }
        assert.equal(args.p_admin_id, adminId);
        if (controls.adminError) return { error: controls.adminError };
        if (name === 'invox_admin_players_list') return { data: { players: [player], nextCursor: controls.after } };
        assert.equal(name, 'invox_admin_player_set_banned');
        assert.equal(args.p_user_id, playerId);
        player = args.p_banned ? asAdminRow(banTime, args.p_reason) : asAdminRow();
        controls.profileStatus = args.p_banned ? 'banned' : 'active';
        return { data: { status: controls.profileStatus, account: player } };
      },
    },
  });
  async function post(action, fields, authToken) {
    const headers = { 'Content-Type': 'application/json' };
    if (authToken) headers.Authorization = `Bearer ${authToken}`;
    const response = await handler(new Request('https://example.test/functions/v1/invox-api', {
      method: 'POST', headers, body: JSON.stringify({ action, ...fields }),
    }));
    assert.equal(response.headers.get('Cache-Control'), 'no-store');
    return { status: response.status, body: await response.json(), retryAfter: response.headers.get('Retry-After') };
  }
  return { post, controls, calls, errors };
}

async function expectError(response, status, code) {
  const result = await response;
  assert.equal(result.status, status);
  assert.equal(result.body.error.code, code);
  assert.equal(typeof result.body.error.message, 'string');
  assert(!result.body.account);
  return result;
}

module.exports = (async () => {
  const { post, controls, calls, errors } = harness();
  const bootstrap = authToken => post('player-bootstrap', {}, authToken);
  const list = (fields, authToken = 'admin') => post('admin-players-list', fields, authToken);

  await expectError(bootstrap(), 401, 'invalid_session');
  await expectError(bootstrap('expired-token'), 401, 'invalid_session');
  await expectError(post('player-bootstrap', { userId: adminId }, oauth), 400, 'invalid_input');
  assert.equal(calls.length, 0);

  const expired = token(['oauth'], 'expired');
  errors.set(expired, { status: 403, code: 'bad_jwt' });
  await expectError(bootstrap(expired), 401, 'invalid_session');
  const disconnected = token(['oauth'], 'unreachable');
  errors.set(disconnected, { status: 503 });
  await expectError(bootstrap(disconnected), 503, 'offline');
  await expectError(bootstrap(password), 403, 'google_required');
  assert.equal(calls.filter(([name]) => name === 'invox_player_bootstrap').length, 0);

  assert.deepEqual((await bootstrap(oauth)).body, { account: profile });
  assert.deepEqual((await bootstrap(refreshed)).body, { account: profile });
  controls.profileStatus = 'google_required';
  await expectError(bootstrap(oauth), 403, 'google_required');
  controls.profileStatus = 'active';
  controls.profile = { ...profile, id: adminId };
  await expectError(bootstrap(oauth), 503, 'offline');
  controls.profile = profile;
  controls.rate = false;
  assert.equal((await expectError(bootstrap(oauth), 429, 'rate_limited')).retryAfter, '60');
  controls.rate = true;

  await expectError(list({}, oauth), 403, 'forbidden');
  controls.enabled = false;
  await expectError(list({}), 403, 'forbidden');
  controls.enabled = true;
  for (const fields of [{ query: 'x'.repeat(81) }, { limit: 0 }, { limit: 101 }, { after: 'invalid' }]) {
    await expectError(list(fields), 400, 'invalid_input');
  }
  controls.after = playerId;
  const listResult = await list({ query: ' Fã ', limit: 1, after: adminId });
  assert.deepEqual(listResult.body, { players: [asAdminRow()], nextCursor: playerId });
  assert.deepEqual(JSON.parse(JSON.stringify(calls.at(-1)[1])), { p_admin_id: adminId, p_query: 'Fã', p_limit: 1, p_after: adminId });

  const ban = (fields, authToken = 'admin') => post('admin-player-set-banned', { playerId, ...fields }, authToken);
  await expectError(ban({ banned: true }, oauth), 403, 'forbidden');
  await expectError(ban({ banned: 'true' }), 400, 'invalid_input');
  await expectError(ban({ banned: true, reason: 'x'.repeat(241) }), 400, 'invalid_input');
  const banned = await ban({ banned: true, reason: ' Regra da comunidade ' });
  assert.deepEqual(banned.body, { status: 'banned', account: asAdminRow(banTime, 'Regra da comunidade') });
  await expectError(bootstrap(oauth), 403, 'account_banned');
  assert.deepEqual((await ban({ banned: false })).body, { status: 'active', account: asAdminRow() });
  assert.deepEqual((await bootstrap(refreshed)).body, { account: profile });

  controls.adminError = { code: 'P0002', detail: 'private SQL detail' };
  await expectError(ban({ banned: true }), 404, 'player_not_found');
  controls.adminError = { code: '42501', detail: 'private SQL detail' };
  await expectError(list({}), 403, 'forbidden');
  controls.adminError = { code: 'server error', detail: 'private SQL detail' };
  const unexpected = await expectError(list({}), 503, 'offline');
  assert(!JSON.stringify(unexpected.body).includes('private SQL detail'));
})();
