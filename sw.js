'use strict';

var CACHE_NAME = 'ark-v1';

function isSafeSameOriginUrl(raw, baseHref) {
  if (typeof raw !== 'string' || !raw) return null;
  if (/[\0\\]/.test(raw) || /(^|\/)\.\.(\/|$)/.test(raw)) return null;
  try {
    var base = new URL(baseHref);
    var u = new URL(raw, base);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
    if (u.origin !== base.origin) return null;
    var dec = decodeURIComponent(u.pathname);
    if (/[\0\\]/.test(dec) || /(^|\/)\.\.(\/|$)/.test(dec)) return null;
    return u.href;
  } catch (_) {
    return null;
  }
}

function postReply(event, msg) {
  if (event && event.source && typeof event.source.postMessage === 'function') {
    event.source.postMessage(msg);
    return Promise.resolve();
  }
  if (!self.clients || typeof self.clients.matchAll !== 'function') {
    return Promise.resolve();
  }
  return self.clients.matchAll().then(function (list) {
    for (var i = 0; i < list.length; i++) {
      if (list[i] && typeof list[i].postMessage === 'function') {
        list[i].postMessage(msg);
      }
    }
  });
}

self.addEventListener('install', function () {
  self.skipWaiting();
});

self.addEventListener('activate', function (event) {
  event.waitUntil(
    caches.keys().then(function (names) {
      return Promise.all(
        names
          .filter(function (n) {
            return n.indexOf('ark-') === 0 && n !== CACHE_NAME;
          })
          .map(function (n) {
            return caches.delete(n);
          })
      );
    }).then(function () {
      return self.clients && typeof self.clients.claim === 'function'
        ? self.clients.claim()
        : undefined;
    })
  );
});

function isCacheableResponse(res) {
  return Boolean(
    res &&
    res.status === 200 &&
    (!res.type || res.type === 'basic' || res.type === 'default') &&
    (!res.url || isSafeSameOriginUrl(res.url, self.location.href))
  );
}

self.addEventListener('fetch', function (event) {
  var req = event && event.request;
  if (!req || req.method !== 'GET') return;
  if (!isSafeSameOriginUrl(req.url, self.location.href)) return;

  event.respondWith(
    fetch(req)
      .then(function (res) {
        if (isCacheableResponse(res)) {
          var copy = res.clone();
          var write = caches
            .open(CACHE_NAME)
            .then(function (cache) {
              return cache.put(req, copy);
            })
            .catch(function () {});
          if (event.waitUntil) event.waitUntil(write);
          return write.then(function () {
            return res;
          });
        }
        return res;
      })
      .catch(function () {
        return caches.match(req).then(function (hit) {
          if (hit) return hit;
          if (typeof Response === 'function') {
            return new Response('Offline', { status: 503 });
          }
          return Promise.reject(new Error('offline'));
        });
      })
  );
});

self.addEventListener('message', function (event) {
  var data = event && event.data;
  if (!data || typeof data.type !== 'string') return;

  if (data.type === 'CACHE_LOCALE') {
    var rawUrls = Array.isArray(data.urls) ? data.urls : [];
    var seen = new Set();
    var validUrls = [];
    for (var i = 0; i < rawUrls.length; i++) {
      var safe = isSafeSameOriginUrl(rawUrls[i], self.location.href);
      if (safe && !seen.has(safe)) {
        seen.add(safe);
        validUrls.push(safe);
      }
    }
    var lang = typeof data.lang === 'string' ? data.lang : '';
    var total = validUrls.length;
    var done = 0;
    var failed = 0;

    if (total === 0) {
      event.waitUntil(
        postReply(event, {
          type: 'CACHE_PROGRESS',
          lang: lang,
          done: 0,
          total: 0,
          failed: 0
        })
      );
      return;
    }

    event.waitUntil(
      caches.open(CACHE_NAME).then(function (cache) {
        var chain = Promise.resolve();
        validUrls.forEach(function (url) {
          chain = chain.then(function () {
            return fetch(url)
              .then(function (res) {
                if (isCacheableResponse(res)) {
                  return cache.put(url, res);
                }
                failed += 1;
                return undefined;
              })
              .catch(function () {
                failed += 1;
              })
              .then(function () {
                done += 1;
                return postReply(event, {
                  type: 'CACHE_PROGRESS',
                  lang: lang,
                  done: done,
                  total: total,
                  failed: failed
                });
              });
          });
        });
        return chain;
      })
    );
    return;
  }

  if (data.type === 'CLEAR_CACHE') {
    event.waitUntil(
      caches.keys().then(function (names) {
        return Promise.all(
          names
            .filter(function (n) {
              return n.indexOf('ark-') === 0;
            })
            .map(function (n) {
              return caches.delete(n);
            })
        );
      }).then(function () {
        return postReply(event, { type: 'CACHE_CLEARED' });
      })
    );
  }
});
