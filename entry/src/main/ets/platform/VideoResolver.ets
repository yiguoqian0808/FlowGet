import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { MediaSite, mediaSite, isShortVideoUrl, videoId, kuaishouResult, mediaHostAllowed } from '../core/VideoPage';
import { resolveBilibili } from './BilibiliResolver';
import { resolveWeibo } from './WeiboResolver';
import { resolveXhs } from './XhsResolver';
import { resolvedSpec } from '../providers/Provider';
import { decodePayload, douyinExtractor, normalizeMediaUrl, safeTitle, DOUYIN_REFERER, DOUYIN_UA_DESKTOP, DOUYIN_UA_MEDIA } from './DouyinWeb';

const KUAISHOU_REFERER = 'https://v.kuaishou.com/';

function resolveRedirectLocation(baseUrl: string, location: string): string {
  const loc = location.trim();
  if (!loc) return '';
  if (/^https?:\/\//i.test(loc)) return loc;
  if (loc.startsWith('//')) return 'https:' + loc;
  const originMatch = /^(https?:\/\/[^/]+)/i.exec(baseUrl);
  const origin = originMatch ? originMatch[1] : '';
  if (!origin) return '';
  return loc.startsWith('/') ? origin + loc : origin + '/' + loc;
}

function headerValue(headers: rcp.ResponseHeaders, name: string): string {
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

/**
 * 展开短链（完全对齐原安卓 YunX VideoParseRepository.expandShortLink 单跳机制）：
 * 关闭 autoRedirect，逐跳读取 Location（最多 5 跳）；一旦某跳已落到目标平台非短链作品 URL（如小红书带 xsec_token 的笔记地址），
 * 立即停下返回，绝不在无平台 Cookie 的状态下继续跟随第二跳而落入登录墙/验证码页。
 */
async function expand(url: string, site: MediaSite): Promise<string> {
  let current = normalizeMediaUrl(url);
  if (!isShortVideoUrl(current, site) && videoId(current, site)) return current;
  const ua = (site === MediaSite.Douyin || site === MediaSite.Kuaishou) ? DOUYIN_UA_MEDIA : DOUYIN_UA_DESKTOP;
  const headers: rcp.RequestHeaders = site === MediaSite.Kuaishou
    ? { 'user-agent': ua, 'referer': KUAISHOU_REFERER }
    : { 'user-agent': ua };

  const session = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: false }
    }
  });
  try {
    for (let hop = 0; hop < 5; hop++) {
      const reply = await session.fetch(new rcp.Request(current, 'GET', headers));
      if (reply.statusCode >= 300 && reply.statusCode < 400) {
        const rawLoc = headerValue(reply.headers, 'location');
        const next = resolveRedirectLocation(current, rawLoc);
        if (!next) break;
        // 若被跳到含 redirectPath 参数的登录墙，优先还原出原始笔记地址（保留 xsec_token）
        const redirParam = /[?&]redirectPath=([^&#]+)/i.exec(next);
        if (redirParam && redirParam[1]) {
          try {
            const decoded = decodeURIComponent(redirParam[1]);
            if (mediaSite(decoded) === site && videoId(decoded, site)) {
              return normalizeMediaUrl(decoded);
            }
          } catch (_) {}
        }
        current = next;
        if (!isShortVideoUrl(current, site) && mediaSite(current) === site && (site === MediaSite.Kuaishou || videoId(current, site))) {
          return current;
        }
        continue;
      }
      const effective = reply.effectiveUrl ? reply.effectiveUrl.toString() : current;
      if (effective) current = effective;
      break;
    }
  } finally {
    session.close();
  }

  if (mediaSite(current) !== site) {
    throw new Error('短链接未返回对应平台的作品地址');
  }
  if (site !== MediaSite.Kuaishou && !videoId(current, site)) {
    throw new Error('短链接未返回对应平台的作品地址');
  }
  return current;
}

async function fetchPage(address: string, referer: string): Promise<string> {
  const client = http.createHttp();
  try {
    const reply = await client.request(address, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      header: { 'User-Agent': DOUYIN_UA_MEDIA, 'Referer': referer },
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 4194304,
      usingCache: false
    });
    if (reply.responseCode !== 200 || typeof reply.result !== 'string') throw new Error('作品页面暂不可访问');
    return reply.result;
  } finally { client.destroy(); }
}

/** 尽力探测视频大小（Range 0-1）；不因部分 CDN 拒绝 Range 而阻断下载。 */
async function probeDouyinVideo(url: string): Promise<number> {
  const session = rcp.createSession();
  try {
    const headers: rcp.RequestHeaders = { 'range': 'bytes=0-1', 'referer': DOUYIN_REFERER, 'user-agent': DOUYIN_UA_MEDIA };
    const reply = await session.fetch(new rcp.Request(url, 'GET', headers));
    if (reply.statusCode < 200 || reply.statusCode >= 300) return -1;
    const type = String(reply.headers['content-type'] || '').toLowerCase();
    if (type.includes('text/html') || type.includes('json')) throw new Error('抖音返回的不是视频文件');
    const range = /\/([0-9]+)\s*$/.exec(String(reply.headers['content-range'] || ''));
    const raw = range ? range[1] : (reply.statusCode === 200 ? String(reply.headers['content-length'] || '') : '');
    const n = Number(raw);
    return raw && Number.isSafeInteger(n) && n > 2 ? n : -1;
  } catch (e) {
    if (e instanceof Error && e.message.startsWith('抖音返回')) throw e;
    return -1;
  } finally { session.close(); }
}

function imageExt(url: string): string {
  if (url.includes('.webp')) return 'webp';
  if (url.includes('.png')) return 'png';
  return 'jpg';
}

