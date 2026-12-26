import { DouyinStream } from '../core/VideoPage';
/*
 * FlowGet - Douyin hidden-page resolver.
 * Ported from YunX (云析) DouyinParser.kt / HeadlessWebView.kt
 * Copyright (C) 2026 CYQawa ; HarmonyOS port (C) 2026 FlowGet contributors
 *
 * This file is a derivative of AGPL-3.0 code and is licensed under the
 * GNU Affero General Public License v3.0 or later (NOT CC BY-NC-SA).
 * Upstream: https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/network/video/DouyinParser.kt
 *
 * 做法与安卓版一致：使用挂载在界面树上的隐藏系统 ArkWeb 组件（保持原生一致的 UA 与 Client Hints，
 * 不伪造冲突指纹），在文档开始前挂载 XHR/fetch 钩子捕获页面自身发出的详情接口响应
 * （aweme/v1/web/aweme/detail、web/api/v2/aweme/iteminfo、slidesinfo），并同时支持
 * 桌面端 SSR（#RENDER_DATA / window.SSR_RENDER_DATA）、移动端 SSR（window._ROUTER_DATA）
 * 以及 DOM <video>/<source> 与图集轮播节点兜底。
 */

export const DOUYIN_UA_DESKTOP =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
export const DOUYIN_UA_MEDIA =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
export const DOUYIN_REFERER = 'https://www.douyin.com/';
export const IESDOUYIN_REFERER = 'https://www.iesdouyin.com/';
export const DOUYIN_TIMEOUT_MS = 32000;
export const DOUYIN_SWITCH_MOBILE_MS = 8000;

/** 文档开始前注入：捕获页面自己发出的作品详情响应（兼容 PC 端与移动 H5 端三类详情接口）并静音隐藏视频 */
export const DOUYIN_HOOK_JS = `
(function () {
  try {
    if (window.__fgDetailHookInstalled) return;
    window.__fgDetailHookInstalled = true;
    window.__fgHookDiag = 'init';
    function matchApi(url) {
      if (!url) return '';
      if (url.indexOf('aweme/v1/web/aweme/detail') >= 0) return 'detail';
      if (url.indexOf('web/api/v2/aweme/iteminfo') >= 0) return 'iteminfo';
      if (url.indexOf('web/api/v2/aweme/slidesinfo') >= 0) return 'slidesinfo';
      return '';
    }
    function hasWorkPayload(text) {
      if (!text || text.length < 20) return false;
      try {
        var root = JSON.parse(text);
        if (!root || typeof root !== 'object') return false;
        if (root.aweme_detail || root.awemeDetail) return true;
        if (root.data && (root.data.aweme_detail || root.data.awemeDetail)) return true;
        if (Array.isArray(root.item_list) && root.item_list.length > 0) return true;
        if (Array.isArray(root.aweme_details) && root.aweme_details.length > 0) return true;
      } catch (e) {}
      return false;
    }
    function recordPayload(tag, status, text) {
      var len = text ? text.length : 0;
      window.__fgHookDiag = tag + ':' + status + ':' + len;
      if (status === 200 && hasWorkPayload(text)) {
        window.__fgAwemeDetail = text;
        window.__fgHookDiag = tag + ':ok:' + len;
      }
    }
    var rawOpen = XMLHttpRequest.prototype.open;
    var rawSend = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      try { this.__fgUrl = String(url || ''); } catch (e) { this.__fgUrl = ''; }
      return rawOpen.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function () {
      var xhr = this;
      try {
        xhr.addEventListener('readystatechange', function () {
          try {
            if (xhr.readyState !== 4) return;
            var tag = matchApi(xhr.__fgUrl || '');
            if (!tag) return;
            var text = '';
            try { text = xhr.responseText || ''; } catch (e) { text = ''; }
            if (!text) {
              try {
                var r = xhr.response;
                if (r) text = (typeof r === 'string') ? r : JSON.stringify(r);
              } catch (e) { text = ''; }
            }
            recordPayload(tag, xhr.status, text);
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
        var tag = matchApi(u);
        var p = rawFetch.apply(this, arguments);
        if (tag && p && typeof p.then === 'function') {
          p.then(function (resp) {
            try {
              if (!resp || typeof resp.clone !== 'function') return;
              var st = resp.status || 0;
              resp.clone().text().then(function (text) {
                recordPayload(tag, st, text || '');
              }).catch(function () {
                recordPayload(tag, st, '');
              });
            } catch (e) {}
          }).catch(function () {});
        }
        return p;
      };
    }
  } catch (e) {}
})();
`;

