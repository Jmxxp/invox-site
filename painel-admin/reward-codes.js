(() => {
  'use strict';

  const panel = document.getElementById('panel-reward-codes');
  if (!panel) return;

  const api = window.InvoxBackend;
  const byId = name => document.getElementById('reward-' + name);
  const form = byId('code-form');
  const heading = byId('form-heading');
  const codeInput = byId('code-value');
  const coinsInput = byId('code-coins');
  const cosmeticsField = byId('code-cosmetics');
  const categoryInput = byId('code-category');
  const itemInput = byId('code-item');
  const allItemsInput = byId('code-all-items');
  const catalogStatus = byId('catalog-status');
  const catalogRetry = byId('catalog-retry');
  const expiryInput = byId('code-expiry');
  const maxInput = byId('code-max');
  const activeInput = byId('code-active');
  const save = byId('form-save');
  const saveLabel = byId('form-save-label');
  const cancel = byId('form-cancel');
  const formStatus = byId('form-status');
  const list = byId('code-list');
  const listStatus = byId('list-status');
  const more = byId('code-more');
  const refresh = byId('code-refresh');
  const history = byId('history');
  const historyCode = byId('history-code');
  const historyList = byId('history-list');
  const historyStatus = byId('history-status');
  const historyMore = byId('history-more');
  const historyRetry = byId('history-retry');
  const historyClose = byId('history-close');
  const codePattern = /^[A-Z0-9][A-Z0-9_-]{3,31}$/;
  const pageSize = 25;
  const catalogPageSize = 100;
  const categories = {
    all: 'Todas as categorias', outfits: 'Conjuntos', profile_icon: 'Ícones de jogador', profile_banner: 'Banners',
    weapon_finish: 'Texturas de arma', knife_shape: 'Modelos de faca', shirt: 'Parte de cima', outer: 'Sobreposição',
    pants: 'Parte de baixo', shoes: 'Calçados', back: 'Costas', head: 'Cabeça', face: 'Rosto', ears: 'Orelhas',
  };

  const timeZone = 'America/Sao_Paulo';
  const timeLabel = new Intl.DateTimeFormat('pt-BR', { timeZone, dateStyle: 'short', timeStyle: 'short' });
  const inputTime = new Intl.DateTimeFormat('en-CA', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  });
  const numbers = new Intl.NumberFormat('pt-BR');
  const names = new Intl.Collator('pt-BR', { numeric: true, sensitivity: 'base' });

  let authorized = Boolean(window.AdminUI?.lastState);
  let codes = new Map();
  let nextCursor = null;
  let edit = null;
  let listRequest = null;
  let saveRequest = null;
  let historyView = null;
  let loaded = false;
  let catalogRequest = null;
  let catalogReady = false;
  const catalogItems = new Map();

  const request = (action, data) => api.request(action, data, { admin: true });

  function element(tag, className, text) {
    const node = document.createElement(tag);
    node.className = className;
    if (text) node.textContent = text;
    return node;
  }

  function message(element, copy, tone = '') {
    element.textContent = copy;
    element.dataset.tone = tone;
  }

  function action(text, label, onClick) {
    const button = element('button', 'button button-ghost button-small', text);
    button.type = 'button';
    button.setAttribute('aria-label', label);
    button.addEventListener('click', onClick);
    return button;
  }

  function option(value, label, disabled = false) {
    const result = element('option', '', label);
    result.value = value;
    result.disabled = disabled;
    return result;
  }

  function itemEligible(item) {
    return item?.active === true && item.source !== 'starter';
  }

  function itemOption(item, withCategory) {
    const status = !item.active ? ' · Inativo' : item.source === 'starter' ? ' · Item inicial' : '';
    const category = withCategory && categories[item.slot] ? ` · ${categories[item.slot]}` : '';
    return option(item.id, item.name + category + status, !itemEligible(item));
  }

  function renderItemOptions(selectedId = itemInput.value) {
    const category = categoryInput.value;
    const entries = [...catalogItems.values()].filter(item => category === 'all' || item.slot === category);
    entries.sort((a, b) => names.compare(a.name, b.name) || names.compare(a.id, b.id));
    const options = [option('', 'Nenhum cosmético')];
    if (selectedId && !entries.some(item => item.id === selectedId)) {
      const selected = catalogItems.get(selectedId);
      options.push(selected ? itemOption(selected, true) : option(selectedId, `Cosmético existente · ${selectedId}`, true));
    }
    itemInput.replaceChildren(...options, ...entries.map(item => itemOption(item, category === 'all')));
    itemInput.value = selectedId;
    if (catalogReady) message(catalogStatus, category && !entries.length ? 'Nenhum cosmético nesta categoria.' : '');
  }

  function selectCategory() {
    renderItemOptions();
    setLoadingState();
    if (categoryInput.value) return loadCatalog();
  }

  async function loadCatalog() {
    if (!authorized || catalogReady || catalogRequest || allItemsInput.checked) return;
    const task = {};
    catalogRequest = task;
    catalogRetry.hidden = true;
    setLoadingState();
    message(catalogStatus, 'Carregando catálogo…');
    const items = new Map();
    const visited = new Set();
    let after = null;
    let revision = null;
    try {
      do {
        const result = await request('admin-cosmetics-list', { query: '', after, limit: catalogPageSize });
        if (catalogRequest !== task) return;
        if (!Array.isArray(result.items) || visited.has(result.nextCursor) ||
            (after !== null && result.catalogRevision !== revision)) {
          throw new Error('O catálogo mudou durante a consulta. Tente novamente.');
        }
        for (const item of result.items) items.set(item.id, item);
        revision = result.catalogRevision;
        after = result.nextCursor || null;
        if (after) visited.add(after);
      } while (after);
      catalogItems.clear();
      for (const [id, item] of items) catalogItems.set(id, item);
      catalogReady = true;
      renderItemOptions();
      renderCodes();
    } catch (error) {
      if (catalogRequest === task) {
        message(catalogStatus, error.message || 'Não foi possível consultar o catálogo.', 'error');
        catalogRetry.hidden = false;
      }
    } finally {
      if (catalogRequest === task) {
        catalogRequest = null;
        setLoadingState();
      }
    }
  }

  function dateText(value) {
    const parsed = Date.parse(value);
    return Number.isFinite(parsed) ? timeLabel.format(parsed) : '—';
  }

  function toInputTime(timestamp) {
    if (!Number.isFinite(timestamp)) return '';
    const parts = Object.fromEntries(inputTime.formatToParts(timestamp).map(({type,value}) => [type, value]));
    return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`;
  }

  function toServerTime(value) {
    // The form uses Brasília time, even when the browser is set to another zone.
    const wallClock = Date.parse(value + ':00Z');
    if (!Number.isFinite(wallClock)) return null;
    let instant = wallClock;
    for (let attempt = 0; attempt < 2; attempt += 1) {
      if (toInputTime(instant) === value) return new Date(instant).toISOString();
      instant += wallClock - Date.parse(toInputTime(instant) + ':00Z');
    }
    return toInputTime(instant) === value ? new Date(instant).toISOString() : null;
  }

  function rewardText(row) {
    const rewards = [];
    if (row.coins > 0) rewards.push(`${numbers.format(row.coins)} ${row.coins === 1 ? 'moeda' : 'moedas'}`);
    if (row.allItems === true) {
      const count = row.itemsGranted;
      const granted = Number.isSafeInteger(count) && count >= 0
        ? ` (${numbers.format(count)} ${count === 1 ? 'novo item' : 'novos itens'})` : '';
      rewards.push('Todo o catálogo' + granted);
    } else if (row.itemId) {
      rewards.push(catalogItems.get(row.itemId)?.name || row.itemId);
    }
    return rewards.join(' + ');
  }

  function codeStatus(row) {
    if (!row.active) return ['Pausado', 'inactive'];
    if (row.expiresAt && Date.parse(row.expiresAt) <= Date.now()) return ['Expirado', 'expired'];
    if (row.maxUses !== null && row.uses >= row.maxUses) return ['Esgotado', 'exhausted'];
    return ['Ativo', 'active'];
  }

  function setLoadingState() {
    refresh.disabled = more.disabled = Boolean(listRequest || saveRequest);
    for (const control of [save, cancel, codeInput, coinsInput, allItemsInput, expiryInput, maxInput, activeInput]) {
      control.disabled = Boolean(saveRequest);
    }
    cosmeticsField.disabled = Boolean(saveRequest) || allItemsInput.checked;
    categoryInput.disabled = cosmeticsField.disabled;
    itemInput.disabled = cosmeticsField.disabled || !catalogReady || (!categoryInput.value && !itemInput.value);
    catalogRetry.disabled = cosmeticsField.disabled || Boolean(catalogRequest);
    form.setAttribute('aria-busy', String(Boolean(saveRequest)));
    panel.setAttribute('aria-busy', String(Boolean(listRequest)));
  }

  function renderCodes() {
    list.replaceChildren(...Array.from(codes.values(), row => {
      const item = element('li', 'reward-code-row');
      const summary = element('div', 'reward-code-line');
      const [label, state] = codeStatus(row);
      const badge = element('span', 'reward-badge', label);
      badge.dataset.state = state;
      summary.append(element('code', 'reward-code-value', row.code), badge);
      const count = numbers.format(row.uses);
      const quota = row.maxUses === null ? `${count} ${row.uses === 1 ? 'resgate' : 'resgates'} · usos ilimitados` : `${count} de ${numbers.format(row.maxUses)} usados`;
      const validity = row.expiresAt ? `Válido até ${dateText(row.expiresAt)}` : 'Sem vencimento';
      const actions = element('div', 'reward-code-actions');
      actions.append(
        action('Copiar', `Copiar código ${row.code}`, () => copyCode(row)),
        action('Editar', `Editar código ${row.code}`, () => selectCode(row)),
        action('Ver resgates', `Ver resgates do código ${row.code}`, event => openHistory(row, event.currentTarget)),
      );
      item.append(summary, element('p', 'reward-code-reward', rewardText(row)),
        element('p', 'reward-code-meta', `${quota} · ${validity}`), actions);
      return item;
    }));
    more.hidden = !nextCursor;
  }

  async function copyCode(row) {
    if (!authorized) return;
    try {
      await navigator.clipboard.writeText(row.code);
      if (authorized) window.AdminUI?.toast('Código copiado.');
    } catch {
      if (authorized) message(listStatus, 'Selecione o código no card e copie manualmente.', 'error');
    }
  }

  async function loadCodes(append = false) {
    if (!authorized || listRequest || saveRequest || (append && !nextCursor)) return;
    const task = { cursor: append ? nextCursor : null };
    listRequest = task;
    setLoadingState();
    message(listStatus, 'Carregando códigos…');
    try {
      const result = await request('admin-reward-codes-list', { cursor: task.cursor, limit: pageSize });
      if (listRequest !== task) return;
      if (!Array.isArray(result.codes)) throw new Error('O servidor retornou uma lista inválida.');
      if (!append) codes.clear();
      for (const row of result.codes) codes.set(row.id, row);
      nextCursor = result.nextCursor !== task.cursor ? result.nextCursor : null;
      loaded = true;
      renderCodes();
      message(listStatus, codes.size ? '' : 'Nenhum código criado.');
    } catch (error) {
      if (listRequest === task) message(listStatus, error.message || 'Não foi possível consultar os códigos.', 'error');
    } finally {
      if (listRequest === task) {
        listRequest = null;
        setLoadingState();
      }
    }
  }

  function selectCode(row = null) {
    if (!authorized || saveRequest) return;
    edit = row;
    codeInput.value = row?.code ?? '';
    codeInput.readOnly = Boolean(row);
    coinsInput.value = row?.coins ?? 0;
    allItemsInput.checked = row?.allItems === true;
    const itemId = row?.itemId || '';
    categoryInput.value = itemId ? catalogItems.get(itemId)?.slot || 'all' : '';
    renderItemOptions(itemId);
    if (itemId) loadCatalog();
    expiryInput.value = toInputTime(Date.parse(row?.expiresAt));
    maxInput.value = row?.maxUses ?? '';
    activeInput.checked = row ? row.active : true;
    heading.textContent = row ? 'Editar código' : 'Criar código';
    saveLabel.textContent = row ? 'Salvar alterações' : 'Criar código';
    cancel.hidden = !row;
    message(formStatus, '');
    setLoadingState();
    if (row) {
      form.scrollIntoView({ block: 'nearest' });
      coinsInput.focus();
    }
  }

  function readForm() {
    const code = codeInput.value.trim().toUpperCase();
    const coins = coinsInput.valueAsNumber;
    const allItems = allItemsInput.checked;
    const itemId = allItems ? null : itemInput.value || null;
    if (!codePattern.test(code)) throw new Error('O código deve começar por uma letra ou um número e ter 4 a 32 caracteres válidos.');
    if (!Number.isInteger(coins) || coins < 0 || coins > 1000000) throw new Error('Informe de 0 a 1.000.000 moedas.');
    if (!coins && !itemId && !allItems) throw new Error('Informe moedas, escolha um cosmético ou marque a liberação do catálogo.');
    if (itemId && itemId !== edit?.itemId && !itemEligible(catalogItems.get(itemId))) {
      throw new Error('Escolha um cosmético ativo que possa ser concedido.');
    }
    const maxUses = maxInput.value ? maxInput.valueAsNumber : null;
    if (maxUses !== null && (!Number.isInteger(maxUses) || maxUses < 1 || maxUses > 1000000)) {
      throw new Error('Informe um limite de 1 a 1.000.000 usos ou deixe o campo em branco.');
    }
    let expiresAt = null;
    if (expiryInput.value) {
      expiresAt = toInputTime(Date.parse(edit?.expiresAt)) === expiryInput.value
        ? edit.expiresAt : toServerTime(expiryInput.value);
      if (!expiresAt) throw new Error('Informe uma data e um horário válidos para Brasília.');
    }
    return { id: edit?.id ?? null, code, coins, itemId, expiresAt, maxUses, active: activeInput.checked,
      ...(allItems || edit?.allItems ? { allItems } : {}) };
  }

  async function saveCode(event) {
    event.preventDefault();
    if (!authorized || saveRequest || !form.reportValidity()) return;
    let payload;
    try { payload = readForm(); } catch (error) {
      message(formStatus, error.message, 'error');
      return;
    }
    const task = {};
    saveRequest = task;
    setLoadingState();
    message(formStatus, 'Salvando código…');
    try {
      const result = await request('admin-reward-code-save', payload);
      if (saveRequest !== task) return;
      const row = result.code;
      if (row?.code !== payload.code || (payload.id && row.id !== payload.id) ||
          Boolean(row.allItems) !== Boolean(payload.allItems) || (row.itemId ?? null) !== payload.itemId) {
        throw new Error('O servidor retornou um código inesperado.');
      }
      const before = codes;
      if (before.has(row.id)) before.set(row.id, row);
      else codes = new Map([[row.id, row], ...before]);
      // A list request started before this write must not overwrite the new state.
      listRequest = null;
      renderCodes();
      message(listStatus, '');
      saveRequest = null;
      selectCode();
      message(formStatus, payload.id ? 'Alterações salvas.' : 'Código criado. Você já pode copiá-lo na lista.', 'success');
      codeInput.focus();
    } catch (error) {
      if (saveRequest === task) {
        if (error.code === 'item_unavailable') {
          catalogReady = false;
          catalogRetry.hidden = false;
          message(catalogStatus, 'O item mudou no catálogo. Atualize a lista.', 'error');
        }
        const copy = error.code === 'code_conflict' ? 'Esse código já existe. Atualize a lista para conferir.'
          : error.code === 'item_unavailable' ? 'Escolha um cosmético ativo que possa ser concedido.'
          : error.message || 'Não foi possível salvar o código.';
        message(formStatus, copy, 'error');
      }
    } finally {
      if (saveRequest === task) saveRequest = null;
      setLoadingState();
    }
  }

  async function loadHistory(view, append = false) {
    if (historyView !== view || view.loading || (append && !view.cursor)) return;
    view.loading = true;
    historyMore.disabled = true;
    historyRetry.hidden = true;
    message(historyStatus, 'Consultando resgates…');
    const cursor = append ? view.cursor : null;
    try {
      const result = await request('admin-reward-code-redemptions', { codeId: view.codeId, cursor, limit: pageSize });
      if (historyView !== view) return;
      if (!Array.isArray(result.redemptions)) throw new Error('O servidor retornou um histórico inválido.');
      if (!append) view.rows.clear();
      for (const row of result.redemptions) view.rows.set(row.id, row);
      view.cursor = result.nextCursor !== cursor ? result.nextCursor : null;
      historyMore.hidden = !view.cursor;
      historyList.replaceChildren(...Array.from(view.rows.values(), row => {
        const item = element('li', 'reward-history-row');
        const line = element('div', 'reward-code-line');
        line.append(element('strong', 'reward-player-name', row.displayName || 'Jogador INVOX'),
          element('span', 'reward-code-meta', dateText(row.createdAt)));
        item.append(line, element('p', 'reward-code-meta', rewardText(row)));
        return item;
      }));
      message(historyStatus, view.rows.size ? '' : 'Nenhuma conta resgatou este código.');
    } catch (error) {
      if (historyView === view) {
        view.retryAppend = append;
        historyRetry.hidden = false;
        message(historyStatus, error.message || 'Não foi possível consultar os resgates.', 'error');
      }
    } finally {
      view.loading = false;
      if (historyView === view) historyMore.disabled = false;
    }
  }

  function openHistory(row, trigger) {
    if (!authorized || historyView) return;
    const view = { codeId: row.id, trigger, rows: new Map(), cursor: null, loading: false };
    historyView = view;
    historyCode.textContent = row.code;
    historyList.replaceChildren();
    historyMore.hidden = true;
    history.showModal();
    historyClose.focus();
    return loadHistory(view);
  }

  function clearHistory() {
    const view = historyView;
    historyView = null;
    if (history.open) history.close();
    historyCode.textContent = '';
    historyList.replaceChildren();
    message(historyStatus, '');
    if (authorized && !panel.hidden && view?.trigger?.isConnected) view.trigger.focus();
  }

  categoryInput.append(...Object.entries(categories).map(([value, label]) => option(value, label)));
  categoryInput.addEventListener('change', selectCategory);
  allItemsInput.addEventListener('change', () => {
    setLoadingState();
    if (!allItemsInput.checked && categoryInput.value) return loadCatalog();
  });
  catalogRetry.addEventListener('click', loadCatalog);
  form.addEventListener('submit', saveCode);
  cancel.addEventListener('click', () => { selectCode(); codeInput.focus(); });
  refresh.addEventListener('click', () => loadCodes());
  more.addEventListener('click', () => loadCodes(true));
  historyClose.addEventListener('click', clearHistory);
  history.addEventListener('close', () => { if (!history.open && historyView) clearHistory(); });
  historyMore.addEventListener('click', () => { if (historyView) return loadHistory(historyView, true); });
  historyRetry.addEventListener('click', () => { if (historyView) return loadHistory(historyView, historyView.retryAppend); });
  document.addEventListener('invox:panel-change', event => {
    if (event.detail.panel === 'reward-codes') {
      if (!loaded) loadCodes();
      if (categoryInput.value) loadCatalog();
    } else {
      catalogRequest = null;
      catalogReady = false;
      clearHistory();
    }
  });
  document.addEventListener('invox:admin-state', () => {
    authorized = true;
    if (!panel.hidden) {
      if (!loaded) loadCodes();
      if (categoryInput.value) loadCatalog();
    }
  });
  document.addEventListener('invox:admin-clear', () => {
    listRequest = saveRequest = catalogRequest = null;
    catalogItems.clear();
    catalogReady = false;
    catalogRetry.hidden = true;
    message(catalogStatus, '');
    selectCode();
    authorized = loaded = false;
    nextCursor = null;
    codes.clear();
    clearHistory();
    message(listStatus, '');
    renderCodes();
    setLoadingState();
  });
  if (authorized && !panel.hidden) loadCodes();
})();
