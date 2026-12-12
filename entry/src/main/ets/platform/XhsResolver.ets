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
import { MediaSite, mediaHostAllowed, inlineObject, videoId } from '../core/VideoPage';
import { resolvedSpec } from '../providers/Provider';
import { DOUYIN_UA_DESKTOP, DOUYIN_UA_MEDIA, normalizeMediaUrl, safeTitle } from './DouyinWeb';
import { getAccountCookie } from './AccountStore';

export const XHS_REFERER = 'https://www.xiaohongshu.com/';
const XHS_HOME = 'https://www.xiaohongshu.com';
const XHS_ACCEPT = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8';

class XhsStreamItem {
  masterUrl: string = '';
  master_url: string = '';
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
}
class XhsNote {
  title: string = '';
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

async function fetchXhsPage(url: string, headers: rcp.RequestHeaders): Promise<string> {
  const session = rcp.createSession();
  try {
    const reply = await session.fetch(new rcp.Request(url, 'GET', headers));
    const finalUrl = reply.effectiveUrl ? reply.effectiveUrl.toString() : url;
    if (isLoginWall(finalUrl)) {
      throw new Error('小红书需要登录后访问（未登录会被跳转登录页）');
    }
    if (reply.statusCode < 200 || reply.statusCode >= 300) {
      throw new Error('小红书页面暂不可访问（HTTP ' + reply.statusCode.toString() + '）');
    }
    const text = reply.toString();
    if (!text) throw new Error('小红书页面内容为空');
    return text;
  } finally { session.close(); }
}

function extractInitialState(html: string): XhsInitialState {
  const raw = inlineObject(html, 'window.__INITIAL_STATE__');
  if (!raw) throw new Error('小红书页面未返回笔记数据（可能需要登录或链接已失效）');
  // 小红书内嵌 JSON 含裸 undefined 字面量，需先替换为 null。
  const cleaned = raw.replace(/\bundefined\b/g, 'null');
  return JSON.parse(cleaned) as XhsInitialState;
}

function pickVideoUrl(note: XhsNote): string {
  const stream = note.video?.media?.stream;
  if (!stream) return '';
  const groups: XhsStreamItem[][] = [stream.h265, stream.h264, stream.av1, stream.h266];
  for (const group of groups) {
    if (!Array.isArray(group) || group.length === 0) continue;
    const item = group[0];
    const u = item ? (item.masterUrl || item.master_url || '') : '';
    if (u) return normalizeMediaUrl(u);
  }
  return '';
}

function buildNoteSpecs(input: LinkInput, note: XhsNote, id: string): TransferSpec[] {
  const base = safeTitle(note.title || '', 'xhs_' + id);
  const out: TransferSpec[] = [];
  const video = pickVideoUrl(note);
  if (video) {
    if (!mediaHostAllowed(video, MediaSite.Xhs)) throw new Error('小红书视频地址来自未知域名，已拒绝');
    out.push(resolvedSpec(input, video, 'xhs', base + '.mp4', -1, 'xhs:' + id));
    return out;
  }
  if (note.video) {
    throw new Error('小红书视频笔记未返回可下载视频流');
  }
  if (Array.isArray(note.imageList) && note.imageList.length > 0) {
    let n = 0;
    for (const item of note.imageList) {
      if (!item) continue;
      const raw = item.urlDefault || item.url || '';
      if (!raw) continue;
      const url = normalizeMediaUrl(raw);
      if (!mediaHostAllowed(url, MediaSite.Xhs)) continue;
      n++;
      out.push(resolvedSpec(input, url, 'xhs', base + '_' + n.toString() + '.jpg', -1, 'xhs:' + id + ':' + n.toString()));
    }
  }
  if (out.length === 0) throw new Error('小红书笔记没有可下载的视频或图片');
  return out;
}

export async function resolveXhs(input: LinkInput, expandedUrl: string): Promise<TransferSpec[]> {
  const id = videoId(expandedUrl, MediaSite.Xhs);
  if (!id) throw new Error('小红书未识别到笔记 ID');
  // 保留原链接查询串（含 xsec_token），否则小红书会直接拦截。
  const qs = queryPart(expandedUrl);
  const userCookie = getAccountCookie('xhs');
  const exploreHeaders: rcp.RequestHeaders = userCookie
    ? { 'user-agent': DOUYIN_UA_DESKTOP, 'accept': XHS_ACCEPT, 'referer': XHS_REFERER, 'cookie': userCookie }
    : { 'user-agent': DOUYIN_UA_DESKTOP, 'accept': XHS_ACCEPT, 'referer': XHS_REFERER };
  let exploreErr = '';
  try {
    const html = await fetchXhsPage(XHS_HOME + '/explore/' + id + qs, exploreHeaders);
    const state = extractInitialState(html);
    const note = state.note?.noteDetailMap ? state.note.noteDetailMap[id]?.note : undefined;
    if (note) return buildNoteSpecs(input, note, id);
    exploreErr = '小红书未找到笔记详情';
  } catch (e) {
    exploreErr = e instanceof Error ? e.message : '小红书解析失败';
    if (exploreErr.includes('需要登录')) throw new Error(exploreErr);
  }

  const discoveryHeaders: rcp.RequestHeaders = userCookie
    ? { 'user-agent': DOUYIN_UA_MEDIA, 'accept': XHS_ACCEPT, 'referer': XHS_REFERER, 'origin': XHS_HOME, 'x-requested-with': 'XMLHttpRequest', 'cookie': userCookie }
    : { 'user-agent': DOUYIN_UA_MEDIA, 'accept': XHS_ACCEPT, 'referer': XHS_REFERER, 'origin': XHS_HOME, 'x-requested-with': 'XMLHttpRequest' };
  try {
    const html = await fetchXhsPage(XHS_HOME + '/discovery/item/' + id + qs, discoveryHeaders);
    const state = extractInitialState(html);
    const note = state.noteData?.data?.noteData;
    if (note) return buildNoteSpecs(input, note, id);
    throw new Error('小红书笔记不存在或已删除');
  } catch (e) {
    const msg = e instanceof Error ? e.message : exploreErr;
    throw new Error(msg || exploreErr || '小红书解析失败');
  }
}