const DOUYIN_SHARED_HELPERS_JS = `
  function muteAllVideos() {
    try {
      var vs = document.querySelectorAll('video');
      for (var i = 0; i < vs.length; i++) {
        vs[i].muted = true;
        vs[i].defaultMuted = true;
        try { vs[i].volume = 0; } catch (e) {}
      }
    } catch (e) {}
  }
  function pageTargetId() {
    try {
      var m = /\\/(?:video|note|slides)\\/([0-9]{10,24})/.exec(location.pathname || '');
      if (m && m[1]) return m[1];
      var q = /[?&]modal_id=([0-9]{10,24})/.exec(location.search || '');
      if (q && q[1]) return q[1];
    } catch (e) {}
    return '';
  }
  function isWorkImage(s) {
    if (!s || s.indexOf('douyinpic') < 0) return false;
    if (s.indexOf('WEBPC_RELATED') >= 0) return false;
    return s.indexOf('biz_tag=aweme_images') >= 0 || s.indexOf('tplv-dy-aweme-images') >= 0 || s.indexOf('PackSourceEnum_AWEME_DETAIL') >= 0;
  }
  function isWorkVideoUrl(s) {
    if (!s || typeof s !== 'string') return false;
    var u = s.trim();
    if (!u || u.indexOf('blob:') === 0 || u.indexOf('data:') === 0) return false;
    if (u.indexOf('http://') !== 0 && u.indexOf('https://') !== 0 && u.indexOf('//') !== 0) return false;
    if (u.indexOf('douyinstatic.com') >= 0 || u.indexOf('bytescm.com') >= 0 || u.indexOf('bytegoofy.com') >= 0 || u.indexOf('ibytedtos.com') >= 0 || u.indexOf('ttwstatic.com') >= 0) return false;
    if (u.indexOf('/aweme/v1/play') >= 0) return true;
    var isCdn = u.indexOf('douyinvod.com') >= 0 || u.indexOf('zjcdn.com') >= 0 || u.indexOf('bytecdn.cn') >= 0 || u.indexOf('amemv.com') >= 0 || u.indexOf('toutiaovod.com') >= 0 || u.indexOf('bdxiguavod.com') >= 0;
    if (!isCdn) return false;
    return u.indexOf('.mp3') < 0 && u.indexOf('.m4a') < 0 && u.indexOf('obj/tos-cn-ve-2774') < 0;
  }
  function hasMediaFields(w) {
    if (!w || typeof w !== 'object') return false;
    if (w.images && w.images.length > 0) return true;
    if (w.image_post_info && w.image_post_info.images && w.image_post_info.images.length > 0) return true;
    var v = w.video;
    if (v && typeof v === 'object') {
      if (v.play_addr || v.playAddr || v.playApi || v.play_addr_h264 || v.downloadAddr || v.download_addr || (v.bit_rate && v.bit_rate.length) || (v.bitRateList && v.bitRateList.length)) {
        return true;
      }
    }
    return false;
  }
  function extractRouterWork(router, targetId) {
    if (!router || !router.loaderData || typeof router.loaderData !== 'object') return null;
    var ld = router.loaderData;
    var fallback = null;
    for (var k in ld) {
      if (!Object.prototype.hasOwnProperty.call(ld, k)) continue;
      var page = ld[k];
      if (!page || typeof page !== 'object') continue;
      var res = page.videoInfoRes || page.video_info_res;
      var list = res && (res.item_list || res.itemList);
      if (Array.isArray(list) && list.length > 0) {
        for (var i = 0; i < list.length; i++) {
          var it = list[i];
          if (!hasMediaFields(it)) continue;
          var wid = String(it.aweme_id || it.awemeId || '');
          if (targetId && wid === targetId) return it;
          if (!fallback) fallback = it;
        }
      }
    }
    return fallback;
  }
  function findWork(obj, depth, targetId) {
    if (!obj || typeof obj !== 'object' || depth > 6) return null;
    if (obj.app && obj.app.videoDetail && hasMediaFields(obj.app.videoDetail)) {
      var vd = obj.app.videoDetail;
      var vdId = String(vd.awemeId || vd.aweme_id || '');
      if (!targetId || !vdId || vdId === targetId) return vd;
    }
    if (obj.videoDetail && hasMediaFields(obj.videoDetail)) {
      var vd2 = obj.videoDetail;
      var vd2Id = String(vd2.awemeId || vd2.aweme_id || '');
      if (!targetId || !vd2Id || vd2Id === targetId) return vd2;
    }
    if (obj.aweme_detail && hasMediaFields(obj.aweme_detail)) return obj.aweme_detail;
    if (obj.awemeDetail && hasMediaFields(obj.awemeDetail)) return obj.awemeDetail;
    if ((obj.awemeId || obj.aweme_id) && hasMediaFields(obj)) {
      var oid = String(obj.awemeId || obj.aweme_id || '');
      if (!targetId || oid === targetId) return obj;
    }
    if (Array.isArray(obj)) {
      for (var i = 0; i < obj.length && i < 25; i++) {
        var r = findWork(obj[i], depth + 1, targetId);
        if (r) return r;
      }
      return null;
    }
    for (var k in obj) {
      if (!Object.prototype.hasOwnProperty.call(obj, k)) continue;
      if (k === 'abTestData' || k === 'recommendList' || k === 'relatedVideo') continue;
      var v = obj[k];
      if (v && typeof v === 'object') {
        var res = findWork(v, depth + 1, targetId);
        if (res) return res;
      }
    }
    return null;
  }
  function readHookWork(targetId) {
    var raw = window.__fgAwemeDetail || '';
    if (!raw) return null;
    try {
      var root = JSON.parse(raw);
      if (root.aweme_detail && hasMediaFields(root.aweme_detail)) return root.aweme_detail;
      if (root.awemeDetail && hasMediaFields(root.awemeDetail)) return root.awemeDetail;
      if (root.data && root.data.aweme_detail && hasMediaFields(root.data.aweme_detail)) return root.data.aweme_detail;
      var list = root.item_list || root.aweme_details || (root.data && (root.data.item_list || root.data.aweme_details));
      if (Array.isArray(list) && list.length > 0) {
        for (var i = 0; i < list.length; i++) {
          var item = list[i];
          if (!hasMediaFields(item)) continue;
          var wid = String(item.aweme_id || item.awemeId || '');
          if (!targetId || !wid || wid === targetId) return item;
        }
        if (hasMediaFields(list[0])) return list[0];
      }
      return findWork(root, 0, targetId);
    } catch (e) { return null; }
  }
  function readSsrWork(targetId) {
    try {
      var rw = extractRouterWork(window._ROUTER_DATA, targetId);
      if (rw) return rw;
    } catch (e) {}
    try {
      var rd = document.querySelector('#RENDER_DATA');
      if (rd && rd.textContent && rd.textContent.length > 20) {
        var txt = rd.textContent.trim();
        var parsed = JSON.parse(txt.charAt(0) === '{' ? txt : decodeURIComponent(txt));
        var w = findWork(parsed, 0, targetId);
        if (w) return w;
      }
    } catch (e) {}
    try {
      if (window.SSR_RENDER_DATA) {
        var w2 = findWork(window.SSR_RENDER_DATA, 0, targetId);
        if (w2) return w2;
      }
    } catch (e) {}
    return null;
  }
  function domVideoUrl() {
    try {
      var vids = document.querySelectorAll('video');
      for (var i = 0; i < vids.length; i++) {
        var v = vids[i];
        var candidates = [v.currentSrc || '', v.src || '', v.getAttribute('src') || ''];
        var sources = v.querySelectorAll('source');
        for (var s = 0; s < sources.length; s++) {
          candidates.push(sources[s].src || '');
          candidates.push(sources[s].getAttribute('src') || '');
        }
        for (var c = 0; c < candidates.length; c++) {
          if (isWorkVideoUrl(candidates[c])) return candidates[c];
        }
      }
    } catch (e) {}
    try {
      if (window.performance && typeof window.performance.getEntriesByType === 'function') {
        var entries = window.performance.getEntriesByType('resource') || [];
        for (var ei = entries.length - 1; ei >= 0; ei--) {
          var name = String((entries[ei] && entries[ei].name) || '');
          if (name.indexOf('/video/tos/') >= 0 && isWorkVideoUrl(name)) return name;
        }
      }
    } catch (e) {}
    return '';
  }
  function isNotFoundPage() {
    try {
      var bodyText = (document.body && document.body.innerText) ? document.body.innerText : '';
      if (bodyText.indexOf('你要观看的视频不存在') >= 0 || bodyText.indexOf('视频不存在') >= 0 || bodyText.indexOf('作品已删除') >= 0 || bodyText.indexOf('该作品不见了') >= 0) {
        return true;
      }
    } catch (e) {}
    return false;
  }
`;

