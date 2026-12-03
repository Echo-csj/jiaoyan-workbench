/* 教研工作台 Service Worker：离线缓存 + 可安装 */
const CACHE = 'jy-workbench-v1';
const SHELL = [
  './',
  './index.html',
  './supervisor.html',
  './plan.html',
  './manifest.json',
  './supervisor-manifest.json',
  './icons/manager-192.png',
  './icons/manager-512.png',
  './icons/supervisor-192.png',
  './icons/supervisor-512.png'
];

self.addEventListener('install', (e) => {
  e.waitUntil(
    caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k)))
    ).then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;

  // 导航请求：网络优先，保证部署更新后能拿到新版；离线时回退缓存
  if (req.mode === 'navigate') {
    e.respondWith(
      fetch(req).catch(() =>
        caches.match(req, { ignoreSearch: true }).then((r) => r || caches.match('./'))
      )
    );
    return;
  }

  // 静态资源：缓存优先，回退网络并写入缓存
  e.respondWith(
    caches.match(req).then((hit) => {
      if (hit) return hit;
      return fetch(req).then((res) => {
        const copy = res.clone();
        caches.open(CACHE).then((c) => c.put(req, copy));
        return res;
      });
    })
  );
});
