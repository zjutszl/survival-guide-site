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

function getHeader(obj, name) {
  try {
    return obj && obj.headers && typeof obj.headers.get === 'function'
      ? obj.headers.get(name)
      : null;
  } catch (_) {
    return null;
  }
}

function isBypassPath(safeHref, baseHref) {
  try {
    var base = new URL('./', baseHref);
    var u = new URL(safeHref, base);
    var basePath = decodeURIComponent(base.pathname);
    var reqPath = decodeURIComponent(u.pathname);
    var rel = reqPath.indexOf(basePath) === 0
      ? reqPath.slice(basePath.length)
      : reqPath;
    rel = rel.replace(/^\/+/, '');
    return (
      rel === '_node' ||
      rel.indexOf('_node/') === 0 ||
      rel === 'search' ||
      rel.indexOf('clone/') === 0 ||
      rel.indexOf('binaries/') === 0 ||
      rel === 'sw.js' ||
      rel === 'manifest.json' ||
      rel === 'manifest.sig' ||
      rel === 'keys.json' ||
      rel === 'keys.sig'
    );
  } catch (_) {
    return true;
  }
}

function isSaveDataEnabled(req) {
  try {
    var hdr = getHeader(req, 'save-data');
    if (hdr && /^on$/i.test(String(hdr).trim())) return true;
    var nav = self && self.navigator;
    return Boolean(nav && nav.connection && nav.connection.saveData);
  } catch (_) {
    return false;
  }
}

function isSameEtag(cached, fresh) {
  var a = getHeader(cached, 'etag');
  var b = getHeader(fresh, 'etag');
  return Boolean(a && b && a === b);
}

function hasIncompatibleContentType(res, targetUrl) {
  var ct = getHeader(res, 'content-type');
  if (!ct || !/\btext\/html\b/i.test(ct)) return false;
  try {
    var p = decodeURIComponent(new URL(targetUrl, self.location.href).pathname);
    return /\.(?:js|json|svg)$/i.test(p);
  } catch (_) {
    return true;
  }
}

function getAlternateHtmlUrl(safeHref) {
  try {
    var u = new URL(safeHref, self.location.href);
    var p = u.pathname;
    if (p.slice(-11) === '/index.html') {
      u.pathname = p.slice(0, -10);
      return u.href;
    }
    if (p.slice(-5) === '.html' && !/(^|\/)\.html$/.test(p)) {
      u.pathname = p.slice(0, -5);
      return u.href;
    }
    if (p.slice(-1) === '/') {
      u.pathname = p + 'index.html';
      return u.href;
    }
    if (!/\.[^/]+$/.test(p) && !/\/index$/.test(p)) {
      u.pathname = p + '.html';
      return u.href;
    }
    return null;
  } catch (_) {
    return null;
  }
}

function isCanonicalHtmlRedirect(reqHref, resHref) {
  if (!reqHref || !resHref) return false;
  if (!isSafeSameOriginUrl(resHref, self.location.href)) return false;
  if (isBypassPath(resHref, self.location.href)) return false;
  try {
    var u1 = new URL(reqHref, self.location.href);
    var u2 = new URL(resHref, self.location.href);
    if (u1.origin !== u2.origin || u1.search !== u2.search) return false;
    var p1 = u1.pathname;
    var p2 = u2.pathname;
    if (p2.slice(-1) === '/' && p1 === p2 + 'index.html') return true;
    if (
      p2.slice(-1) !== '/' &&
      p1.slice(-11) !== '/index.html' &&
      !/(^|\/)\.html$/.test(p1) &&
      p1 === p2 + '.html'
    ) {
      return true;
    }
    return false;
  } catch (_) {
    return false;
  }
}

function isCacheableResponse(res, targetUrl) {
  if (!res || res.status !== 200) return false;
  if (res.type && res.type !== 'basic' && res.type !== 'default') return false;
  if (res.url) {
    if (!isSafeSameOriginUrl(res.url, self.location.href)) return false;
    if (isBypassPath(res.url, self.location.href)) return false;
  }
  if (res.redirected && !isCanonicalHtmlRedirect(targetUrl, res.url)) return false;
  var cc = getHeader(res, 'cache-control');
  if (cc && /(?:^|,)\s*no-store(?:\s*,|$)/i.test(cc)) return false;
  if (targetUrl && hasIncompatibleContentType(res, targetUrl)) return false;
  if (res.url && hasIncompatibleContentType(res, res.url)) return false;
  return true;
}

