import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { pickQualityIndex } from '../core/MediaFormat';
import { LinkInput } from '../core/ShareText';
import { DouyinStream, streamOrder, MediaSite, mediaSite, isShortVideoUrl, videoId, kuaishouResult, mediaHostAllowed, inlineObject } from '../core/VideoPage';
import { resolveBilibili } from './BilibiliResolver';
import { resolveWeibo } from './WeiboResolver';
import { resolveXhs } from './XhsResolver';
import { getAccountCookie } from './AccountStore';
import { resolvedSpec } from '../providers/Provider';
import {
  DouyinPayload,
  decodePayload,
  douyinExtractor,
  cancelDouyinProbe,
  normalizeMediaUrl,
  safeTitle,
  DOUYIN_REFERER,
  IESDOUYIN_REFERER,
  DOUYIN_UA_DESKTOP,
  DOUYIN_UA_MEDIA
} from './DouyinWeb';

const KUAISHOU_REFERER = 'https://v.kuaishou.com/';
const TTWID_REGISTER_URL = 'https://ttwid.bytedance.com/ttwid/union/register/';
const PLAY_RATIOS: string[] = ['default', '1080p', '720p', '540p', '360p'];
const PLAY_HEIGHTS: number[] = [0, 1080, 720, 540, 360];
export const videoQualityOptions: string[] = ['highest', '1080p', '720p', '540p', '360p'];
let preferredVideoQuality: string = 'highest';

export function setVideoQualityPreference(value: string): void {
  preferredVideoQuality = videoQualityOptions.includes(value) ? value : 'highest';
}

export function getVideoQualityPreference(): string {
  return preferredVideoQuality;
}

let cachedTtwid: string = '';



class TtwidRegisterBody {
  redirect_url?: string;
}

class DouyinUrlNode {
  width?: number;
  height?: number;
  data_size?: number;
  uri?: string;
  url_list?: string[];
  urlList?: string[];
}

class DouyinRateNode {
  bit_rate?: number;
  play_addr?: DouyinUrlNode;
  playAddr?: DouyinUrlNode;
}

class DouyinVideoNode {
  vid?: string;
  play_addr?: DouyinUrlNode;
  playAddr?: DouyinUrlNode;
  play_addr_265?: DouyinUrlNode;
  play_addr_h264?: DouyinUrlNode;
  download_addr?: DouyinUrlNode;
  downloadAddr?: DouyinUrlNode;
  bit_rate?: DouyinRateNode[];
  bitRateList?: DouyinRateNode[];
}

class DouyinImageNode extends DouyinUrlNode {
  download_url_list?: string[];
  display_image?: DouyinUrlNode;
  owner_watermark_image?: DouyinUrlNode;
}

class DouyinImagePostNode {
  images?: DouyinImageNode[];
}

class DouyinRouterWork {
  aweme_id?: string;
  awemeId?: string;
  desc?: string;
  video?: DouyinVideoNode;
  images?: DouyinImageNode[];
  image_post_info?: DouyinImagePostNode;
}

class DouyinRouterRes {
  item_list?: DouyinRouterWork[];
  itemList?: DouyinRouterWork[];
}

class DouyinRouterPage {
  videoInfoRes?: DouyinRouterRes;
  video_info_res?: DouyinRouterRes;
}

class DouyinRouterRoot {
  loaderData?: Record<string, DouyinRouterPage>;
}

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

