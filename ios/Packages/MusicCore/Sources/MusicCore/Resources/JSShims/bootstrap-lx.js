(function () {
  "use strict";
  const globalObj = typeof globalThis !== "undefined" ? globalThis : this;

  const EVENT_NAMES = {
    request: "request",
    inited: "inited",
    updateAlert: "updateAlert"
  };

  let requestHandler = null;
  let initedPayload = null;

  function lxRequest(url, options, callback) {
    let opts = options;
    let cb = callback;
    if (typeof options === "function") {
      cb = options;
      opts = {};
    }
    opts = opts || {};
    let body = null;
    if (opts.body !== undefined && opts.body !== null) {
      body = typeof opts.body === "string" ? opts.body : JSON.stringify(opts.body);
    } else if (opts.form && typeof opts.form === "object") {
      body = globalObj.__require("qs").stringify(opts.form);
    }
    globalObj.__nativeHttp({
      url: String(url),
      method: (opts.method || "GET").toUpperCase(),
      headers: opts.headers || {},
      body: body,
      timeoutMs: opts.timeout || 15000,
      followMax: opts.follow_max !== undefined ? opts.follow_max : 5,
      responseType: "text"
    }).then(function (resp) {
      let parsedBody = resp.body;
      if (typeof resp.body === "string") {
        const trimmed = resp.body.trim();
        if (trimmed.startsWith("{") || trimmed.startsWith("[")) {
          try { parsedBody = JSON.parse(resp.body); } catch (_) {}
        }
      }
      if (typeof cb === "function") {
        cb(null, {
          statusCode: resp.statusCode,
          status: resp.statusCode,
          headers: resp.headers || {},
          body: parsedBody,
          raw: resp.body
        });
      }
    }).catch(function (err) {
      if (typeof cb === "function") cb(err, null);
    });
  }

  const lxApi = {
    EVENT_NAMES: EVENT_NAMES,
    env: "mobile",
    version: "2.0.0",
    request: lxRequest,
    on: function (eventName, handler) {
      if (eventName === EVENT_NAMES.request && typeof handler === "function") {
        requestHandler = handler;
      }
    },
    send: function (eventName, data) {
      if (eventName === EVENT_NAMES.inited) {
        initedPayload = data || {};
        if (typeof globalObj.__hostLxInited === "function") {
          globalObj.__hostLxInited(JSON.stringify(initedPayload));
        }
      } else if (eventName === EVENT_NAMES.updateAlert) {
        globalObj.console.info("[lx updateAlert]", data && data.log ? data.log : "");
      }
    },
    utils: {
      buffer: {
        from: function (v, enc) { return globalObj.Buffer.from(v, enc); },
        bufToString: function (buf, enc) { return buf.toString(enc); }
      },
      crypto: {
        md5: function (str) { return globalObj.__require("crypto-js").MD5(str).toString(); }
      }
    }
  };

  globalObj.lx = lxApi;

  globalObj.__lxGetInited = function () {
    return initedPayload ? JSON.stringify(initedPayload) : "";
  };

  globalObj.__lxResolve = function (callId, source, quality, musicInfoJson) {
    function finish(payload) {
      if (typeof globalObj.__hostResolveCall === "function") {
        globalObj.__hostResolveCall(callId, JSON.stringify(payload));
      }
    }
    try {
      if (typeof requestHandler !== "function") {
        finish({ ok: false, error: "LX plugin did not register a request handler" });
        return;
      }
      const musicInfo = JSON.parse(musicInfoJson || "{}");
      Promise.resolve(requestHandler({
        source: source,
        action: "musicUrl",
        info: {
          type: quality,
          musicInfo: musicInfo
        }
      }))
        .then(function (url) { finish({ ok: true, value: url }); })
        .catch(function (err) { finish({ ok: false, error: (err && err.message) ? err.message : String(err) }); });
    } catch (err) {
      finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
    }
  };
})();
