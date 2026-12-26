/*
 * FlowGet - Weibo local resolver.
 * Ported from YunX (云析) WeiboParser.kt
 * Copyright (C) 2026 CYQawa ; HarmonyOS port (C) 2026 FlowGet contributors
 *
 * This file is a derivative of AGPL-3.0 code and is licensed under the
 * GNU Affero General Public License v3.0 or later (NOT CC BY-NC-SA).
 * Upstream: https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/network/video/WeiboParser.kt
 */

import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { MediaSite, mediaHostAllowed, DouyinStream, streamOrder } from '../core/VideoPage';
import { resolvedSpec } from '../providers/Provider';
import { DOUYIN_UA_DESKTOP, normalizeMediaUrl, safeTitle } from './DouyinWeb';

export const WEIBO_REFERER = 'https://weibo.com/';

class WbPicUrl { url: string = ''; }
class WbPic {
  url: string = '';
  large: WbPicUrl | undefined = undefined;
  largest: WbPicUrl | undefined = undefined;
}
class WbPageUrls {
  mp4_1080p_mp4?: string;
  mp4_720p_mp4: string = '';
  mp4_hd_mp4: string = '';
  mp4_ld_mp4: string = '';
}
class WbPlaybackMeta {
  url?: string;
  width?: number;
  height?: number;
  size?: number;
  bitrate?: number;
}
class WbPlaybackItem {
  play_info?: WbPlaybackMeta;
}
class WbMediaInfo {
  playback_list?: WbPlaybackItem[];
}
class WbPageInfo {
  title: string = '';
  urls: WbPageUrls | undefined = undefined;
  media_info?: WbMediaInfo;
}
class WbStatusData {
  page_info: WbPageInfo | undefined = undefined;
  pics: WbPic[] = [];
  retweeted_status: WbStatusData | undefined = undefined;
}
class WbStatusReply { data: WbStatusData | undefined = undefined; }

class WbPlayInfo {
  title: string = '';
  stream_url: string = '';
  urls: Record<string, string> | undefined = undefined;
}
class WbFidData { Component_Play_Playinfo: WbPlayInfo | undefined = undefined; }
class WbFidReply { data: WbFidData | undefined = undefined; }

class PicPick { url: string = ''; size: number = -1; }

function base62Encode(num: number): string {
  const alphabet = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
  if (num === 0) return '0';
  let value = num;
  let out = '';
  while (value > 0) {
    out = alphabet.charAt(value % 62) + out;
    value = Math.floor(value / 62);
  }
  return out;
}

function mid2id(mid: string): string {
  const reversed = mid.split('').reverse().join('');
  if (!reversed) return '';
  const size = Math.ceil(reversed.length / 7);
  const chunks: string[] = [];
  for (let i = 0; i < size; i++) {
    const end = Math.min((i + 1) * 7, reversed.length);
    const piece = reversed.substring(i * 7, end).split('').reverse().join('');
    let encoded = base62Encode(Number(piece));
    if (i < size - 1 && encoded.length < 4) {
      encoded = '0'.repeat(4 - encoded.length) + encoded;
    }
    chunks.push(encoded);
  }
  return chunks.reverse().join('');
}

function rewritePicSize(url: string, size: string): string {
  const m1 = /^(https?:\/\/[^/]+)\/[^/]+\/(.+)$/.exec(url);
  if (m1) return m1[1] + '/' + size + '/' + m1[2];
  const m2 = /^(https?:\/\/[^/]+)\/([^/?]+\.[A-Za-z0-9]+)(\?.*)?$/.exec(url);
  if (m2) return m2[1] + '/' + size + '/' + m2[2] + (m2[3] || '');
  return url;
}

function wbHeader(headers: rcp.ResponseHeaders, name: string): string {
  const low = name.toLowerCase();
  const keys = Object.keys(headers);
  for (const k of keys) {
    if (k.toLowerCase() === low) {
      const val = (headers as Record<string, Object>)[k];
      if (Array.isArray(val) && val.length > 0) return String(val[0]);
      if (val !== undefined && val !== null) return String(val);
    }
  }
  return '';
}

async function probeImageSize(url: string, sharedSession: rcp.Session): Promise<number> {
  if (!mediaHostAllowed(url, MediaSite.Weibo)) return -1;
  try {
    const headers: rcp.RequestHeaders = { 'user-agent': DOUYIN_UA_DESKTOP, 'referer': WEIBO_REFERER };
    const reply = await sharedSession.fetch(new rcp.Request(url, 'HEAD', headers));
    if (reply.statusCode < 200 || reply.statusCode >= 300) return -1;
    const type = wbHeader(reply.headers, 'content-type').toLowerCase();
    if (type && !type.startsWith('image/')) return -1;
    const raw = wbHeader(reply.headers, 'content-length').trim();
    const n = Number(raw);
    return raw && Number.isSafeInteger(n) && n > 0 ? n : -1;
  } catch (_) {
    return -1;
  }
}