function headerValues(headers: rcp.ResponseHeaders, name: string): string[] {
  const low = name.toLowerCase();
  const out: string[] = [];
  const keys = Object.keys(headers);
  for (const k of keys) {
    if (k.toLowerCase() === low) {
      const val = (headers as Record<string, Object>)[k];
      if (Array.isArray(val)) {
        const arr = val as Object[];
        for (let i = 0; i < arr.length; i++) {
          const item = arr[i];
          if (item !== undefined && item !== null) out.push(String(item));
        }
      } else if (val !== undefined && val !== null) {
        out.push(String(val));
      }
    }
  }
  return out;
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
      transfer: {
        autoRedirect: false,
        timeout: { connectMs: 5000, transferMs: 8000 }
      }
    }
  });
  try {
    for (let hop = 0; hop < 5; hop++) {
      const reply = await session.fetch(new rcp.Request(current, 'GET', headers));
      if (reply.statusCode >= 300 && reply.statusCode < 400) {
        const rawLoc = headerValue(reply.headers, 'location');
        const next = resolveRedirectLocation(current, rawLoc);
        if (!next) break;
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

async function fetchPage(address: string, referer: string, cookie: string = ''): Promise<string> {
  const client = http.createHttp();
  try {
    const reqHeaders: Record<string, string> = { 'User-Agent': DOUYIN_UA_MEDIA, 'Referer': referer };
    if (cookie) reqHeaders['Cookie'] = cookie;
    const reply = await client.request(address, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      header: reqHeaders,
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 4194304,
      usingCache: false
    });
    if (reply.responseCode !== 200 || typeof reply.result !== 'string') throw new Error('作品页面暂不可访问');
    return reply.result;
  } finally { client.destroy(); }
}

/** 尽力探测视频大小（Range 0-1）；复用共享 Session，遇 403/401 自动换桌面 UA 重试。 */
async function probeDouyinVideo(url: string, sharedSession?: rcp.Session): Promise<number> {
  const ownSession = !sharedSession;
  const session = sharedSession || rcp.createSession({
    requestConfiguration: {
      transfer: { timeout: { connectMs: 4000, transferMs: 5000 } }
    }
  });
  try {
    const uas: string[] = url.includes('-web.douyinvod.com')
      ? [DOUYIN_UA_DESKTOP, DOUYIN_UA_MEDIA]
      : [DOUYIN_UA_MEDIA, DOUYIN_UA_DESKTOP];
    for (let i = 0; i < uas.length; i++) {
      const headers: rcp.RequestHeaders = { 'range': 'bytes=0-1', 'referer': DOUYIN_REFERER, 'user-agent': uas[i] };
      const reply = await session.fetch(new rcp.Request(url, 'GET', headers));
      if ((reply.statusCode === 403 || reply.statusCode === 401) && i === 0) continue;
      if (reply.statusCode < 200 || reply.statusCode >= 300) return -1;
      const type = headerValue(reply.headers, 'content-type').toLowerCase();
      if (type.includes('text/html') || type.includes('json')) throw new Error('抖音返回的不是视频文件');
      const contentRange = headerValue(reply.headers, 'content-range');
      const range = /\/([0-9]+)\s*$/.exec(contentRange);
      const raw = range ? range[1] : (reply.statusCode === 200 ? headerValue(reply.headers, 'content-length') : '');
      const n = Number(raw);
      return raw && Number.isSafeInteger(n) && n > 2 ? n : -1;
    }
    return -1;
  } catch (e) {
    if (e instanceof Error && e.message.startsWith('抖音返回')) throw e;
    return -1;
  } finally {
    if (ownSession) session.close();
  }
}

/**
 * 并发探测 aweme/v1/play 无水印直链（default 原画 / 1080p / 720p / 540p / 360p）：
 * 先用 autoRedirect=false 拿 302 Location（零正文传输，避免跨站重定向丢失 Range 导致 30MB+ 超时），
 * 再直连 CDN 发 HEAD / Range:0-1 读取真实字节数。
 */
async function probeDouyinPlay(videoUri: string): Promise<DouyinStream | undefined> {
  if (!videoUri || !/^[A-Za-z0-9_-]{6,64}$/.test(videoUri)) return undefined;
  const redirSession = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: false, timeout: { connectMs: 4000, transferMs: 5000 } }
    }
  });
  try {
    const baseHeaders: rcp.RequestHeaders = {
      'referer': IESDOUYIN_REFERER,
      'user-agent': DOUYIN_UA_MEDIA
    };
    const rangeHeaders: rcp.RequestHeaders = {
      'range': 'bytes=0-1',
      'referer': IESDOUYIN_REFERER,
      'user-agent': DOUYIN_UA_MEDIA
    };
    const limit = preferredVideoQuality === 'highest' ? 0 : PLAY_RATIOS.indexOf(preferredVideoQuality);
    const startIdx = Math.max(0, limit);
    const probeOne = async (idx: number): Promise<DouyinStream | undefined> => {
      const ratio = PLAY_RATIOS[idx];
      let currentUrl = `https://aweme.snssdk.com/aweme/v1/play/?video_id=${encodeURIComponent(videoUri)}&ratio=${ratio}&line=0`;
      try {
        // 最多跟随 3 跳重定向，拿到最终 CDN 地址
        for (let hop = 0; hop < 3; hop++) {
          const hopReply = await redirSession.fetch(new rcp.Request(currentUrl, 'GET', rangeHeaders));
          if (hopReply.statusCode >= 300 && hopReply.statusCode < 400) {
            const loc = resolveRedirectLocation(currentUrl, headerValue(hopReply.headers, 'location'));
            if (!loc) return undefined;
            currentUrl = normalizeMediaUrl(loc);
            continue;
          }
          if (hopReply.statusCode < 200 || hopReply.statusCode >= 300) return undefined;
          const ctype = headerValue(hopReply.headers, 'content-type').toLowerCase();
          if (ctype.includes('text/html') || ctype.includes('json')) return undefined;
          const range = /\/([0-9]+)\s*$/.exec(headerValue(hopReply.headers, 'content-range'));
          const rawLen = range ? range[1] : headerValue(hopReply.headers, 'content-length');
          const size = Number(rawLen);
          if (!rawLen || !Number.isSafeInteger(size) || size <= 1024) return undefined;
          if (!mediaHostAllowed(currentUrl, MediaSite.Douyin)) return undefined;
          const item = new DouyinStream();
          item.url = currentUrl;
          item.size = size;
          item.height = PLAY_HEIGHTS[idx];
          return item;
        }
        // 3 跳后直连最终 CDN 做一次 HEAD/Range 探测
        if (!mediaHostAllowed(currentUrl, MediaSite.Douyin)) return undefined;
        const headReply = await redirSession.fetch(new rcp.Request(currentUrl, 'HEAD', baseHeaders));
        const headLen = Number(headerValue(headReply.headers, 'content-length'));
        if (headReply.statusCode >= 200 && headReply.statusCode < 300 && Number.isSafeInteger(headLen) && headLen > 1024) {
          const item = new DouyinStream();
          item.url = currentUrl;
          item.size = headLen;
          item.height = PLAY_HEIGHTS[idx];
          return item;
        }
        return undefined;
      } catch (_) {
        return undefined;
      }
    };
    const probeBatch = async (indices: number[]): Promise<DouyinStream[]> => {
      const out: DouyinStream[] = [];
      for (const item of await Promise.all(indices.map((idx: number) => probeOne(idx)))) {
        if (item) out.push(item);
      }
      return out;
    };
    const primaryIndices: number[] = [];
    for (let i = startIdx; i < PLAY_RATIOS.length; i++) primaryIndices.push(i);
    let available = await probeBatch(primaryIndices);
    if (available.length === 0 && startIdx > 0) {
      const fallbackIndices: number[] = [];
      for (let i = 0; i < startIdx; i++) fallbackIndices.push(i);
      available = await probeBatch(fallbackIndices);
    }
    if (available.length === 0) return undefined;
    if (preferredVideoQuality === 'highest') {
      let best = available[0];
      for (const item of available) {
        if (item.size > best.size) best = item;
      }
      return best;
    }
    const picked = pickQualityIndex(available.map((v: DouyinStream) => v.height), preferredVideoQuality);
    return picked >= 0 ? available[picked] : available[0];
  } finally {
    redirSession.close();
  }
}