/**
 * 轮询状态：
 * - 'ready': 已拿到结构化详情、DOM 视频流或稳定图集，或者确认作品不存在
 * - 'stall': PC 页已返回空详情响应（如 detail:200:0 / 403）且 SSR 无 videoDetail，无需干等，立即切换移动分享页回退
 * - 'wait': 继续等待
 */
export const DOUYIN_READY_JS = `
(function () {
  ${DOUYIN_SHARED_HELPERS_JS}
  muteAllVideos();
  var tid = pageTargetId();
  var now = Date.now();
  if (readHookWork(tid)) return 'ready';
  var ssr = readSsrWork(tid);
  if (ssr) {
    var hasImages = (ssr.images && ssr.images.length > 0) ||
      (ssr.image_post_info && ssr.image_post_info.images && ssr.image_post_info.images.length > 0);
    var rates = ssr.video && (ssr.video.bit_rate || ssr.video.bitRateList);
    if (hasImages || (Array.isArray(rates) && rates.length >= 2) || location.hostname !== 'www.douyin.com') {
      return 'ready';
    }
    if (!window.__fgSingleSeenAt) window.__fgSingleSeenAt = now;
    if (now - window.__fgSingleSeenAt >= 3200) return 'ready';
    return 'wait';
  }
  if (domVideoUrl()) {
    if (location.hostname !== 'www.douyin.com') return 'ready';
    if (!window.__fgSingleSeenAt) window.__fgSingleSeenAt = now;
    if (now - window.__fgSingleSeenAt >= 3200) return 'ready';
    return 'wait';
  }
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
    if (now - window.__fgDomStableSince >= 900 || now - window.__fgDomFirstSeenAt >= 5500) return 'ready';
    return 'wait';
  }
  if (isNotFoundPage()) return 'ready';
  var diag = String(window.__fgHookDiag || '');
  if ((diag.indexOf(':200:0') > 0 || diag.indexOf(':403:') > 0) && location.hostname === 'www.douyin.com') {
    if (!window.__fgStallSince) window.__fgStallSince = now;
    if (now - window.__fgStallSince >= 800) return 'stall';
  }
  return 'wait';
})()
`;

