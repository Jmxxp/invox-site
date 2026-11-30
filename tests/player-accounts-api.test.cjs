const assert = require('node:assert/strict');
const { createApi, epicFixture, makeKey, EPIC_ISSUER, EPIC_ISSUER_V1, EPIC_SUBJECT, ANDROID_CLIENT } = require('./epic-identity-fixture.cjs');

const playerId = '10000000-0000-4000-8000-000000000001';
const adminId = '10000000-0000-4000-8000-000000000002';
const createdAt = '2026-11-28T15:00:00.000Z';
const banTime = '2026-11-28T16:00:00.000Z';
const profile = { id: playerId, displayName: 'Fã do INVOX', createdAt };
const asAdminRow = (bannedAt = null, banReason = null) => ({ ...profile, bannedAt, banReason });

const playerUser = { id: playerId, email: 'private@example.test', user_metadata: { admin: true }, email_confirmed_at: createdAt };
const adminUser = { id: adminId, email: 'admin@example.test', email_confirmed_at: createdAt };
const oldGoogle = `fixture.${Buffer.from(JSON.stringify({ sub: playerId, amr: [{ method: 'oauth', timestamp: 0 }] })).toString('base64url')}.signature`;

function harness() {
  const epic = epicFixture();
  const sessions = new Map([[oldGoogle, playerUser], ['admin', adminUser]]);
  const calls = [];
  const controls = { enabled: true, profileStatus: 'active', profile, adminError: null, rate: true, after: null };
  let player = asAdminRow();
  const handler = createApi({
    ...epic.dependencies,
    rateSecret: 'fixture',
    service: {
      auth: {
        async getUser(authToken) {
          calls.push(['auth', null]);
          return sessions.has(authToken) ? { data: { user: sessions.get(authToken) } }
            : { error: { status: 401, code: 'bad_jwt' } };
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
        if (name === 'invox_epic_player_bootstrap') {
          assert.equal(args.p_epic_account_id, EPIC_SUBJECT, 'Use the Epic-verified identity');
          assert.deepEqual(Object.keys(args).sort(), ['p_display_name', 'p_epic_account_id']);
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
  return { post, controls, calls, epic };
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
  const { post, controls, calls, epic } = harness();
  const epicToken = epic.token();
  const androidToken = epic.token({ aud: ANDROID_CLIENT });
  const nativeEpicToken = epic.token({ iss: EPIC_ISSUER_V1 });
  const bootstrap = authToken => post('player-bootstrap', {}, authToken);
  const list = (fields, authToken = 'admin') => post('admin-players-list', fields, authToken);

  await expectError(bootstrap(), 401, 'invalid_session');
  await expectError(bootstrap('expired-token'), 401, 'invalid_session');
  await expectError(post('player-bootstrap', { userId: adminId }, epicToken), 400, 'invalid_input');
  await expectError(post('player-bootstrap', { epicAccountId: EPIC_SUBJECT }, epicToken), 400, 'invalid_input');
  await expectError(post('player-bootstrap', { displayName: 'nome forjado' }, epicToken), 400, 'invalid_input');
  await expectError(bootstrap(oldGoogle), 401, 'invalid_session');
  await expectError(bootstrap('admin'), 401, 'invalid_session');
  const seconds = epic.state.milliseconds / 1000;
  for (const claims of [
    { exp: seconds - 1 }, { iat: seconds + 120 }, { nbf: seconds + 120 },
    { exp: String(seconds + 60) }, { iss: `${EPIC_ISSUER}.example.test` },
    { aud: 'different-game-client' }, { sub: adminId }, { sub: EPIC_SUBJECT.toUpperCase() },
  ]) await expectError(bootstrap(epic.token(claims)), 401, 'invalid_session');
  for (const header of [{ alg: 'none' }, { alg: 'HS256' }, { t: 'epic_id' }, { crit: ['test'] }]) {
    await expectError(bootstrap(epic.token({}, header)), 401, 'invalid_session');
  }
  assert.equal(calls.length, 0);
  assert.equal(epic.state.requests, 0, 'Wrong issuer, type, audience and timestamps never fetch keys');
  assert.equal(epic.state.v1.requests, 0);

  const forgedKey = makeKey('epic-signing-key');
  await expectError(bootstrap(epic.token({}, {}, forgedKey)), 401, 'invalid_session');
  assert.equal(calls.length, 0, 'Failed signatures cannot provision accounts');

  const signedIn = await Promise.all([bootstrap(epicToken), bootstrap(androidToken), bootstrap(nativeEpicToken)]);
  for (const result of signedIn) assert.deepEqual(result.body, { account: profile, dailyRewards: true, birthdayRewards: true });
  assert.equal(epic.state.requests, 1, 'The verified public keys are reused');
  assert.equal(epic.state.v1.requests, 1, 'Native Epic v1 JWTs use their own JWKS even during the v2 refresh cooldown');
  await expectError(bootstrap(epic.token({ iss: EPIC_ISSUER_V1 }, {}, epic.keys.v2)), 401, 'invalid_session');
  await expectError(bootstrap(epic.token({ iss: EPIC_ISSUER }, {}, epic.keys.v1)), 401, 'invalid_session');
  assert.equal(epic.state.v1.requests, 1, 'v2 keys cannot validate tokens claiming v1 even when the key IDs are the same');
  assert.equal(epic.state.requests, 1, 'v1 keys cannot validate tokens claiming v2 even when the key IDs are the same');
  assert.equal(calls.at(-1)[1].p_display_name, profile.displayName);
  assert.deepEqual((await bootstrap(epic.token({ dn: null }))).body, { account: profile, dailyRewards: true, birthdayRewards: true });
  assert.equal(calls.at(-1)[1].p_display_name, null, 'Missing dn lets the database preserve the prior name');
  assert.deepEqual((await bootstrap(epic.token({ dn: 'A\u0000stral 🚀' }))).body, { account: profile, dailyRewards: true, birthdayRewards: true });
  assert.equal(calls.at(-1)[1].p_display_name, 'Astral 🚀');
  controls.profileStatus = 'unexpected';
  await expectError(bootstrap(epicToken), 503, 'offline');
  controls.profileStatus = 'active';
  controls.profile = { ...profile, id: 'bad-db-id' };
  await expectError(bootstrap(epicToken), 503, 'offline');
  controls.profile = profile;
  controls.rate = false;
  assert.equal((await expectError(bootstrap(epicToken), 429, 'rate_limited')).retryAfter, '60');
  controls.rate = true;

  const rotatedKey = makeKey('next-epic-key');
  await expectError(bootstrap(epic.token({}, {}, rotatedKey)), 401, 'invalid_session');
  assert.equal(epic.state.requests, 1, 'Unknown key ids do not bypass the refresh cooldown');
  epic.state.keys = [rotatedKey.jwk];
  epic.state.milliseconds += 16000;
  const nextToken = epic.token({}, {}, rotatedKey);
  const rotated = await Promise.all([bootstrap(nextToken), bootstrap(nextToken)]);
  for (const result of rotated) assert.deepEqual(result.body, { account: profile, dailyRewards: true, birthdayRewards: true });
  assert.equal(epic.state.requests, 2, 'Key rotation causes one concurrent refresh');
  await expectError(bootstrap(epicToken), 401, 'invalid_session');
  const offline = harness();
  offline.epic.state.available = false;
  await expectError(offline.post('player-bootstrap', {}, offline.epic.token()), 503, 'offline');
  assert.equal(offline.calls.length, 0, 'An unavailable key service cannot provision accounts');
  assert.deepEqual((await offline.post('player-bootstrap', {}, offline.epic.token({ iss: EPIC_ISSUER_V1 }))).body, { account: profile, dailyRewards: true, birthdayRewards: true });

  await expectError(list({}, oldGoogle), 403, 'forbidden');
  await expectError(list({}, nextToken), 401, 'unauthorized');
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
  await expectError(ban({ banned: true }, oldGoogle), 403, 'forbidden');
  await expectError(ban({ banned: 'true' }), 400, 'invalid_input');
  await expectError(ban({ banned: true, reason: 'x'.repeat(241) }), 400, 'invalid_input');
  const banned = await ban({ banned: true, reason: ' Regra da comunidade ' });
  assert.deepEqual(banned.body, { status: 'banned', account: asAdminRow(banTime, 'Regra da comunidade') });
  await expectError(bootstrap(nextToken), 403, 'account_banned');
  assert.deepEqual((await ban({ banned: false })).body, { status: 'active', account: asAdminRow() });
  assert.deepEqual((await bootstrap(epic.token({ aud: ANDROID_CLIENT }, {}, rotatedKey))).body, { account: profile, dailyRewards: true, birthdayRewards: true });

  controls.adminError = { code: 'P0002', detail: 'private SQL detail' };
  await expectError(ban({ banned: true }), 404, 'player_not_found');
  controls.adminError = { code: '42501', detail: 'private SQL detail' };
  await expectError(list({}), 403, 'forbidden');
  controls.adminError = { code: 'server error', detail: 'private SQL detail' };
  const unexpected = await expectError(list({}), 503, 'offline');
  assert(!JSON.stringify(unexpected.body).includes('private SQL detail'));
})();