function extractTtwidFromCookies(setCookies: string[]): string {
  for (const line of setCookies) {
    const m = /(?:^|;\s*|\b)ttwid=([^;\s]+)/i.exec(line);
    if (m && m[1]) return m[1];
  }
  return '';
}

async function registerDouyinTtwid(): Promise<string> {
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: {
        autoRedirect: false,
        timeout: { connectMs: 5000, transferMs: 8000 }
      }
    }
  });
  try {
    const body = '{"region":"cn","aid":1768,"needFid":false,"service":"www.iesdouyin.com","union":true,"fid":""}';
    const headers: rcp.RequestHeaders = {
      'user-agent': DOUYIN_UA_MEDIA,
      'referer': IESDOUYIN_REFERER,
      'content-type': 'application/json'
    };
    const req = new rcp.Request(TTWID_REGISTER_URL, 'POST', headers, body);
    const resp = await session.fetch(req);
    if (resp.statusCode < 200 || resp.statusCode >= 300) return '';
    let ttwid = extractTtwidFromCookies(headerValues(resp.headers, 'set-cookie'));
    const rawBody = resp.toString() || '';
    if (rawBody) {
      try {
        const parsed = JSON.parse(rawBody) as TtwidRegisterBody;
        if (parsed.redirect_url && /^https?:\/\//i.test(parsed.redirect_url)) {
          const cbResp = await session.fetch(new rcp.Request(normalizeMediaUrl(parsed.redirect_url), 'GET', {
            'user-agent': DOUYIN_UA_MEDIA,
            'referer': IESDOUYIN_REFERER
          }));
          const cbTtwid = extractTtwidFromCookies(headerValues(cbResp.headers, 'set-cookie'));
          if (cbTtwid) ttwid = cbTtwid;
        }
      } catch (_) {}
    }
    return ttwid;
  } catch (_) {
    return '';
  } finally {
    session.close();
  }
}