/** 取数：XHR/fetch 钩子 > SSR (_ROUTER_DATA / #RENDER_DATA / SSR_RENDER_DATA) > DOM 视频与图集。 */
export const DOUYIN_EXTRACT_JS = `
(function () {
  try {
    ${DOUYIN_SHARED_HELPERS_JS}
    muteAllVideos();
    function firstUrl(node) {
      if (!node) return '';
      if (typeof node === 'string') return node;
      var list = node.url_list || node.urlList || null;
      if (Array.isArray(list)) {
        for (var i = 0; i < list.length; i++) {
          var item = list[i];
          var u = typeof item === 'string' ? item : String((item && (item.src || item.url)) || '');
          if (u && u.indexOf('.m3u8') < 0) return u;
        }
        if (list.length > 0 && list[0]) return String(list[0].src || list[0].url || list[0] || '');
      }
      if (Array.isArray(node)) {
        for (var j = 0; j < node.length; j++) {
          var n = node[j];
          var u2 = typeof n === 'string' ? n : String((n && (n.src || n.url)) || '');
          if (u2 && u2.indexOf('.m3u8') < 0) return u2;
        }
        if (node.length > 0 && node[0]) return String(node[0].src || node[0].url || node[0] || '');
      }
      if (node.src || node.url) return String(node.src || node.url || '');
      return '';
    }
    function extractUri(playNode) {
      if (!playNode || typeof playNode !== 'object') return '';
      if (typeof playNode.uri === 'string' && playNode.uri.length > 4 && playNode.uri.indexOf('http') !== 0) {
        return playNode.uri;
      }
      var u = firstUrl(playNode);
      var m = /[?&]video_id=([^&\\s]+)/.exec(u || '');
      return m && m[1] ? m[1] : '';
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
        if (!u && item.download_url_list) u = firstUrl({ url_list: item.download_url_list });
        if (u) list.push(u);
      }
      return list;
    }
    function domWorkImages() {
      var images = [];
      var all = document.querySelectorAll('img');
      for (var i = 0; i < all.length; i++) {
        var src = all[i].src || '';
        if (isWorkImage(src) && images.indexOf(src) < 0) images.push(src);
      }
      return images;
    }
    var tid = pageTargetId();
    var hooked = readHookWork(tid);
    var ssr = readSsrWork(tid);
    var images = imagesFrom(ssr && ssr.images);
    if (!images.length) images = imagesFrom(hooked && hooked.images);
    if (!images.length) images = imagesFrom(hooked && hooked.image_post_info && hooked.image_post_info.images);
    if (!images.length) images = imagesFrom(ssr && ssr.image_post_info && ssr.image_post_info.images);
    if (!images.length && !hooked && !(ssr && ssr.video)) images = domWorkImages();

    var v = (hooked && hooked.video) || (ssr && ssr.video) || null;
    var video = '';
    var streams = [];
    var videoUri = '';
    if (v) {
      videoUri = (typeof v.vid === 'string' && v.vid.length > 4 && v.vid.indexOf('http') !== 0)
        ? v.vid
        : extractUri(v.play_addr || v.playAddr);
      video = firstUrl(v.play_addr) || firstUrl(v.playAddr) || firstUrl(v.playApi) || firstUrl(v.play_addr_h264) || firstUrl(v.downloadAddr) || firstUrl(v.download_addr);
      function allUrls(node) {
        var out = [];
        if (!node) return out;
        if (typeof node === 'string') return node.indexOf('.m3u8') < 0 ? [node] : out;
        var list = node.url_list || node.urlList || (Array.isArray(node) ? node : null);
        if (Array.isArray(list)) {
          for (var i = 0; i < list.length; i++) {
            var item = list[i];
            var u = typeof item === 'string' ? item : String((item && (item.src || item.url)) || '');
            if (u && u.indexOf('.m3u8') < 0 && out.indexOf(u) < 0) out.push(u);
          }
          return out;
        }
        if (node.src || node.url) {
          var single = String(node.src || node.url || '');
          if (single && single.indexOf('.m3u8') < 0) out.push(single);
        }
        return out;
      }
      function addStream(node, rate) {
        var urls = allUrls(node);
        if (!urls.length) return;
        var w = Number((node && node.width) || (rate && rate.width) || 0);
        var h = Number((node && node.height) || (rate && rate.height) || 0);
        var shortSide = (w > 0 && h > 0) ? Math.min(w, h) : (h || w || 0);
        var sz = Number((node && (node.data_size || node.dataSize)) || (rate && (rate.bit_rate || rate.bitRate)) || 0);
        var added = 0;
        for (var ui = 0; ui < urls.length && added < 2 && streams.length < 48; ui++) {
          var url = urls[ui];
          if (!video) video = url;
          if (!videoUri) videoUri = extractUri(node);
          streams.push({ url: url, height: shortSide, size: sz });
          added++;
        }
      }
      var rates = v.bit_rate || v.bitRateList || [];
      for (var i = 0; i < rates.length && i < 30; i++) {
        var r = rates[i];
        if (r) addStream(r.play_addr || r.playAddr, r);
      }
      addStream(v.download_addr || v.downloadAddr, v);
      addStream(v.play_addr_265 || v.playAddrH265, v);
      addStream(v.play_addr_h264, v);
      addStream(v.play_addr || v.playAddr, v);
    }
    if (!video && !images.length) video = domVideoUrl();
    if (video) {
      video = video.replace('/playwm/', '/play/');
      if (!videoUri) {
        var vm = /[?&]video_id=([^&\\s]+)/.exec(video);
        if (vm && vm[1]) videoUri = vm[1];
      }
    }
    if (!video && !images.length && isNotFoundPage()) {
      return JSON.stringify({ id: tid, title: '', video: '', videoUri: '', images: [], error: 'not_found' });
    }
    var d = hooked || ssr;
    var id = d ? String(d.aweme_id || d.awemeId || '') : '';
    if (!id && tid) id = tid;
    var title = (d && d.desc) || '';
    if (!title) {
      var pageTitle = document.title || '';
      var tail = pageTitle.lastIndexOf(' - 抖音');
      if (tail > 0) pageTitle = pageTitle.substring(0, tail);
      if (pageTitle !== '抖音' && pageTitle.indexOf('验证码') < 0) title = pageTitle;
    }
    return JSON.stringify({ id: id, title: title, streams: streams, video: video, videoUri: videoUri, images: images, error: '' });
  } catch (e) {
    return JSON.stringify({ id: '', title: '', video: '', videoUri: '', images: [], error: 'js: ' + e });
  }
})()
`;

