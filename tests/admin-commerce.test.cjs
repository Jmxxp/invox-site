const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

class Element {
  constructor() {
    this.value = '';
    this.checked = this.hidden = this.open = false;
    this.children = [];
    this.listeners = new Map();
    this.dataset = {};
    this.attributes = {};
  }
  get valueAsNumber() { return this.value === '' ? NaN : Number(this.value); }
  setAttribute(name, value) { this.attributes[name] = value; }
  addEventListener(name, callback) { this.listeners.set(name, [...(this.listeners.get(name) || []), callback]); }
  dispatchEvent(event) { return this.emit(event.type, event.detail); }
  emit(type, detail) {
    return Promise.all((this.listeners.get(type) || []).map(fn => fn({ currentTarget: this, detail, preventDefault() {} })));
  }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  reportValidity() { return true; }
  showModal() { this.open = true; }
  close() { this.open = false; return this.emit('close'); }
  focus() {}
}

const html = fs.readFileSync(path.join(__dirname, '../painel-admin/index.html'), 'utf8');
const inputs = new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(match => [match[1], new Element()]));
const ui = id => inputs.get('commerce-' + id);
const starterOption = new Element();
ui('item-source').querySelector = selector => {
  assert.equal(selector, 'option[value="starter"]');
  return starterOption;
};
const tabs = new Map([...html.matchAll(/data-commerce-view="([^"]+)"/g)].map(match => [match[1], Object.assign(new Element(), {dataset: {commerceView: match[1]}})]));
const panel = inputs.get('panel-commerce');
panel.hidden = true;
panel.querySelectorAll = () => [...tabs.values()];
const document = new Element();
document.getElementById = id => inputs.get(id);
document.createElement = () => new Element();

const sourceItems = [
  {id: 'skin_cat', name: 'Traje de Gato', slot: 'outfits', source: 'starter', rarity: 'common', active: true},
  {id: 'blade_blue', name: 'Lâmina Azul', slot: 'knife_shape', source: 'store', rarity: 'rare', active: true},
  {id: 'banner_gold', name: 'Moldura Dourada', slot: 'profile_banner', source: 'store', rarity: 'epic', active: true},
  {id: 'cloth_event', name: 'Camisa do Evento', slot: 'shirt', source: 'event', rarity: 'uncommon', active: true},
];
const requests = [];
const offerId = '8d722328-3add-4fb0-b239-cdf96678a020';
const changes = [];
let failState = false;
let failPrice = false;
const responses = {
  'admin-commerce-state': () => {
    if (failState) throw new Error('Serviço indisponível.');
    return {prices: [{itemId: 'blade_blue', price: 600, visible: true,custom:true,defaultPrice:250,configuredPrice:600,configuredVisible:true}], offers: [
      {id:'e861be10-0000-4000-8000-000000000001',title:'Automatic total',kind:'bundle',itemIds:['blade_blue','banner_gold'],price:700,active:true,pricingMode:'bundle_discount',discountPercent:30},
      {id:'e861be10-0000-4000-8000-000000000002',title:'Automatic legacy',kind:'bundle',itemIds:['blade_blue','banner_gold'],price:700,active:true,pricingMode:'unowned_discount',discountPercent:30}],
      dailyReward: {enabled: false, coins: 0, itemId: null}};
  },
  'admin-cosmetics-list': data => data.after
    ? {catalogRevision: 14, items: sourceItems.slice(2), nextCursor: null}
    : {catalogRevision: 14, items: sourceItems.slice(0, 2), nextCursor: 'blade_blue'},
  'admin-commerce-price-set': body => {
    if (failPrice) throw new Error('Falha ao salvar o preço.');
    return {price: {...body,custom:true,defaultPrice:250,configuredPrice:body.price,configuredVisible:body.visible}};
  },
  'admin-commerce-price-reset': body => ({price:{itemId:body.itemId,price:500,visible:true,custom:false,defaultPrice:500,configuredPrice:null,configuredVisible:null}}),
  'admin-cosmetic-update': body => {
    const item = sourceItems.find(row => row.id === body.itemId);
    Object.assign(item, {source: body.source, rarity: body.rarity, active: body.active});
    return {item};
  },
  'admin-commerce-offer-save': body => ({offer: {...body, id: offerId}}),
  'admin-commerce-daily-set': body => ({dailyReward: body}),
};
const window = {AdminUI: {lastState: null}, InvoxBackend: {
  async request(action, body, options) {
    assert.equal(options.admin, true, 'every operation uses the authenticated admin client');
    requests.push([action, JSON.parse(JSON.stringify(body))]);
    return responses[action](body);
  },
}};
const sandbox = vm.createContext({window, document, Intl, Date,
  crypto: {randomUUID: () => offerId},
  CustomEvent: class { constructor(type, data = {}) { this.type = type; this.detail = data.detail; } },
});
for (const script of ['cosmetic-catalog.js', 'commerce.js']) {
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../painel-admin/', script), 'utf8'), sandbox);
}
document.addEventListener('invox:catalogue-changed', event => { changes.push(event.detail); });
const flush = () => new Promise(resolve => setImmediate(resolve));
const lines = () => ui('products').children;
const flatOptions = node => node.children.flatMap(child => [child, ...flatOptions(child)]);
const findOption = (field, value) => flatOptions(ui(field)).find(option => option.value === value);

(async () => {
  assert.match(html, /data-panel="commerce"/);
  await ui('refresh').emit('click');
  assert.equal(requests.length, 0, 'signed out actions skip network calls');
  await document.emit('invox:admin-state');
  assert.equal(requests.length, 0, 'other views do not load the shop in the background');
  panel.hidden = false;
  failState = true;
  await document.emit('invox:panel-change', {panel: 'commerce'});
  await flush();
  assert.equal(ui('status').textContent, 'Serviço indisponível.');
  assert.equal(ui('offer-save').disabled, true);
  failState = false;
  await ui('refresh').emit('click');
  assert.equal(lines().length, 4, 'both catalogue pages are included');
  const expectedPhotos = new Set(sourceItems.map(item => `assets/catalog-previews/${item.id}.webp`));
  assert.deepEqual(new Set(lines().map(row => row.children[0].children[0].children[1].src)), expectedPhotos);
  ui('query').value = 'lamina';
  await ui('query').emit('input');
  const [thumbnail, details] = lines()[0].children[0].children;
  assert.equal(details.children[0].textContent, 'Lâmina Azul');
  const [placeholder, image] = thumbnail.children;
  assert.equal(image.loading, 'lazy');
  assert.equal(image.alt, '');
  assert.equal(placeholder.hidden, true);
  await image.emit('error');
  assert.equal(image.hidden, true);
  assert.equal(placeholder.hidden, false);
  assert.equal(window.AdminCatalog.preview({ id: '../index', name: 'Inválido' }).children.length, 1);
  await lines()[0].children[2].emit('click');
  assert.equal(ui('item-dialog').open, true);
  const detailImage = ui('item-preview').children[0].children[1];
  assert.equal(detailImage.src, image.src);
  assert.equal(detailImage.alt, 'Prévia de Lâmina Azul');
  assert.equal(detailImage.loading, 'eager');
  assert.equal(ui('item-price').value, 600);
  ui('item-price').value = '450';
  failPrice = true;
  await ui('price-form').emit('submit');
  assert.equal(ui('price-status').textContent, 'Falha ao salvar o preço.');
  assert.equal(ui('item-price').value, '450');
  failPrice = false;
  await ui('price-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-commerce-price-set', {itemId:'blade_blue', price:450, visible:true}]);
  assert.equal(lines()[0].children[1].children[0].textContent, '450 moedas');
  ui('item-rarity').value = 'epic';
  await ui('item-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-cosmetic-update', {itemId:'blade_blue', source:'store', rarity:'epic', active:true, reason:'', requestId:offerId}]);
  assert.equal(changes[0].origin, 'commerce');
  assert.equal(ui('item-price').value,'450','Explicit override is preserved after classification');
  await ui('price-reset').emit('click');
  assert.deepEqual(requests.at(-1),['admin-commerce-price-reset',{itemId:'blade_blue'}]);
  assert.equal(ui('item-price').value,500);
  assert(ui('price-reset').disabled,'Default quote cannot be reset twice');
  assert.match(ui('price-rule').textContent,/Preço padrão da raridade/);
  await ui('item-close').emit('click');
  assert.equal(ui('item-preview').children.length, 0);

  ui('query').value = 'camisa do evento';
  await ui('query').emit('input');
  await lines()[0].children[2].emit('click');
  assert.equal(ui('item-rarity').value, 'uncommon', 'opening a legacy row preserves its transport value');
  await ui('item-form').emit('submit');
  assert.equal(requests.at(-1)[1].rarity, 'uncommon', 'saving other fields cannot reclassify an existing item');
  ui('item-rarity').value = 'mythic';
  await ui('item-form').emit('submit');
  assert.equal(requests.at(-1)[1].rarity, 'mythic', 'an explicit administrator selection accepts the fifth-tier taxonomy');
  await ui('item-close').emit('click');

  ui('query').value = 'traje de gato';
  await ui('query').emit('input');
  await lines()[0].children[2].emit('click');
  assert.equal(ui('item-source').disabled, false, 'starter outfits can transition to a sale source');
  ui('item-source').value = 'store';
  await ui('item-source').emit('change');
  assert.match(ui('item-rule').textContent, /exigir desbloqueio/);
  await ui('item-close').emit('click');

  await tabs.get('bundle').emit('click');
  assert.equal(ui('offers').hidden, false);
  assert.equal(ui('offer-list').children.length,0,'Both automatic pricing modes stay outside the fixed-price manual editor');
  assert.equal(findOption('offer-item', 'skin_cat'), undefined);
  assert.equal(findOption('offer-item','cloth_event'),undefined,'Hidden modular clothing cannot be added to new public offers');
  ui('offer-title').value = 'Pacote de teste';
  ui('offer-price').value = '850';
  ui('offer-item').value = 'blade_blue';
  await ui('offer-add').emit('click');
  assert.equal(findOption('offer-item', 'blade_blue'), undefined, 'selected entries cannot be added twice');
  await ui('offer-form').emit('submit');
  assert.match(ui('offer-notice').textContent, /dois itens/);
  ui('offer-item').value = 'banner_gold';
  await ui('offer-add').emit('click');
  ui('offer-active').checked = true;
  await ui('offer-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-commerce-offer-save', {id:null, title:'Pacote de teste', kind:'bundle',
    itemIds:['blade_blue','banner_gold'], price:850, active:true, startsAt:null, endsAt:null}]);
  assert.match(ui('offer-form-title').textContent, /Editar/);

  await tabs.get('promotion').emit('click');
  assert.equal(ui('offer-list').children.length, 0, 'bundles stay in their own section');
  ui('offer-title').value = 'Oferta do domingo';
  ui('offer-price').value = '300';
  ui('offer-item').value = 'blade_blue';
  await ui('offer-add').emit('click');
  await ui('offer-today').emit('click');
  assert.match(ui('offer-start').value, /T00:00$/);
  assert.match(ui('offer-end').value, /T00:00$/);
  assert.equal(Date.parse(ui('offer-end').value) - Date.parse(ui('offer-start').value), 86400000);
  ui('offer-start').value = '2099-02-07T09:30';
  ui('offer-end').value = '2099-02-08T00:00';
  await ui('offer-form').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-commerce-offer-save', {id:null, title:'Oferta do domingo', kind:'promotion',
    itemIds:['blade_blue'], price:300, active:false, startsAt:'2099-02-07T12:30:00.000Z', endsAt:'2099-02-08T03:00:00.000Z'}]);

  await tabs.get('daily').emit('click');
  assert.equal(findOption('daily-item', 'skin_cat'), undefined);
  assert.ok(findOption('daily-item', 'cloth_event'), 'active event items are valid rewards');
  ui('daily-enabled').checked = true;
  await ui('daily').emit('submit');
  assert.match(ui('daily-notice').textContent, /Escolha moedas/);
  ui('daily-coins').value = '50';
  ui('daily-item').value = 'cloth_event';
  await ui('daily').emit('submit');
  assert.deepEqual(requests.at(-1), ['admin-commerce-daily-set', {enabled:true, coins:50, itemId:'cloth_event'}]);
  await document.emit('invox:admin-clear');
  assert.equal(ui('daily-enabled').checked, false);
  assert.equal(ui('daily-item').value, '');
  assert.equal(lines().length, 0, 'logout clears the cached catalogue');
  console.log('Loja administrativa: carregamento, preço, catálogo, pacote, promoção, recompensa e logout.');
})().catch(error => { console.error(error); process.exitCode = 1; });
