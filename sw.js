// sw.js — 홈 화면에 설치한 앱이 인터넷이 약해도 열리게 해요
// 늘 새 파일을 먼저 받아 오고(네트워크 먼저), 안 되면 저장해 둔 것을 보여 줘요. 서버로 보내는 요청(POST)은 건드리지 않아요.
const CACHE = "jeju-app-v1";
self.addEventListener("install", (e) => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
self.addEventListener("fetch", (e) => {
  const r = e.request;
  if (r.method !== "GET" || new URL(r.url).origin !== location.origin) return;
  e.respondWith(fetch(r).then((res) => {
    if (res.ok) { const copy = res.clone(); caches.open(CACHE).then((c) => c.put(r, copy)); }
    return res;
  }).catch(() => caches.match(r, { ignoreSearch: true }).then((m) => m || caches.match("./index.html"))));
});
