(() => {
  'use strict';

  const dialog = document.getElementById('cosmetic-dialog');
  if (!dialog) return;

  const api = window.InvoxBackend;
  const byId = id => document.getElementById('cosmetic-' + id);
  const catalogOpen = byId('catalog-open');
  const title = byId('title');
  const owner = byId('owner');
  const ownedView = byId('owned');
  const ownedList = byId('owned-list');
  const ownedStatus = byId('owned-status');
  const ownedRetry = byId('owned-retry');
  const catalogSearch = byId('search');
  const catalogSearchButton = catalogSearch.querySelector('button');
  const queryInput = byId('query');
  const resultList = byId('results');
  const catalogStatus = byId('search-status');
  const more = byId('more');
  const form = byId('action-form');
  const actionTitle = byId('action-title');
  const actionDescription = byId('action-description');
  const actionStatus = byId('action-status');
  const metadata = byId('metadata');
  const rarity = byId('rarity');
  const source = byId('source');
  const active = byId('active');
  const reason = byId('reason');
  const confirm = byId('action-confirm');
  const cancel = byId('action-cancel');
  const close = byId('close');
  const rarityNames = {common:'Comum', uncommon:'Comum', rare:'Raro', epic:'Épico', mythic:'Mítico', legendary:'Lendário'};
  const sourceNames = {starter:'Inicial', store:'Loja', achievement:'Conquista', event:'Evento'};
  const slots = window.AdminCatalog.categories;

  let authorized = Boolean(window.AdminUI?.lastState);
  let current = null;

  function element(tag, className, text) {
    const node = document.createElement(tag);
    node.className = className;
    if (text) node.textContent = text;
    return node;
  }

  function actionButton(text, itemId, handler) {
    const button = element('button', 'button button-ghost button-small', text);
    button.type = 'button';
    button.dataset.cosmeticItem = itemId;
    button.addEventListener('click', () => handler(button));
    return button;
  }

  function renderItem(state, item, inventoryRow) {
    const row = element('li', 'cosmetic-row');
    const details = element('div', 'cosmetic-item-details');
    const classification = element('p', 'field-hint');
    classification.append(element('span', 'cosmetic-rarity rarity-' + item.rarity, rarityNames[item.rarity]),
      document.createTextNode(` · ${slots[item.slot]} · ${sourceNames[item.source]}`));
    if (!item.active) classification.append(document.createTextNode(' · Oculto no catálogo'));
    details.append(element('strong', 'cosmetic-item-name', item.name), element('p', 'cosmetic-id', item.id), classification);
    const identity = element('div', 'catalog-item-identity');
    identity.append(window.AdminCatalog.preview(item), details);
    row.append(identity);

    const actions = element('div', 'cosmetic-row-actions');
    if (state.player && state.inventoryLoaded && item.source !== 'starter') {
      const owned = state.owned.has(item.id);
      const button = actionButton(owned ? 'Remover' : 'Conceder', item.id, trigger => prepareAction(state, item, owned ? 'remove' : 'grant', trigger));
      button.disabled = Boolean(state.player.bannedAt);
      button.setAttribute('aria-label', `${button.textContent} ${item.name}`);
      actions.append(button);
    }
    if (!inventoryRow) {
      const button = actionButton('Editar', item.id, trigger => prepareAction(state, item, 'edit', trigger));
      button.setAttribute('aria-label', `Editar ${item.name}`);
      actions.append(button);
    }
    if (actions.childNodes.length) row.append(actions);
    return row;
  }

  function renderLists(state) {
    ownedList.replaceChildren(...window.AdminCatalog.find(state.owned.values(), 'all', '').map(item => renderItem(state, item, true)));
    resultList.replaceChildren(...window.AdminCatalog.find(state.catalog.values(), 'all', state.query).map(item => renderItem(state, item, false)));
    more.hidden = true;
  }

  async function loadInventory(state) {
    if (!state.player || state.loadingInventory) return;
    state.loadingInventory = true;
    ownedRetry.hidden = true;
    ownedStatus.textContent = 'Consultando inventário…';
    try {
      const result = await api.adminPlayerCosmetics({playerId:state.player.id});
      if (current !== state) return;
      state.owned = new Map(result.items.map(item => [item.id,item]));
      state.inventoryLoaded = true;
      const count = state.owned.size;
      ownedStatus.textContent = count ? `${count} ${count === 1 ? 'item concedido' : 'itens concedidos'}.` : 'Nenhum item concedido. Os itens iniciais ficam disponíveis pelo catálogo.';
      if (state.player.bannedAt) ownedStatus.textContent += ' Restaure o acesso do jogador para alterar o inventário.';
      renderLists(state);
    } catch (error) {
      if (current === state) {
        state.owned.clear();
        state.inventoryLoaded = false;
        renderLists(state);
        ownedStatus.textContent = error.message || 'Não foi possível consultar este inventário.';
        ownedRetry.hidden = false;
      }
    } finally {
      state.loadingInventory = false;
    }
  }

  async function searchCatalog(state) {
    if (state.loadingCatalog) return;
    state.loadingCatalog = true;
    catalogSearchButton.disabled = more.disabled = true;
    catalogStatus.textContent = 'Consultando catálogo…';
    try {
      const items = new Map();
      await window.AdminCatalog.load({current:() => current === state, page:rows => rows.forEach(item => items.set(item.id,item))});
      if (current !== state) return;
      state.catalog = items;
      renderLists(state);
      const count = window.AdminCatalog.find(state.catalog.values(), 'all', state.query).length;
      catalogStatus.textContent = count ? `${count} ${count === 1 ? 'resultado' : 'resultados'}.` : 'Nenhum item encontrado.';
    } catch (error) {
      if (current === state) catalogStatus.textContent = error.message || 'Não foi possível carregar o catálogo.';
    } finally {
      state.loadingCatalog = false;
      if (current === state) catalogSearchButton.disabled = more.disabled = false;
    }
  }

  function openCatalog(player, trigger) {
    if (!authorized || current || dialog.open) return;
    const state = {player, trigger, owned:new Map(), catalog:new Map(), query:'', cursor:null, action:null, saving:false};
    current = state;
    title.textContent = player ? 'Inventário da conta' : 'Catálogo de cosméticos';
    owner.textContent = player ? player.displayName || 'Jogador INVOX' : '';
    owner.hidden = ownedView.hidden = !player;
    queryInput.value = '';
    catalogSearchButton.disabled = more.disabled = false;
    form.hidden = true;
    renderLists(state);
    dialog.showModal();
    queryInput.focus();
    loadInventory(state);
    searchCatalog(state);
  }

  function prepareAction(state, item, kind, trigger) {
    if (current !== state || state.saving || state.loadingCatalog || state.loadingInventory) return;
    const editing = kind === 'edit';
    state.action = {item, kind, trigger};
    actionTitle.textContent = editing ? `Editar ${item.name}` : `${kind === 'grant' ? 'Conceder' : 'Remover'} ${item.name}?`;
    actionDescription.textContent = editing ? 'Altera a apresentação do item no catálogo.' : `A alteração afeta o inventário de ${state.player.displayName || 'Jogador INVOX'}.`;
    confirm.textContent = editing ? 'Salvar catálogo' : kind === 'grant' ? 'Confirmar concessão' : 'Confirmar remoção';
    metadata.hidden = !editing;
    rarity.value = item.rarity;
    source.value = item.source;
    const starter = item.source === 'starter';
    source.disabled = active.disabled = starter;
    source.querySelector('option[value="starter"]').disabled = !starter;
    active.checked = item.active;
    reason.value = actionStatus.textContent = '';
    form.hidden = false;
    form.scrollIntoView({block:'nearest'});
    cancel.focus();
  }

  function clearAction(state) {
    const {trigger} = state.action || {};
    state.action = null;
    form.hidden = true;
    reason.value = actionStatus.textContent = '';
    (trigger?.isConnected ? trigger : queryInput).focus();
  }

  async function applyChange(event) {
    event.preventDefault();
    const state = current;
    const action = state?.action;
    if (!authorized || !action || state.saving || !form.reportValidity()) return;
    const {item, kind} = action;
    const editing = kind === 'edit';
    const payload = {itemId:item.id, reason:reason.value.trim(), ...(editing
      ? {rarity:rarity.value, source:source.value, active:active.checked}
      : {playerId:state.player.id, owned:kind === 'grant'})};
    const payloadKey = JSON.stringify(payload);
    try {
      if (action.payloadKey !== payloadKey) {
        action.requestId = crypto.randomUUID();
        action.payloadKey = payloadKey;
      }
      state.saving = true;
      close.disabled = cancel.disabled = confirm.disabled = true;
      actionStatus.textContent = 'Salvando…';
      const method = editing ? api.adminCosmeticUpdate : api.adminPlayerCosmeticSet;
      const result = await method({...payload, requestId:action.requestId});
      if (current !== state) return;
      if (editing && result.replayed) {
        window.AdminCatalog.invalidate();
        await Promise.all([searchCatalog(state), loadInventory(state)]);
      } else if (editing) {
        state.catalog.set(item.id,result.item);
        if (state.owned.has(item.id)) state.owned.set(item.id,result.item);
        renderLists(state);
      } else {
        await loadInventory(state);
      }
      if (current !== state) return;
      if (editing && result.changed) document.dispatchEvent(new CustomEvent('invox:catalogue-changed'));
      clearAction(state);
      const message = editing ? 'Catálogo atualizado.' : payload.owned ? 'Item concedido.' : 'Item removido.';
      window.AdminUI?.toast(result.replayed ? 'Solicitação já processada. Dados atualizados.' : result.changed ? message : 'O estado solicitado já estava aplicado.');
    } catch (error) {
      if (current === state) actionStatus.textContent = error.message || 'Não foi possível salvar a alteração.';
    } finally {
      state.saving = false;
      if (current === state) close.disabled = cancel.disabled = confirm.disabled = false;
    }
  }

  function closeCatalog() {
    const state = current;
    current = null;
    if (dialog.open) dialog.close();
    if (!state) return;
    owner.textContent = reason.value = ownedStatus.textContent = catalogStatus.textContent = actionStatus.textContent = queryInput.value = '';
    actionTitle.textContent = actionDescription.textContent = '';
    ownedList.replaceChildren();
    resultList.replaceChildren();
    form.hidden = true;
    close.disabled = cancel.disabled = confirm.disabled = false;
    if (authorized && state.trigger?.isConnected) state.trigger.focus();
  }

  catalogOpen.addEventListener('click', () => openCatalog(null, catalogOpen));
  document.addEventListener('invox:open-cosmetic-inventory', event => openCatalog(event.detail.player, event.detail.trigger));
  document.addEventListener('invox:admin-state', () => { authorized = true; });
  document.addEventListener('invox:admin-clear', () => { authorized = false; closeCatalog(); });
  document.addEventListener('invox:panel-change', event => { if (event.detail.panel !== 'players') closeCatalog(); });
  document.addEventListener('invox:catalogue-changed', () => {
    if (current && !current.saving) { searchCatalog(current); loadInventory(current); }
  });
  close.addEventListener('click', closeCatalog);
  dialog.addEventListener('close', () => { if (current && !dialog.open) closeCatalog(); });
  dialog.addEventListener('cancel', event => {
    event.preventDefault();
    if (current?.saving) return;
    if (current?.action) clearAction(current);
    else closeCatalog();
  });
  ownedRetry.addEventListener('click', () => { if (current) loadInventory(current); });
  more.hidden = true;
  catalogSearch.addEventListener('submit', event => {
    event.preventDefault();
    if (!current || current.loadingCatalog || current.saving) return;
    if (current.action) clearAction(current);
    const query = queryInput.value.trim();
    if (current.query !== query) {
      current.query = query;
      renderLists(current);
    }
    searchCatalog(current);
  });
  cancel.addEventListener('click', () => { if (current?.action && !current.saving) clearAction(current); });
  form.addEventListener('submit', applyChange);
})();
