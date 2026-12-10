const axios = require("axios");

module.exports = {
  platform: "QQ音乐",
  version: "1.0.0",
  author: "Fixture",
  description: "Mock MusicFree plugin for tests",
  userVariables: [
    { key: "apiToken", name: "API Token", hint: "Enter token" }
  ],
  async search(query, page, type) {
    const vars = env.getUserVariables();
    console.log("search called", "url=https://a.com?key=MYSECRET", "CERU_KEY-9999");
    if (type === "sheet") {
      const res = await axios.get("https://mock.musicfree.test/sheets", {
        params: { q: query, page: page }
      });
      return {
        isEnd: Boolean(res.data.isEnd),
        data: res.data.items
      };
    }
    const res = await axios.get("https://mock.musicfree.test/search", {
      params: { q: query, page: page, type: type },
      headers: { "X-User-Token": vars.apiToken || "" }
    });
    return {
      isEnd: true,
      data: res.data.items
    };
  },
  async getMusicSheetInfo(sheetItem, page) {
    const res = await axios.get("https://mock.musicfree.test/sheet-detail", {
      params: { id: sheetItem.id, page: page }
    });
    return {
      isEnd: Boolean(res.data.isEnd),
      sheetItem: res.data.sheetItem || sheetItem,
      musicList: res.data.musicList || []
    };
  },
  async importMusicSheet(urlLike) {
    const res = await axios.get("https://mock.musicfree.test/import-sheet", {
      params: { url: urlLike }
    });
    return res.data;
  },
  async getMediaSource(musicItem, quality) {
    const res = await axios.get("https://mock.musicfree.test/media", {
      params: { id: musicItem.id, quality: quality }
    });
    return {
      url: res.data.url,
      headers: { Referer: "https://mock.musicfree.test/" }
    };
  },
  async getLyric(musicItem) {
    return {
      lyric: "[00:01.00]Hello world",
      tlyric: "[00:01.00]你好世界"
    };
  }
};
