(() => {
  'use strict';

  const byId = id => document.getElementById('player-' + id);
  const dialog = byId('summary-dialog');
  if (!dialog) return;

  const api = window.InvoxBackend;
  const request = (action, args) => api.request(action, args, {admin: true});
  const sendEvent = (name, detail) => document.dispatchEvent(new CustomEvent(name, {detail}));
  const close = byId('summary-close');
  const sections = Array.from(dialog.querySelectorAll('[data-player-section]'));
  const economy = byId('economy-form');
  const field = byId('economy-field');
  const operation = byId('economy-operation');
  const amount = byId('economy-amount');
  const reason = byId('economy-reason');
  const adjust = byId('economy-submit');
  const category = byId('items-category');
  const query = byId('items-query');
  const scope = byId('items-scope');
  const items = byId('items-list');
  const itemDialog = byId('item-dialog');
  const achievements = byId('achievements-list');
  const achievementQuery = byId('achievements-query');
  const achievementFilter = byId('achievements-filter');
  const historyKind = byId('history-kind');
  const history = byId('history-list');
  const dates = new Intl.DateTimeFormat('pt-BR', {dateStyle: 'short', timeStyle: 'short', timeZone: 'America/Sao_Paulo'});
  const numbers = new Intl.NumberFormat('pt-BR');
  const economyLabels = {coins: 'Moedas', boxes: 'Caixas', xp: 'XP', level: 'Nível'};
  const economyIcons = {coins: 'coins', boxes: 'box-open', xp: 'bolt', level: 'chart-line'};
  const operationLabels = {add: 'Adicionar', remove: 'Retirar', set: 'Definir valor'};
  const rewardLabels = {box_buy: 'Compra de caixa', box_open: 'Abertura de caixa', calendar_claim: 'Presente diário'};
  const sourceLabels = {starter: 'Inicial', store: 'Loja', achievement: 'Conquista', event: 'Evento'};
  const historyActions = {adjustments: 'admin-player-economy-history', rewards: 'admin-rewards-history'};
  let authorized = Boolean(window.AdminUI?.lastState);
  let current = null;
  let itemAction = null;
  let achievementLabels = null;

  function node(tag, className = '', text = '') {
    const value = document.createElement(tag);
    value.className = className;
    value.textContent = text;
    return value;
  }

  function icon(glyph) {
    const value = node('i', 'fa-solid fa-' + glyph);
    value.setAttribute('aria-hidden', 'true');
    return value;
  }

  function format(value) {
    return Number.isSafeInteger(value) ? numbers.format(value) : '—';
  }

  function date(value) {
    const parsed = Date.parse(value);
    return Number.isFinite(parsed) ? dates.format(parsed) : '—';
  }

  function notice(id, text, tone = '') {
    const target = byId(id);
    target.textContent = text;
    target.dataset.tone = tone;
  }

  function metric(label, value, glyph) {
    const card = node('div', 'player-summary-metric');
    const heading = node('p');
    heading.append(icon(glyph), node('span', '', label));
    card.append(heading, node('strong', '', value));
    return card;
  }

  function renderSummary(state) {
    const summary = state.summary;
    if (!summary) return;
    byId('summary-metrics').replaceChildren(
      ...Object.entries(economyLabels).map(([key, label]) => metric(label, format(summary[key]), economyIcons[key])),
      metric('Conquistas', `${format(summary.achievementsUnlocked)} / ${format(summary.achievementsTotal)}`, 'trophy'),
      metric('Itens concedidos', format(summary.inventoryCount), 'box-archive'),
      metric('Compras', format(summary.purchaseCount), 'cart-shopping'),
    );
    economy.hidden = false;
    setEconomyControls(state);
    updatePreview();
  }

  function renderIdentity(state) {
    const {player} = state;
    const banned = Boolean(player.bannedAt);
    byId('summary-title').textContent = player.displayName || 'Jogador INVOX';
    byId('summary-caption').textContent = `${player.id} · Criada em ${date(player.createdAt)}`;
    const status = byId('summary-state');
    status.textContent = banned ? 'Banida' : 'Ativa';
    status.className = banned ? 'player-state is-banned' : 'player-state';
    byId('summary-ban-info').textContent = banned
      ? `Banida em ${date(player.bannedAt)}${player.banReason ? ' · ' + player.banReason : ''}`
      : 'Acesso ao jogo liberado.';
    byId('summary-ranking-info').textContent = player.leaderboardExcluded ? 'Fora dos rankings de nível e moedas.' : 'Visível nos rankings de nível e moedas.';
    byId('summary-ban').textContent = banned ? 'Desbanir conta' : 'Banir conta';
    byId('summary-ban').className = banned ? 'button button-ghost' : 'button button-danger';
    byId('summary-ranking').textContent = player.leaderboardExcluded ? 'Restaurar no ranking' : 'Excluir do ranking';
    if (state.summary) {
      setEconomyControls(state);
      updatePreview();
    }
  }

  async function loadSummary(state) {
    if (current !== state || state.loadingSummary) return;
    state.loadingSummary = true;
    byId('summary-retry').hidden = true;
    notice('summary-status', 'Consultando perfil…');
    try {
      const summary = await api.adminPlayerSummary({playerId: state.player.id});
      if (current !== state) return;
      if (!state.summary || !Number.isSafeInteger(summary.revision) || summary.revision >= (state.summary.revision || 0)) {
        state.summary = summary;
      } else {
        const {achievementsUnlocked, achievementsTotal, inventoryCount, purchaseCount} = summary;
        Object.assign(state.summary, {achievementsUnlocked, achievementsTotal, inventoryCount, purchaseCount});
      }
      renderSummary(state);
      const pity = Number.isSafeInteger(state.summary.pityCurrent) ? 10 - state.summary.pityCurrent : null;
      notice('summary-status', pity ? `Recompensa lendária garantida em até ${format(pity)} ${pity === 1 ? 'abertura' : 'aberturas'}.` : '');
    } catch (error) {
      if (current !== state) return;
      notice('summary-status', error.message || 'Não foi possível consultar a conta.', 'error');
      byId('summary-retry').hidden = false;
    } finally {
      state.loadingSummary = false;
    }
  }

  function setEconomyControls(state) {
    const disabled = state.savingEconomy || Boolean(state.player.bannedAt);
    for (const control of [field, operation, amount, reason, adjust]) control.disabled = disabled;
    close.disabled = state.savingEconomy;
    economy.setAttribute('aria-busy', String(state.savingEconomy));
  }

  function updatePreview() {
    const key = field.value;
    amount.min = operation.value === 'set' && key !== 'level' ? '0' : '1';
    const state = current;
    if (!state?.summary) return;
    const label = economyLabels[key];
    const value = state.summary[key];
    const change = amount.valueAsNumber;
    const next = operation.value === 'set' ? change : value + (operation.value === 'add' ? change : -change);
    const suffix = Number.isSafeInteger(next) && next >= (key === 'level' ? 1 : 0) ? ` → ${format(next)}` : '';
    const message = state.player.bannedAt
      ? 'Restaure o acesso da conta para ajustar saldo ou progresso.'
      : `${label}: ${format(value)}${suffix}.${key === 'level' ? ' Alterar o nível recalcula o XP.' : ''}`;
    notice('economy-preview', message);
  }

  async function applyEconomy(event) {
    event.preventDefault();
    const state = current;
    if (!authorized || !state?.summary || state.savingEconomy || state.player.bannedAt || !economy.reportValidity()) return;
    const payload = {playerId: state.player.id, field: field.value, operation: operation.value, amount: amount.valueAsNumber, reason: reason.value.trim()};
    if (!payload.reason || !Number.isSafeInteger(payload.amount)) {
      notice('economy-status', 'Informe um valor inteiro e um motivo interno.', 'error');
      return;
    }
    const key = JSON.stringify(payload);
    if (state.economyKey !== key) {
      state.economyKey = key;
      state.economyRequest = crypto.randomUUID();
    }
    state.savingEconomy = true;
    setEconomyControls(state);
    notice('economy-status', 'Registrando ajuste…');
    try {
      const result = await request('admin-player-economy-adjust', {...payload, requestId: state.economyRequest});
      if (current !== state) return;
      if (result.revision >= (state.summary.revision || 0)) Object.assign(state.summary, result);
      state.economyKey = state.economyRequest = null;
      state.history.delete('adjustments');
      amount.value = reason.value = '';
      renderSummary(state);
      if (state.section === 'activity' && historyKind.value === 'adjustments') showHistory(state, true);
      notice('economy-status', result.replayed ? 'Ajuste já registrado.' : result.changed ? 'Ajuste registrado.' : 'O valor já estava aplicado.', 'success');
    } catch (error) {
      if (current === state) notice('economy-status', error.message || 'Não foi possível ajustar a conta.', 'error');
    } finally {
      state.savingEconomy = false;
      if (current === state) setEconomyControls(state);
    }
  }

  function inventoryRow(state, item) {
    const row = node('li', 'player-manage-row');
    const info = node('div', 'player-manage-row-copy');
    const classification = node('p', 'field-hint');
    const catalog = window.AdminCatalog;
    classification.append(
      node('span', 'cosmetic-rarity rarity-' + item.rarity, catalog.rarityLabels[item.rarity] || 'Comum'),
      document.createTextNode(` · ${catalog.categories[item.slot] || item.slot} · ${sourceLabels[item.source] || item.source}`),
    );
    info.append(node('strong', '', item.name), node('p', 'player-id', item.id), classification);
    const controls = node('div', 'player-manage-row-controls');
    const ownership = item.defaultOwned ? 'Inicial da conta' : item.owned ? 'Desbloqueado' : 'Não desbloqueado';
    controls.append(node('span', 'player-item-badge' + (item.owned ? ' is-owned' : ''), ownership));
    if (!item.available) controls.append(node('span', 'player-item-badge', 'Fora do catálogo'));
    if (item.canChange) {
      const button = node('button', 'button button-ghost button-small', item.owned ? 'Remover' : 'Conceder');
      button.type = 'button';
      button.dataset.playerItemId = item.id;
      button.disabled = Boolean(state.player.bannedAt);
      button.setAttribute('aria-label', (item.owned ? 'Remover ' : 'Conceder ') + item.name);
      button.prepend(icon(item.owned ? 'minus' : 'plus'));
      button.addEventListener('click', () => prepareItem(state, item, button));
      controls.append(button);
    }
    row.append(info, controls);
    return row;
  }

  async function loadInventory(state, reset = false) {
    if (current !== state || !reset && (!state.itemCursor || state.loadingItems)) return;
    const pending = {};
    state.itemPending = pending;
    state.loadingItems = true;
    state.itemLoaded = false;
    const after = reset ? null : state.itemCursor;
    if (reset) {
      state.itemRecords.clear();
      state.itemCursor = null;
      items.replaceChildren();
    }
    byId('items-retry').hidden = true;
    byId('items-more').disabled = true;
    notice('items-status', 'Consultando inventário…');
    const body = {playerId: state.player.id, limit: 32, after, ownedOnly: scope.value === 'owned', query: query.value.trim()};
    if (category.value !== 'all') body.category = category.value;
    try {
      const result = await request('admin-player-inventory-list', body);
      if (current !== state || state.itemPending !== pending) return;
      if (after && (result.catalogRevision !== state.catalogRevision || result.inventoryRevision !== state.inventoryRevision)) {
        return loadInventory(state, true);
      }
      state.catalogRevision = result.catalogRevision;
      state.inventoryRevision = result.inventoryRevision;
      for (const item of result.items) if (!state.itemRecords.has(item.id)) {
        state.itemRecords.set(item.id, item);
        items.append(inventoryRow(state, item));
      }
      state.itemCursor = result.nextCursor && result.nextCursor !== after ? result.nextCursor : null;
      state.itemLoaded = true;
      byId('items-more').hidden = !state.itemCursor;
      const count = state.itemRecords.size;
      notice('items-status', count ? `${format(count)} ${count === 1 ? 'item exibido' : 'itens exibidos'}.` : 'Nenhum item encontrado.');
    } catch (error) {
      if (current !== state || state.itemPending !== pending) return;
      notice('items-status', error.message || 'Não foi possível consultar o inventário.', 'error');
      byId('items-retry').hidden = false;
    } finally {
      if (current === state && state.itemPending === pending) {
        state.loadingItems = false;
        byId('items-more').disabled = false;
      }
    }
  }

  function prepareItem(state, item, trigger) {
    if (current !== state || state.loadingItems || state.player.bannedAt || itemDialog.open) return;
    itemAction = {state, item, trigger, saving: false};
    const action = item.owned ? 'Remover' : 'Conceder';
    byId('item-title').textContent = `${action} ${item.name}?`;
    byId('item-copy').textContent = `${item.owned ? 'Remove o item da conta de' : 'Libera o item na conta de'} ${state.player.displayName}.`;
    byId('item-submit').textContent = action + ' item';
    byId('item-reason').value = '';
    notice('item-status', '');
    itemDialog.showModal();
    byId('item-cancel').focus();
  }

  function closeItem() {
    const previous = itemAction;
    itemAction = null;
    if (itemDialog.open) itemDialog.close();
    if (authorized && current === previous?.state) {
      const replacement = Array.from(items.querySelectorAll('button')).find(button => button.dataset.playerItemId === previous.item.id);
      (previous.trigger.isConnected ? previous.trigger : replacement || query).focus();
    }
  }

  async function applyItem(event) {
    event.preventDefault();
    const action = itemAction;
    if (!authorized || !action || action.saving || action.state.player.bannedAt || !byId('item-form').reportValidity()) return;
    const note = byId('item-reason').value.trim();
    if (!note) {
      notice('item-status', 'Informe um motivo interno.', 'error');
      return;
    }
    if (action.requestReason !== note) {
      action.requestReason = note;
      action.requestId = crypto.randomUUID();
    }
    const state = action.state;
    const owned = !action.item.owned;
    action.saving = true;
    byId('item-cancel').disabled = byId('item-submit').disabled = true;
    notice('item-status', 'Registrando alteração…');
    try {
      const result = await api.adminPlayerCosmeticSet({playerId: state.player.id, itemId: action.item.id, owned, reason: note, requestId: action.requestId});
      if (itemAction !== action || current !== state) return;
      await Promise.all([loadInventory(state, true), loadSummary(state)]);
      if (itemAction !== action || current !== state) return;
      closeItem();
      window.AdminUI?.toast(result.replayed ? 'Solicitação já registrada.' : result.changed ? owned ? 'Item concedido.' : 'Item removido.' : 'O inventário já estava atualizado.');
    } catch (error) {
      if (itemAction === action) notice('item-status', error.message || 'Não foi possível alterar o inventário.', 'error');
    } finally {
      action.saving = false;
      byId('item-cancel').disabled = byId('item-submit').disabled = false;
    }
  }

  function renderAchievements(state) {
    const lookup = value => value.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
    const text = lookup(achievementQuery.value.trim());
    const filter = achievementFilter.value;
    const rows = state.achievements.filter(entry => {
      const label = state.achievementNames[entry.id] || entry.id.replaceAll('_', ' ');
      return (filter === 'all' || entry.unlocked === (filter === 'unlocked')) && lookup(label + ' ' + entry.id).includes(text);
    });
    achievements.replaceChildren(...rows.map(entry => {
      const row = node('li', 'player-manage-row player-achievement-row');
      const copy = node('div', 'player-manage-row-copy');
      const controls = node('div', 'player-manage-row-controls');
      copy.append(
        node('strong', '', state.achievementNames[entry.id] || entry.id.replaceAll('_', ' ')),
        node('p', 'field-hint', `${format(entry.progress)} / ${format(entry.target)} · ${format(entry.xp)} XP`),
      );
      controls.append(node('span', 'player-item-badge' + (entry.unlocked ? ' is-owned' : ''), entry.unlocked ? 'Desbloqueada' : 'Pendente'));
      row.append(copy, controls);
      return row;
    }));
    const count = rows.length;
    notice('achievements-status', count ? `${format(count)} ${count === 1 ? 'conquista exibida' : 'conquistas exibidas'}.` : 'Nenhuma conquista encontrada.');
  }

  async function readAchievements(state) {
    if (state.loadingAchievements) return;
    state.loadingAchievements = true;
    byId('achievements-retry').hidden = true;
    notice('achievements-status', 'Consultando conquistas…');
    try {
      achievementLabels ||= fetch('./achievement-labels.json?v=1').then(response => response.ok ? response.json() : {}).catch(() => ({}));
      const [result, labels] = await Promise.all([request('admin-player-achievements', {playerId: state.player.id}), achievementLabels]);
      if (current !== state) return;
      state.achievements = result.entries;
      state.achievementNames = labels;
      renderAchievements(state);
    } catch (error) {
      if (current === state) {
        notice('achievements-status', error.message || 'Não foi possível consultar as conquistas.', 'error');
        byId('achievements-retry').hidden = false;
      }
    } finally {
      state.loadingAchievements = false;
    }
  }

  function historyRow(kind, entry) {
    let name, detail, value;
    if (kind === 'purchases') {
      name = entry.productName;
      detail = `${entry.itemIds.length} itens · ${entry.id}`;
      value = `${format(entry.coins)} moedas`;
    } else if (kind === 'rewards') {
      name = rewardLabels[entry.action] || entry.action;
      value = entry.rewards.map(reward => reward.kind === 'item' ? reward.itemId : `${format(reward.amount)} ${economyLabels[reward.kind] || reward.kind}`).join(' · ');
    } else {
      name = `${economyLabels[entry.field] || entry.field} · ${operationLabels[entry.operation] || entry.operation}`;
      detail = [entry.reason, entry.adminName].filter(Boolean).join(' · ');
      value = `${format(entry.beforeValue)} → ${format(entry.afterValue)}`;
    }
    const row = node('li', 'player-manage-row');
    const info = node('div', 'player-manage-row-copy');
    info.append(node('strong', '', name), node('p', 'field-hint', [date(entry.createdAt), detail].filter(Boolean).join(' · ')));
    row.append(info, node('span', 'player-history-value', value));
    return row;
  }

  function showHistory(state, reset = false) {
    const kind = historyKind.value;
    if (reset) state.history.delete(kind);
    const record = state.history.get(kind);
    history.replaceChildren(...(record ? Array.from(record.rows.values(), entry => historyRow(kind, entry)) : []));
    if (!record) return readHistory(state, kind);
    byId('history-more').hidden = !record.cursor;
    byId('history-more').disabled = record.loading;
    byId('history-retry').hidden = !record.failed;
    notice('history-status', record.failed || (record.loading ? 'Consultando histórico…' : record.rows.size ? `${format(record.rows.size)} registros exibidos.` : 'Nenhum registro encontrado.'), record.failed ? 'error' : '');
  }

  async function readHistory(state, kind, more = false) {
    let record = state.history.get(kind);
    if (!record) {
      record = {rows: new Map(), cursor: null, loading: false, failed: ''};
      state.history.set(kind, record);
    }
    if (record.loading || more && !record.cursor) return;
    const cursor = more ? record.cursor : null;
    record.loading = true;
    record.failed = '';
    showHistory(state);
    try {
      const body = {playerId: state.player.id, limit: 25, cursor};
      const result = kind === 'purchases' ? await api.adminPlayerPurchaseHistory(body) : await request(historyActions[kind], body);
      if (current !== state || state.history.get(kind) !== record) return;
      if (!more) record.rows.clear();
      for (const entry of result.entries) record.rows.set(entry.id, entry);
      record.cursor = result.nextCursor && result.nextCursor !== cursor ? result.nextCursor : null;
    } catch (error) {
      record.failed = error.message || 'Não foi possível consultar o histórico.';
    } finally {
      record.loading = false;
      if (current === state && state.section === 'activity' && historyKind.value === kind && state.history.get(kind) === record) showHistory(state);
    }
  }

  function selectSection(state, section) {
    state.section = section;
    for (const button of sections) {
      const selected = button.dataset.playerSection === section;
      button.setAttribute('aria-pressed', String(selected));
      byId('summary-' + button.dataset.playerSection).hidden = !selected;
    }
    if (section === 'inventory' && !state.itemLoaded && !state.loadingItems) loadInventory(state, true);
    if (section === 'achievements' && !state.achievements) readAchievements(state);
    if (section === 'activity') showHistory(state);
  }

  function closeProfile() {
    const state = current;
    if (!state) return;
    clearTimeout(state.queryTimer);
    current = null;
    closeItem();
    if (dialog.open) dialog.close();
    byId('summary-title').textContent = 'Conta do jogador';
    for (const id of ['summary-caption', 'summary-state', 'summary-ban-info', 'summary-ranking-info', 'item-title', 'item-copy']) byId(id).textContent = '';
    for (const id of ['summary-status', 'economy-preview', 'economy-status', 'items-status', 'history-status', 'item-status', 'achievements-status']) notice(id, '');
    byId('summary-metrics').replaceChildren();
    items.replaceChildren();
    achievements.replaceChildren();
    history.replaceChildren();
    economy.reset();
    byId('item-form').reset();
    query.value = '';
    achievementQuery.value = '';
    if (authorized) {
      const replacement = Array.from(byId('list').querySelectorAll('button')).find(button => button.dataset.openPlayerId === state.player.id);
      (state.trigger?.isConnected ? state.trigger : replacement || byId('query')).focus();
    }
  }

  document.addEventListener('invox:open-player-summary', event => {
    if (!authorized || current || !event.detail?.player) return;
    const {player, trigger} = event.detail;
    current = {player, trigger, history: new Map(), itemRecords: new Map(), savingEconomy: false};
    close.disabled = false;
    economy.hidden = byId('items-retry').hidden = byId('items-more').hidden = true;
    historyKind.value = 'adjustments';
    achievementFilter.value = 'all';
    category.value = 'all';
    scope.value = 'owned';
    history.replaceChildren();
    if (category.options.length === 1) for (const [slot, label] of Object.entries(window.AdminCatalog.categories)) {
      if (slot === 'all') continue;
      const option = node('option', '', label);
      option.value = slot;
      category.append(option);
    }
    selectSection(current, 'overview');
    renderIdentity(current);
    dialog.showModal();
    close.focus();
    loadSummary(current);
  });

  for (const button of sections) button.addEventListener('click', () => {
    if (current) selectSection(current, button.dataset.playerSection);
  });
  for (const control of [field, operation, amount]) control.addEventListener('input', updatePreview);
  economy.addEventListener('submit', applyEconomy);
  byId('summary-retry').addEventListener('click', () => current && loadSummary(current));
  for (const input of [category, scope]) input.addEventListener('change', () => {
    if (!current) return;
    clearTimeout(current.queryTimer);
    loadInventory(current, true);
  });
  query.addEventListener('input', () => {
    const state = current;
    if (!state) return;
    clearTimeout(state.queryTimer);
    state.queryTimer = setTimeout(() => loadInventory(state, true), 240);
  });
  byId('items-more').addEventListener('click', () => current && loadInventory(current));
  byId('items-retry').addEventListener('click', () => current && loadInventory(current, true));
  byId('achievements-retry').addEventListener('click', () => current && readAchievements(current));
  for (const input of [achievementQuery, achievementFilter]) input.addEventListener('input', () => {
    if (current?.achievements) renderAchievements(current);
  });
  byId('item-form').addEventListener('submit', applyItem);
  byId('item-cancel').addEventListener('click', closeItem);
  itemDialog.addEventListener('cancel', event => {
    event.preventDefault();
    if (!itemAction?.saving) closeItem();
  });
  itemDialog.addEventListener('close', () => { if (!itemDialog.open && itemAction) closeItem(); });
  historyKind.addEventListener('change', () => current && showHistory(current));
  byId('history-more').addEventListener('click', () => current && readHistory(current, historyKind.value, true));
  byId('history-retry').addEventListener('click', () => current && showHistory(current, true));
  for (const action of ['ban', 'ranking', 'birthday']) {
    const trigger = byId('summary-' + action);
    trigger.addEventListener('click', () => {
      if (!current) return;
      sendEvent(action === 'birthday' ? 'invox:open-player-birthday' : 'invox:open-player-moderation', {player: current.player, action, trigger});
    });
  }
  close.addEventListener('click', closeProfile);
  dialog.addEventListener('cancel', event => {
    event.preventDefault();
    if (!current?.savingEconomy) closeProfile();
  });
  dialog.addEventListener('close', () => { if (!dialog.open) closeProfile(); });
  document.addEventListener('invox:player-updated', event => {
    if (current?.player.id !== event.detail.player.id) return;
    current.player = event.detail.player;
    renderIdentity(current);
    if (current.itemLoaded) loadInventory(current, true);
  });
  document.addEventListener('invox:admin-state', () => { authorized = true; });
  document.addEventListener('invox:admin-clear', () => { authorized = false; closeProfile(); });
})();
