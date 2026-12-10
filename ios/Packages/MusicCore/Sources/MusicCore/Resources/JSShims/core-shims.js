(function () {
  "use strict";

  const globalObj = typeof globalThis !== "undefined" ? globalThis : this;

  // --- Console bridge ---
  function formatArg(arg) {
    if (arg === undefined) return "undefined";
    if (arg === null) return "null";
    if (typeof arg === "string") return arg;
    if (arg instanceof Error) return arg.message || String(arg);
    try {
      return JSON.stringify(arg);
    } catch (_) {
      return String(arg);
    }
  }

  function emitLog(level, args) {
    if (typeof globalObj.__nativeLog === "function") {
      const msg = Array.prototype.slice.call(args).map(formatArg).join(" ");
      globalObj.__nativeLog(level, msg);
    }
  }

  globalObj.console = {
    log: function () { emitLog("info", arguments); },
    info: function () { emitLog("info", arguments); },
    debug: function () { emitLog("debug", arguments); },
    warn: function () { emitLog("warn", arguments); },
    error: function () { emitLog("error", arguments); },
    group: function () { emitLog("debug", arguments); },
    groupEnd: function () {}
  };

  // --- Timers ---
  let nextTimerId = 1;
  const timers = Object.create(null);

  globalObj.setTimeout = function (fn, delay) {
    const id = nextTimerId++;
    const extraArgs = Array.prototype.slice.call(arguments, 2);
    timers[id] = function () { fn.apply(null, extraArgs); };
    if (typeof globalObj.__nativeSetTimeout === "function") {
      globalObj.__nativeSetTimeout(id, Math.max(0, Number(delay) || 0));
    }
    return id;
  };

  globalObj.clearTimeout = function (id) {
    delete timers[id];
    if (typeof globalObj.__nativeClearTimeout === "function") {
      globalObj.__nativeClearTimeout(Number(id) || 0);
    }
  };

  globalObj.__hostFireTimer = function (id) {
    const cb = timers[id];
    delete timers[id];
    if (typeof cb === "function") cb();
  };

  // --- Async HTTP callback registry ---
  let nextHttpId = 1;
  const httpCallbacks = Object.create(null);

  globalObj.__hostResolveHttp = function (id, responseJson) {
    const cb = httpCallbacks[id];
    delete httpCallbacks[id];
    if (typeof cb !== "function") return;
    try {
      cb(JSON.parse(responseJson));
    } catch (err) {
      cb({ ok: false, error: "Invalid native HTTP JSON: " + err.message });
    }
  };

  function nativeHttp(reqObj) {
    return new Promise(function (resolve, reject) {
      if (typeof globalObj.__nativeHttpRequest !== "function") {
        reject(new Error("Native HTTP bridge unavailable"));
        return;
      }
      const id = nextHttpId++;
      httpCallbacks[id] = function (resp) {
        if (!resp || !resp.ok) {
          const err = new Error((resp && resp.error) || "HTTP request failed");
          if (resp && resp.errorCode) err.code = resp.errorCode;
          reject(err);
        } else {
          resolve(resp);
        }
      };
      globalObj.__nativeHttpRequest(JSON.stringify(reqObj), id);
    });
  }
  globalObj.__nativeHttp = nativeHttp;

  // --- Base64 & UTF-8 ---
  const B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

  function utf8ToBytes(str) {
    const out = [];
    for (let i = 0; i < str.length; i++) {
      let c = str.charCodeAt(i);
      if (c < 0x80) {
        out.push(c);
      } else if (c < 0x800) {
        out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
      } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < str.length) {
        const next = str.charCodeAt(++i);
        const cp = 0x10000 + (((c & 0x3ff) << 10) | (next & 0x3ff));
        out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
      } else {
        out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
      }
    }
    return new Uint8Array(out);
  }

  function bytesToUtf8(bytes) {
    let out = "";
    let i = 0;
    while (i < bytes.length) {
      const c = bytes[i++];
      if (c < 0x80) {
        out += String.fromCharCode(c);
      } else if ((c & 0xe0) === 0xc0) {
        out += String.fromCharCode(((c & 0x1f) << 6) | (bytes[i++] & 0x3f));
      } else if ((c & 0xf0) === 0xe0) {
        out += String.fromCharCode(((c & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f));
      } else {
        const cp = (((c & 0x07) << 18) | ((bytes[i++] & 0x3f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f)) - 0x10000;
        out += String.fromCharCode(0xd800 | (cp >> 10), 0xdc00 | (cp & 0x3ff));
      }
    }
    return out;
  }

  function bytesToBase64(bytes) {
    let out = "";
    for (let i = 0; i < bytes.length; i += 3) {
      const a = bytes[i];
      const b = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      const triple = (a << 16) | (b << 8) | c;
      out += B64_CHARS[(triple >> 18) & 63];
      out += B64_CHARS[(triple >> 12) & 63];
      out += i + 1 < bytes.length ? B64_CHARS[(triple >> 6) & 63] : "=";
      out += i + 2 < bytes.length ? B64_CHARS[triple & 63] : "=";
    }
    return out;
  }

  function base64ToBytes(b64) {
    const clean = String(b64).replace(/[^A-Za-z0-9+/=]/g, "");
    const out = [];
    for (let i = 0; i < clean.length; i += 4) {
      const a = B64_CHARS.indexOf(clean[i]);
      const b = B64_CHARS.indexOf(clean[i + 1]);
      const c = clean[i + 2] === "=" ? -1 : B64_CHARS.indexOf(clean[i + 2]);
      const d = clean[i + 3] === "=" ? -1 : B64_CHARS.indexOf(clean[i + 3]);
      out.push((a << 2) | (b >> 4));
      if (c >= 0) out.push(((b & 15) << 4) | (c >> 2));
      if (d >= 0) out.push(((c & 3) << 6) | d);
    }
    return new Uint8Array(out);
  }

  function bytesToHex(bytes) {
    let out = "";
    for (let i = 0; i < bytes.length; i++) {
      out += ("0" + bytes[i].toString(16)).slice(-2);
    }
    return out;
  }

  function hexToBytes(hex) {
    const clean = String(hex).replace(/\s+/g, "");
    const out = new Uint8Array(Math.floor(clean.length / 2));
    for (let i = 0; i < out.length; i++) {
      out[i] = parseInt(clean.substr(i * 2, 2), 16) & 0xff;
    }
    return out;
  }

  if (typeof globalObj.btoa !== "function") {
    globalObj.btoa = function (str) {
      const s = String(str);
      const bytes = new Uint8Array(s.length);
      for (let i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i) & 0xff;
      return bytesToBase64(bytes);
    };
  }

  if (typeof globalObj.atob !== "function") {
    globalObj.atob = function (str) {
      const bytes = base64ToBytes(str);
      let out = "";
      for (let i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
      return out;
    };
  }

  if (typeof globalObj.TextEncoder !== "function") {
    globalObj.TextEncoder = function () {};
    globalObj.TextEncoder.prototype.encode = function (str) { return utf8ToBytes(String(str)); };
  }

  if (typeof globalObj.TextDecoder !== "function") {
    globalObj.TextDecoder = function () {};
    globalObj.TextDecoder.prototype.decode = function (arr) {
      if (!arr) return "";
      const bytes = arr instanceof Uint8Array ? arr : new Uint8Array(arr);
      return bytesToUtf8(bytes);
    };
  }

  // --- Minimal Buffer ---
  function MiniBuffer(bytes) {
    this._bytes = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes || 0);
    this.length = this._bytes.length;
  }
  MiniBuffer.isBuffer = function (x) { return x instanceof MiniBuffer; };
  MiniBuffer.alloc = function (size) { return new MiniBuffer(new Uint8Array(size)); };
  MiniBuffer.from = function (input, encoding) {
    if (input instanceof MiniBuffer) return new MiniBuffer(new Uint8Array(input._bytes));
    if (input instanceof Uint8Array) return new MiniBuffer(new Uint8Array(input));
    if (Array.isArray(input)) return new MiniBuffer(new Uint8Array(input));
    const str = String(input);
    const enc = (encoding || "utf8").toLowerCase();
    if (enc === "base64") return new MiniBuffer(base64ToBytes(str));
    if (enc === "hex") return new MiniBuffer(hexToBytes(str));
    return new MiniBuffer(utf8ToBytes(str));
  };
  MiniBuffer.concat = function (list) {
    let total = 0;
    for (let i = 0; i < list.length; i++) total += list[i].length;
    const merged = new Uint8Array(total);
    let offset = 0;
    for (let i = 0; i < list.length; i++) {
      const b = list[i]._bytes || list[i];
      merged.set(b, offset);
      offset += b.length;
    }
    return new MiniBuffer(merged);
  };
  MiniBuffer.prototype.toString = function (encoding) {
    const enc = (encoding || "utf8").toLowerCase();
    if (enc === "base64") return bytesToBase64(this._bytes);
    if (enc === "hex") return bytesToHex(this._bytes);
    return bytesToUtf8(this._bytes);
  };
  globalObj.Buffer = MiniBuffer;

  // --- qs ---
  const qs = {
    stringify: function (obj) {
      if (!obj || typeof obj !== "object") return "";
      return Object.keys(obj)
        .filter(function (k) { return obj[k] !== undefined && obj[k] !== null; })
        .map(function (k) { return encodeURIComponent(k) + "=" + encodeURIComponent(String(obj[k])); })
        .join("&");
    },
    parse: function (str) {
      const res = {};
      const clean = String(str || "").replace(/^\?/, "");
      if (!clean) return res;
      clean.split("&").forEach(function (pair) {
        if (!pair) return;
        const idx = pair.indexOf("=");
        const k = idx >= 0 ? decodeURIComponent(pair.slice(0, idx).replace(/\+/g, " ")) : decodeURIComponent(pair);
        const v = idx >= 0 ? decodeURIComponent(pair.slice(idx + 1).replace(/\+/g, " ")) : "";
        res[k] = v;
      });
      return res;
    }
  };

  // --- URLSearchParams / URL ---
  if (typeof globalObj.URLSearchParams !== "function") {
    globalObj.URLSearchParams = function (init) {
      this._map = typeof init === "string" ? qs.parse(init) : Object.assign({}, init || {});
    };
    globalObj.URLSearchParams.prototype.get = function (k) { return Object.prototype.hasOwnProperty.call(this._map, k) ? this._map[k] : null; };
    globalObj.URLSearchParams.prototype.set = function (k, v) { this._map[k] = String(v); };
    globalObj.URLSearchParams.prototype.append = function (k, v) { this._map[k] = String(v); };
    globalObj.URLSearchParams.prototype.toString = function () { return qs.stringify(this._map); };
  }

  if (typeof globalObj.URL !== "function") {
    globalObj.URL = function (input) {
      const m = String(input).match(/^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/);
      if (!m) throw new TypeError("Invalid URL: " + input);
      this.protocol = m[1] + ":";
      this.host = m[2];
      this.hostname = m[2].split(":")[0];
      this.pathname = m[3] || "/";
      this.search = m[4] || "";
      this.hash = m[5] || "";
      this.origin = this.protocol + "//" + this.host;
      this.searchParams = new globalObj.URLSearchParams(this.search);
      this.href = input;
    };
    globalObj.URL.prototype.toString = function () {
      const s = this.searchParams.toString();
      return this.origin + this.pathname + (s ? "?" + s : "") + this.hash;
    };
  }

  // --- he (HTML entities) ---
  const entityMap = { "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&#39;": "'", "&apos;": "'", "&nbsp;": " " };
  const he = {
    decode: function (str) {
      return String(str || "")
        .replace(/&(amp|lt|gt|quot|apos|nbsp|#39);/g, function (m) { return entityMap[m] || m; })
        .replace(/&#(\d+);/g, function (_, n) { return String.fromCharCode(parseInt(n, 10)); })
        .replace(/&#x([0-9a-fA-F]+);/g, function (_, h) { return String.fromCharCode(parseInt(h, 16)); });
    },
    encode: function (str) {
      return String(str || "").replace(/[&<>"']/g, function (c) {
        return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
      });
    }
  };

  // --- dayjs (basic) ---
  function dayjs(input) {
    const d = input === undefined ? new Date() : (input instanceof Date ? input : new Date(input));
    const pad = function (n) { return ("0" + n).slice(-2); };
    return {
      unix: function () { return Math.floor(d.getTime() / 1000); },
      valueOf: function () { return d.getTime(); },
      format: function (fmt) {
        const f = fmt || "YYYY-MM-DD HH:mm:ss";
        return f
          .replace("YYYY", String(d.getFullYear()))
          .replace("MM", pad(d.getMonth() + 1))
          .replace("DD", pad(d.getDate()))
          .replace("HH", pad(d.getHours()))
          .replace("mm", pad(d.getMinutes()))
          .replace("ss", pad(d.getSeconds()));
      }
    };
  }
  dayjs.unix = function (sec) { return dayjs(sec * 1000); };

  // --- crypto-js bridge via __nativeCrypto ---
  function callNativeCrypto(op, payload) {
    if (typeof globalObj.__nativeCrypto !== "function") {
      throw new Error("Native crypto bridge unavailable");
    }
    return globalObj.__nativeCrypto(op, JSON.stringify(payload));
  }

  function makeWordResult(hex) {
    return {
      _hex: hex,
      toString: function (enc) {
        if (enc === CryptoJS.enc.Base64) return MiniBuffer.from(hex, "hex").toString("base64");
        if (enc === CryptoJS.enc.Utf8) return MiniBuffer.from(hex, "hex").toString("utf8");
        return hex;
      }
    };
  }

  const CryptoJS = {
    enc: {
      Utf8: {
        parse: function (s) { return { _raw: String(s), _enc: "utf8" }; },
        stringify: function (w) { return w && w._hex ? MiniBuffer.from(w._hex, "hex").toString("utf8") : String(w || ""); }
      },
      Hex: {
        parse: function (s) { return { _raw: String(s), _enc: "hex" }; },
        stringify: function (w) { return w && w._hex ? w._hex : String(w || ""); }
      },
      Base64: {
        parse: function (s) { return { _raw: String(s), _enc: "base64" }; },
        stringify: function (w) { return w && w._hex ? MiniBuffer.from(w._hex, "hex").toString("base64") : String(w || ""); }
      }
    },
    mode: { CBC: "cbc", ECB: "ecb" },
    pad: { Pkcs7: "pkcs7" },
    MD5: function (msg) { return makeWordResult(callNativeCrypto("md5", { text: typeof msg === "string" ? msg : (msg._raw || String(msg)) })); },
    SHA1: function (msg) { return makeWordResult(callNativeCrypto("sha1", { text: typeof msg === "string" ? msg : (msg._raw || String(msg)) })); },
    SHA256: function (msg) { return makeWordResult(callNativeCrypto("sha256", { text: typeof msg === "string" ? msg : (msg._raw || String(msg)) })); },
    HmacSHA256: function (msg, key) {
      return makeWordResult(callNativeCrypto("hmac_sha256", {
        text: typeof msg === "string" ? msg : (msg._raw || String(msg)),
        key: typeof key === "string" ? key : (key._raw || String(key))
      }));
    },
    AES: {
      encrypt: function (msg, key, cfg) {
        const res = callNativeCrypto("aes_encrypt", {
          text: typeof msg === "string" ? msg : (msg._raw || String(msg)),
          key: typeof key === "string" ? key : (key._raw || String(key)),
          keyEnc: typeof key === "object" && key._enc ? key._enc : "utf8",
          iv: cfg && cfg.iv ? (typeof cfg.iv === "string" ? cfg.iv : cfg.iv._raw) : "",
          ivEnc: cfg && cfg.iv && cfg.iv._enc ? cfg.iv._enc : "utf8",
          mode: (cfg && cfg.mode) || "cbc"
        });
        return {
          ciphertext: makeWordResult(res),
          toString: function (enc) {
            if (enc === CryptoJS.enc.Hex) return res;
            return MiniBuffer.from(res, "hex").toString("base64");
          }
        };
      },
      decrypt: function (cipher, key, cfg) {
        const raw = typeof cipher === "string" ? cipher : (cipher.ciphertext ? cipher.ciphertext.toString(CryptoJS.enc.Base64) : String(cipher));
        const hex = callNativeCrypto("aes_decrypt", {
          cipherBase64: raw,
          key: typeof key === "string" ? key : (key._raw || String(key)),
          keyEnc: typeof key === "object" && key._enc ? key._enc : "utf8",
          iv: cfg && cfg.iv ? (typeof cfg.iv === "string" ? cfg.iv : cfg.iv._raw) : "",
          ivEnc: cfg && cfg.iv && cfg.iv._enc ? cfg.iv._enc : "utf8",
          mode: (cfg && cfg.mode) || "cbc"
        });
        return makeWordResult(hex);
      }
    }
  };

  // --- Lightweight cheerio fallback ---
  const cheerio = {
    load: function (html) {
      const source = String(html || "");
      return function $(selector) {
        const tag = String(selector || "").trim().replace(/^[.#]/, "");
        const re = new RegExp("<" + tag + "[^>]*>([\\s\\S]*?)<\\/" + tag + ">", "gi");
        const matches = [];
        let m;
        while ((m = re.exec(source)) !== null) {
          matches.push(m[1]);
        }
        return {
          length: matches.length,
          text: function () { return matches.map(function (s) { return he.decode(s.replace(/<[^>]+>/g, "")); }).join(""); },
          html: function () { return matches[0] || ""; },
          first: function () { return { text: function () { return matches[0] ? he.decode(matches[0].replace(/<[^>]+>/g, "")) : ""; } }; }
        };
      };
    }
  };

  // --- axios over __nativeHttp ---
  function appendParams(url, params) {
    if (!params) return url;
    const query = typeof params === "string" ? params : qs.stringify(params);
    if (!query) return url;
    return url + (url.indexOf("?") >= 0 ? "&" : "?") + query;
  }

  function createAxios(defaults) {
    const baseDefaults = defaults || {};
    function axiosInstance(configOrUrl, maybeConfig) {
      const cfg = typeof configOrUrl === "string"
        ? Object.assign({ url: configOrUrl }, maybeConfig || {})
        : Object.assign({}, configOrUrl || {});
      const baseURL = cfg.baseURL || baseDefaults.baseURL || "";
      let fullUrl = cfg.url || "";
      if (baseURL && !/^https?:\/\//i.test(fullUrl)) {
        fullUrl = baseURL.replace(/\/+$/, "") + "/" + fullUrl.replace(/^\/+/, "");
      }
      fullUrl = appendParams(fullUrl, cfg.params);
      const headers = Object.assign({}, baseDefaults.headers || {}, cfg.headers || {});
      let body = null;
      if (cfg.data !== undefined && cfg.data !== null) {
        if (typeof cfg.data === "string") {
          body = cfg.data;
        } else {
          body = JSON.stringify(cfg.data);
          if (!headers["Content-Type"] && !headers["content-type"]) {
            headers["Content-Type"] = "application/json";
          }
        }
      }
      return nativeHttp({
        url: fullUrl,
        method: (cfg.method || "GET").toUpperCase(),
        headers: headers,
        body: body,
        timeoutMs: cfg.timeout || baseDefaults.timeout || 15000,
        followMax: cfg.maxRedirects !== undefined ? cfg.maxRedirects : 5,
        responseType: cfg.responseType || "json"
      }).then(function (resp) {
        let data = resp.body;
        if ((cfg.responseType || "json") !== "text" && typeof data === "string") {
          try { data = JSON.parse(data); } catch (_) {}
        }
        return {
          data: data,
          status: resp.statusCode,
          statusText: String(resp.statusCode),
          headers: resp.headers || {},
          config: cfg
        };
      });
    }
    axiosInstance.request = axiosInstance;
    axiosInstance.get = function (url, cfg) { return axiosInstance(Object.assign({}, cfg || {}, { url: url, method: "GET" })); };
    axiosInstance.post = function (url, data, cfg) { return axiosInstance(Object.assign({}, cfg || {}, { url: url, method: "POST", data: data })); };
    axiosInstance.create = function (d) { return createAxios(Object.assign({}, baseDefaults, d || {})); };
    axiosInstance.default = axiosInstance;
    return axiosInstance;
  }
  const axios = createAxios();

  // --- CommonJS require ---
  const modules = {
    axios: axios,
    "crypto-js": CryptoJS,
    dayjs: dayjs,
    qs: qs,
    he: he,
    cheerio: cheerio,
    buffer: { Buffer: MiniBuffer },
    crypto: {
      createHash: function (alg) {
        let acc = "";
        return {
          update: function (chunk) { acc += String(chunk); return this; },
          digest: function (enc) {
            const hex = callNativeCrypto(String(alg).toLowerCase(), { text: acc });
            return enc === "base64" ? MiniBuffer.from(hex, "hex").toString("base64") : hex;
          }
        };
      }
    }
  };

  globalObj.__require = function (name) {
    if (Object.prototype.hasOwnProperty.call(modules, name)) {
      return modules[name];
    }
    throw new Error("Unsupported module in sandbox: " + name);
  };
})();
