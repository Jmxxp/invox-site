'use strict';

const panel = new URL(self.registration.scope);
const feedback = new URL('./#feedback', panel);
const icon = new URL('./assets/pwa/icon-192.png', panel);

self.addEventListener('install', event => event.waitUntil(self.skipWaiting()));
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));

// Administrative requests stay on the network. This worker does not intercept fetches.
self.addEventListener('push', event => {
  event.waitUntil(self.registration.showNotification('Novo feedback no INVOX', {
    body: 'Abra o painel para ver a nova mensagem.',
    icon: icon.href,
    tag: 'invox-admin-feedback',
    renotify: true
  }));
});

self.addEventListener('notificationclick', event => {
  event.notification.close();
  event.waitUntil(openFeedback());
});

async function openFeedback() {
  const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  for (const client of windows) {
    const url = new URL(client.url);
    if (url.origin !== panel.origin || ![panel.pathname, `${panel.pathname}index.html`].includes(url.pathname)) continue;
    try {
      const focused = await client.focus();
      if (!focused) continue;
      if (url.hash !== feedback.hash) {
        url.hash = feedback.hash;
        const opened = await focused.navigate(url.href);
        if (!opened) continue;
      }
      return;
    } catch {
      // A tab can close or navigate before the worker focuses it.
    }
  }
  await self.clients.openWindow(feedback.href);
}
