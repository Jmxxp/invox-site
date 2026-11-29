const assert = require('node:assert/strict');
const { test } = require('node:test');
const { createApi, epicFixture, EPIC_SUBJECT } = require('../../tests/epic-identity-fixture.cjs');

const playerId = 'beef0000-0000-4000-8000-000000000001';
const adminId = 'beef0000-0000-4000-8000-000000000002';
const codeId = 'beef0000-0000-4000-8000-000000000003';
const redemptionId = 'beef0000-0000-4000-8000-000000000004';
const adminEmail = 'fixture-admin@example.invalid';
const date = '2026-11-29T12:00:00.000Z';
const starter = 'invox_set_astronauta';
const voucher = { id: codeId, code: 'JOIN_INVOX', coins: 125, itemId: null, active: true,
  expiresAt: null, maxUses: 1, uses: 0, createdAt: date };

function setup() {
  const epic = epicFixture();
  const nativeBearer = epic.token();
  const calls = [];
  const roles = { playerStatus: 'active', knownPlayer: true, acceptedRedeem: true };
  const store = { status: 'active', coins: 0, level: 1, wishlist: [] };
  const handler = createApi({
    ...epic.dependencies,
    rateSecret: 'fixture',
    service: {
      auth: {
        async getUser(token) {
          return token === 'fixture-admin' ? { data: { user: { id: adminId, email: adminEmail, email_confirmed_at: date } } }
            : { error: { status: 401 } };
        },
      },
      from(table) {
        assert.equal(table, 'invox_admins');
        return { select() { return this; }, eq() { return this; },
          async maybeSingle() { return { data: { user_id: adminId, enabled: true, email: adminEmail } }; } };
      },
      async rpc(name, args) {
        calls.push([name, args]);
        if (name === 'invox_take_rate_limit') return { data: args.p_category !== 'player_redeem' || roles.acceptedRedeem };
        if (name === 'invox_epic_player_id') {
          assert.equal(args.p_epic_account_id, EPIC_SUBJECT);
          return { data: roles.knownPlayer ? playerId : null };
        }
        if (name.startsWith('invox_player_')) {
          assert.equal(args.p_player_id, playerId);
          if (roles.playerStatus !== 'active') return { data: { status: roles.playerStatus } };
          if (name === 'invox_player_wishlist_set') store.wishlist = args.p_favorite ? [args.p_item_id] : [];
          if (name === 'invox_player_redeem_code') {
            assert.equal(args.p_code, voucher.code, 'Server canonicalizes the printed code');
            store.coins += 125;
            return { data: { ...store, reward: { coins: 125, itemId: null } } };
          }
          return { data: store };
        }
        assert.equal(args.p_admin_id, adminId);
        if (name === 'invox_admin_reward_codes_list') return { data: { codes: [voucher], nextCursor: null } };
        if (name === 'invox_admin_reward_code_save') return { data: { status: 'saved', code: voucher } };
        if (name === 'invox_admin_reward_code_redemptions') {
          assert.equal(args.p_code_id, codeId);
          return { data: { status: 'listed', nextCursor: null, redemptions: [
            { id: redemptionId, playerId, displayName: 'Conta Epic', createdAt: date, coins: 125, itemId: null, privateMarker: 'hidden' },
          ] } };
        }
        assert.fail('Unexpected RPC: ' + name);
      },
    },
  });
  async function post(action, fields = {}, token = nativeBearer) {
    const response = await handler(new Request('https://example.invalid/invox-api', {
      method: 'POST', headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
      body: JSON.stringify({ action, ...fields }),
    }));
    return { status: response.status, data: await response.json() };
  }
  return { post, roles, calls };
}

test('store authenticates the Epic player and accepts only defined changes', async () => {
  const { post, roles, calls } = setup();
  assert.equal((await post('player-store-state', {}, null)).status, 401);
  assert.equal((await post('player-store-state', { coins: 900 })).status, 400);
  assert.deepEqual(await post('player-store-state'), { status: 200, data: { coins: 0, level: 1, wishlist: [] } });
  assert.equal((await post('player-wishlist-set', { itemId: starter, favorite: 1 })).status, 400);
  assert.equal((await post('player-wishlist-set', { itemId: starter, favorite: true, playerId: adminId })).status, 400);
  assert.deepEqual((await post('player-wishlist-set', { itemId: starter, favorite: true })).data.wishlist, [starter]);
  assert.equal((await post('player-redeem-code', { code: 'x' })).status, 400);
  const credited = await post('player-redeem-code', { code: ' join_invox ' });
  assert.deepEqual(credited, { status: 200, data: { coins: 125, level: 1, wishlist: [starter], reward: { coins: 125, itemId: null } } });
  assert(calls.some(([name, args]) => name === 'invox_take_rate_limit' && args.p_category === 'player_redeem' && args.p_limit === 12));
  roles.acceptedRedeem = false;
  assert.equal((await post('player-redeem-code', { code: 'JOIN_INVOX' })).status, 429);
  roles.playerStatus = 'banned';
  assert.equal((await post('player-store-state')).status, 403);
  roles.knownPlayer = false;
  assert.equal((await post('player-store-state')).status, 409);
});

test('reward-code administration is protected and audit results omit private fields', async () => {
  const { post } = setup();
  assert.equal((await post('admin-reward-codes-list')).status, 401);
  const token = 'fixture-admin';
  assert.deepEqual((await post('admin-reward-codes-list', { limit: 5 }, token)).data, { codes: [voucher], nextCursor: null });
  assert.equal((await post('admin-reward-code-save', { code: voucher.code, coins: 2, maxUses: 0, active: true }, token)).status, 400);
  assert.equal((await post('admin-reward-code-save', { code: voucher.code, coins: 2, expiresAt: 'unlimited', active: true }, token)).status, 400);
  assert.deepEqual((await post('admin-reward-code-save', {
    code: ' join_invox ', coins: 125, maxUses: 1, expiresAt: null, active: true,
  }, token)).data, { code: voucher });
  const history = await post('admin-reward-code-redemptions', { codeId, limit: 1 }, token);
  assert.deepEqual(history, { status: 200, data: { nextCursor: null, redemptions: [
    { id: redemptionId, playerId, displayName: 'Conta Epic', createdAt: date, coins: 125, itemId: null },
  ] } });
});
