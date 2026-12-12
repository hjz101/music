(function () {
  "use strict";
  const globalObj = typeof globalThis !== "undefined" ? globalThis : this;

  let loadedManifest = null;
  const registeredProviders = Object.create(null);
  const registeredProviderOrder = [];
  const memoryStorage = Object.create(null);
  const registeredActions = Object.create(null);
  const eventListeners = Object.create(null);

  function serializeQuery(query) {
    if (!query || typeof query !== "object") return "";
    const parts = [];
    const keys = Object.keys(query);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const v = query[k];
      if (v === undefined || v === null) continue;
      if (Array.isArray(v)) {
        for (let j = 0; j < v.length; j++) {
          if (v[j] !== undefined && v[j] !== null) {
            parts.push(encodeURIComponent(k) + "=" + encodeURIComponent(String(v[j])));
          }
        }
      } else {
        parts.push(encodeURIComponent(k) + "=" + encodeURIComponent(String(v)));
      }
    }
    return parts.join("&");
  }

  function resolveURL(inputUrl, baseURL, query) {
    let url = String(inputUrl || "");
    if (baseURL && !/^https?:\/\//i.test(url)) {
      const base = String(baseURL).replace(/\/+$/, "");
      const rel = url.replace(/^\/+/, "");
      url = rel ? base + "/" + rel : base;
    }
    const qs = serializeQuery(query);
    if (qs) {
      url += (url.indexOf("?") >= 0 ? "&" : "?") + qs;
    }
    return url;
  }

  function parseMaybeJSON(text) {
    if (typeof text !== "string") return text;
    const trimmed = text.trim();
    if (!trimmed) return text;
    if (trimmed[0] === "{" || trimmed[0] === "[") {
      try {
        return JSON.parse(trimmed);
      } catch (_) {
        return text;
      }
    }
    return text;
  }

  function rawHttpRequest(options) {
    const opts = options || {};
    const url = resolveURL(opts.url, opts.baseURL, opts.query || opts.params);
    const method = String(opts.method || "GET").toUpperCase();
    const headers = Object.assign({}, opts.headers || {});
    let body = null;
    if (opts.json !== undefined && opts.json !== null) {
      body = typeof opts.json === "string" ? opts.json : JSON.stringify(opts.json);
      if (!headers["Content-Type"] && !headers["content-type"]) {
        headers["Content-Type"] = "application/json";
      }
    } else if (opts.body !== undefined && opts.body !== null) {
      if (typeof opts.body === "string") {
        body = opts.body;
      } else if (typeof opts.body === "object") {
        body = JSON.stringify(opts.body);
        if (!headers["Content-Type"] && !headers["content-type"]) {
          headers["Content-Type"] = "application/json";
        }
      } else {
        body = String(opts.body);
      }
    } else if (opts.data !== undefined && opts.data !== null) {
      if (typeof opts.data === "string") {
        body = opts.data;
      } else {
        body = JSON.stringify(opts.data);
        if (!headers["Content-Type"] && !headers["content-type"]) {
          headers["Content-Type"] = "application/json";
        }
      }
    }

    return globalObj.__nativeHttp({
      url: url,
      method: method,
      headers: headers,
      body: body,
      timeoutMs: opts.timeoutMs || opts.timeout || 15000,
      followMax: opts.followMax !== undefined ? opts.followMax : 5,
      responseType: "text"
    }).then(function (resp) {
      const status = resp.statusCode || 0;
      const text = typeof resp.body === "string" ? resp.body : "";
      const parsed = opts.responseType === "text" ? text : parseMaybeJSON(text);
      return {
        status: status,
        statusCode: status,
        ok: status >= 200 && status < 300,
        headers: resp.headers || {},
        body: text,
        text: text,
        data: parsed
      };
    });
  }

  function createHttpClient(defaults) {
    const baseDefaults = defaults || {};
    function mergeOpts(urlOrOpts, extra) {
      let opts;
      if (typeof urlOrOpts === "string") {
        opts = Object.assign({ url: urlOrOpts }, extra || {});
      } else {
        opts = Object.assign({}, urlOrOpts || {}, extra || {});
      }
      const headers = Object.assign({}, baseDefaults.headers || {}, opts.headers || {});
      return Object.assign({}, baseDefaults, opts, { headers: headers });
    }

    function send(urlOrOpts, extra) {
      const merged = mergeOpts(urlOrOpts, extra);
      const throwErrors = merged.throwHttpErrors !== false;
      return rawHttpRequest(merged).then(function (res) {
        if (throwErrors && !res.ok) {
          const err = new Error("HTTP " + res.status);
          err.status = res.status;
          err.response = res;
          throw err;
        }
        return res;
      });
    }

    return {
      request: send,
      get: function (url, opts) {
        return send(url, Object.assign({}, opts || {}, { method: "GET" })).then(function (r) { return r.data; });
      },
      post: function (url, body, opts) {
        const extra = Object.assign({}, opts || {}, { method: "POST" });
        if (body !== undefined && extra.body === undefined && extra.json === undefined) {
          extra.body = body;
        }
        return send(url, extra).then(function (r) { return r.data; });
      },
      put: function (url, body, opts) {
        const extra = Object.assign({}, opts || {}, { method: "PUT" });
        if (body !== undefined && extra.body === undefined && extra.json === undefined) {
          extra.body = body;
        }
        return send(url, extra).then(function (r) { return r.data; });
      },
      delete: function (url, opts) {
        return send(url, Object.assign({}, opts || {}, { method: "DELETE" })).then(function (r) { return r.data; });
      },
      authorize: function () {
        return Promise.resolve({ status: "granted" });
      }
    };
  }

  function createOperation(timeoutMs) {
    return {
      signal: {
        aborted: false,
        throwIfAborted: function () {},
        addEventListener: function () {},
        removeEventListener: function () {}
      },
      userIntent: "user",
      deadlineMs: Date.now() + (timeoutMs || 15000)
    };
  }

  function buildContext(manifest, resources) {
    const pluginId = (manifest && manifest.id) ? String(manifest.id) : "local.cr3";
    const pluginConfig = Object.assign({}, (manifest && manifest.config) || {});

    const cryptoJs = globalObj.__require ? globalObj.__require("crypto-js") : null;
    const cryptoApi = {
      md5: function (input) {
        if (cryptoJs) return cryptoJs.MD5(String(input)).toString();
        return "";
      },
      sha1: function (input) {
        if (cryptoJs) return cryptoJs.SHA1(String(input)).toString();
        return "";
      },
      sha256: function (input) {
        if (cryptoJs) return cryptoJs.SHA256(String(input)).toString();
        return "";
      },
      hmacSha256: function (input, key) {
        if (cryptoJs) return cryptoJs.HmacSHA256(String(input), String(key)).toString();
        return "";
      },
      base64Encode: function (input) {
        return globalObj.Buffer ? globalObj.Buffer.from(String(input), "utf8").toString("base64") : "";
      },
      base64Decode: function (input) {
        return globalObj.Buffer ? globalObj.Buffer.from(String(input), "base64").toString("utf8") : "";
      },
      randomBytes: function (len) {
        const out = new Uint8Array(Math.max(0, Number(len) || 0));
        for (let i = 0; i < out.length; i++) {
          out[i] = Math.floor(Math.random() * 256);
        }
        return out;
      }
    };

    const httpApi = {
      request: rawHttpRequest,
      create: createHttpClient,
      get: function (url, opts) {
        return createHttpClient({}).get(url, opts);
      },
      post: function (url, body, opts) {
        return createHttpClient({}).post(url, body, opts);
      }
    };

    return {
      plugin: {
        id: pluginId,
        name: (manifest && manifest.name) ? String(manifest.name) : pluginId,
        version: (manifest && manifest.version) ? String(manifest.version) : "1.0.0",
        manifest: manifest || {}
      },
      config: {
        get: function (key) {
          if (key === undefined) return Object.assign({}, pluginConfig);
          return pluginConfig[key];
        },
        set: function (key, value) {
          if (typeof key === "object" && key !== null) {
            Object.assign(pluginConfig, key);
          } else {
            pluginConfig[key] = value;
          }
          return Promise.resolve();
        },
        watch: function () { return { dispose: function () {} }; }
      },
      storage: {
        get: function (key) { return Promise.resolve(memoryStorage[key]); },
        set: function (key, val) { memoryStorage[key] = val; return Promise.resolve(); },
        delete: function (key) { delete memoryStorage[key]; return Promise.resolve(); },
        clear: function () {
          Object.keys(memoryStorage).forEach(function (k) { delete memoryStorage[k]; });
          return Promise.resolve();
        },
        keys: function () { return Promise.resolve(Object.keys(memoryStorage)); }
      },
      permissions: {
        query: function () { return Promise.resolve({ status: "granted" }); },
        request: function () { return Promise.resolve({ status: "granted" }); },
        requestGroup: function (req) {
          const grants = {};
          const keys = (req && Array.isArray(req.keys)) ? req.keys : [];
          for (let i = 0; i < keys.length; i++) grants[keys[i]] = { status: "granted" };
          return Promise.resolve({ status: "granted", grants: grants });
        },
        revoke: function () { return Promise.resolve(); }
      },
      http: httpApi,
      net: httpApi,
      providers: {
        register: function (providerId, providerImpl) {
          if (!providerId || !providerImpl) return { dispose: function () {} };
          const id = String(providerId);
          if (!registeredProviders[id]) {
            registeredProviderOrder.push(id);
          }
          registeredProviders[id] = providerImpl;
          return {
            dispose: function () {
              delete registeredProviders[id];
            }
          };
        }
      },
      playback: {
        success: function (payload) {
          return Object.assign({ ok: true }, payload || {});
        },
        failure: function (error) {
          return { ok: false, error: error || { code: "INTERNAL", message: "Playback failed" } };
        }
      },
      crypto: cryptoApi,
      log: {
        debug: function () { globalObj.console.debug.apply(globalObj.console, arguments); },
        info: function () { globalObj.console.info.apply(globalObj.console, arguments); },
        warn: function () { globalObj.console.warn.apply(globalObj.console, arguments); },
        error: function () { globalObj.console.error.apply(globalObj.console, arguments); }
      },
      actions: {
        register: function (id, handler) {
          registeredActions[String(id)] = handler;
          return { dispose: function () { delete registeredActions[String(id)]; } };
        }
      },
      events: {
        on: function (name, fn) {
          const k = String(name);
          if (!eventListeners[k]) eventListeners[k] = [];
          eventListeners[k].push(fn);
          return { dispose: function () {} };
        },
        emit: function () {}
      },
      hooks: {
        on: function () { return { dispose: function () {} }; }
      },
      lifecycle: {
        onDispose: function () { return { dispose: function () {} }; },
        onUnload: function () { return { dispose: function () {} }; }
      },
      effects: {
        add: function (d) { return d; }
      },
      ui: {
        notify: function () { return Promise.resolve(); },
        setState: function () { return Promise.resolve(); },
        views: { setState: function () { return Promise.resolve(); } },
        pages: { open: function () { return Promise.resolve(); }, close: function () { return Promise.resolve(); } },
        dialogs: { alert: function () { return Promise.resolve(); }, confirm: function () { return Promise.resolve(true); } },
        progress: { start: function () { return { update: function () {}, finish: function () {} }; } }
      },
      playlistImporters: {
        register: function () { return { dispose: function () {} }; }
      },
      lyricConverters: {
        register: function () { return { dispose: function () {} }; }
      },
      services: {
        register: function () { return { dispose: function () {} }; }
      },
      accounts: {
        register: function () { return { dispose: function () {} }; },
        current: function () { return Promise.resolve(null); },
        reportExpired: function () { return Promise.resolve(); }
      },
      credentials: {
        get: function () { return Promise.resolve(null); }
      },
      resources: {
        get: function (id) {
          const map = resources || {};
          return Promise.resolve(map[id] !== undefined ? map[id] : null);
        },
        readText: function (id) {
          const map = resources || {};
          return Promise.resolve(typeof map[id] === "string" ? map[id] : "");
        }
      },
      streams: {
        registerTransform: function () { return { dispose: function () {} }; }
      },
      server: {
        serve: function () {
          return Promise.reject(new Error("Local HTTP server (ctx.server.serve) is not supported in mobile host"));
        }
      },
      wasm: {
        instantiate: function () {
          return Promise.reject(new Error("WASM runtime (ctx.wasm) is not supported in mobile host"));
        }
      },
      capabilities: {
        get: function (name) {
          const supported = name === "http" || name === "providers" || name === "storage" || name === "crypto";
          return { available: supported, methods: [] };
        },
        list: function () {
          return ["http", "providers", "storage", "crypto"];
        }
      },
      app: {
        getInfo: function () {
          return { name: "MusicApp", version: "1.0.0", platform: "ios", hostApi: "3.0.0" };
        }
      }
    };
  }

  function inspectRegisteredProviders(manifest) {
    const declaredList = [];
    if (manifest && manifest.contributes && Array.isArray(manifest.contributes.providers)) {
      Array.prototype.push.apply(declaredList, manifest.contributes.providers);
    }
    if (manifest && manifest.provides && Array.isArray(manifest.provides.providers)) {
      Array.prototype.push.apply(declaredList, manifest.provides.providers);
    }
    const declaredById = Object.create(null);
    for (let i = 0; i < declaredList.length; i++) {
      const p = declaredList[i];
      if (p && p.id) declaredById[String(p.id)] = p;
    }

    const out = [];
    for (let i = 0; i < registeredProviderOrder.length; i++) {
      const id = registeredProviderOrder[i];
      const impl = registeredProviders[id];
      if (!impl) continue;
      const decl = declaredById[id] || {};
      const caps = [];
      if (impl.tracks && typeof impl.tracks.search === "function") caps.push("search");
      if (impl.tracks && typeof impl.tracks.resolve === "function") caps.push("resolveMedia");
      if (impl.tracks && typeof impl.tracks.lyrics === "function") caps.push("lyric");
      if (impl.playlists && typeof impl.playlists.search === "function") caps.push("searchSheets");
      if (impl.playlists && typeof impl.playlists.get === "function") caps.push("sheetDetail");
      if (impl.playlists && typeof impl.playlists.list === "function") caps.push("recommendSheets");
      if (impl.charts && typeof impl.charts.list === "function" && typeof impl.charts.getTracks === "function") caps.push("topList");
      out.push({
        id: id,
        name: decl.name ? String(decl.name) : id,
        qualities: Array.isArray(decl.qualities) ? decl.qualities.map(String) : ["128k", "320k", "flac"],
        capabilities: caps
      });
    }
    return out;
  }

  globalObj.__loadCR3Plugin = function (callId, code) {
    function finish(payload) {
      if (typeof globalObj.__hostResolveCall === "function") {
        globalObj.__hostResolveCall(callId, JSON.stringify(payload));
      }
    }
    try {
      const mod = { exports: {} };
      const fn = new Function("exports", "require", "module", code);
      fn(mod.exports, globalObj.__require, mod);
      const exported = mod.exports || {};
      const manifest = exported.manifest || (exported.default && exported.default.manifest) || null;
      if (!manifest || typeof manifest !== "object") {
        finish({ ok: false, error: "CR3 插件缺少 exports.manifest" });
        return;
      }
      loadedManifest = manifest;

      let activateFn = null;
      if (typeof exported.activate === "function") {
        activateFn = exported.activate;
      } else if (typeof exported.default === "function") {
        activateFn = exported.default;
      } else if (exported.default && typeof exported.default.activate === "function") {
        activateFn = exported.default.activate;
      } else if (exported.entries && typeof exported.entries === "object") {
        const entryKey = manifest.modules && manifest.modules.logic && manifest.modules.logic.entry
          ? manifest.modules.logic.entry
          : "logic.main";
        const entryVal = exported.entries[entryKey];
        if (typeof entryVal === "function") {
          activateFn = entryVal;
        } else if (entryVal && typeof entryVal.activate === "function") {
          activateFn = entryVal.activate;
        } else if (entryVal && typeof entryVal.default === "function") {
          activateFn = entryVal.default;
        }
      }

      if (typeof activateFn !== "function") {
        finish({ ok: false, error: "CR3 插件缺少可执行入口（activate）" });
        return;
      }

      const ctx = buildContext(manifest, exported.resources || {});
      Promise.resolve(activateFn(ctx))
        .then(function () {
          const providers = inspectRegisteredProviders(manifest);
          finish({
            ok: true,
            value: {
              id: manifest.id ? String(manifest.id) : "local.cr3",
              name: manifest.name ? String(manifest.name) : (manifest.id ? String(manifest.id) : "CR3 插件"),
              version: manifest.version ? String(manifest.version) : "1.0.0",
              author: manifest.author ? String(manifest.author) : (manifest.publisher ? String(manifest.publisher) : null),
              description: manifest.description ? String(manifest.description) : null,
              providers: providers
            }
          });
        })
        .catch(function (err) {
          finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
        });
    } catch (err) {
      finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
    }
  };

  globalObj.__cr3Invoke = function (callId, providerId, group, method, argsJson) {
    function finish(payload) {
      if (typeof globalObj.__hostResolveCall === "function") {
        globalObj.__hostResolveCall(callId, JSON.stringify(payload));
      }
    }
    try {
      const provider = registeredProviders[String(providerId)];
      if (!provider) {
        finish({ ok: false, error: "Provider not found: " + providerId, code: "UNSUPPORTED" });
        return;
      }
      const targetGroup = group ? provider[group] : provider;
      if (!targetGroup || typeof targetGroup[method] !== "function") {
        finish({ ok: false, error: "Method not supported: " + group + "." + method, code: "UNSUPPORTED" });
        return;
      }
      const args = JSON.parse(argsJson || "[]");
      args.push(createOperation(15000));
      Promise.resolve(targetGroup[method].apply(targetGroup, args))
        .then(function (res) {
          finish({ ok: true, value: res === undefined ? null : res });
        })
        .catch(function (err) {
          finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
        });
    } catch (err) {
      finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
    }
  };
})();
