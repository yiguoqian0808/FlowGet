/*
 * FlowGet - Xiaohongshu (XHS) local resolver.
 * Ported from YunX (云析) XhsParser.kt
 * Copyright (C) 2026 CYQawa ; HarmonyOS port (C) 2026 FlowGet contributors
 *
 * This file is a derivative of AGPL-3.0 code and is licensed under the
 * GNU Affero General Public License v3.0 or later (NOT CC BY-NC-SA).
 * Upstream: https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/network/video/XhsParser.kt
 */

import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { MediaSite, mediaHostAllowed, inlineObject, videoId, DouyinStream, streamOrder } from '../core/VideoPage';
import { resolvedSpec } from '../providers/Provider';
import { DOUYIN_UA_DESKTOP, DOUYIN_UA_MEDIA, normalizeMediaUrl, safeTitle } from './DouyinWeb';
import { getAccountCookie } from './AccountStore';

export const XHS_REFERER = 'https://www.xiaohongshu.com/';
const XHS_HOME = 'https://www.xiaohongshu.com';
const XHS_IMAGE_CDN = 'https://sns-img-bd.xhscdn.com';
const XHS_ACCEPT =
  'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7';

class XhsStreamItem {
  masterUrl: string = '';
  master_url: string = '';
  width?: number;
  height?: number;
  size?: number;
  videoBitrate?: number;
  avgBitrate?: number;
}
class XhsStream {
  h265: XhsStreamItem[] = [];
  h264: XhsStreamItem[] = [];
  av1: XhsStreamItem[] = [];
  h266: XhsStreamItem[] = [];
}
class XhsMedia { stream: XhsStream | undefined = undefined; }
class XhsVideo { media: XhsMedia | undefined = undefined; }
class XhsImageItem {
  urlDefault: string = '';
  url: string = '';
  urlSizeLarge: string = '';
}
class XhsNote {
  type: string = '';
  title: string = '';
  desc: string = '';
  imageList: XhsImageItem[] = [];
  video: XhsVideo | undefined = undefined;
}
class XhsDetailEntry { note: XhsNote | undefined = undefined; }
class XhsNoteRoot { noteDetailMap: Record<string, XhsDetailEntry> | undefined = undefined; }
class XhsDiscoveryInner { noteData: XhsNote | undefined = undefined; }
class XhsDiscoveryRoot { data: XhsDiscoveryInner | undefined = undefined; }
class XhsInitialState {
  note: XhsNoteRoot | undefined = undefined;
  noteData: XhsDiscoveryRoot | undefined = undefined;
}

function isLoginWall(url: string): boolean {
  return url.includes('/login') || url.includes('website-login') || url.includes('captcha');
}

function queryPart(url: string): string {
  const idx = url.indexOf('?');
  if (idx < 0) return '';
  const tail = url.substring(idx).split('#')[0];
  return tail.length > 1 ? tail : '';
}

function headerLocation(headers: rcp.ResponseHeaders): string {
  const keys = Object.keys(headers);
  for (const k of keys) {
    if (k.toLowerCase() === 'location') {
      const val = (headers as Record<string, Object>)[k];
      if (Array.isArray(val) && val.length > 0) return String(val[0]);
      if (val !== undefined && val !== null) return String(val);
    }
  }
  return '';
}

async function fetchXhsPage(url: string, headers: rcp.RequestHeaders, hasCookie: boolean): Promise<string> {
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: false }
    }
  });
  try {
    let current = url;
    for (let hop = 0; hop < 4; hop++) {
      const reply = await session.fetch(new rcp.Request(current, 'GET', headers));
      if (reply.statusCode >= 300 && reply.statusCode < 400) {
        const loc = headerLocation(reply.headers);
        if (!loc) break;
        const next = /^https?:\/\//i.test(loc) ? loc : (loc.startsWith('/') ? XHS_HOME + loc : XHS_HOME + '/' + loc);
        if (isLoginWall(next)) {
          throw new Error(hasCookie
            ? '小红书登录会话已失效或触发验证码，请在「账号」页重新登录小红书（或重新复制最新分享链接）'
            : '小红书需要登录后访问，请先在「账号」页登录小红书');
        }
        current = next;
        continue;
      }
      const finalUrl = reply.effectiveUrl ? reply.effectiveUrl.toString() : current;
      if (isLoginWall(finalUrl)) {
        throw new Error(hasCookie
          ? '小红书登录会话已失效或触发验证码，请在「账号」页重新登录小红书'
          : '小红书需要登录后访问，请先在「账号」页登录小红书');
      }
      if (reply.statusCode < 200 || reply.statusCode >= 300) {
        throw new Error('小红书页面暂不可访问（HTTP ' + reply.statusCode.toString() + '）');
      }
      const text = reply.toString();
      if (!text) throw new Error('小红书页面内容为空');
      return text;
    }
    throw new Error('小红书页面重定向过多');
  } finally {
    session.close();
  }
}

