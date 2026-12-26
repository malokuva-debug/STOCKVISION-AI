// Runs in the background, also when Gastro Smart is closed: shows what the server sends and opens the right page on a tap. It stores nothing.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));
self.addEventListener('push', (e) => {
  let m = {}; try { m = e.data.json(); } catch { /* the phone wants to see something for every message */ }
  e.waitUntil(self.registration.showNotification(m.title || 'Gastro Smart', { body: m.body || '', tag: m.tag, icon: 'icon-192.png', badge: 'icon-192.png', data: { url: String(m.url || './') } }));
});
self.addEventListener('notificationclick', (e) => {
  e.notification.close(); const hash = /#\/[\w/-]*$/.exec(e.notification.data?.url ?? '')?.[0] ?? '#/dashboard';
  e.waitUntil((async () => {
    const open = (await self.clients.matchAll({ type: 'window', includeUncontrolled: true }))[0];
    if (open) { open.postMessage({ hash }); return open.focus(); }
    return self.clients.openWindow('./' + hash);
  })());
});
