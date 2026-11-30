const assert = require('node:assert/strict');
const { test } = require('node:test');
const { createApi, epicFixture, EPIC_SUBJECT } = require('../../tests/epic-identity-fixture.cjs');

const player = '01011111-0000-4000-8000-000000000001';
const admin = '01011111-0000-4000-8000-000000000002';
const email = 'birthday-admin@example.invalid';

test('birthday privacy, one-time player registration and authorized admin edits', async () => {
  const epic = epicFixture();
  const calls = [];
  let resultState = 'active';
  const date = { day: 29, month: 2, locked: true, claimedThisYear: false };
  const handler = createApi({
    ...epic.dependencies,
    rateSecret: 'fixture',
    service: {
      auth: {
        async getUser(token) {
          return token === 'staff-session'
            ? { data: { user: { id: admin, email, email_confirmed_at: '2026-01-01T00:00:00Z' } } }
            : { error: { status: 401 } };
        },
      },
      from(table) {
        assert.equal(table, 'invox_admins');
        return { select() { return this; }, eq() { return this; },
          async maybeSingle() { return { data: { user_id: admin, enabled: true, email } }; } };
      },
      async rpc(action, args) {
        if (action === 'invox_take_rate_limit') return { data: true };
        if (action === 'invox_epic_player_id') {
          assert.equal(args.p_epic_account_id, EPIC_SUBJECT);
          return { data: player };
        }
        calls.push(JSON.parse(JSON.stringify({ action, args })));
        if (action.startsWith('invox_player_birthday_')) {
          assert.equal(args.p_player_id, player);
          return { data: { status: resultState, coins: 80, birthday: {
            ...date, enabled: true, rewardCoins: 1500, grantedCoins: 0, newlyClaimed: false, privateYear: 2000,
          } } };
        }
        assert.equal(args.p_admin_id, admin);
        if (action === 'invox_admin_birthday_settings') return { data: { status: 'active', settings: { enabled: true, coins: 1500 } } };
        if (action === 'invox_admin_birthday_settings_set') return { data: { status: 'saved', settings: { enabled: args.p_enabled, coins: args.p_coins } } };
        if (action === 'invox_admin_player_birthday') return { data: { status: 'active', birthday: date } };
        if (action === 'invox_admin_player_birthday_set') return {
          data: { status: 'saved', birthday: { ...date, day: args.p_day, month: args.p_month } },
        };
        assert.fail(action);
      },
    },
  });
  async function send(action, fields = {}, token = epic.token()) {
    const response = await handler(new Request('https://example.invalid/invox-api', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
      body: JSON.stringify({ action, ...fields }),
    }));
    return { status: response.status, data: await response.json() };
  }
  assert.equal((await send('player-birthday-state', {}, null)).status, 401);
  assert.equal((await send('player-birthday-state', { playerId: admin })).status, 400);
  assert.equal((await send('player-birthday-set', { day: 30, month: 2 })).status, 400);
  assert.equal((await send('player-birthday-set', { day: 29, month: 2, year: 2000 })).status, 400);
  assert.deepEqual(await send('player-birthday-set', { day: 29, month: 2 }), { status: 200, data: { birthday: {
    day: 29, month: 2, locked: true, claimed: false, enabled: true, coins: 1500, newlyClaimed: false,
    grantedCoins: 0, balance: 80, walletFull: false,
  } } });
  assert.deepEqual(calls[0].args, { p_player_id: player, p_day: 29, p_month: 2 });
  resultState = 'birthday_already_set';
  assert.equal((await send('player-birthday-set', { day: 1, month: 1 })).status, 409);
  resultState = 'wallet_full';
  const full = await send('player-birthday-state');
  assert.equal(full.data.birthday.day, 29);
  assert.equal(full.data.birthday.walletFull, true);
  resultState = 'banned';
  assert.equal((await send('player-birthday-state')).data.error.code, 'account_banned');

  assert.equal((await send('admin-birthday-settings')).status, 401);
  const token = 'staff-session';
  assert.deepEqual((await send('admin-birthday-settings', {}, token)).data, { settings: { enabled: true, coins: 1500 } });
  assert.equal((await send('admin-birthday-settings-set', { enabled: true, coins: 0 }, token)).status, 400);
  assert.deepEqual((await send('admin-birthday-settings-set', { enabled: false, coins: 0 }, token)).data, { settings: { enabled: false, coins: 0 } });
  assert.deepEqual((await send('admin-player-birthday', { playerId: player }, token)).data,
    { birthday: { day: 29, month: 2, locked: true, claimed: false } });
  assert.equal((await send('admin-player-birthday-set', { playerId: player, day: null, month: 2 }, token)).status, 400);
  assert.deepEqual((await send('admin-player-birthday-set', { playerId: player, day: null, month: null }, token)).data,
    { birthday: { day: null, month: null, locked: true, claimed: false } });
});
