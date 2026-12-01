const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

class Element {
  constructor(tag = 'div') {
    this.tagName = tag;
    this.value = '';
    this.checked = false;
    this.hidden = false;
    this.open = false;
    this.isConnected = true;
    this.dataset = {};
    this.attributes = {};
    this.children = [];
    this.listeners = new Map();
  }
  get valueAsNumber() { return this.value === '' ? NaN : Number(this.value); }
  setAttribute(name, value) { this.attributes[name] = value; }
  addEventListener(name, listener) {
    this.listeners.set(name, [...(this.listeners.get(name) || []), listener]);
  }
  emit(name, detail) {
    const event = { currentTarget: this, detail, preventDefault() {} };
    return Promise.all((this.listeners.get(name) || []).map(listener => listener(event)));
  }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  reportValidity() { return true; }
  scrollIntoView() {}
  focus() { this.focused = true; }
  showModal() { this.open = true; }
  close() { this.open = false; this.emit('close'); }
}

const html = fs.readFileSync(path.join(__dirname, '../painel-admin/index.html'), 'utf8');
const elements = new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(match => [match[1], new Element()]));
const byId = id => elements.get('reward-' + id);
const panel = elements.get('panel-reward-codes');
panel.hidden = true;
const document = new Element();
document.getElementById = id => elements.get(id);
document.createElement = tag => new Element(tag);

const requests = [];
let failNextSave = false;
let delayedHistory;
let delayedList;
let delayedCatalogue;
let failCatalogue = false;
let copiedCode;
const initial = {
  id: 'first', code: 'EVENTO-UM', coins: 400, itemId: null, active: true,
  expiresAt: null, maxUses: 2, uses: 1, createdAt: '2026-11-29T18:00:00Z',
};
const second = { ...initial, id: 'second', code: 'EVENTO-DOIS', itemId: 'face_retired', maxUses: null };
const cosmetics = [
  { id: 'weapon_finish_carbon', name: 'Carbono', slot: 'weapon_finish', active: true, source: 'store' },
  { id: 'profile_icon_origin', name: 'Origem', slot: 'profile_icon', active: true, source: 'starter' },
  { id: 'profile_banner_aurora', name: 'Aurora Boreal', slot: 'profile_banner', active: true, source: 'event' },
  { id: 'face_retired', name: 'Máscara antiga', slot: 'face', active: false, source: 'store' },
];
const responses = {
  'admin-cosmetics-list'(body) {
    assert.equal(body.query, '');
    assert.equal(body.limit, 100);
    assert.ok(body.after === null || body.after === cosmetics[1].id);
    if (body.after && delayedCatalogue) return delayedCatalogue;
    if (failCatalogue) throw new Error('Catálogo em manutenção.');
    return {
      catalogRevision: 9,
      items: body.after ? cosmetics.slice(2) : cosmetics.slice(0, 2),
      nextCursor: body.after ? null : cosmetics[1].id,
    };
  },
  'admin-reward-codes-list'(body) {
    if (delayedList) return delayedList;
    return body.cursor ? { codes: [second], nextCursor: null } : { codes: [initial], nextCursor: 'previous' };
  },
  'admin-reward-code-save'(body) {
    if (failNextSave) {
      failNextSave = false;
      throw Object.assign(new Error('Conflict'), { code: 'code_conflict' });
    }
    return { code: { ...initial, ...body, id: body.id || body.code.toLowerCase(), uses: body.id ? initial.uses : 0 } };
  },
  'admin-reward-code-redemptions'(body) {
    if (delayedHistory) return delayedHistory;
    const bulk = body.codeId === 'catalogo-total' ? { allItems: true, itemsGranted: 18 } : {};
    return {
      redemptions: [
        { id: body.cursor || 'redemption', playerId: 'epic-player', displayName: body.cursor ? 'Outra conta' : '<Jogador da Epic>', coins: 400, createdAt: initial.createdAt, ...bulk },
      ],
      nextCursor: body.cursor ? null : 'history-cursor',
    };
  },
};

const window = {
  AdminUI: { lastState: null, toast() {} },
  InvoxBackend: {
    async request(action, body, options) {
      assert.equal(options.admin, true, 'every operation uses the authenticated admin client');
      requests.push([action, JSON.parse(JSON.stringify(body))]);
      return responses[action](body);
    },
  },
};
const navigator = { clipboard: { async writeText(value) { copiedCode = value; } } };
const context = vm.createContext({ window, navigator, document, Intl, Date, Number, Promise, Map, Object, Array, String, Error });
for (const source of ['cosmetic-catalog.js', 'reward-codes.js']) {
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../painel-admin/', source), 'utf8'), context);
}