function firstNodeUrl(node: DouyinUrlNode | undefined): string {
  if (!node) return '';
  const list = node.url_list || node.urlList;
  if (!Array.isArray(list)) return '';
  for (const u of list) {
    if (typeof u === 'string' && u.trim() && !u.includes('.m3u8')) return u.trim();
  }
  return list.length > 0 && typeof list[0] === 'string' ? list[0].trim() : '';
}

/**
 * 对齐安卓版 DouyinParser.fetchWorkData：当隐藏 WebView 超时或未取到媒体时，
 * 回退请求 iesdouyin 分享页 SSR 的 window._ROUTER_DATA（自动注册/刷新匿名 ttwid）。
 */
async function fetchDouyinShareFallback(id: string, type: string): Promise<DouyinPayload | undefined> {
  if (!id) return undefined;
  const shareUrl = `https://www.iesdouyin.com/share/${type}/${id}/`;
  const userCookie = getAccountCookie('douyin');
  for (let attempt = 0; attempt < 2; attempt++) {
    if (attempt === 1) cachedTtwid = '';
    if (!cachedTtwid) cachedTtwid = await registerDouyinTtwid();
    const cookieParts: string[] = [];
    if (cachedTtwid) cookieParts.push(`ttwid=${cachedTtwid}`);
    if (userCookie) cookieParts.push(userCookie);
    try {
      const html = await fetchPage(shareUrl, IESDOUYIN_REFERER, cookieParts.join('; '));
      const routerText = inlineObject(html, 'window._ROUTER_DATA');
      if (!routerText) continue;
      const router = JSON.parse(routerText) as DouyinRouterRoot;
      const ld = router.loaderData;
      if (!ld) continue;
      let work: DouyinRouterWork | undefined = undefined;
      for (const k of Object.keys(ld)) {
        const page = ld[k];
        const res = page?.videoInfoRes || page?.video_info_res;
        const list = res?.item_list || res?.itemList;
        if (Array.isArray(list) && list.length > 0 && list[0]) {
          work = list[0];
          break;
        }
      }
      if (!work) continue;
      const out = new DouyinPayload();
      out.id = String(work.aweme_id || work.awemeId || id);
      out.title = typeof work.desc === 'string' ? work.desc : '';
      const rawImgs = (work.images && work.images.length > 0) ? work.images : (work.image_post_info?.images || []);
      if (Array.isArray(rawImgs) && rawImgs.length > 0) {
        for (const img of rawImgs) {
          let u = firstNodeUrl(img);
          if (!u && img.display_image) u = firstNodeUrl(img.display_image);
          if (!u && img.owner_watermark_image) u = firstNodeUrl(img.owner_watermark_image);
          if (!u && Array.isArray(img.download_url_list) && img.download_url_list.length > 0) {
            u = String(img.download_url_list[0] || '');
          }
          if (u) out.images.push(u);
        }
      }
      if (out.images.length === 0 && work.video) {
        const playNode = work.video.play_addr || work.video.playAddr;
        out.videoUri = (playNode?.uri && !playNode.uri.startsWith('http')) ? playNode.uri : (work.video.vid || '');
        let vUrl = firstNodeUrl(playNode) || firstNodeUrl(work.video.play_addr_h264) || firstNodeUrl(work.video.download_addr || work.video.downloadAddr);
        const rates = work.video.bit_rate || work.video.bitRateList;
        const addStream = (node: DouyinUrlNode | undefined, bitrate: number): void => {
          if (!node) return;
          const url = firstNodeUrl(node);
          if (!url) return;
          if (!vUrl) vUrl = url;
          const candidate = new DouyinStream();
          candidate.url = url;
          candidate.height = Math.min(node.width || 0, node.height || 0) || node.height || node.width || 0;
          candidate.size = node.data_size || bitrate;
          out.streams.push(candidate);
        };
        if (Array.isArray(rates)) {
          for (const r of rates.slice(0, 30)) addStream(r.play_addr || r.playAddr, r.bit_rate || 0);
        }
        addStream(work.video.play_addr_265, 0);
        addStream(work.video.play_addr_h264, 0);
        addStream(playNode, 0);
        if (vUrl) out.video = vUrl.replace('/playwm/', '/play/');
      }
      if (out.images.length > 0 || out.video || out.videoUri) return out;
    } catch (_) {
      continue;
    }
  }
  return undefined;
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
  const type = /\/(?:share\/|m\/)?note\//i.test(targetUrl) ? 'note' : 'video';
  const desktopPage = id ? `https://www.douyin.com/${type}/${id}` : targetUrl;
  const mobilePage = id ? `https://m.douyin.com/share/${type}/${id}` : undefined;

  let payload: DouyinPayload | undefined = undefined;
  let webError = '';
  let shareWon = false;

  // 分享页通常较快但只有预览流，视频额外等待网页提供多码率候选。
  const webPromise: Promise<DouyinPayload | undefined> = run(desktopPage, mobilePage)
    .then((raw: string): DouyinPayload | undefined => {
      const p = decodePayload(raw);
      if (p.error === 'not_found') {
        throw new Error('抖音作品不存在或已被作者删除');
      }
      if (p.error) {
        webError = '抖音页面脚本执行异常';
        return undefined;
      }
      return (p.images.length > 0 || p.video || p.videoUri) ? p : undefined;
    })
    .catch((e: Object): DouyinPayload | undefined => {
      const msg = e instanceof Error ? e.message : '';
      if (msg.includes('不存在或已被作者删除')) throw new Error(msg);
      if (!shareWon) webError = msg;
      return undefined;
    });

  if (id) {
    const sharePromise: Promise<DouyinPayload | undefined> = fetchDouyinShareFallback(id, type)
      .catch((): DouyinPayload | undefined => undefined);
    payload = await new Promise<DouyinPayload | undefined>((
      resolve: (v: DouyinPayload | undefined) => void,
      reject: (err: Error) => void
    ) => {
      let finished = false;
      let pending = 2;
      let first: DouyinPayload | undefined = undefined;
      let timer = -1;
      const finish = (): void => {
        if (finished) return;
        finished = true;
        if (timer >= 0) clearTimeout(timer);
        if (shareWon && pending > 0) cancelDouyinProbe();
        resolve(first);
      };
      const done = (res: DouyinPayload | undefined, fromShare: boolean): void => {
        if (finished) return;
        pending--;
        if (res && (!res.id || res.id === id)) {
          if (!first) {
            first = res;
            shareWon = fromShare;
          } else if (!res.images.length && !first.images.length) {
            first.streams = first.streams.concat(res.streams);
            first.videoUri = first.videoUri || res.videoUri;
            if (res.video) first.streams.push({url: res.video, height: 0, size: 0});
          }
          if (res.images.length || !fromShare || !pending) { finish(); return; }
          // 分享页拿到 videoUri 后可通过 ratio=default 命中原视频，适当等待桌面页补全多码率即可
          timer = setTimeout(finish, first.videoUri ? 3500 : 8000);
        }
        if (!pending) finish();
      };
      webPromise.then(
        (res: DouyinPayload | undefined) => done(res, false),
        (err: Object) => {
          if (first) { finish(); return; }
          if (!finished) {
            finished = true;
            reject(err instanceof Error ? err : new Error(String(err)));
          }
        }
      );
      sharePromise.then((res: DouyinPayload | undefined) => done(res, true));
    });
  } else {
    payload = await webPromise;
  }

  if (!payload) {
    throw new Error(webError || '抖音解析超时，若遇平台风控可在「账号」页登录抖音后重试');
  }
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
  const quality = preferredVideoQuality;
  const streams = payload.streams.slice();
  if (video) streams.push({ url: video, height: 0, size: 0 });
  streams.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, quality));
  const seen = new Set<string>();
  const probeSession = rcp.createSession({
    requestConfiguration: {
      transfer: { timeout: { connectMs: 4000, transferMs: 5000 } }
    }
  });
  const verified: DouyinStream[] = [];
  let bestPlay: DouyinStream | undefined = undefined;
  try {
    const probes: Promise<DouyinStream | undefined>[] = [];
    for (const stream of streams) {
      if (!stream || typeof stream.url !== 'string') continue;
      const url = normalizeMediaUrl(stream.url.replace('/playwm/', '/play/'));
      if (!mediaHostAllowed(url, MediaSite.Douyin) || seen.has(url) || url.includes('.m3u8')) continue;
      seen.add(url);
      const height = stream.height;
      probes.push(probeDouyinVideo(url, probeSession).then((size: number): DouyinStream | undefined => {
        if (size <= 1024) return undefined;
        return { url, size, height };
      }).catch((): undefined => undefined));
      if (probes.length >= 10) break;
    }
    const playPromise = probeDouyinPlay(payload.videoUri);
    const probed = await Promise.all(probes);
    bestPlay = await playPromise;
    for (const candidate of probed) {
      if (candidate) verified.push(candidate);
    }
  } finally {
    probeSession.close();
  }
  if (bestPlay) verified.push(bestPlay);
  if (verified.length) {
    verified.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, quality));
    const best = verified[0];
    const spec = resolvedSpec(input, best.url, 'douyin', base + '.mp4', best.size, 'douyin:' + id);
    if (bestPlay && best.url === bestPlay.url && best.height === 0) {
      spec.qualityLabel = '原画';
    } else if (best.height > 0) {
      spec.qualityLabel = best.height.toString() + 'P';
    }
    return [spec];
  }

  if (!video) {
    throw new Error(webError || '抖音页面未返回视频地址（可能需要先在「账号」页登录抖音，或作品已删除）');
  }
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
  const parsed = kuaishouResult(html, id, preferredVideoQuality);
  const base = safeTitle(parsed.caption, 'kuaishou_' + id);
  const out: TransferSpec[] = [];
  const rawCandidates: DouyinStream[] = parsed.streams.length > 0
    ? parsed.streams.slice(0, 8)
    : (parsed.video ? [{ url: parsed.video, height: parsed.height, size: 0 }] : []);
  if (rawCandidates.length > 0) {
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: true, timeout: { connectMs: 4000, transferMs: 5000 } }
      }
    });
    const verified: DouyinStream[] = [];
    try {
      const headHeaders: rcp.RequestHeaders = { 'user-agent': DOUYIN_UA_MEDIA, 'referer': KUAISHOU_REFERER };
      const rangeHeaders: rcp.RequestHeaders = { 'range': 'bytes=0-1', 'user-agent': DOUYIN_UA_MEDIA, 'referer': KUAISHOU_REFERER };
      const probes = rawCandidates.map(async (cand: DouyinStream): Promise<DouyinStream | undefined> => {
        const cleanUrl = normalizeMediaUrl(cand.url);
        if (!mediaHostAllowed(cleanUrl, MediaSite.Kuaishou)) return undefined;
        try {
          const reply = await session.fetch(new rcp.Request(cleanUrl, 'HEAD', headHeaders));
          let rawSize = headerValue(reply.headers, 'content-length');
          let n = Number(rawSize);
          if (!(reply.statusCode >= 200 && reply.statusCode < 300 && rawSize && Number.isSafeInteger(n) && n > 1024)) {
            const r2 = await session.fetch(new rcp.Request(cleanUrl, 'GET', rangeHeaders));
            if (r2.statusCode >= 200 && r2.statusCode < 300) {
              const range = /\/([0-9]+)\s*$/.exec(headerValue(r2.headers, 'content-range'));
              rawSize = range ? range[1] : headerValue(r2.headers, 'content-length');
              n = Number(rawSize);
            }
          }
          if (rawSize && Number.isSafeInteger(n) && n > 1024) {
            return { url: cleanUrl, height: cand.height, size: n };
          }
        } catch (_) {}
        return undefined;
      });
      for (const item of await Promise.all(probes)) {
        if (item) verified.push(item);
      }
    } finally {
      session.close();
    }
    if (verified.length > 0) {
      verified.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, preferredVideoQuality));
      const best = verified[0];
      const spec = resolvedSpec(input, best.url, 'kuaishou', base + '.mp4', best.size, 'kuaishou:' + id);
      spec.qualityLabel = best.height > 0 ? (best.height.toString() + 'P') : '原画';
      out.push(spec);
    } else if (parsed.video) {
      const cleanUrl = normalizeMediaUrl(parsed.video);
      const spec = resolvedSpec(input, cleanUrl, 'kuaishou', base + '.mp4', -1, 'kuaishou:' + id);
      spec.qualityLabel = parsed.height > 0 ? (parsed.height.toString() + 'P') : '原画';
      out.push(spec);
    }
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
  if (site === MediaSite.Weibo) return resolveWeibo(input, preferredVideoQuality);
  if (site === MediaSite.Kuaishou) return resolveKuaishou(input);
  if (site === MediaSite.Xhs) {
    const expanded = await expand(input.url, MediaSite.Xhs);
    return resolveXhs(input, expanded, preferredVideoQuality);
  }
  const url = await expand(input.url, site);
  const id = videoId(url, site) || videoId(input.url, site);
  if (!id) throw new Error('未识别到作品 ID');
  const full = new LinkInput(); full.url = 'https://www.bilibili.com/video/' + id;
  full.name = input.name; full.size = input.size;
  const part = /[?&]p=([0-9]+)(?:[&#]|$)/.exec(url);
  if (part) full.url += '?p=' + part[1];
  return [await resolveBilibili(full, preferredVideoQuality)];
}
