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
const cosmetic = 'profile_icon_beacon';
const offerId = 'beef0000-0000-4000-8000-000000000005';
const dailyReward = { enabled: true, coins: 25, itemId: null };
const dailyState = { ...dailyReward, date: '2026-11-29', claimed: false, nextAt: '2026-11-30T03:00:00+00:00' };
const price = { itemId: cosmetic, price: 50, visible: true };
const offer = { id: offerId, title: 'Coleção do dia', kind: 'promotion', price: 30, itemIds: [cosmetic],
  active: true, startsAt: date, endsAt: '2026-11-30T12:00:00Z' };
const commerce = { prices: [price], offers: [offer], dailyReward };
const voucher = { id: codeId, code: 'JOIN_INVOX', coins: 125, itemId: null, active: true,
  expiresAt: null, maxUses: 1, uses: 0, createdAt: date };
const bulkVoucher = { ...voucher, code: 'ALL_INVOX', coins: 0, allItems: true };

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
          if (name === 'invox_player_commerce_state') {
            return { data: { ...store, ...commerce, dailyReward: dailyState, hiddenItemIds: [] } };
          }
          if (name === 'invox_player_commerce_purchase') {
            if (roles.purchaseStatus) return { data: { status: roles.purchaseStatus } };
            return { data: { status: 'purchased', coins: 150, itemIds: [cosmetic], price: args.p_expected_price,
              source: args.p_source, productId: args.p_product_id, privateField: 'hidden' } };
          }
          if (name === 'invox_player_commerce_daily_claim') {
            const alreadyClaimed = roles.claimed === true;
            roles.claimed = true;
            return { data: { status: 'claimed', coins: 25, reward: { coins: 25, itemId: null },
              date: dailyState.date, newlyClaimed: !alreadyClaimed } };
          }
          if (name === 'invox_player_wishlist_set') store.wishlist = args.p_favorite ? [args.p_item_id] : [];
          if (name === 'invox_player_redeem_code') {
            if (args.p_code === bulkVoucher.code) {
              return { data: { ...store, reward: { coins: 0, itemId: null, allItems: true, itemsGranted: 14 } } };
            }
            assert.equal(args.p_code, voucher.code, 'Server canonicalizes the printed code');
            store.coins += 125;
            return { data: { ...store, reward: { coins: 125, itemId: null } } };
          }
          return { data: store };
        }
        assert.equal(args.p_admin_id, adminId);
        if (name === 'invox_admin_commerce_state') return { data: { status: 'active', ...commerce } };
        if (name === 'invox_admin_commerce_price_set') return { data: { status: 'saved', price: {
          itemId: args.p_item_id, visible: args.p_visible, price: args.p_price,
        } } };
        if (name === 'invox_admin_commerce_offer_save') return { data: { status: 'saved', offer } };
        if (name === 'invox_admin_commerce_daily_set') return { data: { status: 'saved', dailyReward } };
        if (name === 'invox_admin_reward_codes_list') return { data: { codes: roles.bulk ? [bulkVoucher] : [voucher], nextCursor: null } };
        if (name === 'invox_admin_reward_code_save') return { data: { status: 'saved', code: args.p_all_items ? bulkVoucher : voucher } };
        if (name === 'invox_admin_reward_code_redemptions') {
          assert.equal(args.p_code_id, codeId);
          return { data: { status: 'listed', nextCursor: null, redemptions: [
            { id: redemptionId, playerId, displayName: 'Conta Epic', createdAt: date, coins: 125, itemId: null, privateMarker: 'hidden',
              ...(roles.bulk ? { coins: 0, allItems: true, itemsGranted: 14 } : {}) },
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
  assert.deepEqual(await post('player-store-state'), { status: 200, data: {
    coins: 0, level: 1, wishlist: [], ...commerce, hiddenItemIds: [], dailyReward: dailyState,
  } });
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

test('purchase binds the verified player, price and request UUID and returns a safe receipt', async () => {
  const { post, roles, calls } = setup();
  const fields = { productId: offerId, source: 'offer', expectedPrice: 30, requestId: redemptionId };
  assert.equal((await post('player-store-purchase', fields, null)).status, 401);
  assert.equal((await post('player-store-purchase', { ...fields, price: 0 })).status, 400);
  assert.equal((await post('player-store-purchase', { ...fields, expectedPrice: -1 })).status, 400);
  assert.equal((await post('player-store-purchase', { ...fields, requestId: 'invalid' })).status, 400);
  assert.deepEqual(await post('player-store-purchase', fields), { status: 200, data: {
    productId: offerId, source: 'offer', price: 30, coins: 150, itemIds: [cosmetic],
  } });
  const forwarded = calls.find(([name]) => name === 'invox_player_commerce_purchase')[1];
  assert.deepEqual({ ...forwarded }, { p_player_id: playerId, p_product_id: offerId, p_source: 'offer',
    p_expected_price: 30, p_request_id: redemptionId });
  roles.purchaseStatus = 'price_changed';
  const changed = await post('player-store-purchase', fields);
  assert.equal(changed.status, 409);
  assert.equal(changed.data.error.code, 'price_changed');
});

test('daily reward claim takes no mutable values from the player and acknowledges retries', async () => {
  const { post } = setup();
  assert.equal((await post('player-daily-claim', {}, null)).status, 401);
  assert.equal((await post('player-daily-claim', { coins: 10 })).status, 400);
  const claim = await post('player-daily-claim');
  assert.deepEqual(claim, { status: 200, data: { date: dailyState.date, coins: 25,
    reward: { coins: 25, itemId: null }, newlyClaimed: true } });
  assert.deepEqual((await post('player-daily-claim')).data, { ...claim.data, newlyClaimed: false });
});

test('commerce configuration requires an admin and rejects bad prices, dates and duplicate items', async () => {
  const { post } = setup();
  const token = 'fixture-admin';
  assert.equal((await post('admin-commerce-state')).status, 401);
  assert.deepEqual((await post('admin-commerce-state', {}, token)).data, commerce);
  assert.equal((await post('admin-commerce-price-set', { ...price, price: null }, token)).status, 400);
  assert.deepEqual((await post('admin-commerce-price-set', price, token)).data, { price });
  const { id, ...draft } = offer;
  assert.equal((await post('admin-commerce-offer-save', { ...draft, startsAt: draft.endsAt }, token)).status, 400);
  assert.equal((await post('admin-commerce-offer-save', { ...draft, itemIds: [cosmetic, cosmetic] }, token)).status, 400);
  assert.deepEqual((await post('admin-commerce-offer-save', draft, token)).data, { offer });
  assert.equal((await post('admin-commerce-daily-set', { ...dailyReward, coins: 0 }, token)).status, 400);
  assert.deepEqual((await post('admin-commerce-daily-set', dailyReward, token)).data, { dailyReward });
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

test('a bulk reward has an explicit scope and keeps the grant count in the receipt', async () => {
  const { post, roles, calls } = setup();
  const token = 'fixture-admin';
  const payload = { code: ' all_invox ', coins: 0, allItems: true, maxUses: 1, active: true };
  assert.equal((await post('admin-reward-code-save', payload)).status, 401);
  assert.equal((await post('admin-reward-code-save', { ...payload, allItems: 'true' }, token)).status, 400);
  assert.equal((await post('admin-reward-code-save', { ...payload, itemId: 'profile_icon_sentinel' }, token)).status, 400);
  const saved = await post('admin-reward-code-save', payload, token);
  assert.deepEqual(saved.data, { code: bulkVoucher });
  assert(calls.some(([name, args]) => name === 'invox_admin_reward_code_save' && args.p_all_items === true && args.p_item_id === null));
  assert.deepEqual((await post('player-redeem-code', { code: bulkVoucher.code })).data.reward,
    { coins: 0, itemId: null, allItems: true, itemsGranted: 14 });
  roles.bulk = true;
  assert.deepEqual((await post('admin-reward-codes-list', {}, token)).data.codes, [bulkVoucher]);
  assert.deepEqual((await post('admin-reward-code-redemptions', {codeId}, token)).data.redemptions, [
    {id: redemptionId, playerId, displayName: 'Conta Epic', createdAt: date, coins: 0, itemId: null, allItems: true, itemsGranted: 14},
  ]);
});