function codeRow(index) { return byId('code-list').children[index]; }
function rowButton(row, index) { return row.children[3].children[index]; }
function flatOptions(node) { return node.children.flatMap(child => [child,...flatOptions(child)]); }
function cosmeticOption(id) { return flatOptions(byId('code-item')).find(option => option.value === id); }
function flush() { return new Promise(resolve => setImmediate(resolve)); }

(async () => {
  assert.match(html, /data-panel="reward-codes"/);
  assert.match(html, /reward-codes\.js\?v=/);
  await byId('code-refresh').emit('click');
  assert.equal(requests.length, 0, 'signed-out requests are ignored');
  await document.emit('invox:admin-state');
  assert.equal(requests.length, 0, 'unopened area does not load on background refresh');
  let finishCatalogue;
  delayedCatalogue = new Promise(resolve => { finishCatalogue = resolve; });
  panel.hidden = false;
  await document.emit('invox:panel-change', { panel: 'reward-codes' });
  await flush();
  assert.deepEqual(requests, [
    ['admin-reward-codes-list', { cursor: null, limit: 25 }],
    ['admin-cosmetics-list', { query: '', after: null, limit: 100 }],
    ['admin-cosmetics-list', { query: '', after: cosmetics[1].id, limit: 100 }],
  ]);
  assert.equal(byId('code-category').value, 'all');
  assert.equal(cosmeticOption('weapon_finish_carbon'), undefined, 'a partial ID page cannot define the global rarity order');
  delayedCatalogue = null;
  finishCatalogue({ items: cosmetics.slice(2), catalogRevision: 9, nextCursor: null });
  await flush();
  byId('code-query').value = 'mascara antiga';
  await byId('code-query').emit('input');
  assert.equal(cosmeticOption('face_retired').disabled, true, 'search ignores accents and labels unavailable items');
  assert.equal(cosmeticOption('weapon_finish_carbon'), undefined, 'search filters the item dropdown');
  byId('code-query').value = '';
  await byId('code-query').emit('input');
  failCatalogue = true;
  await byId('catalog-retry').emit('click');
  assert.match(byId('catalog-status').textContent, /Catálogo em manutenção/);
  assert.equal(byId('catalog-retry').hidden, false);
  assert.ok(cosmeticOption('profile_banner_aurora'), 'last seen options survive a network failure');
  failCatalogue = false;
  await byId('catalog-retry').emit('click');
  assert.match(byId('catalog-status').textContent, /2 de 4 itens/);
  assert.equal(codeRow(0).children[0].children[0].textContent, initial.code);
  assert.equal(codeRow(0).children[0].children[1].textContent, 'Ativo');
  await byId('code-more').emit('click');
  assert.equal(requests.at(-1)[1].cursor, 'previous');
  assert.equal(byId('code-list').children.length, 2);
  assert.equal(byId('code-more').hidden, true);

  await rowButton(codeRow(0), 0).emit('click');
  assert.equal(copiedCode, initial.code);
  const historyTrigger = rowButton(codeRow(0), 2);
  await historyTrigger.emit('click');
  assert.deepEqual(requests.at(-1), ['admin-reward-code-redemptions', { codeId: 'first', cursor: null, limit: 25 }]);
  assert.equal(byId('history').open, true);
  assert.equal(byId('history-list').children[0].children[0].children[0].textContent, '<Jogador da Epic>');
  assert.equal(byId('history-list').children[0].children[0].children[0].children.length, 0);
  await byId('history-more').emit('click');
  assert.equal(requests.at(-1)[1].cursor, 'history-cursor');
  assert.equal(byId('history-list').children.length, 2);
  await byId('history-close').emit('click');
  assert.equal(byId('history').open, false);
  assert.equal(historyTrigger.focused, true);

  await rowButton(codeRow(0), 1).emit('click');
  assert.equal(byId('code-value').readOnly, true);
  byId('code-active').checked = false;
  byId('code-expiry').value = '2099-08-20T21:15';
  await byId('code-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-reward-code-save', {
    id: 'first', code: initial.code, coins: 400, itemId: null, expiresAt: '2099-08-21T00:15:00.000Z', maxUses: 2, active: false,
  }]);
  assert.equal(codeRow(0).children[0].children[1].textContent, 'Pausado');
  assert.equal(byId('code-value').readOnly, false);
  assert.match(byId('form-status').textContent, /Alterações salvas/);

  await rowButton(codeRow(0), 1).emit('click');
  assert.equal(byId('code-expiry').value, '2099-08-20T21:15');
  await byId('form-cancel').emit('click');
  byId('code-value').value = '   fim-de-ano_7   ';
  byId('code-coins').value = '0';
  const lastRequest = requests.at(-1);
  await byId('code-form').emit('submit');
  assert.equal(requests.at(-1), lastRequest);
  assert.match(byId('form-status').textContent, /moedas, escolha um cosmético/);
  const catalogueStart = requests.length;
  byId('code-category').value = 'weapon_finish';
  await byId('code-category').emit('change');
  assert.equal(requests.length, catalogueStart, 'category selection uses the loaded catalogue');
  assert.equal(cosmeticOption('weapon_finish_carbon').textContent, 'Carbono');
  assert.equal(cosmeticOption('profile_icon_origin'), undefined);
  byId('code-item').value = 'weapon_finish_carbon';
  byId('code-max').value = '';
  failNextSave = true;
  await byId('code-form').emit('submit');
  assert.match(byId('form-status').textContent, /já existe/);
  assert.equal(byId('code-item').value, 'weapon_finish_carbon');
  await byId('code-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-reward-code-save', {
    id: null, code: 'FIM-DE-ANO_7', coins: 0, itemId: 'weapon_finish_carbon', expiresAt: null, maxUses: null, active: true,
  }]);
  assert.equal(codeRow(0).children[0].children[0].textContent, 'FIM-DE-ANO_7');

  byId('code-category').value = 'profile_icon';
  await byId('code-category').emit('change');
  assert.equal(cosmeticOption('profile_icon_origin').disabled, true);
  assert.match(cosmeticOption('profile_icon_origin').textContent, /Item inicial/);
  byId('code-category').value = 'profile_banner';
  await byId('code-category').emit('change');
  assert.equal(cosmeticOption('profile_banner_aurora').textContent, 'Aurora Boreal');

  const legacy = byId('code-list').children.find(row => row.children[0].children[0].textContent === second.code);
  await rowButton(legacy, 1).emit('click');
  assert.equal(byId('code-category').value, 'face');
  assert.equal(byId('code-item').value, 'face_retired');
  assert.equal(cosmeticOption('face_retired').disabled, true);
  assert.match(cosmeticOption('face_retired').textContent, /Máscara antiga · Inativo/);
  await byId('code-form').emit('submit');
  assert.equal(requests.at(-1)[1].itemId, 'face_retired', 'legacy item preserved when saving the existing code');

  byId('code-value').value = 'CATALOGO-TOTAL';
  byId('code-coins').value = '200';
  byId('code-category').value = 'profile_banner';
  await byId('code-category').emit('change');
  byId('code-item').value = 'profile_banner_aurora';
  byId('code-all-items').checked = true;
  await byId('code-all-items').emit('change');
  assert.equal(byId('code-category').disabled, true);
  assert.equal(byId('code-item').disabled, true);
  await byId('code-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-reward-code-save', {
    id: null, code: 'CATALOGO-TOTAL', coins: 200, itemId: null, expiresAt: null, maxUses: null, active: true, allItems: true,
  }]);
  assert.match(codeRow(0).children[1].textContent, /200 moedas \+ Todo o catálogo/);
  await rowButton(codeRow(0), 2).emit('click');
  assert.match(byId('history-list').children[0].children[1].textContent, /Todo o catálogo \(18 novos itens\)/);
  await byId('history-close').emit('click');

  let endHistory;
  delayedHistory = new Promise(resolve => { endHistory = resolve; });
  const lateHistory = rowButton(codeRow(0), 2).emit('click');
  await byId('history-close').emit('click');
  endHistory({ redemptions: [{ id: 'late', displayName: 'Conta já fechada', coins: 1 }], nextCursor: null });
  await lateHistory;
  assert.equal(byId('history-list').children.length, 0);

  let endList;
  delayedList = new Promise(resolve => { endList = resolve; });
  const lateList = byId('code-refresh').emit('click');
  await document.emit('invox:admin-clear');
  endList({ codes: [initial], nextCursor: null });
  await lateList;
  assert.equal(byId('code-list').children.length, 0, 'sign-out invalidates a pending response');
  assert.equal(byId('code-value').value, '');
  assert.equal(panel.attributes['aria-busy'], 'false');
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
