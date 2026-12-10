/*!
 * @name MockLXSource
 * @description Mock LX Music source for unit tests
 * @version 2.1.0
 * @author Tester
 */
const { EVENT_NAMES, request, on, send } = globalThis.lx;

const httpFetch = (url, options = { method: "GET" }) =>
  new Promise((resolve, reject) => {
    request(url, options, (err, resp) => {
      if (err) return reject(err);
      resolve(resp);
    });
  });

on(EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== "musicUrl") throw new Error("unsupported action");
  const songId = info.musicInfo.hash || info.musicInfo.songmid || info.musicInfo.id;
  const resp = await httpFetch(`https://mock.lx.test/url?source=${source}&songId=${songId}&quality=${info.type}`, {
    method: "GET",
    headers: { "X-API-Key": "CERU_KEY-TEST-SECRET" }
  });
  const body = typeof resp.body === "string" ? JSON.parse(resp.body) : resp.body;
  if (!body || (body.code !== 200 && body.code !== 0) || !body.url) {
    throw new Error((body && body.message) || "lx resolve failed");
  }
  return body.url;
});

send(EVENT_NAMES.inited, {
  status: true,
  sources: {
    tx: { name: "tx", type: "music", actions: ["musicUrl"], qualitys: ["128k", "320k", "flac"] },
    wy: { name: "wy", type: "music", actions: ["musicUrl"], qualitys: ["128k", "320k"] }
  }
});
