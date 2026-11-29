const assert = require('node:assert/strict');
const { webcrypto } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const apiPath = path.resolve(__dirname, '../supabase/functions/invox-api/index.ts');
const source = fs.readFileSync(apiPath, 'utf8').replace(/^import .*;\r?\n/, '').replace(/export /g, '');
const runtime = { crypto: webcrypto, Request, Response, Headers, URL, TextEncoder, TextDecoder, Uint8Array, btoa, atob };
vm.runInNewContext(source + '\nglobalThis.createApi = createHandler;', runtime);

const playerId = '10000000-0000-4000-8000-000000000001';
const adminId = '10000000-0000-4000-8000-000000000002';
const otherId = '10000000-0000-4000-8000-000000000003';
const grantId = '10000000-0000-4000-8000-000000000004';
const revokeId = '10000000-0000-4000-8000-000000000005';
const anonymousId = '10000000-0000-4000-8000-000000000006';
const issuedAt = '2026-11-28T15:00:00.000Z';
const token = (method, label) => `${label}.${Buffer.from(JSON.stringify({ sub: otherId, amr: [{ method }] })).toString('base64url')}.signature`;
const oauth = token('oauth', 'oauth');
const password = token('password', 'password');
const anonymous = token('oauth', 'anonymous');

const itemId = 'weapon_finish_test';
const starterId = 'invox_wear_starter_head';
const hiddenId = 'knife_shape_test';
const starter = {id:starterId, nativeId:starterId, slot:'head', rarity:'common', source:'starter', name:'Cabeça padrão', active:true};
const cosmetic = {id:itemId, nativeId:itemId, slot:'weapon_finish', rarity:'rare', source:'achievement', name:'Textura de teste', active:true};
const hidden = {id:hiddenId, nativeId:hiddenId, slot:'knife_shape', rarity:'epic', source:'event', name:'Faca de teste', active:false};

