/* EduReminder background Web Push service worker */
self.addEventListener('push', event => {
  let payload = {};
  try { payload = event.data ? event.data.json() : {}; }
  catch (_) { payload = { title: 'EduReminder', body: event.data ? event.data.text() : 'มีการแจ้งเตือนงานกลุ่ม' }; }

  const title = payload.title || 'EduReminder';
  const options = {
    body: payload.body || 'มีการแจ้งเตือนงานกลุ่ม',
    icon: './logo.png',
    badge: './favicon.svg',
    tag: payload.tag || 'edureminder-group-task',
    data: { url: payload.url || './?page=groups' },
    renotify: false
  };
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener('notificationclick', event => {
  event.notification.close();
  const target = new URL(event.notification.data?.url || './?page=groups', self.location.origin).href;
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const client of windows) {
      if (client.url.startsWith(self.location.origin) && 'focus' in client) {
        await client.focus();
        if ('navigate' in client) await client.navigate(target);
        return;
      }
    }
    if (self.clients.openWindow) await self.clients.openWindow(target);
  })());
});
