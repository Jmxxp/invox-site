const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {randomUUID} = require('node:crypto');

class Element {
  constructor(tagName = 'div') {
    Object.assign(this, {tagName, children: [], listeners: new Map(), dataset: {}, options: [], value: '', hidden: false, open: false, isConnected: true});
  }
  setAttribute() {}
  addEventListener(type, fn) { this.listeners.set(type, [...(this.listeners.get(type) || []), fn]); }
  emit(type, detail) { return Promise.all((this.listeners.get(type) || []).map(fn => fn({detail, preventDefault() {}}))); }
  append(...nodes) { this.children.push(...nodes); }
  prepend(value) { this.children.unshift(value); }
  replaceChildren(...nodes) {
    for (const child of this.children) child.isConnected = false;
    this.children = nodes;
  }
  querySelectorAll(selector) {
    if (selector === '[data-player-section]') return this.children;
    return this.children.flatMap(child => [ ...(child.tagName === selector ? [child] : []), ...child.querySelectorAll(selector)]);
  }
  showModal() { this.open = true; }
  close() { this.open = false; }
  focus() { this.focused = true; }
  reset() {}
  reportValidity() { return true; }
}
const root = path.join(__dirname, '../painel-admin');
const elements = new Map([...fs.readFileSync(path.join(root, 'index.html'), 'utf8').matchAll(/\bid="([^"]+)"/g)].map(match => [match[1], new Element()]));
const byId = id => elements.get('player-' + id);
const document = new Element('document');
document.getElementById = id => elements.get(id);
document.createElement = tag => new Element(tag);
document.createTextNode = text => Object.assign(new Element('text'), {textContent: text});
const sections = Object.fromEntries(['overview','inventory','achievements','activity','access'].map(section => [
  section, Object.assign(new Element('button'), {dataset: {playerSection: section}}),
]));
byId('summary-dialog').append(...Object.values(sections));
byId('economy-field').value = 'level';
byId('economy-operation').value = 'set';
byId('items-category').options = [{}];
const calls = [];
const player = {id: 'player1', displayName: '<Owner>', bannedAt: null};
const cosm = {id: 'item1', name: '<Cosmético>', rarity: 'common', source: 'store', owned: false, available: true, defaultOwned: false, canChange: true, slot: 'shirt'};
const receipt = {id: 'receipt1', createdAt: '2026-12-01T01:00:00Z', productName: '<Unsafe> but plain text', coins: 1500, itemIds: ['item1']};
let pendingSummary, releaseSummary;
let failAdjust = true;
const window = {
  AdminUI: {lastState: {}},
  AdminCatalog: {categories: {all: 'Todas', shirt: 'Parte de cima'}, rarityLabels: {common: 'Comum'}},
  InvoxBackend: {
    async adminPlayerSummary(body) {
      calls.push(['summary', body]);
      if (pendingSummary) await pendingSummary;
      return {coins: 3, boxes: 4, level: 2, xp: 300, revision: 1, achievementsUnlocked: 2, achievementsTotal: 80, inventoryCount: 77, purchaseCount: 2};
    },
    async adminPlayerPurchaseHistory(body) {
      calls.push(['purchase', body]);
      return {entries: body.cursor ? [{...receipt,id: 'receipt2'}] : [receipt], nextCursor: body.cursor ? null : 'opaque'};
    },
    async adminPlayerCosmeticSet(body) {
      calls.push(['cosmetic', body]);
      cosm.owned = body.owned;
      return {changed: true};
    },
    async request(action, body, options) {
      assert.equal(options.admin, true);
      calls.push([action, body]);
      if (action === 'admin-player-economy-adjust') {
        if (failAdjust) { failAdjust = false; throw Error('Tente novamente'); }
        return {revision: 2, level: body.amount, xp: 4500, boxes: 4, coins: 3, changed: true};
      }
      if (action === 'admin-player-inventory-list') return {items: [{...cosm}], catalogRevision: 1, inventoryRevision: 1, nextCursor: null};
      if (action === 'admin-player-achievements') return {entries: [
        {id: 'cientista_maluco', progress: 3, target: 3, xp: 400, unlocked: true},
        {id: 'paciencia_de_jo', progress: 5, target: 1000, xp: 1000, unlocked: false},
      ]};
      if (action === 'admin-player-economy-history') return {entries: [{
        id: 'adjustment1', field: 'level', operation: 'set', beforeValue: 2, afterValue: 150, reason: 'Revisão da conta',
        adminName: 'Admin', createdAt: '2026-12-01T01:00:00Z',
      }], nextCursor: null};
      throw Error('Unexpected action ' + action);
    },
  },
};
vm.runInNewContext(fs.readFileSync(path.join(root, 'player-summary.js'), 'utf8'), {
  window, document, setTimeout, clearTimeout, crypto: {randomUUID},
  fetch: async () => ({ok: true, json: async () => JSON.parse(fs.readFileSync(path.join(root, 'achievement-labels.json'), 'utf8'))}),
});
const flush = () => new Promise(resolve => setImmediate(resolve));
const buttons = node => node.querySelectorAll('button');
module.exports = (async () => {
  const trigger = new Element('button');
  await document.emit('invox:open-player-summary', {player, trigger});
  await flush();
  const dialog = byId('summary-dialog');
  const metrics = byId('summary-metrics');
  assert(dialog.open);
  assert.equal(byId('summary-title').textContent, player.displayName);
  assert.equal(metrics.children.length, 7);
  assert.equal(metrics.children[4].children[1].textContent, '2 / 80');
  assert.equal(calls.length, 1, 'Overview loads without eagerly fetching other tabs');

  byId('economy-amount').valueAsNumber = 150;
  byId('economy-reason').value = 'Revisão da conta';
  await byId('economy-form').emit('submit');
  assert.equal(byId('economy-status').textContent, 'Tente novamente');
  await byId('economy-form').emit('submit');
  const adjustments = calls.filter(([action]) => action === 'admin-player-economy-adjust');
  assert.equal(adjustments[1][1].requestId, adjustments[0][1].requestId);
  assert.equal(metrics.children[3].children[1].textContent, '150', 'A level above 100 is accepted');

  await sections.inventory.emit('click');
  await flush();
  assert.equal(calls.at(-1)[1].ownedOnly, true);
  byId('items-scope').value = 'all';
  byId('items-category').value = 'shirt';
  await byId('items-scope').emit('change');
  await flush();
  assert.equal(calls.at(-1)[1].ownedOnly, false);
  assert.equal(calls.at(-1)[1].category, 'shirt');
  await buttons(byId('items-list'))[0].emit('click');
  assert(byId('item-dialog').open);
  byId('item-reason').value = 'Concessão solicitada';
  await byId('item-form').emit('submit');
  assert(!byId('item-dialog').open);
  assert.equal(calls.find(([action]) => action === 'cosmetic')[1].owned, true);
  assert.equal(buttons(byId('items-list'))[0].textContent, 'Remover');

  await sections.achievements.emit('click');
  await flush();
  const achievements = byId('achievements-list');
  assert.equal(achievements.children.length, 2);
  byId('achievements-query').value = 'paciencia';
  await byId('achievements-query').emit('input');
  assert.equal(achievements.children[0].children[0].children[0].textContent, 'Paciência de Jó');
  byId('achievements-filter').value = 'unlocked';
  await byId('achievements-filter').emit('input');
  assert.equal(achievements.children.length, 0);

  await sections.activity.emit('click');
  await flush();
  const history = byId('history-list');
  assert.match(history.children[0].children[0].children[1].textContent, /Revisão da conta · Admin/);
  byId('history-kind').value = 'purchases';
  await byId('history-kind').emit('change');
  await flush();
  assert.equal(history.children[0].children[0].children[0].textContent, receipt.productName);
  await byId('history-more').emit('click');
  await flush();
  assert.equal(history.children.length, 2);
  assert.equal(calls.at(-1)[1].cursor, 'opaque');
  assert(byId('history-more').hidden);
  await byId('summary-close').emit('click');
  assert(!dialog.open);
  assert(trigger.focused);

  pendingSummary = new Promise(resolve => { releaseSummary = resolve; });
  await document.emit('invox:open-player-summary', {player: {...player, id: 'player2'}, trigger});
  await document.emit('invox:admin-clear');
  releaseSummary();
  await flush();
  assert(!dialog.open);
  assert.equal(metrics.children.length, 0);
  assert.equal(history.children.length, 0);
  const prior = calls.length;
  await document.emit('invox:open-player-summary', {player, trigger});
  assert.equal(calls.length, prior, 'Cleared admin cannot fetch profiles');
  console.log('Admin player detail: balances, high level, replay-safe writes, categorized inventory, histories, focus and logout passed.');
})();