function fixture() {
  const items = [starter, cosmetic, hidden].map(item => ({...item}));
  const owned = new Set([hiddenId]);
  const events = new Map();
  const calls = [];
  const failure = (code, message = 'detalhe interno não exibido') => ({ error:{ code, message } });
  const controls = {status:'active', revision:4, inventory:2, authAvailable:true, malformed:false, limited:false};
  const player = {id:playerId, email:'hidden@example.test', email_confirmed_at:issuedAt, user_metadata:{admin:true}};
  const admin = {id:adminId, email:'admin@example.test', email_confirmed_at:issuedAt};
  const anonymousUser = {id:anonymousId, is_anonymous:true};
  const sessions = new Map([[oauth, player], [password, player], [anonymous, anonymousUser], ['admin', admin]]);
  const handler = runtime.createApi({
    rateSecret:'cosmetics-fixture',
    service:{
      auth:{
        async getUser(value) {
          calls.push(['auth', null]);
          if (!controls.authAvailable) return {error:{status:503}};
          return sessions.has(value) ? {data:{user:sessions.get(value)}} : {error:{status:401, code:'bad_jwt'}};
        },
      },
      from(table) {
        assert.equal(table, 'invox_admins');
        const fields = {};
        return {
          select() { return this; },
          eq(key, value) { fields[key] = value; return this; },
          async maybeSingle() {
            return {data:fields.enabled === true && fields.user_id === adminId
              ? {user_id:adminId, enabled:true, username:'admin', email:admin.email} : null};
          },
        };
      },
      async rpc(name, args) {
        calls.push([name, args]);
        if (name === 'invox_take_rate_limit') return {data:!controls.limited};
        if (name === 'invox_player_cosmetics_snapshot') {
          assert.equal(args.p_user_id, playerId, 'Use only Auth-verified player ID');
          if (controls.status !== 'active') return {data:{status:controls.status}};
          return {data:{
            status:'active', catalogRevision:controls.revision, inventoryRevision:controls.inventory,
            ...(args.p_catalog_revision !== controls.revision ? {
              items:controls.malformed ? [{...cosmetic, rarity:'forged'}] : items.map(item => ({...item, internal:true})),
            } : {}),
            ...(args.p_inventory_revision !== controls.inventory ? {ownedItemIds:[...owned]} : {}),
          }};
        }
        assert.equal(args.p_admin_id, adminId);
        if (name === 'invox_admin_cosmetics_list') {
          const found = items.filter(item => item.id.includes(args.p_query) && (!args.p_after || item.id > args.p_after)).sort((a,b) => a.id.localeCompare(b.id));
          const page = found.slice(0,args.p_limit);
          return {data:{items:page, catalogRevision:controls.revision, nextCursor:found.length > page.length ? page.at(-1).id : null}};
        }
        if (name === 'invox_admin_player_cosmetics') {
          if (args.p_user_id !== playerId) return failure('P0002');
          return {data:{items:items.filter(item => owned.has(item.id)), ownedItemIds:[...owned], inventoryRevision:controls.inventory}};
        }
        const item = items.find(row => row.id === args.p_item_id);
        if (!item || (args.p_user_id && args.p_user_id !== playerId)) return failure('P0002');
        if (name === 'invox_admin_player_cosmetic_set') {
          if (item.source === 'starter') return failure('55000', 'invox_starter_item');
          if (controls.status !== 'active') return failure('55000', 'invox_account_banned');
          if (events.has(args.p_request_id)) {
            const prior = events.get(args.p_request_id);
            if (JSON.stringify(prior.args) !== JSON.stringify(args)) return failure('23505', 'invox_request_conflict');
            return {data:{...prior.result, replayed:true}};
          }
          const changed = owned.has(item.id) !== args.p_owned;
          if (args.p_owned) owned.add(item.id); else owned.delete(item.id);
          if (changed) controls.inventory += 1;
          const result = {itemId:item.id, owned:args.p_owned, changed, replayed:false, inventoryRevision:controls.inventory};
          events.set(args.p_request_id, {args, result});
          return {data:result};
        }
        assert.equal(name, 'invox_admin_cosmetic_update');
        if (item.source === 'starter' && !args.p_active) return failure('55000', 'invox_starter_item');
        Object.assign(item, {rarity:args.p_rarity, source:args.p_source, active:args.p_active});
        controls.revision += 1;
        return {data:{item, changed:true, replayed:false, catalogRevision:controls.revision}};
      },
    },
  });
  async function post(action, details = {}, authToken = oauth) {
    const response = await handler(new Request('https://example.test/functions/v1/invox-api', {
      method:'POST', headers:{'Content-Type':'application/json', ...(authToken ? {Authorization:`Bearer ${authToken}`} : {})},
      body:JSON.stringify({action, ...details}),
    }));
    assert.equal(response.headers.get('Cache-Control'), 'no-store');
    return {status:response.status, body:await response.json(), retryAfter:response.headers.get('Retry-After')};
  }
  return {post, calls, controls};
}

async function error(request, status, code) {
  const result = await request;
  assert.equal(result.status, status);
  assert.equal(result.body.error.code, code);
  assert(!JSON.stringify(result.body).includes('detalhe interno'));
  return result;
}