export const DOUYIN_DIAG_JS = `
(function () {
  try {
    var rd = document.querySelector('#RENDER_DATA');
    var rdInfo = '0';
    if (rd && rd.textContent) {
      var len = rd.textContent.length;
      try {
        var txt = rd.textContent.trim();
        var obj = JSON.parse(txt.charAt(0) === '{' ? txt : decodeURIComponent(txt));
        var vd = obj && obj.app && obj.app.videoDetail;
        var vdKeys = vd && typeof vd === 'object' ? Object.keys(vd).slice(0, 4).join(',') : '';
        rdInfo = len + '(' + (vdKeys ? 'vd:' + vdKeys : Object.keys(obj).slice(0, 3).join(',')) + ')';
      } catch (e) { rdInfo = len + '(parseErr)'; }
    }
    var rtr = window._ROUTER_DATA && window._ROUTER_DATA.loaderData ? Object.keys(window._ROUTER_DATA.loaderData).join(',') : '0';
    var vids = document.querySelectorAll('video').length;
    var imgs = document.querySelectorAll('img').length;
    return (location.hostname + location.pathname) +
      ' | hook=' + (window.__fgAwemeDetail ? '1' : '0') + '(' + (window.__fgHookDiag || 'none') + ')' +
      ' | rd=' + rdInfo + ' | rtr=' + rtr + ' | vids=' + vids + ' | imgs=' + imgs;
  } catch (e) { return 'diag-err'; }
})()
`;

