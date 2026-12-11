/*
 * FlowGet - Douyin hidden-page resolver.
 * Ported from YunX (云析) DouyinParser.kt / HeadlessWebView.kt
 * Copyright (C) 2026 CYQawa ; HarmonyOS port (C) 2026 FlowGet contributors
 *
 * This file is a derivative of AGPL-3.0 code and is licensed under the
 * GNU Affero General Public License v3.0 or later (NOT CC BY-NC-SA).
 * Upstream: https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/network/video/DouyinParser.kt
 *
 * 做法与安卓版一致：纯 HTTP 拿到的是 JS 挑战页而没有作品数据，所以用一个隐藏的
 * 系统 Web 组件像普通浏览器一样打开 www.douyin.com/{video|note}/{id}，
 * 在文档开始前挂一个 XHR 钩子，取页面自己请求的 aweme/v1/web/aweme/detail 响应，
 * 再兜底读 SSR (#RENDER_DATA) 与 DOM 作品图。不伪造签名、不调用私有接口。
 */

export const DOUYIN_UA_DESKTOP =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
export const DOUYIN_UA_MEDIA =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
export const DOUYIN_REFERER = 'https://www.douyin.com/';
export const DOUYIN_TIMEOUT_MS = 40000;

/** 文档开始前注入：把页面自己发出的作品详情响应原文存到 window.__fgAwemeDetail */
export const DOUYIN_HOOK_JS = `
(function () {
  try {
    if (window.__fgDetailHookInstalled) return;
    window.__fgDetailHookInstalled = true;
    var rawOpen = XMLHttpRequest.prototype.open;
    var rawSend = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      try { this.__fgUrl = String(url || ''); } catch (e) { this.__fgUrl = ''; }
      return rawOpen.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function () {
      var xhr = this;
      try {
        xhr.addEventListener('load', function () {
          try {
            var url = xhr.__fgUrl || '';
            if (url.indexOf('aweme/v1/web/aweme/detail') < 0) return;
            if (xhr.status !== 200) return;
            var text = '';
            try { text = xhr.responseText || ''; } catch (e) { text = ''; }
            if (!text) {
              try { var r = xhr.response; if (r) text = (typeof r === 'string') ? r : JSON.stringify(r); } catch (e) { text = ''; }
            }
            if (text) window.__fgAwemeDetail = text;
          } catch (e) {}
        });
      } catch (e) {}
      return rawSend.apply(this, arguments);
    };
    if (typeof window.fetch === 'function') {
      var rawFetch = window.fetch;
      window.fetch = function (input) {
        var u = '';
        try { u = typeof input === 'string' ? input : String((input && input.url) || ''); } catch (e) {}
        var p = rawFetch.apply(this, arguments);
        if (u.indexOf('aweme/v1/web/aweme/detail') >= 0 && p && typeof p.then === 'function') {
          p.then(function (resp) {
            try {
              if (!resp || resp.status !== 200 || typeof resp.clone !== 'function') return;
              resp.clone().text().then(function (text) {
                if (text) window.__fgAwemeDetail = text;
              }).catch(function () {});
            } catch (e) {}
          }).catch(function () {});
        }
        return p;
      };
    }
  } catch (e) {}
})();
`;

/** 就绪：拿到 XHR/fetch 详情，或 SSR #RENDER_DATA 已有作品详情，或 DOM 作品图/视频就绪 */
export const DOUYIN_READY_JS = `
(function () {
  function isWorkImage(s) {
    if (!s || s.indexOf('douyinpic.com') < 0) return false;
    if (s.indexOf('WEBPC_RELATED') >= 0) return false;
    return s.indexOf('biz_tag=aweme_images') >= 0 || s.indexOf('tplv-dy-aweme-images') >= 0;
  }
  function findWork(obj, depth) {
    if (!obj || typeof obj !== 'object' || depth > 6) return null;
    if (obj.videoDetail && typeof obj.videoDetail === 'object' && (obj.videoDetail.video || (obj.videoDetail.images && obj.videoDetail.images.length))) return obj.videoDetail;
    if (obj.aweme_detail && typeof obj.aweme_detail === 'object') return obj.aweme_detail;
    if ((obj.awemeId || obj.aweme_id) && (obj.video || (obj.images && obj.images.length))) return obj;
    if (Array.isArray(obj)) {
      for (var i = 0; i < obj.length && i < 20; i++) {
        var r = findWork(obj[i], depth + 1);
        if (r) return r;
      }
      return null;
    }
    for (var k in obj) {
      if (!Object.prototype.hasOwnProperty.call(obj, k)) continue;
      var v = obj[k];
      if (v && typeof v === 'object') {
        var res = findWork(v, depth + 1);
        if (res) return res;
      }
    }
    return null;
  }
  var raw = window.__fgAwemeDetail;
  if (typeof raw === 'string' && raw.length > 0) return 'true';
  try {
    var rd = document.querySelector('#RENDER_DATA');
    if (rd && rd.textContent && rd.textContent.length > 20) {
      var parsed = JSON.parse(decodeURIComponent(rd.textContent));
      if (findWork(parsed, 0)) return 'true';
    }
  } catch (e) {}
  try {
    if (window.SSR_RENDER_DATA && findWork(window.SSR_RENDER_DATA, 0)) return 'true';
  } catch (e) {}
  try {
    var vids = document.querySelectorAll('video');
    for (var vi = 0; vi < vids.length; vi++) {
      var vs = vids[vi].currentSrc || vids[vi].src || '';
      if (!vs) { var srcEl = vids[vi].querySelector('source'); if (srcEl) vs = srcEl.src || ''; }
      if (vs && vs.indexOf('douyinvod.com') >= 0) return 'true';
    }
  } catch (e) {}
  var now = Date.now();
  var unique = [];
  var imgs = document.querySelectorAll('img');
  for (var i = 0; i < imgs.length; i++) {
    var src = imgs[i].src || '';
    if (isWorkImage(src) && unique.indexOf(src) < 0) unique.push(src);
  }
  if (unique.length > 0) {
    if (!window.__fgDomFirstSeenAt) {
      window.__fgDomFirstSeenAt = now; window.__fgDomLastCount = unique.length; window.__fgDomStableSince = now;
    } else if (unique.length !== window.__fgDomLastCount) {
      window.__fgDomLastCount = unique.length; window.__fgDomStableSince = now;
    }
    if (now - window.__fgDomStableSince >= 1500 || now - window.__fgDomFirstSeenAt >= 8000) return 'true';
  }
  return 'false';
})()
`;

