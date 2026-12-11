(function () {
  "use strict";
  const globalObj = typeof globalThis !== "undefined" ? globalThis : this;
  let loadedPlugin = null;

  globalObj.__loadMusicFreePlugin = function (code) {
    const mod = { exports: {} };
    const env = {
      os: "ios",
      getUserVariables: function () {
        if (typeof globalObj.__nativeGetUserVariables !== "function") return {};
        try {
          return JSON.parse(globalObj.__nativeGetUserVariables() || "{}");
        } catch (_) {
          return {};
        }
      }
    };
    globalObj.env = env;
    const fn = new Function("exports", "require", "module", "env", code);
    fn(mod.exports, globalObj.__require, mod, env);
    const exported = mod.exports && mod.exports.default ? mod.exports.default : mod.exports;
    if (!exported || typeof exported !== "object") {
      throw new Error("MusicFree plugin did not export an object");
    }
    if (!exported.platform || typeof exported.platform !== "string") {
      throw new Error("MusicFree plugin missing platform string");
    }
    const supported = [
      "search",
      "getMediaSource",
      "getLyric",
      "importMusicSheet",
      "getMusicSheetInfo",
      "getTopLists",
      "getTopListDetail",
      "getRecommendSheetsByTag"
    ];
    const hasAny = supported.some(function (m) { return typeof exported[m] === "function"; });
    if (!hasAny) {
      throw new Error("MusicFree plugin exports no supported methods");
    }
    loadedPlugin = exported;
    const userVars = Array.isArray(exported.userVariables)
      ? exported.userVariables.filter(function (v) { return v && typeof v.key === "string"; }).map(function (v) {
          return { key: v.key, name: v.name || null, hint: v.hint || null };
        })
      : [];
    return JSON.stringify({
      platform: exported.platform,
      version: exported.version ? String(exported.version) : "0.0.0",
      author: exported.author ? String(exported.author) : null,
      description: exported.description ? String(exported.description) : null,
      userVariables: userVars,
      capabilities: supported.filter(function (m) { return typeof exported[m] === "function"; })
    });
  };

  globalObj.__mfInvoke = function (callId, method, argsJson) {
    function finish(payload) {
      if (typeof globalObj.__hostResolveCall === "function") {
        globalObj.__hostResolveCall(callId, JSON.stringify(payload));
      }
    }
    try {
      if (!loadedPlugin || typeof loadedPlugin[method] !== "function") {
        finish({ ok: false, error: "Method not supported: " + method, code: "UNSUPPORTED" });
        return;
      }
      const args = JSON.parse(argsJson || "[]");
      Promise.resolve(loadedPlugin[method].apply(loadedPlugin, args))
        .then(function (res) { finish({ ok: true, value: res === undefined ? null : res }); })
        .catch(function (err) { finish({ ok: false, error: (err && err.message) ? err.message : String(err) }); });
    } catch (err) {
      finish({ ok: false, error: (err && err.message) ? err.message : String(err) });
    }
  };
})();