async function resolveBestPic(pic: WbPic, sharedSession: rcp.Session): Promise<PicPick> {
  const direct: string[] = [];
  if (pic.largest?.url) direct.push(normalizeMediaUrl(pic.largest.url));
  if (pic.large?.url) direct.push(normalizeMediaUrl(pic.large.url));
  if (pic.url) direct.push(normalizeMediaUrl(pic.url));
  if (direct.length === 0) return new PicPick();
  const candidates: string[] = [];
  const specs: string[] = ['orj1080', 'mw2000', 'large'];
  for (const baseUrl of direct) {
    for (const s of specs) {
      const rw = rewritePicSize(baseUrl, s);
      if (rw !== baseUrl && !candidates.includes(rw)) candidates.push(rw);
    }
    if (!candidates.includes(baseUrl)) candidates.push(baseUrl);
  }
  const sizes = await Promise.all(candidates.map((u: string): Promise<number> => probeImageSize(u, sharedSession)));
  const best = new PicPick();
  for (let i = 0; i < candidates.length; i++) {
    if (sizes[i] > best.size) { best.url = candidates[i]; best.size = sizes[i]; }
  }
  if (!best.url) { best.url = direct[0]; best.size = -1; }
  return best;
}

function parseWeiboQualityHeight(label: string): number {
  const upper = label.toUpperCase();
  if (upper.includes('4K')) return 2160;
  if (upper.includes('2K')) return 1440;
  const m = /([0-9]{3,4})P/.exec(upper);
  if (m) return Number(m[1]);
  if (upper.includes('高清')) return 720;
  if (upper.includes('标清')) return 480;
  if (upper.includes('流畅')) return 360;
  return 0;
}

async function buildFromStatus(input: LinkInput, data: WbStatusData, id: string, allowRetweet: boolean, preference: string): Promise<TransferSpec[]> {
  const title = data.page_info?.title || '';
  const base = safeTitle(title, 'weibo_' + id);
  const out: TransferSpec[] = [];
  const candidates: DouyinStream[] = [];
  const realSizes: Map<string, number> = new Map<string, number>();
  const addWb = (raw: string | undefined, height: number, size: number, realSize: number = -1): void => {
    if (!raw) return;
    const vUrl = normalizeMediaUrl(raw);
    if (!mediaHostAllowed(vUrl, MediaSite.Weibo)) return;
    const s = new DouyinStream();
    s.url = vUrl;
    s.height = height;
    s.size = size;
    if (realSize > 0) realSizes.set(vUrl, realSize);
    candidates.push(s);
  };
  const playbacks = data.page_info?.media_info?.playback_list;
  if (Array.isArray(playbacks)) {
    for (const pb of playbacks) {
      const info = pb?.play_info;
      if (!info || !info.url) continue;
      const w = Number(info.width || 0);
      const h = Number(info.height || 0);
      const shortSide = (w > 0 && h > 0) ? Math.min(w, h) : (h || w || 0);
      const byteSize = Number(info.size || 0);
      addWb(info.url, shortSide, byteSize > 0 ? byteSize : Number(info.bitrate || 0), byteSize > 0 ? byteSize : -1);
    }
  }
  const urls = data.page_info?.urls;
  if (urls) {
    addWb(urls.mp4_1080p_mp4, 1080, 1080);
    addWb(urls.mp4_720p_mp4, 720, 720);
    addWb(urls.mp4_hd_mp4, 480, 480);
    addWb(urls.mp4_ld_mp4, 360, 360);
  }
  if (candidates.length > 0) {
    candidates.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, preference));
    const best = candidates[0];
    const spec = resolvedSpec(input, best.url, 'weibo', base + '.mp4', realSizes.get(best.url) ?? -1, 'weibo:' + id);
    if (best.height > 0) spec.qualityLabel = best.height.toString() + 'P';
    out.push(spec);
  }
  if (Array.isArray(data.pics) && data.pics.length > 0) {
    const sharedSession = rcp.createSession({
      requestConfiguration: {
        transfer: { timeout: { connectMs: 3500, transferMs: 4500 } }
      }
    });
    let picks: PicPick[] = [];
    try {
      picks = await Promise.all(data.pics.map((p: WbPic): Promise<PicPick> => resolveBestPic(p, sharedSession)));
    } finally {
      sharedSession.close();
    }
    let n = 0;
    for (const pick of picks) {
      if (!pick.url || !mediaHostAllowed(pick.url, MediaSite.Weibo)) continue;
      n++;
      out.push(resolvedSpec(input, pick.url, 'weibo', base + '_' + n.toString() + '.jpg', pick.size, 'weibo:' + id + ':' + n.toString()));
    }
  }
  if (out.length === 0 && allowRetweet && data.retweeted_status) {
    return buildFromStatus(input, data.retweeted_status, id, false, preference);
  }
  if (out.length === 0) throw new Error('微博该条目没有可下载的视频或图片');
  return out;
}