async function resolveDouyin(input: LinkInput): Promise<TransferSpec[]> {
  const run = douyinExtractor();
  if (!run) throw new Error('抖音解析组件未就绪，请回到首页重试');
  let targetUrl = normalizeMediaUrl(input.url);
  let id = videoId(targetUrl, MediaSite.Douyin);
  if (!id) {
    try {
      targetUrl = await expand(targetUrl, MediaSite.Douyin);
      id = videoId(targetUrl, MediaSite.Douyin);
    } catch (_) { id = ''; }
  }
  // 与安卓版 YunX DouyinParser 一致：只用提取出的干净 ID 重拼无埋点地址 www.douyin.com/{note|video}/{id}；
  // 短链展开失败时退回原短链让隐藏页跟随跳转。
  const type = /\/(?:share\/|m\/)?note\//i.test(targetUrl) ? 'note' : 'video';
  const page = id ? 'https://www.douyin.com/' + type + '/' + id : targetUrl;
  const payload = decodePayload(await run(page));
  if (payload.error) throw new Error('抖音页面脚本出错，请稍后重试');
  if (!id && /^[0-9]{10,24}$/.test(payload.id)) id = payload.id;
  if (!id) throw new Error('抖音未识别到作品 ID');
  if (id && payload.id && payload.id !== id) throw new Error('抖音页面返回的作品与链接不一致');
  const base = safeTitle(payload.title, 'douyin_' + id);
  const out: TransferSpec[] = [];
  if (payload.images.length > 0) {
    let n = 0;
    for (const raw of payload.images) {
      const url = normalizeMediaUrl(String(raw));
      if (!mediaHostAllowed(url, MediaSite.Douyin)) continue;
      n++;
      out.push(resolvedSpec(input, url, 'douyin', base + '_' + n.toString() + '.' + imageExt(url), -1, 'douyin:' + id + ':' + n.toString()));
    }
    if (out.length === 0) throw new Error('抖音图集没有可用的图片地址');
    return out;
  }
  const video = normalizeMediaUrl(payload.video);
  if (!video) throw new Error('抖音页面没有给出视频地址（可能需要登录或作品已删除）');
  if (!mediaHostAllowed(video, MediaSite.Douyin)) throw new Error('抖音视频地址来自未知域名，已拒绝');
  const size = await probeDouyinVideo(video);
  out.push(resolvedSpec(input, video, 'douyin', base + '.mp4', size, 'douyin:' + id));
  return out;
}

async function resolveKuaishou(input: LinkInput): Promise<TransferSpec[]> {
  let url = await expand(input.url, MediaSite.Kuaishou);
  url = url.replace('/fw/long-video/', '/fw/photo/').split('?')[0].split('#')[0];
  const id = videoId(url, MediaSite.Kuaishou) || videoId(input.url, MediaSite.Kuaishou) || Date.now().toString(36);
  const html = await fetchPage(url, KUAISHOU_REFERER);
  const parsed = kuaishouResult(html, id);
  const base = safeTitle(parsed.caption, 'kuaishou_' + id);
  const out: TransferSpec[] = [];
  if (parsed.video) {
    const cleanUrl = normalizeMediaUrl(parsed.video);
    let size = -1;
    const session = rcp.createSession();
    try {
      const headHeaders: rcp.RequestHeaders = { 'user-agent': DOUYIN_UA_MEDIA, 'referer': KUAISHOU_REFERER };
      const reply = await session.fetch(new rcp.Request(cleanUrl, 'HEAD', headHeaders));
      const rawSize = String(reply.headers['content-length'] || '');
      const n = Number(rawSize);
      if (reply.statusCode >= 200 && reply.statusCode < 300 && rawSize && Number.isSafeInteger(n) && n > 0) size = n;
    } catch (_) { size = -1; }
    finally { session.close(); }
    out.push(resolvedSpec(input, cleanUrl, 'kuaishou', base + '.mp4', size, 'kuaishou:' + id));
  }
  if (parsed.images.length > 0) {
    let n = 0;
    for (const img of parsed.images) {
      const cleanImg = normalizeMediaUrl(img);
      if (!mediaHostAllowed(cleanImg, MediaSite.Kuaishou)) continue;
      n++;
      out.push(resolvedSpec(input, cleanImg, 'kuaishou', base + '_' + n.toString() + '.jpg', -1, 'kuaishou:' + id + ':' + n.toString()));
    }
  }
  if (out.length === 0) throw new Error('快手作品页未提供可用视频或图集地址');
  return out;
}

export async function resolveLocalVideo(input: LinkInput): Promise<TransferSpec[]> {
  const site = mediaSite(input.url);
  if (site === MediaSite.Unknown) throw new Error('不支持此视频链接');
  if (site === MediaSite.Douyin) return resolveDouyin(input);
  if (site === MediaSite.Weibo) return resolveWeibo(input);
  if (site === MediaSite.Kuaishou) return resolveKuaishou(input);
  if (site === MediaSite.Xhs) {
    const expanded = await expand(input.url, MediaSite.Xhs);
    return resolveXhs(input, expanded);
  }
  const url = await expand(input.url, site);
  const id = videoId(url, site) || videoId(input.url, site);
  if (!id) throw new Error('未识别到作品 ID');
  const full = new LinkInput(); full.url = 'https://www.bilibili.com/video/' + id;
  full.name = input.name; full.size = input.size;
  const part = /[?&]p=([0-9]+)(?:[&#]|$)/.exec(url);
  if (part) full.url += '?p=' + part[1];
  return [await resolveBilibili(full)];
}
