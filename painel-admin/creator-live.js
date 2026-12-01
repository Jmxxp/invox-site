(() => {
  'use strict';
  const pane = document.getElementById('commerce-rewards');
  if (!pane) return;
  const request = (action, body = {}) => window.InvoxBackend.request(action, body, { admin: true });
  const node = (tag, text = '', className = '') => { const el = document.createElement(tag); el.textContent = text; el.className = className; return el; };
  const icon = name => { const el = node('i', '', 'fa-solid fa-' + name); el.setAttribute('aria-hidden', 'true'); return el; };
  const button = (text, name, action) => { const el = node('button', '', 'button button-ghost'); el.type = 'button'; el.append(icon(name), node('span', text)); el.addEventListener('click', action); return el; };
  const field = (label, type = 'text') => { const wrap = node('label', '', 'field-group'); const input = node('input'); input.type = type; wrap.append(node('span', label), input); return { wrap, input }; };
  const toggle = label => { const wrap = node('label', '', 'commerce-toggle'); const input = node('input'); input.type = 'checkbox'; wrap.append(input, node('span', label)); return { wrap, input }; };
  const status = () => { const el = node('p', '', 'reward-status'); el.setAttribute('role', 'status'); el.setAttribute('aria-live', 'polite'); return el; };
  const format = new Intl.NumberFormat('pt-BR');
  const dates = new Intl.DateTimeFormat('pt-BR', { dateStyle: 'short', timeStyle: 'short', timeZone: 'America/Sao_Paulo' });
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  let authorized = Boolean(window.AdminUI?.lastState?.admin), epoch = 0, task = null, config = null, loaded = false;
  let administrator = window.AdminUI?.lastState?.admin?.email || window.AdminUI?.lastState?.admin?.username || '';
  let catalogue = new Map();
  const section = node('section', '', 'settings-card reward-admin-section creator-live'); section.id = 'creator-live-programme';
  const header = node('div', '', 'creator-live-heading'), copy = node('div');
  const eyebrow = node('p', '', 'creator-live-eyebrow'); eyebrow.append(icon('tower-broadcast'), node('span', 'RECOMPENSAS DE CRIADOR'));
  copy.append(eyebrow, node('h3', 'Creator LIVE'), node('p', 'Metas de uma transmissão, com recompensas exclusivas confirmadas no servidor.', 'field-hint'));
  const refresh = button('Atualizar Creator LIVE', 'rotate-right', () => load(true)); header.append(copy, refresh); section.append(header);
  const summary = node('div', '', 'creator-live-summary'), badge = node('strong', 'Não consultado', 'creator-live-badge');
  const summaryCopy = node('p', 'Abra esta área com uma sessão administrativa para consultar o programa.', 'field-hint'); summary.append(badge, summaryCopy); section.append(summary);
  const notice = status(); section.append(notice);
  const goals = node('div', '', 'creator-live-goals'); goals.setAttribute('aria-label', 'Metas e recompensas de uma LIVE'); section.append(goals);
  const columns = node('div', '', 'creator-live-columns'); section.append(columns);
  const form = node('form', '', 'creator-live-form'); form.id = 'creator-live-config';
  const controls = node('fieldset'); form.append(controls); controls.append(node('legend', 'Disponibilidade do programa'));
  const enabled = toggle('Disponibilizar recompensas Creator LIVE');
  const verified = toggle('Confirmei a autorização do provedor e as políticas aplicáveis');
  const policy = field('Referência da autorização ou política revisada', 'url'); policy.input.maxLength = 500; policy.input.placeholder = 'https://';
  controls.append(enabled.wrap, verified.wrap, policy.wrap, node('p', 'A credencial da integração externa é configurada somente no servidor. Ela não é uma chave de IA nem a senha da Epic; este painel não recebe ou exibe essa credencial.', 'field-hint'));
  const review = node('p', '', 'field-hint'); controls.append(review);
  const save = node('button', '', 'button button-primary'); save.type = 'submit'; save.append(icon('floppy-disk'), node('span', 'Salvar configuração')); controls.append(save);
  const configNotice = status(); form.append(configNotice); columns.append(form);
  const bind = node('form', '', 'creator-live-form'); bind.id = 'creator-live-binding';
  const bindControls = node('fieldset'); bind.append(bindControls); bindControls.append(node('legend', 'Vincular canal verificado'));
  const player = field('ID interno do jogador (UUID)'), channel = field('Canal da LIVE'); player.input.required = channel.input.required = true;
  player.input.maxLength = 36; player.input.placeholder = '00000000-0000-0000-0000-000000000000';
  channel.input.maxLength = 65; channel.input.placeholder = '@canal'; channel.input.autocomplete = 'off'; channel.input.spellcheck = false;
  const ownership = toggle('Verifiquei que este jogador é o titular do canal informado'); ownership.input.required = true;
  bindControls.append(player.wrap, channel.wrap, ownership.wrap, node('p', 'Confira a titularidade fora do jogo antes de vincular. Cada meta considera apenas as moedas declaradas pelo provedor em uma mesma LIVE; não são moedas INVOX nem diamantes.', 'field-hint'));
  const bindSave = node('button', '', 'button button-primary'); bindSave.type = 'submit'; bindSave.append(icon('link'), node('span', 'Confirmar vínculo')); bindControls.append(bindSave);
  const bindNotice = status(); bind.append(bindNotice); columns.append(bind);
  pane.append(section);
  const rewardHeading = pane.querySelector('.commerce-heading');
  if (rewardHeading) {
    const shortcut = button('Creator LIVE', 'tower-broadcast', () => {
      section.scrollIntoView({ block: 'start', behavior: window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
      load();
    });
    shortcut.className += ' creator-live-shortcut'; rewardHeading.append(shortcut);
  }

  function busy() { controls.disabled = bindControls.disabled = !authorized || !loaded || Boolean(task); refresh.disabled = !authorized || Boolean(task); }
  function validState(value) {
    return value?.status === 'active' && Number.isSafeInteger(value.revision) && value.revision > 0 && typeof value.enabled === 'boolean' && typeof value.providerVerified === 'boolean' && typeof value.policyReference === 'string' && value.policyReference.length <= 500 && Array.isArray(value.goals) && value.goals.length === 4 && value.goals.every(goal => typeof goal.id === 'string' && Number.isSafeInteger(goal.target) && goal.target > 0 && typeof goal.itemId === 'string');
  }
  function show() {
    if (!config) return;
    badge.textContent = config.enabled ? 'Ativo' : 'Desativado'; badge.dataset.active = String(config.enabled);
    summaryCopy.textContent = config.enabled ? 'Programa habilitado. Somente eventos validados pela integração podem conceder as metas.' : 'Sem concessões automáticas. A ativação depende da revisão e da credencial da integração configurada no servidor.';
    enabled.input.checked = config.enabled; verified.input.checked = config.providerVerified; policy.input.value = config.policyReference;
    review.textContent = config.reviewedAt && Number.isFinite(Date.parse(config.reviewedAt)) ? 'Última revisão: ' + dates.format(Date.parse(config.reviewedAt)) + ' (Brasília).' : 'Nenhuma revisão registrada.';
    goals.replaceChildren(...config.goals.slice().sort((a, b) => a.target - b.target).map((goal, index) => {
      const card = node('article', '', 'creator-live-goal'); card.append(node('span', 'META ' + (index + 1), 'creator-live-eyebrow'), node('h4', format.format(goal.target) + ' moedas em uma LIVE'), node('p', catalogue.get(goal.itemId)?.name || goal.itemId, 'creator-live-prize'));
      const code = node('small', goal.itemId, 'field-hint'); card.append(code); return card;
    }));
  }
  function message(error) {
    if (error?.code === 'integration_not_configured') return 'A integração ainda não foi configurada no servidor. O programa não foi ativado. Peça ao responsável para configurar a credencial externa fora do painel.';
    if (error?.code === 'config_changed') return 'A configuração mudou em outra sessão. Atualize esta área antes de salvar novamente.';
    if (error?.code === 'forbidden' || error?.code === 'unauthorized') return 'Sua sessão não permite esta operação. Entre novamente com uma conta administrativa autorizada.';
    return error?.message || 'Não foi possível concluir a operação.';
  }
  async function load(force = false) {
    if (!authorized || task || loaded && !force) return;
    const token = { epoch }; task = token; busy(); notice.textContent = 'Consultando Creator LIVE…';
    try {
      const items = new Map();
      const [result] = await Promise.all([request('admin-live-rewards-state'), window.AdminCatalog.load({ current: () => task === token && epoch === token.epoch, page: rows => rows.forEach(row => items.set(row.id, row)) })]);
      if (task !== token || epoch !== token.epoch) return;
      if (!validState(result)) throw Error('O servidor retornou uma configuração Creator LIVE inválida.');
      config = result; catalogue = items; loaded = true; show(); notice.textContent = '';
    } catch (error) { if (task === token && epoch === token.epoch) notice.textContent = message(error); }
    finally { if (task === token) { task = null; busy(); } }
  }
  async function write(action, body, output, apply) {
    if (!authorized || !loaded || task) return;
    const token = { epoch }; task = token; busy(); output.textContent = 'Salvando…';
    try {
      const result = await request(action, body);
      if (task !== token || epoch !== token.epoch) return;
      apply(result);
    } catch (error) { if (task === token && epoch === token.epoch) output.textContent = message(error); }
    finally { if (task === token) { task = null; busy(); } }
  }
  form.addEventListener('submit', event => {
    event.preventDefault(); if (!config || !form.reportValidity()) return;
    const reference = policy.input.value.trim();
    if (enabled.input.checked && (!verified.input.checked || reference.length < 10)) { configNotice.textContent = 'Confirme a autorização do provedor e informe a referência revisada antes de ativar.'; return; }
    write('admin-live-rewards-config-set', { expectedRevision: config.revision, enabled: enabled.input.checked, providerVerified: verified.input.checked, policyReference: reference }, configNotice, result => {
      if (!validState(result)) throw Error('A configuração não foi confirmada pelo servidor. Atualize para conferir.');
      config = result; show(); configNotice.textContent = 'Configuração confirmada pelo servidor.';
    });
  });
  bind.addEventListener('submit', event => {
    event.preventDefault(); if (!bind.reportValidity()) return;
    const playerId = player.input.value.trim().toLowerCase(), value = channel.input.value.trim().replace(/^@/, '').toLowerCase();
    if (!uuid.test(playerId) || !/^[a-z0-9_.]{2,64}$/.test(value) || !ownership.input.checked) { bindNotice.textContent = 'Informe um UUID válido, o nome do canal e confirme a titularidade.'; return; }
    write('admin-live-channel-bind', { playerId, channel: value, confirmOwnership: true }, bindNotice, result => {
      if (result?.status !== 'active') throw Error('O vínculo não foi confirmado pelo servidor.');
      bindNotice.textContent = 'Canal @' + value + ' vinculado ao jogador ' + playerId + '.'; ownership.input.checked = false;
    });
  });
  function clear() {
    epoch++; task = config = null; loaded = false; catalogue.clear(); form.reset(); bind.reset(); goals.replaceChildren();
    badge.textContent = 'Não consultado'; badge.dataset.active = 'false'; summaryCopy.textContent = 'Entre com uma conta administrativa para consultar o programa.';
    notice.textContent = configNotice.textContent = bindNotice.textContent = review.textContent = ''; busy();
  }
  document.addEventListener('invox:rewards-open', () => load());
  document.addEventListener('invox:admin-state', event => {
    const row = event.detail?.admin || window.AdminUI?.lastState?.admin;
    if (!row) return;
    const next = row.email || row.username || '';
    if (administrator && next !== administrator) clear(); administrator = next; authorized = true; busy();
  });
  document.addEventListener('invox:admin-clear', () => { authorized = false; administrator = ''; clear(); });
  busy();
})();
