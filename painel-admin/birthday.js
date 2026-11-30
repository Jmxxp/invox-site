(() => {
  'use strict';

  const byId = id => document.getElementById(id);
  const settings = byId('commerce-birthday');
  const dialog = byId('player-birthday-dialog');
  if (!settings || !dialog) return;
  const enabled = byId('commerce-birthday-enabled');
  const coins = byId('commerce-birthday-coins');
  const settingsStatus = byId('commerce-birthday-notice');
  const settingsSave = byId('commerce-birthday-save');
  const playerForm = byId('player-birthday-form');
  const playerName = byId('player-birthday-name');
  const day = byId('player-birthday-day');
  const month = byId('player-birthday-month');
  const clear = byId('player-birthday-clear');
  const removal = byId('player-birthday-removal');
  const playerStatus = byId('player-birthday-status');
  const playerSave = byId('player-birthday-save');
  const close = byId('player-birthday-close');
  const monthLengths = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  const number = new Intl.NumberFormat('pt-BR');
  let authorized = Boolean(window.AdminUI?.lastState);
  let settingsBusy = false;
  let settingsLoaded = false;
  let generation = 0;
  let selected = null;

  const request = (action, args = {}) => window.InvoxBackend.request(action, args, { admin: true });
  const integer = (value, low, high) => Number.isSafeInteger(value) && value >= low && value <= high;
  const validDate = (d, m) => integer(m, 1, 12) && integer(d, 1, monthLengths[m - 1]);

  function message(field, copy, tone = '') {
    field.textContent = copy;
    field.dataset.tone = tone;
  }

  function lockSettings() {
    for (const control of [enabled, coins, settingsSave]) control.disabled = settingsBusy || !settingsLoaded;
    settings.setAttribute('aria-busy', String(settingsBusy));
  }

  async function loadSettings() {
    if (!authorized || settingsBusy) return;
    settingsBusy = true;
    const expected = generation;
    lockSettings();
    message(settingsStatus, 'Consultando recompensa…');
    try {
      const { settings: value } = await request('admin-birthday-settings');
      if (expected !== generation) return;
      enabled.checked = value.enabled;
      coins.value = value.coins;
      settingsLoaded = true;
      message(settingsStatus, '');
    } catch (error) {
      if (expected === generation) message(settingsStatus, error.message || 'Não foi possível consultar. Use Atualizar dados.', 'error');
    } finally {
      if (expected === generation) {
        settingsBusy = false;
        lockSettings();
      }
    }
  }

  async function saveSettings(event) {
    event.preventDefault();
    if (!authorized || !settingsLoaded || settingsBusy) return;
    const value = coins.valueAsNumber;
    if (!integer(value, enabled.checked ? 1 : 0, 1000000)) {
      message(settingsStatus, 'Informe um valor inteiro de até 1.000.000 moedas. Ao ativar, use pelo menos 1 moeda.', 'error');
      return;
    }
    const expected = generation;
    const active = enabled.checked;
    settingsBusy = true;
    lockSettings();
    message(settingsStatus, 'Salvando…');
    try {
      const { settings: saved } = await request('admin-birthday-settings-set', { enabled: active, coins: value });
      if (expected !== generation) return;
      enabled.checked = saved.enabled;
      coins.value = saved.coins;
      message(settingsStatus, saved.enabled ? `Recompensa de ${number.format(saved.coins)} moedas salva.` : 'Recompensa desativada.', 'success');
    } catch (error) {
      if (expected === generation) message(settingsStatus, error.message || 'Não foi possível salvar a recompensa.', 'error');
    } finally {
      if (expected === generation) {
        settingsBusy = false;
        lockSettings();
      }
    }
  }

  function lockPlayer() {
    const ready = selected?.loaded && !selected?.busy;
    day.disabled = month.disabled = !ready || clear.checked;
    clear.disabled = playerSave.disabled = !ready;
    close.disabled = selected?.saving === true;
    playerForm.setAttribute('aria-busy', String(selected?.busy === true));
  }

  function showDate(value) {
    day.value = value.day ?? '';
    month.value = value.month ?? '';
    removal.hidden = value.day === null;
    clear.checked = false;
    message(playerStatus, value.claimed ? 'Recompensa já recebida neste ano.' :
      value.day === null && value.locked ? 'Data removida. A conta depende da equipe para uma correção.' :
        value.day === null ? 'A conta ainda não tem uma data registrada.' : 'Data de aniversário registrada.');
  }

  async function openPlayer({ player, trigger }) {
    if (!authorized || !player?.id || dialog.open) return;
    const task = { player, trigger, busy: true };
    selected = task;
    playerName.textContent = player.displayName || 'Jogador';
    day.value = month.value = '';
    removal.hidden = true;
    clear.checked = false;
    lockPlayer();
    message(playerStatus, 'Consultando data…');
    dialog.showModal();
    try {
      const { birthday } = await request('admin-player-birthday', { playerId: player.id });
      if (selected !== task) return;
      task.loaded = true;
      showDate(birthday);
    } catch (error) {
      if (selected === task) message(playerStatus, error.message || 'Não foi possível consultar esta conta.', 'error');
    } finally {
      if (selected === task) {
        task.busy = false;
        lockPlayer();
      }
    }
  }

  async function savePlayer(event) {
    event.preventDefault();
    const task = selected;
    if (!authorized || !task?.loaded || task.busy) return;
    const d = clear.checked ? null : day.valueAsNumber;
    const m = clear.checked ? null : month.valueAsNumber;
    if (!clear.checked && !validDate(d, m)) {
      message(playerStatus, 'Escolha um dia válido para o mês informado.', 'error');
      return;
    }
    task.busy = task.saving = true;
    lockPlayer();
    message(playerStatus, 'Salvando data…');
    try {
      const { birthday } = await request('admin-player-birthday-set', { playerId: task.player.id, day: d, month: m });
      if (selected !== task) return;
      showDate(birthday);
      message(playerStatus, birthday.day === null ? 'Data removida.' : 'Data salva.', 'success');
    } catch (error) {
      if (selected === task) message(playerStatus, error.message || 'Não foi possível salvar a data.', 'error');
    } finally {
      if (selected === task) {
        task.busy = task.saving = false;
        lockPlayer();
      }
    }
  }

  settings.addEventListener('submit', saveSettings);
  playerForm.addEventListener('submit', savePlayer);
  clear.addEventListener('change', lockPlayer);
  close.addEventListener('click', () => dialog.close());
  dialog.addEventListener('cancel', event => { if (selected?.saving) event.preventDefault(); });
  dialog.addEventListener('close', () => {
    const trigger = selected?.trigger;
    selected = null;
    playerName.textContent = '';
    day.value = month.value = '';
    clear.checked = false;
    removal.hidden = true;
    message(playerStatus, '');
    if (trigger?.isConnected) trigger.focus();
  });
  document.addEventListener('invox:birthday-settings-open', loadSettings);
  document.addEventListener('invox:open-player-birthday', event => openPlayer(event.detail));
  document.addEventListener('invox:admin-state', () => { authorized = true; });
  document.addEventListener('invox:admin-clear', () => {
    authorized = settingsLoaded = settingsBusy = false;
    generation += 1;
    enabled.checked = false;
    coins.value = '';
    message(settingsStatus, '');
    lockSettings();
    if (dialog.open) dialog.close();
  });
  lockSettings();
})();
