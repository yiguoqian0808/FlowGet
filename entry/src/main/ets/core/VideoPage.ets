// Pure local parsing of ordinary public page responses. No script execution.
export enum MediaSite {
  Unknown = 'unknown',
  Douyin = 'douyin',
  Kuaishou = 'kuaishou',
  Bilibili = 'bilibili',
  Weibo = 'weibo',
  Xhs = 'xhs'
}

export function mediaSite(url: string): MediaSite {
  if (/^https?:\/\/(?:[a-z0-9-]+\.)*(?:douyin\.com|iesdouyin\.com)(?:[/?#]|$)/i.test(url)) return MediaSite.Douyin;
  if (/^https?:\/\/(?:[a-z0-9-]+\.)*(?:kuaishou\.com|chenzhongtech\.com|gifshow\.com)(?:[/?#]|$)/i.test(url)) return MediaSite.Kuaishou;
  if (/^https?:\/\/(?:[a-z0-9-]+\.)*(?:bilibili\.com|b23\.tv|bili2233\.cn)(?:[/?#]|$)/i.test(url)) return MediaSite.Bilibili;
  if (/^https?:\/\/(?:[a-z0-9-]+\.)*(?:weibo\.com|weibo\.cn)(?:[/?#]|$)/i.test(url)) return MediaSite.Weibo;
  if (/^https?:\/\/(?:[a-z0-9-]+\.)*(?:xiaohongshu\.com|xhslink\.com|xhslink\.cn)(?:[/?#]|$)/i.test(url)) return MediaSite.Xhs;
  return MediaSite.Unknown;
}

export function isShortVideoUrl(url: string, site: MediaSite): boolean {
  if (site === MediaSite.Douyin) return /^https?:\/\/(?:v|jx)\.douyin\.com\/[A-Za-z0-9_-]+/i.test(url);
  if (site === MediaSite.Kuaishou) return /^https?:\/\/v\.kuaishou\.com\/[A-Za-z0-9._?%&+\-=/#]+/i.test(url) || /^https?:\/\/(?:www\.)?kuaishou\.com\/f\/[A-Za-z0-9]+/i.test(url);
  if (site === MediaSite.Bilibili) return /^https?:\/\/(?:b23\.tv|bili2233\.cn)\/[A-Za-z0-9]+/i.test(url);
  if (site === MediaSite.Xhs) return /^https?:\/\/xhslink\.(?:com|cn)\/[A-Za-z0-9._?%&+=/#@-]+/i.test(url);
  return false;
}

export function videoId(url: string, site: MediaSite): string {
  let m: RegExpExecArray | null = null;
  if (site === MediaSite.Douyin) {
    m = /\/(?:share\/|m\/)?(?:video|note|slides)\/([0-9]{10,24})(?:[/?#]|$)/i.exec(url) || /[?&]modal_id=([0-9]{10,24})(?:[&#]|$)/i.exec(url);
  } else if (site === MediaSite.Kuaishou) {
    m = /\/(?:short-video|fw\/photo|fw\/long-video|f)\/([a-z0-9_-]{1,80})(?:[/?#]|$)/i.exec(url);
  } else if (site === MediaSite.Bilibili) {
    m = /\/video\/(BV[0-9A-Za-z]{10}|av[0-9]{1,20})(?:[/?#]|$)/i.exec(url);
  } else if (site === MediaSite.Weibo) {
    m = /weibo\.com\/tv\/show\/[0-9]{4}:[0-9]+\?[^\s]*mid=([0-9]+)/i.exec(url)
      || /video\.weibo\.com\/show\?[^\s]*fid=([0-9]+:[0-9]+)/i.exec(url)
      || /weibo\.cn\/(?:status|statuses|detail)\/([0-9a-zA-Z]+)/i.exec(url)
      || /weibo\.com\/[0-9]+\/([0-9a-zA-Z]{6,})/i.exec(url);
  } else if (site === MediaSite.Xhs) {
    m = /xiaohongshu\.com\/(?:explore|discovery\/item|discovery|user\/profile\/[0-9a-zA-Z]+)\/([0-9a-zA-Z]{10,})/i.exec(url);
  }
  return m ? m[1] : '';
}

// Scan balanced JSON, respecting quoted braces and escaped quotes.
export function inlineObject(html: string, marker: string): string {
  const at = html.indexOf(marker);
  if (at < 0) return '';
  const tail = html.substring(at + marker.length);
  const start = /^\s*=\s*\{/.exec(tail);
  if (!start) return '';
  const from = at + marker.length + start[0].length - 1;
  let depth = 0; let quoted = false; let escaped = false;
  for (let i = from; i < html.length && i - from < 4194304; i++) {
    const c = html.charAt(i);
    if (quoted) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === '"') quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) return html.substring(from, i + 1);
  }
  return '';
}

class AddressEntry { url: string = ''; src: string = ''; }
class KRep {
  url: string = '';
  backupUrl?: string[];
  width?: number;
  height?: number;
  fileSize?: number;
  maxBitrate?: number;
  avgBitrate?: number;
}
class KAdapt { representation?: KRep[]; }
class KManifest { adaptationSet?: KAdapt[]; }
class KCdnEntry { cdn: string = ''; }
class KAtlas { cdnList: KCdnEntry[] = []; list: string[] = []; }
class KExtParams { atlas: KAtlas | undefined = undefined; }
class KPhoto {
  photoId: string = '';
  caption: string = '';
  mainMvUrls: AddressEntry[] = [];
  manifest?: KManifest;
  manifestH265?: KManifest;
  ext_params: KExtParams | undefined = undefined;
}
class KNode { photo: KPhoto | undefined = undefined; }
class DVideo { downloadAddr: AddressEntry[] = []; }
class DDetail { awemeId: string = ''; aweme_id: string = ''; video: DVideo | undefined = undefined; }
class DApp { videoDetail: DDetail | undefined = undefined; }
class DRender { app: DApp | undefined = undefined; }
class DAddress { url_list: string[] = []; }
class DRouterVideo { download_addr: DAddress | undefined = undefined; }
class DRouterItem { aweme_id: string = ''; video: DRouterVideo | undefined = undefined; }
class DRouterItems { item_list: DRouterItem[] = []; }
class DRouterNode { videoInfoRes: DRouterItems | undefined = undefined; }
class DRouter { loaderData: Record<string, DRouterNode> = {}; }

export class KuaishouParsed {
  caption: string = '';
  video: string = '';
  height: number = 0;
  streams: DouyinStream[] = [];
  images: string[] = [];
}

export function mediaHostAllowed(url: string, site: MediaSite): boolean {
  if (site === MediaSite.Kuaishou) {
    return /^https:\/\/(?:[a-z0-9-]+\.)+(?:kwai\.net|ksapisrv\.com|kuaishou\.com|gifshow\.com|yximgs\.com|kwimgs\.com|kwaicdn\.com|ksyuncdn\.com)(?:[/?#]|$)/i.test(url);
  }
  if (site === MediaSite.Douyin) {
    return /^https:\/\/(?:[a-z0-9-]+\.)+(?:douyinvod\.com|douyin\.com|iesdouyin\.com|douyinpic\.com|zjcdn\.com|amemv\.com|snssdk\.com|bytecdn\.cn|byteimg\.com|pstatp\.com|toutiaovod\.com|bdxiguavod\.com|ixigua\.com|bytevcloudcdn\.com|365yg\.com)(?:[/?#]|$)/i.test(url);
  }
  if (site === MediaSite.Weibo) {
    return /^https:\/\/(?:[a-z0-9-]+\.)+(?:sinaimg\.cn|weibocdn\.com|weibo\.com|weibo\.cn)(?:[/?#]|$)/i.test(url);
  }
  if (site === MediaSite.Xhs) {
    return /^https:\/\/(?:[a-z0-9-]+\.)+(?:xhscdn\.com|xiaohongshu\.com)(?:[/?#]|$)/i.test(url);
  }
  return false;
}

function firstAddress(items: AddressEntry[], site: MediaSite): string {
  if (!Array.isArray(items)) return '';
  for (const item of items) {
    if (!item) continue;
    const url = item.url || item.src;
    if (typeof url === 'string' && mediaHostAllowed(url, site)) return url;
  }
  return '';
}

function findKuaishouPhoto(html: string, id: string): KPhoto | undefined {
  const raw = inlineObject(html, 'window.INIT_STATE');
  if (!raw) return undefined;
  const state = JSON.parse(raw) as Record<string, KNode>;
  let fallback: KPhoto | undefined = undefined;
  for (const key of Object.keys(state)) {
    const node = state[key];
    if (!node || !node.photo) continue;
    if (id && (node.photo.photoId === id || key === id)) return node.photo;
    if (!fallback) fallback = node.photo;
  }
  return fallback;
}

export function kuaishouResult(html: string, id: string, preference: string = 'highest'): KuaishouParsed {
  const out = new KuaishouParsed();
  const photo = findKuaishouPhoto(html, id);
  if (!photo) return out;
  out.caption = typeof photo.caption === 'string' ? photo.caption : '';
  const candidates: DouyinStream[] = [];
  const seen = new Set<string>();
  const addCand = (rawUrl: string | undefined, height: number, size: number): void => {
    if (!rawUrl || typeof rawUrl !== 'string') return;
    if (!mediaHostAllowed(rawUrl, MediaSite.Kuaishou) || seen.has(rawUrl)) return;
    seen.add(rawUrl);
    const s = new DouyinStream();
    s.url = rawUrl;
    s.height = height;
    s.size = size;
    candidates.push(s);
  };
  const collectManifest = (manifest: KManifest | undefined): void => {
    const adaptSets = manifest?.adaptationSet;
    if (!Array.isArray(adaptSets)) return;
    for (const aset of adaptSets) {
      const reps = aset?.representation;
      if (!Array.isArray(reps)) continue;
      for (const rep of reps) {
        if (!rep) continue;
        const w = Number(rep.width || 0);
        const h = Number(rep.height || 0);
        const shortSide = (w > 0 && h > 0) ? Math.min(w, h) : (h || w || 0);
        const sz = Number(rep.fileSize || rep.maxBitrate || rep.avgBitrate || 0);
        addCand(rep.url, shortSide, sz);
        if (Array.isArray(rep.backupUrl) && rep.backupUrl.length > 0) {
          addCand(rep.backupUrl[0], shortSide, sz);
        }
      }
    }
  };
  collectManifest(photo.manifest);
  collectManifest(photo.manifestH265);
  if (Array.isArray(photo.mainMvUrls)) {
    for (const entry of photo.mainMvUrls) {
      if (entry) addCand(entry.url || entry.src, 0, 0);
    }
  }
  if (candidates.length > 0) {
    candidates.sort((a: DouyinStream, b: DouyinStream) => streamOrder(a, b, preference));
    out.streams = candidates;
    out.video = candidates[0].url;
    out.height = candidates[0].height;
  } else {
    out.video = firstAddress(photo.mainMvUrls, MediaSite.Kuaishou);
  }
  const atlas = photo.ext_params?.atlas;
  if (atlas && Array.isArray(atlas.cdnList) && atlas.cdnList.length > 0 && Array.isArray(atlas.list)) {
    const cdn = atlas.cdnList[0]?.cdn || '';
    if (cdn && /^[a-z0-9.-]+$/i.test(cdn)) {
      for (const route of atlas.list) {
        if (typeof route !== 'string' || !route) continue;
        const cleanRoute = route.startsWith('/') ? route : '/' + route;
        const full = 'https://' + cdn + cleanRoute;
        if (mediaHostAllowed(full, MediaSite.Kuaishou)) out.images.push(full);
      }
    }
  }
  return out;
}

export function kuaishouMedia(html: string, id: string): string {
  if (!id) return '';
  return kuaishouResult(html, id).video;
}

export function douyinMedia(html: string, id: string): string {
  if (!id) return '';
  const script = /<script\b[^>]*\bid=["']RENDER_DATA["'][^>]*>([\s\S]*?)<\/script\s*>/i.exec(html);
  const encoded = script ? script[1].trim() : '';
  const raw = encoded ? (encoded.startsWith('{') ? encoded : decodeURIComponent(encoded)) : inlineObject(html, 'window.SSR_RENDER_DATA');
  if (raw) {
    const render = JSON.parse(raw) as DRender;
    const detail = render.app?.videoDetail;
    if (detail && (detail.awemeId === id || detail.aweme_id === id) && detail.video) {
      const url = firstAddress(detail.video.downloadAddr, MediaSite.Douyin);
      if (url) return url;
    }
  }
  const routerText = inlineObject(html, 'window._ROUTER_DATA');
  if (!routerText) return '';
  const router = JSON.parse(routerText) as DRouter;
  if (!router.loaderData) return '';
  for (const key of Object.keys(router.loaderData)) {
    const items = router.loaderData[key]?.videoInfoRes?.item_list;
    if (!Array.isArray(items)) continue;
    for (const item of items) {
      if (!item || item.aweme_id !== id) continue;
      const urls = item.video?.download_addr?.url_list;
      if (!Array.isArray(urls)) continue;
      for (const url of urls) if (typeof url === 'string' && mediaHostAllowed(url, MediaSite.Douyin)) return url;
    }
  }
  return '';
}

export class DouyinStream {
  url: string = '';
  height: number = 0;
  size: number = 0;
}

// 竖屏以短边作为清晰度，手动档优先命中，其次向下，最后才向上。
export function streamOrder(a: DouyinStream, b: DouyinStream, quality: string): number {
  const limit = parseInt(quality, 10);
  if (limit > 0 && a.height !== b.height) {
    if (!a.height || !b.height) return b.height - a.height;
    if (a.height > limit && b.height > limit) return a.height - b.height;
    if (a.height > limit || b.height > limit) return a.height > limit ? 1 : -1;
    return b.height - a.height;
  }
  return b.size - a.size || b.height - a.height;
}