function extractInitialState(html: string): XhsInitialState {
  const raw = inlineObject(html, 'window.__INITIAL_STATE__');
  if (!raw) throw new Error('小红书页面未返回笔记数据（可能需要重新复制带 xsec_token 的分享链接或重新登录）');
  // 小红书内嵌 JSON 含裸 undefined 字面量，需先替换为 null。
  const cleaned = raw.replace(/\bundefined\b/g, 'null');
  return JSON.parse(cleaned) as XhsInitialState;
}

class XhsPickedVideo {
  url: string = '';
  size: number = -1;
  height: number = 0;
}

function pickVideoStream(note: XhsNote, preference: string): XhsPickedVideo | undefined {
  const stream = note.video?.media?.stream;
  if (!stream) return undefined;
  const groups: XhsStreamItem[][] = [stream.h265, stream.h264, stream.av1, stream.h266];
  const candidates: DouyinStream[] = [];
  const realSizes: Map<string, number> = new Map<string, number>();
  for (const group of groups) {
    if (!Array.isArray(group) || group.length === 0) continue;
    for (const item of group) {
      if (!item) continue;
      const raw = item.masterUrl || item.master_url || '';
      if (!raw || raw === 'null') continue;
      const url = normalizeMediaUrl(raw);
      if (!mediaHostAllowed(url, MediaSite.Xhs)) continue;
      const w = Number(item.width || 0);
      const h = Number(item.height || 0);
      const s = new DouyinStream();
      s.url = url;
      s.height = (w > 0 && h > 0) ? Math.min(w, h) : (h || w || 0);
      const byteSize = Number(item.size || 0);
      if (Number.isSafeInteger(byteSize) && byteSize > 0) realSizes.set(url, byteSize);
      s.size = byteSize > 0 ? byteSize : Number(item.videoBitrate || item.avgBitrate || 0);
      candidates.push(s);
    }
  }
  if (candidates.length === 0) return undefined;
  candidates.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, preference));
  const best = candidates[0];
  const out = new XhsPickedVideo();
  out.url = best.url;
  out.size = realSizes.get(best.url) ?? -1;
  out.height = best.height;
  return out;
}

/** 照搬 YunX XhsParser.watermarkFreeOrRaw：提取图片 ID 换算无水印原图 CDN 地址。 */
function watermarkFreeOrRaw(raw: string): string {
  if (!raw) return raw;
  const afterScheme = raw.indexOf('://');
  if (afterScheme < 0) return raw;
  const rest = raw.substring(afterScheme + 3);
  const slashIdx = rest.indexOf('/');
  if (slashIdx < 0) return raw;
  const pathParts = rest.substring(slashIdx + 1).split('/');
  if (pathParts.length <= 2) return raw;
  const tail = pathParts.slice(2).join('/');
  const bang = tail.indexOf('!');
  const id = (bang >= 0 ? tail.substring(0, bang) : tail).split('?')[0];
  return id ? (XHS_IMAGE_CDN + '/' + id) : raw;
}

async function resolveCleanImageUrl(raw: string, cookie: string, sharedSession: rcp.Session): Promise<string> {
  const normalizedRaw = normalizeMediaUrl(raw);
  const clean = watermarkFreeOrRaw(normalizedRaw);
  if (clean === normalizedRaw) return normalizedRaw;
  try {
    const headers: rcp.RequestHeaders = cookie
      ? { 'User-Agent': DOUYIN_UA_DESKTOP, 'Referer': XHS_REFERER, 'Cookie': cookie }
      : { 'User-Agent': DOUYIN_UA_DESKTOP, 'Referer': XHS_REFERER };
    const reply = await sharedSession.fetch(new rcp.Request(clean, 'HEAD', headers));
    if (reply.statusCode === 404 || reply.statusCode === 410) {
      return normalizedRaw;
    }
    return clean;
  } catch (_) {
    return clean;
  }
}