export class DouyinPayload {
  id: string = '';
  title: string = '';
  video: string = '';
  streams: DouyinStream[] = [];
  videoUri: string = '';
  images: string[] = [];
  error: string = '';
}

/** runJavaScript 可能返回带引号的 JSON 字符串，需要解两层。 */
export function decodePayload(raw: string): DouyinPayload {
  let text = raw.trim();
  if (text.startsWith('"')) text = JSON.parse(text) as string;
  const out = JSON.parse(text) as DouyinPayload;
  if (!out || typeof out !== 'object') throw new Error('抖音页面返回格式异常');
  if (!Array.isArray(out.streams)) out.streams = [];
  if (!Array.isArray(out.images)) out.images = [];
  if (typeof out.video !== 'string') out.video = '';
  if (typeof out.videoUri !== 'string') out.videoUri = '';
  return out;
}

export function pollStatus(raw: string | undefined): string {
  if (!raw) return 'wait';
  const clean = raw.trim().replace(/^"|"$/g, '');
  if (clean === 'ready' || clean === 'true') return 'ready';
  if (clean === 'stall') return 'stall';
  return 'wait';
}

export function isReady(raw: string | undefined): boolean {
  return pollStatus(raw) === 'ready';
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
export type PageExtractor = (pageUrl: string, fallbackMobileUrl?: string) => Promise<string>;
export type PageCanceller = () => void;
let extractor: PageExtractor | undefined = undefined;
let canceller: PageCanceller | undefined = undefined;
export function setDouyinExtractor(f: PageExtractor | undefined, cancel?: PageCanceller): void {
  extractor = f;
  canceller = cancel;
}
export function douyinExtractor(): PageExtractor | undefined { return extractor; }
export function cancelDouyinProbe(): void {
  if (canceller) {
    try { canceller(); } catch (_) {}
  }
}
