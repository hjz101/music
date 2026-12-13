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
    } else if (opts.formData && typeof opts.formData === "object") {
      body = globalObj.__require("qs").stringify(opts.formData);
    }
    let cancelled = false;
    globalObj.__nativeHttp({
      url: String(url),
      method: (opts.method || "GET").toUpperCase(),
      headers: opts.headers || {},
      body: body,
      timeoutMs: opts.timeout || 15000,
      followMax: opts.follow_max !== undefined ? opts.follow_max : 5,
      responseType: "text"
    }).then(function (resp) {
      if (cancelled) return;
      let parsedBody = resp.body;
      if (typeof resp.body === "string") {
        const trimmed = resp.body.trim();
        if (trimmed.startsWith("{") || trimmed.startsWith("[")) {
          try { parsedBody = JSON.parse(resp.body); } catch (_) {}
        }
      }
      if (typeof cb === "function") {
        const respObj = {
          statusCode: resp.statusCode,
          status: resp.statusCode,
          statusMessage: "",
          headers: resp.headers || {},
          body: parsedBody,
          raw: resp.body
        };
        cb(null, respObj, parsedBody);
      }
    }).catch(function (err) {
      if (cancelled) return;
      if (typeof cb === "function") cb(err, null, null);
    });
    return function cancel() {
      cancelled = true;
    };
  }

  const lxApi = {
    EVENT_NAMES: EVENT_NAMES,
    env: "mobile",
    version: "2.0.0",
    currentScriptInfo: {
      name: "",
      description: "",
      version: "1.0.0",
      author: "",
      homepage: "",
      rawScript: ""
    },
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
      return Promise.resolve();
    },
    utils: {
      buffer: {
        from: function (v, enc) { return globalObj.Buffer.from(v, enc); },
        bufToString: function (buf, enc) {
          if (buf && typeof buf.toString === "function") return buf.toString(enc || "utf8");
          return String(buf || "");
        }
      },
      crypto: {
        md5: function (str) { return globalObj.__require("crypto-js").MD5(str).toString(); },
        randomBytes: function (size) {
          const n = Math.max(0, Number(size) || 0);
          const arr = new Uint8Array(n);
          for (let i = 0; i < n; i++) {
            arr[i] = Math.floor(Math.random() * 256);
          }
          return globalObj.Buffer.from(arr);
        },
        aesEncrypt: function (buffer, mode, key, iv) {
          const CryptoJS = globalObj.__require("crypto-js");
          const dataWord = typeof buffer === "string"
            ? CryptoJS.enc.Utf8.parse(buffer)
            : CryptoJS.enc.Base64.parse(globalObj.Buffer.from(buffer).toString("base64"));
          const keyWord = typeof key === "string"
            ? CryptoJS.enc.Utf8.parse(key)
            : CryptoJS.enc.Base64.parse(globalObj.Buffer.from(key).toString("base64"));
          const opts = { padding: CryptoJS.pad.Pkcs7 };
          if (String(mode || "").toLowerCase().includes("ecb")) {
            opts.mode = CryptoJS.mode.ECB;
          } else {
            opts.mode = CryptoJS.mode.CBC;
            if (iv !== undefined && iv !== null) {
              opts.iv = typeof iv === "string"
                ? CryptoJS.enc.Utf8.parse(iv)
                : CryptoJS.enc.Base64.parse(globalObj.Buffer.from(iv).toString("base64"));
            }
          }
          const encrypted = CryptoJS.AES.encrypt(dataWord, keyWord, opts);
          return globalObj.Buffer.from(encrypted.ciphertext.toString(CryptoJS.enc.Base64), "base64");
        }
      }
    }
  };

  globalObj.lx = lxApi;

  globalObj.__lxSetScriptInfo = function (infoJson) {
    try {
      const parsed = JSON.parse(infoJson || "{}");
      if (parsed && typeof parsed === "object") {
        lxApi.currentScriptInfo = Object.assign({}, lxApi.currentScriptInfo, parsed);
      }
    } catch (_) {}
  };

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