async function buildNoteSpecs(input: LinkInput, note: XhsNote, id: string, cookie: string, preference: string): Promise<TransferSpec[]> {
  const base = safeTitle(note.title || note.desc || '', 'xhs_' + id);
  const out: TransferSpec[] = [];
  const picked = pickVideoStream(note, preference);
  if (picked) {
    const spec = resolvedSpec(input, picked.url, 'xhs', base + '.mp4', picked.size, 'xhs:' + id);
    if (picked.height > 0) spec.qualityLabel = picked.height.toString() + 'P';
    out.push(spec);
    return out;
  }
  const hasImages = Array.isArray(note.imageList) && note.imageList.length > 0;
  if (!hasImages && (note.type === 'video' || note.video?.media !== undefined)) {
    throw new Error('小红书视频笔记未返回可下载视频流');
  }
  if (hasImages) {
    const rawUrls: string[] = [];
    for (const item of note.imageList) {
      if (!item) continue;
      const raw = item.urlDefault || item.url || item.urlSizeLarge || '';
      if (raw && raw !== 'null') rawUrls.push(raw);
    }
    const probeSession = rcp.createSession({
      requestConfiguration: {
        transfer: { timeout: { connectMs: 3500, transferMs: 4500 } }
      }
    });
    let cleanUrls: string[] = [];
    try {
      cleanUrls = await Promise.all(rawUrls.map((u: string): Promise<string> => resolveCleanImageUrl(u, cookie, probeSession)));
    } finally {
      probeSession.close();
    }
    let n = 0;
    for (const url of cleanUrls) {
      if (!mediaHostAllowed(url, MediaSite.Xhs)) continue;
      n++;
      out.push(resolvedSpec(input, url, 'xhs', base + '_' + n.toString() + '.jpg', -1, 'xhs:' + id + ':' + n.toString()));
    }
  }
  if (out.length === 0) throw new Error('小红书笔记没有可下载的视频或图片');
  return out;
}

function findNoteInMap(map: Record<string, XhsDetailEntry> | undefined, id: string): XhsNote | undefined {
  if (!map) return undefined;
  const direct = map[id];
  if (direct && direct.note) return direct.note;
  const keys = Object.keys(map);
  for (const k of keys) {
    const entry = map[k];
    if (entry && entry.note) return entry.note;
  }
  return undefined;
}

export async function resolveXhs(input: LinkInput, expandedUrl: string, preference: string = 'highest'): Promise<TransferSpec[]> {
  const id = videoId(expandedUrl, MediaSite.Xhs);
  if (!id) throw new Error('小红书未识别到笔记 ID');
  // 保留原链接查询串（含 xsec_token），否则小红书会直接拦截。
  const qs = queryPart(expandedUrl);
  const userCookie = getAccountCookie('xhs');
  const hasCookie = userCookie.length > 0;

  const exploreHeaders: rcp.RequestHeaders = hasCookie
    ? { 'User-Agent': DOUYIN_UA_DESKTOP, 'Accept': XHS_ACCEPT, 'Referer': XHS_REFERER, 'Cookie': userCookie }
    : { 'User-Agent': DOUYIN_UA_DESKTOP, 'Accept': XHS_ACCEPT, 'Referer': XHS_REFERER };

  let exploreErr = '';
  try {
    const html = await fetchXhsPage(XHS_HOME + '/explore/' + id + qs, exploreHeaders, hasCookie);
    const state = extractInitialState(html);
    const note = findNoteInMap(state.note?.noteDetailMap, id);
    if (note) return await buildNoteSpecs(input, note, id, userCookie, preference);
    exploreErr = '小红书未找到笔记详情';
  } catch (e) {
    exploreErr = e instanceof Error ? e.message : '小红书解析失败';
    if (exploreErr.includes('需要登录') || exploreErr.includes('会话已失效')) throw new Error(exploreErr);
  }

  const discoveryHeaders: rcp.RequestHeaders = hasCookie
    ? {
        'User-Agent': DOUYIN_UA_MEDIA,
        'Accept': XHS_ACCEPT,
        'Referer': XHS_REFERER,
        'Origin': XHS_HOME,
        'X-Requested-With': 'XMLHttpRequest',
        'sec-fetch-site': 'same-origin',
        'sec-fetch-mode': 'cors',
        'sec-fetch-dest': 'empty',
        'Cookie': userCookie
      }
    : {
        'User-Agent': DOUYIN_UA_MEDIA,
        'Accept': XHS_ACCEPT,
        'Referer': XHS_REFERER,
        'Origin': XHS_HOME,
        'X-Requested-With': 'XMLHttpRequest',
        'sec-fetch-site': 'same-origin',
        'sec-fetch-mode': 'cors',
        'sec-fetch-dest': 'empty'
      };
  try {
    const html = await fetchXhsPage(XHS_HOME + '/discovery/item/' + id + qs, discoveryHeaders, hasCookie);
    const state = extractInitialState(html);
    const note = state.noteData?.data?.noteData;
    if (note) return await buildNoteSpecs(input, note, id, userCookie, preference);
    throw new Error('小红书笔记不存在或已删除');
  } catch (e) {
    const msg = e instanceof Error ? e.message : exploreErr;
    throw new Error(msg || exploreErr || '小红书解析失败');
  }
}
