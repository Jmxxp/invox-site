(() => {
  'use strict';

  const panel = document.getElementById('panel-players');
  if (!panel) return;

  const api = window.InvoxBackend;
  const search = document.getElementById('player-search');
  const searchButton = search.querySelector('button');
  const queryInput = document.getElementById('player-query');
  const status = document.getElementById('player-status');
  const list = document.getElementById('player-list');
  const more = document.getElementById('player-more');
  const dialog = document.getElementById('player-action-dialog');
  const actionForm = document.getElementById('player-action-form');
  const actionTitle = document.getElementById('player-action-title');
  const actionCopy = document.getElementById('player-action-copy');
  const reasonField = document.getElementById('player-reason-field');
  const reason = document.getElementById('player-reason');
  const actionError = document.getElementById('player-action-error');
  const cancel = document.getElementById('player-action-cancel');
  const confirm = document.getElementById('player-action-confirm');
  const dates = new Intl.DateTimeFormat('pt-BR', {dateStyle: 'short', timeZone: 'America/Sao_Paulo'});
  const pageSize = 25;
  const players = new Map();
  let authorized = Boolean(window.AdminUI?.lastState);
  let query = '';
  let cursor = null;
  let loaded = false;
  let loading = false;
  let saving = false;
  let selectedId = null;
  let selectedAction = 'ban';
  let rankingRequestId = null;
  let epoch = 0;

  function element(tag, className, text) {
    const node = document.createElement(tag);
    node.className = className;
    if (text) node.textContent = text;
    return node;
  }

  function dateLabel(value) {
    const timestamp = Date.parse(value);
    return Number.isFinite(timestamp) ? dates.format(timestamp) : '—';
  }

  function render() {
    const rows = Array.from(players.values(), player => {
      const row = element('li', 'settings-card player-row');
      const details = element('div', 'player-details');
      details.append(
        element('h3', 'player-name', player.displayName || 'Jogador INVOX'),
        element('p', 'player-id', player.id),
        element('p', 'field-hint', `Conta criada em ${dateLabel(player.createdAt)}`)
      );
      if (player.bannedAt && player.banReason) details.append(element('p', 'player-ban-reason', player.banReason));

      const actions = element('div', 'player-row-actions');
      const availability = player.bannedAt ? `Banida em ${dateLabel(player.bannedAt)}` : 'Ativa';
      const state = element('span', player.bannedAt ? 'player-state is-banned' : 'player-state', availability);
      const button = element('button', 'button button-ghost button-small', player.bannedAt ? 'Desbanir' : 'Banir');
      button.type = 'button';
      button.dataset.playerId = player.id;
      button.setAttribute('aria-label', `${button.textContent} conta de ${player.displayName || 'jogador'}`);
      button.addEventListener('click', () => openAction(player.id));
      const inventory = element('button', 'button button-ghost button-small', 'Inventário');
      const summary = element('button', 'button button-ghost button-small', 'Perfil e compras');
      const boxes = element('button', 'button button-ghost button-small', 'Caixas');
      boxes.type='button';boxes.addEventListener('click',()=>document.dispatchEvent(new CustomEvent('invox:open-player-rewards',{detail:{player,trigger:boxes}})));
      summary.type = 'button';
      summary.addEventListener('click', () => document.dispatchEvent(new CustomEvent('invox:open-player-summary', {detail: {player, trigger:summary}})));
      inventory.type = 'button';
      inventory.setAttribute('aria-label', `Inventário de ${player.displayName || 'jogador'}`);
      inventory.addEventListener('click', () => document.dispatchEvent(new CustomEvent('invox:open-cosmetic-inventory', {
        detail: {player, trigger: inventory},
      })));
      const birthday = element('button', 'button button-ghost button-small', 'Aniversário');
      birthday.type = 'button';
      birthday.setAttribute('aria-label', `Aniversário de ${player.displayName || 'jogador'}`);
      birthday.addEventListener('click', () => document.dispatchEvent(new CustomEvent('invox:open-player-birthday', {
        detail: { player, trigger: birthday },
      })));
      const ranking = element('button', 'button button-ghost button-small', player.leaderboardExcluded ? 'Restaurar ranking' : 'Excluir do ranking');
      ranking.type = 'button';
      ranking.dataset.rankingPlayerId = player.id;
      ranking.setAttribute('aria-label', `${ranking.textContent}: ${player.displayName || 'jogador'}`);
      ranking.addEventListener('click', () => openAction(player.id, 'ranking'));
      if (player.leaderboardExcluded) details.append(element('p', 'player-ranking-note', 'Fora dos rankings de nível e moedas'));
      actions.append(state, summary, boxes, button, inventory, birthday, ranking);
      row.append(details, actions);
      return row;
    });
    list.replaceChildren(...rows);
    more.hidden = !cursor;
  }

  async function fetchPlayers({append = false} = {}) {
    if (!authorized || loading || (append && !cursor)) return;
    const requestEpoch = epoch;
    loading = true;
    panel.setAttribute('aria-busy', 'true');
    searchButton.disabled = true;
    more.disabled = true;
    status.textContent = 'Consultando contas…';
    const after = append ? cursor : null;
    try {
      const result = await api.adminPlayersList({query, limit: pageSize, after});
      if (requestEpoch !== epoch) return;
      if (!append) players.clear();
      for (const player of result.players || []) players.set(player.id, player);
      cursor = result.nextCursor && result.nextCursor !== after ? result.nextCursor : null;
      loaded = true;
      render();
      status.textContent = players.size ? `${players.size} ${players.size === 1 ? 'conta exibida' : 'contas exibidas'}.` : 'Nenhuma conta encontrada.';
    } catch (error) {
      if (requestEpoch === epoch) status.textContent = error.message || 'Não foi possível carregar as contas.';
    } finally {
      if (requestEpoch === epoch) {
        loading = false;
        panel.setAttribute('aria-busy', 'false');
        searchButton.disabled = false;
        more.disabled = false;
      }
    }
  }

  function openAction(id, action = 'ban') {
    const player = players.get(id);
    if (!authorized || !player || dialog.open) return;
    selectedId = id;
    selectedAction = action;
    rankingRequestId = action === 'ranking' ? crypto.randomUUID() : null;
    const banning = !player.bannedAt;
    actionTitle.textContent = banning ? 'Banir esta conta?' : 'Restaurar acesso desta conta?';
    actionCopy.textContent = banning
      ? `${player.displayName} perderá o acesso ao jogo.`
      : `${player.displayName} poderá entrar no jogo novamente.`;
    reasonField.hidden = !banning;
    reason.value = '';
    actionError.textContent = '';
    confirm.textContent = banning ? 'Banir conta' : 'Desbanir conta';
    if (action === 'ranking') {
      const excluding = !player.leaderboardExcluded;
      actionTitle.textContent = excluding ? 'Excluir dos rankings?' : 'Restaurar nos rankings?';
      actionCopy.textContent = excluding
        ? `${player.displayName} deixará de aparecer nos rankings de nível e moedas. A conta continuará ativa e manterá saldo, XP e itens.`
        : `${player.displayName} voltará a aparecer nos rankings conforme seu nível e saldo atuais.`;
      reasonField.hidden = false;
      confirm.textContent = excluding ? 'Excluir dos rankings' : 'Restaurar nos rankings';
    }
    dialog.showModal();
    cancel.focus();
  }

  function restoreActionFocus() {
    if (dialog.open || selectedId === null) return;
    const id = selectedId;
    selectedId = null;
    if (!authorized || panel.hidden) return;
    const target = Array.from(list.querySelectorAll('button')).find(button => selectedAction === 'ranking'
      ? button.dataset.rankingPlayerId === id : button.dataset.playerId === id);
    (target || queryInput).focus();
  }

  function closeAction() {
    dialog.close();
    restoreActionFocus();
  }

  async function changeAccess(event) {
    event.preventDefault();
    const player = players.get(selectedId);
    if (!authorized || saving || !player) return;
    const requestEpoch = epoch;
    const banned = !player.bannedAt;
    saving = true;
    cancel.disabled = true;
    confirm.disabled = true;
    actionError.textContent = '';
    try {
      const ranking = selectedAction === 'ranking';
      const result = ranking
        ? await api.adminPlayerRankingSet({playerId:player.id, excluded:!player.leaderboardExcluded, requestId:rankingRequestId, reason:reason.value.trim()})
        : await api.adminPlayerSetBanned({playerId: player.id, banned, reason: banned ? reason.value.trim() : ''});
      if (requestEpoch !== epoch) return;
      if (result.account?.id !== player.id) throw new Error('O servidor retornou uma conta inesperada.');
      players.set(player.id, result.account);
      render();
      closeAction();
      window.AdminUI?.toast(ranking ? (result.account.leaderboardExcluded ? 'Jogador excluído dos rankings.' : 'Jogador restaurado nos rankings.') : (banned ? 'Conta banida.' : 'Conta desbanida.'));
    } catch (error) {
      if (requestEpoch === epoch) actionError.textContent = error.message || 'Não foi possível atualizar o acesso.';
    } finally {
      if (requestEpoch === epoch) {
        saving = false;
        cancel.disabled = false;
        confirm.disabled = false;
      }
    }
  }

  search.addEventListener('submit', event => {
    event.preventDefault();
    if (loading) return;
    const nextQuery = queryInput.value.trim();
    if (nextQuery !== query) {
      query = nextQuery;
      cursor = null;
      players.clear();
      render();
    }
    fetchPlayers();
  });
  more.addEventListener('click', () => fetchPlayers({append: true}));
  cancel.addEventListener('click', closeAction);
  dialog.addEventListener('cancel', event => { if (saving) event.preventDefault(); });
  dialog.addEventListener('close', restoreActionFocus);
  actionForm.addEventListener('submit', changeAccess);
  document.addEventListener('invox:panel-change', event => {
    if (event.detail.panel === 'players' && !loaded) fetchPlayers();
  });
  document.addEventListener('invox:admin-state', () => {
    authorized = true;
    if (!panel.hidden && !loaded) fetchPlayers();
  });
  document.addEventListener('invox:admin-clear', () => {
    epoch += 1;
    authorized = loaded = loading = saving = false;
    query = queryInput.value = status.textContent = reason.value = '';
    cursor = null;
    selectedId = null;
    rankingRequestId = null;
    players.clear();
    searchButton.disabled = more.disabled = cancel.disabled = confirm.disabled = false;
    panel.setAttribute('aria-busy', 'false');
    if (dialog.open) dialog.close();
    render();
  });
  if (authorized && !panel.hidden) fetchPlayers();
})();
