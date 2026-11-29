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
  const itemInput = byId('code-item');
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

  const timeZone = 'America/Sao_Paulo';
  const timeLabel = new Intl.DateTimeFormat('pt-BR', { timeZone, dateStyle: 'short', timeStyle: 'short' });
  const inputTime = new Intl.DateTimeFormat('en-CA', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  });
  const numbers = new Intl.NumberFormat('pt-BR');

  let authorized = Boolean(window.AdminUI?.lastState);
  let codes = new Map();
  let nextCursor = null;
  let edit = null;
  let listRequest = null;
  let saveRequest = null;
  let historyView = null;
  let loaded = false;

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
    if (row.itemId) rewards.push(row.itemId);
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
    for (const control of [save, cancel, codeInput, coinsInput, itemInput, expiryInput, maxInput, activeInput]) {
      control.disabled = Boolean(saveRequest);
    }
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
    itemInput.value = row?.itemId ?? '';
    expiryInput.value = toInputTime(Date.parse(row?.expiresAt));
    maxInput.value = row?.maxUses ?? '';
    activeInput.checked = row ? row.active : true;
    heading.textContent = row ? 'Editar código' : 'Criar código';
    saveLabel.textContent = row ? 'Salvar alterações' : 'Criar código';
    cancel.hidden = !row;
    message(formStatus, '');
    if (row) {
      form.scrollIntoView({ block: 'nearest' });
      coinsInput.focus();
    }
  }

  function readForm() {
    const code = codeInput.value.trim().toUpperCase();
    const coins = coinsInput.valueAsNumber;
    const itemId = itemInput.value.trim() || null;
    if (!codePattern.test(code)) throw new Error('O código deve começar por uma letra ou um número e ter 4 a 32 caracteres válidos.');
    if (!Number.isInteger(coins) || coins < 0 || coins > 1000000) throw new Error('Informe de 0 a 1.000.000 moedas.');
    if (!coins && !itemId) throw new Error('Informe uma quantidade de moedas ou um cosmético como recompensa.');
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
    return { id: edit?.id ?? null, code, coins, itemId, expiresAt, maxUses, active: activeInput.checked };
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
      if (row?.code !== payload.code || (payload.id && row.id !== payload.id)) throw new Error('O servidor retornou um código inesperado.');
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
        const copy = error.code === 'code_conflict' ? 'Esse código já existe. Atualize a lista para conferir.'
          : error.code === 'item_unavailable' ? 'Use o ID de um cosmético ativo que possa ser concedido.'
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

  form.addEventListener('submit', saveCode);
  cancel.addEventListener('click', () => { selectCode(); codeInput.focus(); });
  refresh.addEventListener('click', () => loadCodes());
  more.addEventListener('click', () => loadCodes(true));
  historyClose.addEventListener('click', clearHistory);
  history.addEventListener('close', () => { if (!history.open && historyView) clearHistory(); });
  historyMore.addEventListener('click', () => { if (historyView) return loadHistory(historyView, true); });
  historyRetry.addEventListener('click', () => { if (historyView) return loadHistory(historyView, historyView.retryAppend); });
  document.addEventListener('invox:panel-change', event => {
    if (event.detail.panel === 'reward-codes' && !loaded) loadCodes();
    else if (event.detail.panel !== 'reward-codes') clearHistory();
  });
  document.addEventListener('invox:admin-state', () => {
    authorized = true;
    if (!panel.hidden && !loaded) loadCodes();
  });
  document.addEventListener('invox:admin-clear', () => {
    listRequest = saveRequest = null;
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