module.exports = (async () => {
  const {post, calls, controls} = fixture();
  const snapshot = (body, auth) => post('player-cosmetics', body, auth);
  const catalogue = (body, auth = 'admin') => post('admin-cosmetics-list', body, auth);
  const inventory = (id = playerId, auth = 'admin') => post('admin-player-cosmetics', {playerId:id}, auth);
  const set = (body, auth = 'admin') => post('admin-player-cosmetic-set', {playerId, itemId, requestId:grantId, ...body}, auth);
  const edit = (body, auth = 'admin') => post('admin-cosmetic-update', {itemId, rarity:'epic', source:'event', active:true, requestId:grantId, ...body}, auth);

  await error(snapshot({}, null), 401, 'invalid_session');
  await error(snapshot({playerId:otherId}), 400, 'invalid_input');
  for (const bad of [-1, 1.5, '4', Number.MAX_SAFE_INTEGER + 1]) {
    await error(snapshot({catalogRevision:bad}), 400, 'invalid_input');
    await error(snapshot({inventoryRevision:bad}), 400, 'invalid_input');
  }
  assert.equal(calls.length, 0, 'Invalid requests never reach the backend');
  await error(snapshot({}, password), 403, 'google_required');
  await error(snapshot({}, anonymous), 401, 'invalid_session');
  controls.authAvailable = false;
  await error(snapshot({}), 503, 'offline');
  controls.authAvailable = true;
  controls.limited = true;
  assert.equal((await error(snapshot({}), 429, 'rate_limited')).retryAfter, '60');
  controls.limited = false;
  controls.status = 'banned';
  await error(snapshot({catalogRevision:4, inventoryRevision:2}), 403, 'account_banned');
  controls.status = 'google_required';
  await error(snapshot({}), 403, 'google_required');
  controls.status = 'active';
  controls.malformed = true;
  await error(snapshot({}), 503, 'offline');
  controls.malformed = false;

  assert.deepEqual((await snapshot({})).body, {catalogRevision:4, inventoryRevision:2, items:[starter, cosmetic, hidden], ownedItemIds:[hiddenId]});
  assert.deepEqual((await snapshot({catalogRevision:4, inventoryRevision:2})).body, {catalogRevision:4, inventoryRevision:2});
  assert.deepEqual((await snapshot({catalogRevision:3, inventoryRevision:2})).body, {catalogRevision:4, inventoryRevision:2, items:[starter, cosmetic, hidden]});
  assert.deepEqual((await snapshot({catalogRevision:4, inventoryRevision:0})).body, {catalogRevision:4, inventoryRevision:2, ownedItemIds:[hiddenId]});

  await error(catalogue({}, oauth), 403, 'forbidden');
  await error(inventory(playerId, oauth), 403, 'forbidden');
  await error(set({owned:true}, oauth), 403, 'forbidden');
  await error(edit({}, oauth), 403, 'forbidden');
  await error(catalogue({limit:101}), 400, 'invalid_input');
  await error(catalogue({after:'../catalog'}), 400, 'invalid_input');
  await error(catalogue({query:'a'.repeat(81)}), 400, 'invalid_input');
  assert.deepEqual((await catalogue({limit:1})).body, {catalogRevision:4, items:[starter], nextCursor:starterId});
  assert.deepEqual((await catalogue({query:' weapon ', after:starterId})).body, {catalogRevision:4, items:[cosmetic], nextCursor:null});
  assert.deepEqual((await inventory()).body, {inventoryRevision:2, items:[hidden], ownedItemIds:[hiddenId]});
  await error(inventory(otherId), 404, 'inventory_not_found');

  await error(set({owned:'true'}), 400, 'invalid_input');
  await error(set({owned:true, name:'inject a catalogue entry'}), 400, 'invalid_input');
  await error(set({owned:true, itemId:'unknown_item'}), 404, 'inventory_not_found');
  await error(set({owned:false, itemId:starterId}), 409, 'starter_item');
  controls.status = 'banned';
  assert.deepEqual((await inventory()).body.ownedItemIds, [hiddenId], 'Moderation has a read-only view of banned profiles');
  await error(set({owned:true}), 409, 'account_banned');
  controls.status = 'active';
  const granted = await set({owned:true, reason:' suporte '});
  assert.deepEqual(granted.body, {itemId, owned:true, changed:true, replayed:false, inventoryRevision:3});
  assert.equal(calls.at(-1)[1].p_reason, 'suporte');
  assert.deepEqual((await snapshot({catalogRevision:4,inventoryRevision:2})).body, {catalogRevision:4,inventoryRevision:3,ownedItemIds:[hiddenId,itemId]});
  assert.deepEqual((await set({owned:true, reason:'suporte'})).body, {...granted.body, replayed:true});
  await error(set({owned:false}), 409, 'request_conflict');
  const revoked = await set({owned:false, requestId:revokeId});
  assert.deepEqual(revoked.body, {itemId, owned:false, changed:true, replayed:false, inventoryRevision:4});
  assert.deepEqual((await inventory()).body.ownedItemIds, [hiddenId]);

  await error(edit({rarity:'unregistered'}), 400, 'invalid_input');
  await error(edit({nativeId:'change_binding'}), 400, 'invalid_input');
  await error(edit({active:false,itemId:starterId}), 409, 'starter_item');
  const edited = {...cosmetic, rarity:'epic', source:'event'};
  assert.deepEqual((await edit({})).body, {item:edited,changed:true,replayed:false,catalogRevision:5});
  assert.deepEqual((await snapshot({catalogRevision:4,inventoryRevision:4})).body, {catalogRevision:5,inventoryRevision:4,items:[starter,edited,hidden]});
})();
