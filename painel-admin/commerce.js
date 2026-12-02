(() => {
  'use strict';
  const panel = document.getElementById('panel-commerce');
  if (!panel) return;

  const { categories, request, find, load, groupedOptions, dateText, toInputTime, toServerTime, preview } = window.AdminCatalog;
  const byId = id => document.getElementById('commerce-' + id);
  const ui = Object.fromEntries([
    'status', 'refresh', 'catalogue', 'catalogue-status', 'category', 'query', 'visibility',
    'products', 'previous', 'next', 'page', 'item-dialog', 'item-title', 'item-id', 'item-close', 'item-preview',
    'price-form', 'item-price', 'item-visible', 'price-rule', 'price-status', 'price-save', 'price-reset',
    'item-form', 'item-source', 'item-rarity', 'item-active', 'item-rule', 'item-status', 'item-save',
    'offers', 'offers-title', 'offers-hint', 'new-offer', 'new-offer-label', 'offer-list', 'offer-empty',
    'offer-form', 'offer-form-title', 'offer-form-hint', 'offer-title', 'offer-category', 'offer-query',
    'offer-item', 'offer-add', 'offer-selected', 'offer-price', 'offer-start', 'offer-end', 'offer-today', 'offer-active',
    'offer-notice', 'offer-save', 'daily', 'daily-enabled', 'daily-coins', 'daily-category', 'daily-query',
    'daily-item', 'daily-notice', 'daily-save',
  ].map(name => [name, byId(name)]));
  const tabs = panel.querySelectorAll('[data-commerce-view]');
  const PAGE_SIZE = 12;
  const MAX_ITEMS = 20;
  const number = new Intl.NumberFormat('pt-BR');
  const origin = { starter: 'Inicial', store: 'Loja', achievement: 'Conquista', event: 'Evento' };
  const rarity = { common: 'Comum', uncommon: 'Comum', rare: 'Raro', epic: 'Épico', mythic: 'Mítico', legendary: 'Lendário' };
  const defaultDaily = { enabled: false, coins: 0, itemId: null };
  const catalogue = new Map();
  const prices = new Map();
  const offers = new Map();
  let dailyReward = defaultDaily;
  let view = 'catalogue';
  let page = 0;
  let authorized = Boolean(window.AdminUI?.lastState);
  let loaded = false;
  let loading = null;
  let writing = null;
  let itemEdit = null;
  let offerEdit = null;
  let offerItems = [];

  function node(tag, text = '', style = '') {
    const result = document.createElement(tag);
    result.textContent = text;
    result.className = style;
    return result;
  }

  function button(label, callback, accessibleName = label) {
    const result = node('button', label, 'button button-ghost button-small');
    result.type = 'button';
    result.setAttribute('aria-label', accessibleName);
    result.addEventListener('click', callback);
    return result;
  }

  function option(id, text, disabled = false) {
    const result = node('option', text);
    result.value = id;
    result.disabled = disabled;
    return result;
  }

  function message(field, text, tone = '') {
    ui[field].textContent = text;
    ui[field].dataset.tone = tone;
  }

  function badge(text, state) {
    const mark = node('span', text, 'reward-badge');
    mark.dataset.state = state;
    return mark;
  }

  function coinLabel(price) {
    if (price === null || price === undefined) return 'Sem preço';
    return price > 0 ? `${number.format(price)} ${price === 1 ? 'moeda' : 'moedas'}` : 'Grátis';
  }

  function activeStoreItem(item) {
    return item?.active === true && item.source !== 'starter' && ['outfits','weapon_finish','knife_shape','profile_icon','profile_banner'].includes(item.slot);
  }

  function published(item, price) {
    return activeStoreItem(item) && price?.visible === true && Number.isInteger(price.price);
  }

  function renderCatalogue() {
    const filter = ui.visibility.value;
    const results = find(catalogue.values(), ui.category.value, ui.query.value).filter(item => {
      const price = prices.get(item.id);
      if (filter === 'published') return published(item, price);
      if (filter === 'unpriced') return !Number.isInteger(price?.price);
      if (filter === 'hidden') return !published(item, price);
      return true;
    });
    const pages = Math.max(1, Math.ceil(results.length / PAGE_SIZE));
    page = Math.min(page, pages - 1);
    ui.products.replaceChildren(...results.slice(page * PAGE_SIZE, (page + 1) * PAGE_SIZE).map(item => {
      const row = node('li', '', 'commerce-row');
      const title = node('div');
      title.append(node('strong', item.name),
        node('small', `${categories[item.slot] || item.slot} · ${origin[item.source]} · ${rarity[item.rarity]}`));
      const price = prices.get(item.id);
      const isPublished = published(item, price);
      const state = !item.active ? 'Inativo' : isPublished ? 'À venda' : item.source === 'starter' ? 'Item inicial' : 'Fora da loja';
      const info = node('div', '', 'commerce-line');
      info.append(node('span', coinLabel(price?.price), 'commerce-price'), badge(state, isPublished ? 'active' : 'inactive'));
      const identity = node('div', '', 'catalog-item-identity');
      identity.append(preview(item), title);
      row.append(identity, info, button('Editar', event => openItem(item, event.currentTarget), `Editar ${item.name}`));
      return row;
    }));
    if (loaded) message('catalogue-status', results.length ? `${number.format(results.length)} ${results.length === 1 ? 'item encontrado' : 'itens encontrados'}.` : 'Nenhum item encontrado. Altere os filtros.');
    else message('catalogue-status', '');
    ui.page.textContent = `Página ${page + 1} de ${pages}`;
    ui.previous.disabled = page <= 0;
    ui.next.disabled = page >= pages - 1;
  }

  function itemPicker(target, category, query, predicate, emptyLabel, keep) {
    const items = find(catalogue.values(), ui[category].value, ui[query].value).filter(predicate);
    const rows = groupedOptions(items, item => option(item.id, `${item.name} · ${categories[item.slot] || item.slot}`));
    if (keep && !items.some(item => item.id === keep)) {
      const item = catalogue.get(keep);
      rows.unshift(option(keep, `${item?.name || keep} · Seleção atual`, !predicate(item)));
    }
    ui[target].replaceChildren(option('', emptyLabel), ...rows);
    ui[target].value = keep || '';
  }

  function renderOfferPicker() {
    itemPicker('offer-item', 'offer-category', 'offer-query',
      item => activeStoreItem(item) && !offerItems.includes(item.id), 'Selecione um item', ui['offer-item'].value);
    ui['offer-selected'].replaceChildren(...offerItems.map(id => {
      const item = catalogue.get(id);
      const name = item?.name || id;
      const row = node('li');
      row.append(node('span', activeStoreItem(item) ? name : `${name} · indisponível`),
        button('×', () => {
          offerItems = offerItems.filter(value => value !== id);
          renderOfferPicker();
          ui['offer-item'].focus();
        }, `Remover ${name}`));
      return row;
    }));
    ui['offer-add'].disabled = !ui['offer-item'].value || offerItems.length >= MAX_ITEMS ||
      offerItems.includes(ui['offer-item'].value) || !activeStoreItem(catalogue.get(ui['offer-item'].value));
  }

  function dailyItem(item) {
    return item?.active === true && item.source !== 'starter';
  }

  function renderDailyPicker() {
    itemPicker('daily-item', 'daily-category', 'daily-query', dailyItem, 'Sem cosmético', ui['daily-item'].value);
  }

  function showDaily() {
    ui['daily-enabled'].checked = dailyReward.enabled;
    ui['daily-coins'].value = dailyReward.coins;
    ui['daily-item'].value = dailyReward.itemId || '';
    itemPicker('daily-item', 'daily-category', 'daily-query', dailyItem, 'Sem cosmético', dailyReward.itemId);
  }

  function renderOffers() {
    const bundle = view === 'bundle';
    const items = [...offers.values()].filter(offer => offer.kind === view && !['unowned_discount','bundle_discount'].includes(offer.pricingMode));
    ui['offers-title'].textContent = bundle ? 'Pacotes de cosméticos' : 'Promoções da loja';
    ui['offers-hint'].textContent = bundle ? 'Reúna itens em uma compra.' : 'Programe ofertas relâmpago ou para o dia inteiro.';
    ui['new-offer-label'].textContent = bundle ? 'Novo pacote' : 'Nova promoção';
    ui['offer-list'].replaceChildren(...items.map(offer => {
      const row = node('li', '', 'commerce-row');
      row.dataset.edited = String(offer.id === offerEdit?.id);
      const now = Date.now();
      const validItems = offer.itemIds.every(id => activeStoreItem(catalogue.get(id)));
      const [label, tone] = !offer.active ? ['Pausado', 'inactive'] :
        offer.endsAt && Date.parse(offer.endsAt) <= now ? ['Encerrado', 'expired'] :
        !validItems ? ['Itens indisponíveis', 'inactive'] :
        offer.startsAt && Date.parse(offer.startsAt) > now ? ['Agendado', 'inactive'] : ['Publicado', 'active'];
      const detail = node('div');
      const range = offer.startsAt || offer.endsAt
        ? `${offer.startsAt ? dateText(offer.startsAt) : 'Imediato'} → ${offer.endsAt ? dateText(offer.endsAt) : 'Sem término'}`
        : 'Sem período definido';
      detail.append(node('strong', offer.title), node('small', `${offer.itemIds.length} ${offer.itemIds.length === 1 ? 'item' : 'itens'} · ${range}`));
      const info = node('div', '', 'commerce-line');
      info.append(node('span', coinLabel(offer.price), 'commerce-price'), badge(label, tone));
      row.append(detail, info, button('Editar', () => editOffer(offer), `Editar ${offer.title}`));
      return row;
    }));
    ui['offer-empty'].textContent = loaded && !items.length ? (bundle ? 'Nenhum pacote cadastrado.' : 'Nenhuma promoção cadastrada.') : '';
  }

  function editOffer(offer = null) {
    if (writing) return;
    offerEdit = offer;
    offerItems = offer?.itemIds.slice() || [];
    ui['offer-form-title'].textContent = offer ? 'Editar publicação' : view === 'bundle' ? 'Novo pacote' : 'Nova promoção';
    ui['offer-form-hint'].textContent = view === 'bundle' ? 'Escolha de 2 a 20 itens.' : 'Escolha de 1 a 20 itens.';
    ui['offer-title'].value = offer?.title || '';
    ui['offer-price'].value = offer?.price ?? '';
    ui['offer-start'].value = toInputTime(Date.parse(offer?.startsAt));
    ui['offer-end'].value = toInputTime(Date.parse(offer?.endsAt));
    ui['offer-active'].checked = offer?.active === true;
    ui['offer-query'].value = '';
    ui['offer-category'].value = 'all';
    ui['offer-item'].value = '';
    message('offer-notice', '');
    renderOfferPicker();
    renderOffers();
  }

  function switchView(next) {
    if (writing || next === view) return;
    view = next;
    ui.catalogue.hidden = next !== 'catalogue';
    ui.offers.hidden = next !== 'bundle' && next !== 'promotion';
    ui.daily.hidden = next !== 'daily';
    byId('birthday').hidden = next !== 'birthday';
    byId('rewards').hidden = next !== 'rewards';
    for (const tab of tabs) tab.setAttribute('aria-pressed', String(tab.dataset.commerceView === next));
    if (!ui.offers.hidden) editOffer();
    if (next === 'birthday') document.dispatchEvent(new CustomEvent('invox:birthday-settings-open'));
    if (next === 'rewards') document.dispatchEvent(new CustomEvent('invox:rewards-open'));
  }

  function priceRule(item) {
    const price = prices.get(item.id);
    ui['price-rule'].textContent = activeStoreItem(item)
      ? `${price?.custom ? 'Preço personalizado pelo administrador.' : 'Preço padrão da raridade.'} Padrão: ${coinLabel(price?.defaultPrice)}. Salvar cria uma configuração específica; restaurar volta a acompanhar a raridade.`
      : 'Itens iniciais continuam incluídos. Itens inativos não são vendidos; a configuração fica preservada.';
    if (ui['price-reset']) ui['price-reset'].disabled = Boolean(writing || loading || !price?.custom);
  }

  function classificationRule(item) {
    const source = ui['item-source'];
    const starter = source.value === 'starter';
    const outfit = item.slot === 'outfits';
    source.disabled = !outfit && item.source === 'starter';
    const starterOption = source.querySelector('option[value="starter"]');
    starterOption.disabled = !outfit && item.source !== 'starter';
    ui['item-active'].disabled = starter;
    if (starter) ui['item-active'].checked = true;
    ui['item-rule'].textContent = source.disabled
      ? 'Este item inicial faz parte do perfil padrão e fica liberado para todos.'
      : outfit && item.source === 'starter' && !starter
        ? 'Ao salvar a nova origem, este conjunto deixa de ser gratuito para todos e passa a exigir desbloqueio.'
        : 'A origem Inicial libera o item a todos. Alterações também valem para os resgates.';
  }

  function openItem(item, trigger) {
    if (writing || loading || !loaded) return;
    itemEdit = { item, trigger };
    const price = prices.get(item.id);
    ui['item-title'].textContent = item.name;
    ui['item-id'].textContent = item.id;
    ui['item-preview'].replaceChildren(preview(item, true));
    ui['item-price'].value = (price?.custom ? price.configuredPrice : price?.price) ?? '';
    ui['item-visible'].checked = (price?.custom ? price.configuredVisible : price?.visible) === true;
    ui['item-source'].value = item.source;
    ui['item-rarity'].value = item.rarity;
    ui['item-active'].checked = item.active;
    priceRule(item);
    classificationRule(item);
    message('item-status', '');
    message('price-status', '');
    ui['item-dialog'].showModal();
    ui['item-dialog'].scrollTop = 0;
    ui['item-price'].focus({ preventScroll: true });
  }

  function closeItem() {
    const trigger = itemEdit?.trigger;
    itemEdit = null;
    ui['item-preview'].replaceChildren();
    if (ui['item-dialog'].open) ui['item-dialog'].close();
    if (trigger?.isConnected) trigger.focus();
  }

  function busy() {
    ui.refresh.disabled = Boolean(loading || writing);
    panel.setAttribute('aria-busy', String(Boolean(loading || writing)));
    for (const field of ['offer-save', 'daily-save', 'item-save', 'price-save']) ui[field].disabled = Boolean(writing || !loaded || loading);
    ui['item-close'].disabled = Boolean(writing);
    if (ui['price-reset']) ui['price-reset'].disabled = Boolean(writing || loading || !loaded || !prices.get(itemEdit?.item.id)?.custom);
  }

  async function refreshStore() {
    if (!authorized || panel.hidden || loading || writing) return;
    const task = {};
    loading = task;
    busy();
    message('status', 'Consultando loja e catálogo…');
    const items = new Map();
    try {
      const [state] = await Promise.all([
        request('admin-commerce-state'),
        load({ current: () => loading === task, page: rows => rows.forEach(item => items.set(item.id, item)) }),
      ]);
      if (loading !== task) return;
      if (!Array.isArray(state?.prices) || !Array.isArray(state.offers) || !state.dailyReward) {
        throw new Error('O servidor retornou uma configuração de loja inválida.');
      }
      for (const map of [catalogue, prices, offers]) map.clear();
      for (const [id, item] of items) catalogue.set(id, item);
      for (const price of state.prices) prices.set(price.itemId, price);
      for (const offer of state.offers) offers.set(offer.id, offer);
      dailyReward = state.dailyReward;
      loaded = true;
      renderCatalogue();
      renderOffers();
      renderOfferPicker();
      showDaily();
      message('status', '');
    } catch (error) {
      if (loading === task) message('status', error.message || 'Não foi possível carregar a loja. Use Atualizar dados para tentar novamente.', 'error');
    } finally {
      if (loading === task) {
        loading = null;
        busy();
      }
    }
  }

  function amount(input, optional = false) {
    if (optional && input.value === '') return null;
    const value = input.valueAsNumber;
    if (!Number.isInteger(value) || value < 0 || value > 1000000) throw new Error('Informe um valor entre 0 e 1.000.000 moedas.');
    return value;
  }

  async function save(event, status, action, payload, apply) {
    event.preventDefault();
    if (!authorized || writing || !loaded || loading || !event.currentTarget.reportValidity()) return;
    let body;
    try {
      body = payload();
    } catch (error) {
      message(status, error.message, 'error');
      return;
    }
    const task = {};
    writing = task;
    busy();
    message(status, 'Salvando…');
    try {
      const response = await request(action, body);
      if (writing !== task) return;
      writing = null;
      apply(response);
      message(status, 'Alterações salvas.', 'success');
    } catch (error) {
      if (writing === task || authorized && !writing) {
        message(status, error.message || 'Não foi possível salvar. Tente novamente.', 'error');
      }
    } finally {
      if (writing === task) writing = null;
      busy();
    }
  }

  function updatePrice(event) {
    return save(event, 'price-status', 'admin-commerce-price-set', () => {
      const price = amount(ui['item-price'], true);
      const visible = ui['item-visible'].checked;
      if (visible && price === null) throw new Error('Coloque um preço para oferecer este item à venda.');
      return { itemId: itemEdit.item.id, price, visible };
    }, result => {
      prices.set(result.price.itemId, result.price);
      priceRule(itemEdit.item);
      renderCatalogue();
    });
  }

  async function resetPrice() {
    if (!authorized || writing || loading || !itemEdit || !prices.get(itemEdit.item.id)?.custom) return;
    const task = {}; writing = task; busy(); message('price-status', 'Restaurando preço da raridade…');
    try {
      const result = await request('admin-commerce-price-reset', {itemId:itemEdit.item.id});
      if (writing !== task) return;
      prices.set(result.price.itemId,result.price);
      ui['item-price'].value = result.price.price ?? '';
      ui['item-visible'].checked = result.price.visible;
      writing = null; priceRule(itemEdit.item); renderCatalogue();
      message('price-status', 'Preço padrão restaurado.', 'success');
    } catch (error) {if (writing === task) message('price-status',error.message || 'Não foi possível restaurar.','error');}
    finally {if (writing === task) writing = null;busy();}
  }

  function updateItem(event) {
    return save(event, 'item-status', 'admin-cosmetic-update', () => {
      const payload = { itemId: itemEdit.item.id, source: ui['item-source'].value,
        rarity: ui['item-rarity'].value, active: ui['item-active'].checked, reason: '' };
      const key = JSON.stringify(payload);
      if (itemEdit.key !== key) {
        itemEdit.requestId = crypto.randomUUID();
        itemEdit.key = key;
      }
      return { ...payload, requestId: itemEdit.requestId };
    }, result => {
      itemEdit.key = null;
      itemEdit.item = result.item;
      catalogue.set(result.item.id, result.item);
      const quote = prices.get(result.item.id);
      if (quote && typeof quote.custom === 'boolean') {
        const defaultPrice = result.item.source === 'starter' ? 0 : ({common:100,uncommon:100,rare:250,epic:500,mythic:850,legendary:1500})[result.item.rarity];
        const price = result.item.source === 'starter' ? 0 : quote.custom ? quote.configuredPrice : defaultPrice;
        prices.set(result.item.id,{...quote,defaultPrice,price,visible:activeStoreItem(result.item) && (!quote.custom || quote.configuredVisible && price !== null)});
        if (!quote.custom) ui['item-price'].value = price;
      }
      priceRule(result.item);
      classificationRule(result.item);
      renderCatalogue();
      renderOffers();
      renderOfferPicker();
      renderDailyPicker();
      document.dispatchEvent(new CustomEvent('invox:catalogue-changed', { detail: { origin: 'commerce' } }));
    });
  }

  function schedule(input, previous) {
    if (!input.value) return null;
    if (input.value === toInputTime(Date.parse(previous))) return previous;
    const result = toServerTime(input.value);
    if (!result) throw new Error('Informe datas e horários válidos para Brasília.');
    return result;
  }

  function updateOffer(event) {
    return save(event, 'offer-notice', 'admin-commerce-offer-save', () => {
      const title = ui['offer-title'].value.trim();
      if (!title) throw new Error('Informe um nome para a publicação.');
      if (offerItems.length < (view === 'bundle' ? 2 : 1)) {
        throw new Error(view === 'bundle' ? 'Adicione pelo menos dois itens ao pacote.' : 'Adicione pelo menos um item à promoção.');
      }
      const active = ui['offer-active'].checked;
      if (active && !offerItems.every(id => activeStoreItem(catalogue.get(id)))) {
        throw new Error('Remova os itens indisponíveis antes de publicar.');
      }
      const startsAt = schedule(ui['offer-start'], offerEdit?.startsAt);
      const endsAt = schedule(ui['offer-end'], offerEdit?.endsAt);
      if (startsAt && endsAt && Date.parse(startsAt) >= Date.parse(endsAt)) {
        throw new Error('O fim precisa ser posterior ao início.');
      }
      return {
        id: offerEdit?.id ?? null, title, kind: view, itemIds: offerItems.slice(), price: amount(ui['offer-price']), active, startsAt, endsAt,
      };
    }, result => {
      offers.set(result.offer.id, result.offer);
      editOffer(result.offer);
    });
  }

  function updateDaily(event) {
    return save(event, 'daily-notice', 'admin-commerce-daily-set', () => {
      const enabled = ui['daily-enabled'].checked;
      const coins = amount(ui['daily-coins']);
      const itemId = ui['daily-item'].value || null;
      if (enabled && !coins && !itemId) throw new Error('Escolha moedas ou um cosmético para ativar a recompensa.');
      if (enabled && itemId && !dailyItem(catalogue.get(itemId))) throw new Error('Escolha um cosmético ativo que possa ser concedido.');
      return { enabled, coins, itemId };
    }, result => {
      dailyReward = result.dailyReward;
      showDaily();
    });
  }

  for (const field of ['category', 'offer-category', 'daily-category']) {
    ui[field].replaceChildren(...Object.entries(categories).map(([id, label]) => option(id, label)));
    ui[field].value = 'all';
  }
  for (const tab of tabs) tab.addEventListener('click', () => switchView(tab.dataset.commerceView));
  for (const [field, event] of [['query', 'input'], ['category', 'change'], ['visibility', 'change']]) {
    ui[field].addEventListener(event, () => { page = 0; renderCatalogue(); });
  }
  ui.previous.addEventListener('click', () => { if (page > 0) page -= 1; renderCatalogue(); });
  ui.next.addEventListener('click', () => { page += 1; renderCatalogue(); });
  ui.refresh.addEventListener('click', () => {
    if (view === 'birthday') return document.dispatchEvent(new CustomEvent('invox:birthday-settings-open'));
    window.AdminCatalog.invalidate();
    return refreshStore();
  });
  ui['item-close'].addEventListener('click', closeItem);
  ui['item-dialog'].addEventListener('close', closeItem);
  ui['item-dialog'].addEventListener('cancel', event => { if (writing) event.preventDefault(); });
  ui['price-form'].addEventListener('submit', updatePrice);
  if (ui['price-reset']) ui['price-reset'].addEventListener('click', resetPrice);
  ui['item-form'].addEventListener('submit', updateItem);
  ui['item-source'].addEventListener('change', () => {
    if (itemEdit) classificationRule(itemEdit.item);
  });
  ui['new-offer'].addEventListener('click', () => { editOffer(); ui['offer-title'].focus(); });
  ui['offer-category'].addEventListener('change', renderOfferPicker);
  ui['offer-query'].addEventListener('input', renderOfferPicker);
  ui['offer-item'].addEventListener('change', renderOfferPicker);
  ui['offer-today'].addEventListener('click', () => {
    const today = toInputTime(Date.now()).slice(0, 10);
    const tomorrow = new Date(Date.parse(today + 'T00:00:00Z') + 86400000).toISOString().slice(0, 10);
    ui['offer-start'].value = today + 'T00:00';
    ui['offer-end'].value = tomorrow + 'T00:00';
  });
  ui['offer-add'].addEventListener('click', () => {
    const id = ui['offer-item'].value;
    if (offerItems.length >= MAX_ITEMS || offerItems.includes(id) || !activeStoreItem(catalogue.get(id))) return;
    offerItems.push(id);
    ui['offer-item'].value = '';
    renderOfferPicker();
  });
  ui['offer-form'].addEventListener('submit', updateOffer);
  ui['daily-category'].addEventListener('change', renderDailyPicker);
  ui['daily-query'].addEventListener('input', renderDailyPicker);
  ui.daily.addEventListener('submit', updateDaily);
  document.addEventListener('invox:panel-change', event => {
    if (event.detail.panel === 'commerce' && !loaded) refreshStore();
  });
  document.addEventListener('invox:admin-state', () => {
    authorized = true;
    if (!loaded) refreshStore();
  });
  document.addEventListener('invox:catalogue-changed', event => {
    if (event.detail?.origin === 'commerce') return;
    loaded = false;
    refreshStore();
  });
  document.addEventListener('invox:admin-clear', () => {
    authorized = loaded = false;
    loading = writing = null;
    closeItem();
    for (const map of [catalogue, prices, offers]) map.clear();
    dailyReward = defaultDaily;
    showDaily();
    switchView('catalogue');
    editOffer();
    page = 0;
    ui.query.value = '';
    ui.category.value = 'all';
    ui.visibility.value = 'all';
    renderCatalogue();
    busy();
    for (const field of ['status', 'daily-notice', 'offer-notice', 'price-status', 'item-status']) message(field, '');
  });
  busy();
  if (authorized && !panel.hidden) refreshStore();
})();