/** 取数：XHR/fetch 钩子 > SSR (#RENDER_DATA 递归) > DOM。返回 JSON 字符串，只回传必要字段。 */
export const DOUYIN_EXTRACT_JS = `
(function () {
  try {
    function firstUrl(node) {
      if (!node) return '';
      if (typeof node === 'string') return node;
      var list = node.url_list || node.urlList || null;
      if (list && list.length) return String(list[0] || '');
      if (node.length && node[0]) return String(node[0].src || node[0].url || node[0] || '');
      return '';
    }
    function findWork(obj, depth) {
      if (!obj || typeof obj !== 'object' || depth > 6) return null;
      if (obj.videoDetail && typeof obj.videoDetail === 'object' && (obj.videoDetail.video || (obj.videoDetail.images && obj.videoDetail.images.length))) return obj.videoDetail;
      if (obj.aweme_detail && typeof obj.aweme_detail === 'object') return obj.aweme_detail;
      if ((obj.awemeId || obj.aweme_id) && (obj.video || (obj.images && obj.images.length))) return obj;
      if (Array.isArray(obj)) {
        for (var i = 0; i < obj.length && i < 20; i++) {
          var r = findWork(obj[i], depth + 1);
          if (r) return r;
        }
        return null;
      }
      for (var k in obj) {
        if (!Object.prototype.hasOwnProperty.call(obj, k)) continue;
        var v = obj[k];
        if (v && typeof v === 'object') {
          var res = findWork(v, depth + 1);
          if (res) return res;
        }
      }
      return null;
    }
    function hookDetail() {
      var raw = window.__fgAwemeDetail || '';
      if (!raw) return null;
      try {
        var root = JSON.parse(raw);
        return root.aweme_detail || root.awemeDetail || (root.data && root.data.aweme_detail) || findWork(root, 0);
      } catch (e) { return null; }
    }
    function readSsrDetail() {
      var node = document.querySelector('#RENDER_DATA');
      if (node && node.textContent) {
        try {
          var parsed = JSON.parse(decodeURIComponent(node.textContent));
          var w = findWork(parsed, 0);
          if (w) return w;
        } catch (e) {}
      }
      try {
        var ssr = window.SSR_RENDER_DATA;
        if (ssr) {
          var w2 = findWork(ssr, 0);
          if (w2) return w2;
        }
      } catch (e) {}
      return null;
    }
    function imagesFrom(node) {
      if (!node || !node.length) return [];
      var list = [];
      for (var i = 0; i < node.length; i++) {
        var item = node[i];
        if (!item) continue;
        var u = firstUrl(item);
        if (!u && item.display_image) u = firstUrl(item.display_image);
        if (!u && item.owner_watermark_image) u = firstUrl(item.owner_watermark_image);
        if (u) list.push(u);
      }
      return list;
    }
    function domWorkImages() {
      var images = [];
      var all = document.querySelectorAll('img');
      for (var i = 0; i < all.length; i++) {
        var src = all[i].src || '';
        if (src.indexOf('douyinpic') < 0 || src.indexOf('WEBPC_RELATED') >= 0) continue;
        var isWork = src.indexOf('biz_tag=aweme_images') >= 0 || src.indexOf('tplv-dy-aweme-images') >= 0;
        if (isWork && images.indexOf(src) < 0) images.push(src);
      }
      return images;
    }
    function domVideoUrl() {
      var vids = document.querySelectorAll('video');
      for (var i = 0; i < vids.length; i++) {
        var s = vids[i].currentSrc || vids[i].src || '';
        if (!s) { var srcEl = vids[i].querySelector('source'); if (srcEl) s = srcEl.src || ''; }
        if (s && s.indexOf('douyinvod.com') >= 0) return s;
      }
      return '';
    }
    var hooked = hookDetail();
    var ssr = readSsrDetail();
    var images = imagesFrom(ssr && ssr.images);
    if (!images.length) images = imagesFrom(hooked && hooked.images);
    if (!images.length) images = imagesFrom(hooked && hooked.image_post_info && hooked.image_post_info.images);
    if (!images.length && !hooked && !(ssr && ssr.video)) images = domWorkImages();
    var v = (hooked && hooked.video) || (ssr && ssr.video) || null;
    var video = '';
    if (v) {
      video = firstUrl(v.play_addr) || firstUrl(v.playAddr) || firstUrl(v.playApi) || firstUrl(v.play_addr_h264) || firstUrl(v.downloadAddr) || firstUrl(v.download_addr);
      var rates = v.bit_rate || v.bitRateList || null;
      if (!video && rates && rates.length) {
        for (var i = 0; i < rates.length; i++) {
          var c = firstUrl(rates[i].play_addr) || firstUrl(rates[i].playAddr);
          if (c) { video = c; break; }
        }
      }
    }
    if (!video && !images.length) video = domVideoUrl();
    if (video) video = video.replace('/playwm/', '/play/');
    var d = hooked || ssr;
    var id = d ? String(d.aweme_id || d.awemeId || '') : '';
    var title = (d && d.desc) || '';
    if (!title) {
      var pageTitle = document.title || '';
      var tail = pageTitle.lastIndexOf(' - 抖音');
      if (tail > 0) pageTitle = pageTitle.substring(0, tail);
      title = pageTitle;
    }
    return JSON.stringify({ id: id, title: title, video: video, images: images, error: '' });
  } catch (e) {
    return JSON.stringify({ id: '', title: '', video: '', images: [], error: 'js: ' + e });
  }
})()
`;

