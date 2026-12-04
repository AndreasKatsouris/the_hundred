// The Hundred service worker: shows phone push alerts and opens the right screen when tapped.
// No fetch handler on purpose, so nothing is cached and every deploy is picked up immediately.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));

self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (err) { d = { body: e.data ? e.data.text() : '' }; }
  const title = d.title || 'The Hundred';
  e.waitUntil(self.registration.showNotification(title, {
    body: (d.body || '') + (d.league ? '\n' + d.league : ''),
    icon: 'icon-192.png',
    tag: d.tag || undefined,
    renotify: !!d.tag,
    data: { url: d.url || self.registration.scope }
  }));
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  const scope = self.registration.scope;
  let url = (e.notification.data && e.notification.data.url) || scope;
  // Only ever open pages inside this app.
  try { if (!new URL(url).href.startsWith(scope)) url = scope; } catch (err) { url = scope; }
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const c = all.find(x => x.url.startsWith(scope));
    if (c) { try { await c.focus(); } catch (err) {} try { return await c.navigate(url); } catch (err) {} }
    return self.clients.openWindow(url);
  })());
});