function prepareCacheEntry(res, targetUrl) {
  if (!isCacheableResponse(res, targetUrl)) return Promise.resolve(null);
  if (!res.redirected) {
    return Promise.resolve({ key: targetUrl, response: res });
  }
  if (typeof Response !== 'function' || typeof Headers !== 'function') {
    return Promise.resolve(null);
  }
  var key = res.url;
  try {
    var headers = new Headers(res.headers || undefined);
    headers.delete('content-encoding');
    headers.delete('content-length');
    headers.delete('transfer-encoding');
    var init = {
      status: res.status,
      statusText: res.statusText || 'OK',
      headers: headers
    };
    if ('body' in res && res.body !== undefined) {
      return Promise.resolve({ key: key, response: new Response(res.body, init) });
    }
    if (typeof res.arrayBuffer === 'function') {
      return res.arrayBuffer().then(function (buf) {
        return { key: key, response: new Response(buf, init) };
      });
    }
  } catch (_) {}
  return Promise.resolve(null);
}

function putAndEvictAlias(cache, entry, oldKey) {
  return Promise.resolve()
    .then(function () {
      return cache.put(entry.key, entry.response);
    })
    .then(function () {
      if (oldKey && oldKey !== entry.key && typeof cache.delete === 'function') {
        return Promise.resolve()
          .then(function () {
            return cache.delete(oldKey);
          })
          .catch(function () {});
      }
      return undefined;
    });
}

function matchCacheEntry(cache, safeUrl) {
  return cache.match(safeUrl).then(function (hit) {
    if (hit) return { key: safeUrl, response: hit };
    var alt = getAlternateHtmlUrl(safeUrl);
    if (!alt || alt === safeUrl || isBypassPath(alt, self.location.href)) return null;
    return cache.match(alt).then(function (altHit) {
      return altHit ? { key: alt, response: altHit } : null;
    });
  });
}

self.addEventListener('fetch', function (event) {
  var req = event && event.request;
  if (!req || req.method !== 'GET') return;
  if (getHeader(req, 'range')) return;
  var safeUrl = isSafeSameOriginUrl(req.url, self.location.href);
  if (!safeUrl || isBypassPath(safeUrl, self.location.href)) return;

  function offlineFallback() {
    if (typeof Response === 'function') {
      return new Response('Offline', { status: 503 });
    }
    return Promise.reject(new Error('offline'));
  }

  function fetchLiveAndCache(cache) {
    return fetch(req)
      .then(function (res) {
        if (cache && isCacheableResponse(res, safeUrl)) {
          try {
            var copy = res.clone();
            var write = prepareCacheEntry(copy, safeUrl)
              .then(function (entry) {
                if (entry) return putAndEvictAlias(cache, entry, safeUrl);
                return undefined;
              })
              .catch(function () {});
            if (event.waitUntil) event.waitUntil(write);
          } catch (_) {}
        }
        return res;
      })
      .catch(offlineFallback);
  }

  event.respondWith(
    caches.open(CACHE_NAME).then(
      function (cache) {
        return matchCacheEntry(cache, safeUrl)
          .then(function (entry) {
            if (entry && entry.response && entry.response.redirected) {
              if (typeof cache.delete === 'function') {
                var evict = Promise.resolve()
                  .then(function () {
                    return cache.delete(entry.key);
                  })
                  .catch(function () {});
                if (event.waitUntil) event.waitUntil(evict);
              }
              return fetchLiveAndCache(cache);
            }
            if (entry && entry.response) {
              var cached = entry.response;
              var cacheKey = entry.key;
              if (!isSaveDataEnabled(req)) {
                var reval = fetch(cacheKey, {
                  cache: 'no-cache',
                  credentials: 'same-origin'
                })
                  .then(function (res) {
                    if (!isCacheableResponse(res, cacheKey) || isSameEtag(cached, res)) {
                      return undefined;
                    }
                    return prepareCacheEntry(res, cacheKey).then(function (fresh) {
                      if (fresh) return putAndEvictAlias(cache, fresh, cacheKey);
                      return undefined;
                    });
                  })
                  .catch(function () {});
                if (event.waitUntil) event.waitUntil(reval);
              }
              return cached;
            }
            return fetchLiveAndCache(cache);
          })
          .catch(function () {
            return fetchLiveAndCache(cache);
          });
      },
      function () {
        return fetchLiveAndCache(null);
      }
    )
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
      if (safe && !isBypassPath(safe, self.location.href) && !seen.has(safe)) {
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
            return fetch(url, {
              cache: 'no-cache',
              credentials: 'same-origin'
            })
              .then(function (res) {
                return prepareCacheEntry(res, url).then(function (entry) {
                  if (entry) {
                    return putAndEvictAlias(cache, entry, url);
                  }
                  failed += 1;
                  return undefined;
                });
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
      }).catch(function () {
        return postReply(event, {
          type: 'CACHE_PROGRESS',
          lang: lang,
          done: total,
          total: total,
          failed: total
        });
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
      }).catch(function () {}).then(function () {
        return postReply(event, { type: 'CACHE_CLEARED' });
      })
    );
  }
});
