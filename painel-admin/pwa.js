(() => {
  'use strict';
  const pushButton = document.getElementById('enable-feedback-notifications');
  const pushStatus = document.getElementById('feedback-notification-status');
  const installButton = document.getElementById('install-admin-app');
  const installStatus = document.getElementById('install-admin-status');
  const standalone = window.matchMedia('(display-mode: standalone)');
  const onHomeScreen = () => standalone.matches || navigator.standalone === true;
  const appleMobile = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  const canRegister = window.isSecureContext && ['http:', 'https:'].includes(location.protocol) && 'serviceWorker' in navigator;
  const canPush = canRegister && 'PushManager' in window && 'Notification' in window;
  const scope = new URL('./', location.href);
  const request = (action, data = {}) => window.InvoxBackend.request(action, data, { admin: true });

  let installer;
  let registrationPromise;
  let registration;
  let subscription;
  let key;
  let subscribed = false;
  let administrator = '';
  let generation = 0;
  let phase = 'initial';
  let busy = false;
  let signingOut = false;
  let pushError = '';

  function setButton(button, caption, iconClass) {
    if (!button || button.dataset.caption === caption) return;
    const icon = document.createElement('i');
    icon.className = `fa-solid ${iconClass}`;
    icon.setAttribute('aria-hidden', 'true');
    button.replaceChildren(icon, document.createTextNode(caption));
    button.dataset.caption = caption;
  }

  function renderInstall(message = '') {
    if (!installButton || !installStatus) return;
    installButton.hidden = !canRegister || onHomeScreen();
    setButton(installButton, 'Instalar painel', 'fa-download');
    installStatus.hidden = !message || onHomeScreen();
    installStatus.textContent = message;
  }

  function renderPush(message = '') {
    if (!pushButton || !pushStatus) return;
    const canUse = canPush && (!appleMobile || onHomeScreen());
    const blocked = canUse && Notification.permission === 'denied';
    const remove = subscribed || Boolean(subscription && (blocked || !key || !matchesKey(subscription, key)));
    const retry = phase === 'failure';
    const caption = remove ? 'Desativar notificações' : retry ? 'Tentar novamente' : 'Ativar notificações';
    setButton(pushButton, caption, remove ? 'fa-bell-slash' : 'fa-bell');
    pushButton.setAttribute('aria-pressed', String(subscribed));
    pushButton.disabled = !administrator || !canUse || busy || signingOut ||
      (!remove && !retry && (blocked || phase !== 'ready' || !key));

    let description = 'Receba avisos de novos feedbacks neste dispositivo, mesmo com o painel fechado.';
    if (!canRegister) description = 'Abra o painel em uma conexão segura para receber notificações.';
    else if (appleMobile && !onHomeScreen()) description = 'No iPhone ou iPad, instale o painel na Tela de Início e ative as notificações pelo ícone instalado.';
    else if (!canUse) description = 'Este navegador não oferece notificações em segundo plano. O contador de feedbacks funciona com o painel aberto.';
    else if (blocked) description = 'As notificações foram bloqueadas. Libere a permissão nas configurações do navegador.';
    else if (subscribed) description = 'Notificações ativas neste dispositivo, mesmo com o painel fechado.';
    else if (remove && phase === 'ready' && key) description = 'Remova a inscrição anterior neste dispositivo e ative as notificações novamente.';
    else if (retry) description = 'Não foi possível conectar as notificações. Tente novamente.';
    else if (phase === 'ready' && !key) description = 'As notificações em segundo plano estão indisponíveis neste momento.';
    else if (phase === 'loading') description = 'Verificando notificações deste dispositivo…';
    pushStatus.textContent = message || pushError || description;
  }

  function decodeKey(value) {
    if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{87}$/.test(value)) return null;
    try {
      const bytes = Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/') + '='), char => char.charCodeAt(0));
      return bytes.length === 65 && bytes[0] === 4 ? bytes : null;
    } catch {
      return null;
    }
  }

  function matchesKey(current, expected) {
    const buffer = current?.options?.applicationServerKey;
    if (!buffer) return true;
    const actual = new Uint8Array(buffer);
    return actual.length === expected.length && actual.every((byte, index) => byte === expected[index]);
  }

  function register() {
    if (!registrationPromise) {
      registrationPromise = navigator.serviceWorker.register(new URL('service-worker.js', scope), {
        scope: scope.href,
        updateViaCache: 'none'
      }).catch(error => {
        registrationPromise = undefined;
        throw error;
      });
    }
    return registrationPromise;
  }

  async function loadPush() {
    if (!administrator || signingOut || !canPush || (appleMobile && !onHomeScreen()) || busy || phase === 'loading') return;
    const epoch = generation;
    phase = 'loading';
    pushError = '';
    renderPush();
    try {
      const installed = await register();
      const worker = installed.active ? installed : await navigator.serviceWorker.ready;
      if (worker.scope !== scope.href) throw new Error('Escopo de notificação indisponível');
      if (epoch !== generation) return;
      const current = await worker.pushManager.getSubscription();
      if (epoch !== generation) return;
      registration = worker;
      subscription = current;
      const state = await request('admin-feedback-push-state', current ? { endpoint: current.endpoint } : {});
      if (epoch !== generation) return;
      key = state.available ? decodeKey(state.publicKey) : null;
      subscribed = Boolean(current && state.subscribed === true);
      phase = 'ready';
    } catch {
      if (epoch !== generation) return;
      phase = 'failure';
    }
    renderPush();
  }

  async function drop(current, useServer, waitForServer = false) {
    if (!current) return true;
    const remote = useServer
      ? request('admin-feedback-push-unsubscribe', { endpoint: current.endpoint }).then(result => result.subscribed === false, () => false)
      : Promise.resolve(false);
    const local = Promise.resolve().then(() => current.unsubscribe()).then(() => true, () => false);
    if (waitForServer) return (await Promise.all([local, remote])).some(Boolean);
    return new Promise(resolve => {
      // Local cancellation stops delivery even while the server is offline.
      local.then(success => success ? resolve(true) : remote.then(resolve));
    });
  }

  async function changePush() {
    if (busy || signingOut || !administrator || pushButton?.disabled) return;
    const epoch = generation;
    const shouldDrop = subscribed || Boolean(subscription && (Notification.permission === 'denied' || !key || !matchesKey(subscription, key)));
    if (!shouldDrop && phase === 'failure') return loadPush();
    busy = true;
    pushError = '';
    renderPush(shouldDrop ? 'Desativando notificações…' : 'Ativando notificações…');
    try {
      if (shouldDrop) {
        const stopped = await drop(subscription, true);
        if (epoch !== generation) return;
        if (!stopped) throw new Error('Inscrição ativa');
        subscription = null;
        subscribed = false;
        pushError = 'Notificações desativadas neste dispositivo.';
      } else {
        // Call subscribe directly from the click so iOS receives the user gesture.
        const current = subscription || await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
        if (epoch !== generation || signingOut) {
          await drop(current, false);
          return;
        }
        subscription = current;
        const result = await request('admin-feedback-push-subscribe', { endpoint: current.endpoint });
        if (epoch !== generation || signingOut) {
          await drop(current, true);
          return;
        }
        if (result.subscribed !== true) throw new Error('Inscrição sem confirmação');
        subscribed = true;
      }
    } catch {
      if (epoch !== generation) return;
      if (Notification.permission !== 'denied') {
        pushError = shouldDrop ? 'Não foi possível desativar as notificações. Tente novamente.' : 'Não foi possível ativar as notificações. Tente novamente.';
      }
    } finally {
      if (epoch === generation) {
        busy = false;
        renderPush();
      }
    }
  }

  async function currentSubscription() {
    if (subscription) return subscription;
    if (!canPush) return null;
    const worker = registration || await navigator.serviceWorker.getRegistration(scope.href);
    return worker?.scope === scope.href ? worker.pushManager.getSubscription() : null;
  }

  async function beforeSignOut() {
    signingOut = true;
    renderPush();
    // Do not let an unresponsive server or browser block sign-out.
    let timeout;
    await Promise.race([
      currentSubscription().then(current => drop(current, true, true)).catch(() => false),
      new Promise(resolve => { timeout = setTimeout(resolve, 1600); })
    ]).finally(() => clearTimeout(timeout));
  }

  function connectAdmin(admin) {
    const name = admin?.id || admin?.email || admin?.username;
    if (!name || name === administrator) return;
    administrator = name;
    signingOut = false;
    loadPush();
    renderPush();
  }

  document.addEventListener('invox:admin-state', event => connectAdmin(event.detail?.admin));
  document.addEventListener('invox:admin-clear', () => {
    const cleanup = currentSubscription();
    generation += 1;
    const epoch = generation;
    administrator = '';
    phase = 'initial';
    subscribed = false;
    busy = false;
    signingOut = false;
    subscription = null;
    key = null;
    pushError = '';
    cleanup.then(current => {
      if (epoch === generation && !administrator) return drop(current, false);
    }).catch(() => {});
    renderPush();
  });
  document.addEventListener('invox:panel-change', event => {
    if (event.detail?.panel === 'feedback' && ['initial', 'failure'].includes(phase)) loadPush();
  });
  window.addEventListener('online', loadPush);
  pushButton?.addEventListener('click', changePush);

  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault();
    installer = event;
    renderInstall();
  });
  window.addEventListener('appinstalled', () => {
    installer = undefined;
    if (installButton) installButton.hidden = true;
    if (installStatus) installStatus.hidden = true;
  });
  standalone.addEventListener?.('change', () => renderInstall());
  installButton?.addEventListener('click', async () => {
    if (!installer) {
      renderInstall(appleMobile
        ? 'No menu Compartilhar, toque em “Adicionar à Tela de Início”.'
        : 'Abra o menu do navegador e procure a opção “Instalar aplicativo” ou “Adicionar à tela inicial”.');
      return;
    }
    const prompt = installer;
    installer = undefined;
    try {
      await prompt.prompt();
      if ((await prompt.userChoice).outcome === 'accepted') installButton.hidden = true;
    } catch {
      renderInstall('A instalação não pôde ser iniciada. Use o menu do navegador.');
    }
  });

  if (canRegister) register().catch(() => {});
  window.AdminPWA = { beforeSignOut };
  renderInstall();
  renderPush();
  connectAdmin(window.AdminUI?.lastState?.admin);
})();