export const DOUYIN_DIAG_JS = `
(function () {
  try {
    var rd = document.querySelector('#RENDER_DATA');
    var rdKeys = '';
    if (rd && rd.textContent) {
      try { rdKeys = Object.keys(JSON.parse(decodeURIComponent(rd.textContent))).slice(0, 6).join(','); } catch (e) { rdKeys = 'parseErr'; }
    }
    var imgs = document.querySelectorAll('img').length;
    return (location.hostname + location.pathname) + ' | hook=' + (window.__fgAwemeDetail ? '1' : '0') +
      ' | rd=' + (rd && rd.textContent ? rd.textContent.length : 0) + '(' + rdKeys + ') | imgs=' + imgs;
  } catch (e) { return 'diag-err'; }
})()
`;

export class DouyinPayload {
  id: string = '';
  title: string = '';
  video: string = '';
  images: string[] = [];
  error: string = '';
}

/** runJavaScript 可能返回带引号的 JSON 字符串，需要解两层。 */
export function decodePayload(raw: string): DouyinPayload {
  let text = raw.trim();
  if (text.startsWith('"')) text = JSON.parse(text) as string;
  const out = JSON.parse(text) as DouyinPayload;
  if (!out || typeof out !== 'object') throw new Error('抖音页面返回格式异常');
  if (!Array.isArray(out.images)) out.images = [];
  if (typeof out.video !== 'string') out.video = '';
  return out;
}

export function isReady(raw: string | undefined): boolean {
  return raw === 'true' || raw === '"true"';
}

export function normalizeMediaUrl(url: string): string {
  let u = url.trim();
  if (u.startsWith('//')) u = 'https:' + u;
  if (/^http:\/\//i.test(u)) u = 'https://' + u.substring(7);
  return u;
}

/** 清洗标题里的非法文件名字符并截断，与 YunX DownloadPathPolicy.sanitizeName 一致。 */
export function safeTitle(title: string, fallback: string): string {
  let cleaned = title.replace(/[\\/:*?"<>|\x00-\x1f\x7f]/g, '_').replace(/\.+$/g, '').trim();
  if (cleaned.length > 80) cleaned = cleaned.substring(0, 80).replace(/\.+$/g, '').trim();
  if (!cleaned || cleaned === '.' || cleaned === '..' || /^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)/i.test(cleaned)) {
    return fallback;
  }
  return cleaned;
}

// 隐藏网页由 UI 层持有（系统 Web 组件必须挂在组件树上），解析层通过此桥调用。
export type PageExtractor = (pageUrl: string) => Promise<string>;
let extractor: PageExtractor | undefined = undefined;
export function setDouyinExtractor(f: PageExtractor | undefined): void { extractor = f; }
export function douyinExtractor(): PageExtractor | undefined { return extractor; }