async function resolveWeiboStatus(input: LinkInput, weiboId: string, preference: string): Promise<TransferSpec[]> {
  const client = http.createHttp();
  try {
    const url = 'https://m.weibo.cn/statuses/show?id=' + encodeURIComponent(weiboId) + '&_=' + Date.now().toString();
    const reply = await client.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      header: {
        'accept': 'application/json, text/plain, */*',
        'referer': 'https://m.weibo.cn/detail/' + weiboId,
        'origin': 'https://m.weibo.cn',
        'x-requested-with': 'XMLHttpRequest',
        'mweibo-pwa': '1',
        'User-Agent': DOUYIN_UA_DESKTOP
      },
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 2097152,
      usingCache: false
    });
    if (reply.responseCode === 403 || reply.responseCode === 418 || reply.responseCode === 429) {
      throw new Error('微博接口暂时受限（HTTP ' + reply.responseCode.toString() + '），请稍后重试');
    }
    if (reply.responseCode !== 200 || typeof reply.result !== 'string') {
      throw new Error('微博内容暂不可访问（HTTP ' + reply.responseCode.toString() + '）');
    }
    const text = reply.result.trim();
    if (!text.startsWith('{')) throw new Error('微博返回了验证页，请稍后重试');
    const parsed = JSON.parse(text) as WbStatusReply;
    if (!parsed.data) throw new Error('微博内容不存在或已删除');
    return buildFromStatus(input, parsed.data, weiboId, true, preference);
  } finally { client.destroy(); }
}

async function resolveWeiboFid(input: LinkInput, fid: string, preference: string): Promise<TransferSpec[]> {
  const client = http.createHttp();
  try {
    const reqUrl = 'https://h5.video.weibo.com/api/component?page=/show/' + encodeURIComponent(fid);
    const body = 'data=' + encodeURIComponent('{"Component_Play_Playinfo":{"oid":"' + fid + '"}}');
    const reply = await client.request(reqUrl, {
      method: http.RequestMethod.POST,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      header: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Referer': 'https://h5.video.weibo.com/show/' + fid,
        'User-Agent': DOUYIN_UA_DESKTOP
      },
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 2097152,
      usingCache: false
    });
    if (reply.responseCode !== 200 || typeof reply.result !== 'string') {
      throw new Error('微博视频接口暂不可访问');
    }
    const parsed = JSON.parse(reply.result) as WbFidReply;
    const info = parsed.data?.Component_Play_Playinfo;
    if (!info) throw new Error('微博视频不存在或已下架');
    const candidates: DouyinStream[] = [];
    if (info.urls) {
      const keys = Object.keys(info.urls);
      for (const k of keys) {
        const u = info.urls[k];
        if (!u) continue;
        const vUrl = normalizeMediaUrl(u);
        if (!mediaHostAllowed(vUrl, MediaSite.Weibo)) continue;
        const h = parseWeiboQualityHeight(k);
        const s = new DouyinStream();
        s.url = vUrl;
        s.height = h;
        s.size = h;
        candidates.push(s);
      }
    }
    let chosenUrl = '';
    let chosenHeight = 0;
    if (candidates.length > 0) {
      candidates.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, preference));
      chosenUrl = candidates[0].url;
      chosenHeight = candidates[0].height;
    } else if (info.stream_url) {
      chosenUrl = normalizeMediaUrl(info.stream_url);
    }
    if (!chosenUrl || !mediaHostAllowed(chosenUrl, MediaSite.Weibo)) throw new Error('微博未返回有效视频地址');
    const base = safeTitle(info.title || '', 'weibo_' + fid.replace(':', '_'));
    const spec = resolvedSpec(input, chosenUrl, 'weibo', base + '.mp4', -1, 'weibo:' + fid);
    if (chosenHeight > 0) spec.qualityLabel = chosenHeight.toString() + 'P';
    return [spec];
  } finally { client.destroy(); }
}

export async function resolveWeibo(input: LinkInput, preference: string = 'highest'): Promise<TransferSpec[]> {
  const url = normalizeMediaUrl(input.url);
  const tv = /weibo\.com\/tv\/show\/[0-9]{4}:[0-9]+\?[^\s]*mid=([0-9]+)/i.exec(url);
  if (tv) return resolveWeiboStatus(input, mid2id(tv[1]), preference);
  const fid = /video\.weibo\.com\/show\?[^\s]*fid=([0-9]+:[0-9]+)/i.exec(url);
  if (fid) return resolveWeiboFid(input, fid[1], preference);
  const st = /weibo\.cn\/(?:status|statuses|detail)\/([0-9a-zA-Z]+)/i.exec(url)
    || /weibo\.com\/[0-9]+\/([0-9a-zA-Z]{6,})/i.exec(url);
  if (st) return resolveWeiboStatus(input, st[1], preference);
  throw new Error('微博链接格式暂不支持');
}
