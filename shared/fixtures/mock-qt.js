(function () {
  const PLUGIN_INFO = JSON.stringify({
    uid: "mock-qt-uid",
    name: "MockQTSource",
    version: "1.5.0",
    description: "Mock QT plugin",
    support: ["tx", "wy"]
  });

  async function getMusicUrl(source, id, quality) {
    const raw = await customFetch(`https://mock.qt.test/url?source=${source}&id=${id}&quality=${quality}`, {
      method: "GET",
      headers: { "User-Agent": "CeruMusic-Plugin/v1" }
    });
    const data = JSON.parse(raw);
    if (!data.url) throw new Error(data.message || "qt resolve failed");
    return data.url;
  }

  globalThis.MusicPlugin = { info: PLUGIN_INFO, getMusicUrl };
})();
