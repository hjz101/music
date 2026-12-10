(function () {
  "use strict";
  const globalObj = typeof globalThis !== "undefined" ? globalThis : this;

  globalObj.customFetch = function (url, options) {
    const opts = options || {};
    let body = null;
    if (opts.body !== undefined && opts.body !== null) {
      body = typeof opts.body === "string" ? opts.body : JSON.stringify(opts.body);
    }
    return globalObj.__nativeHttp({
      url: String(url),
      method: (opts.method || "GET").toUpperCase(),
      headers: opts.headers || {},
      body: body,
      timeoutMs: opts.timeout || 15000,
      followMax: 5,
      responseType: "text"
    }).then(function (resp) {
      return typeof resp.body === "string" ? resp.body : JSON.stringify(resp.body);
    });
  };

  globalObj.__qtGetInfo = function () {
    if (!globalObj.MusicPlugin) {
      throw new Error("QT plugin did not assign globalThis.MusicPlugin");
    }
    const info = globalObj.MusicPlugin.info;
    return typeof info === "string" ? info : JSON.stringify(info || {});
  };

  globalObj.__qtResolve = function (callId, source, songId, quality) {
    function finish(payload) {
      if (typeof globalObj.__hostResolveCall === "function") {
        globalObj.__hostResolveCall(callId, JSON.stringify(payload));
      }
    }
    try {
      if (!globalObj.MusicPlugin || typeof globalObj.MusicPlugin.getMusicUrl !== "function") {
        finish({ ok: false, error: "QT plugin missing getMusicUrl" });
        return;
      }
      Promise.resolve(globalObj.MusicPlugin.getMusicUrl(source, songId, quality))
        .then(function (url) { finish({ ok: true, value: url }); })
        .catch(function (err) { finish({ ok: false, error: (err && err.message) ? err.message : String(err) }); });
    } catch (err) {
      finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
    }
  };
})();
