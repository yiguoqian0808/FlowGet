// Pure local parsing of ordinary public page responses. No script execution.
export enum MediaSite { Unknown='unknown', Douyin='douyin', Kuaishou='kuaishou', Bilibili='bilibili' }
export function mediaSite(url: string): MediaSite {
  if (/^https:\/\/(?:[a-z0-9-]+\.)*(?:douyin\.com|iesdouyin\.com)(?:[/?#]|$)/i.test(url)) return MediaSite.Douyin;
  if (/^https:\/\/(?:[a-z0-9-]+\.)*(?:kuaishou\.com|chenzhongtech\.com|gifshow\.com)(?:[/?#]|$)/i.test(url)) return MediaSite.Kuaishou;
  if (/^https:\/\/(?:[a-z0-9-]+\.)*(?:bilibili\.com|b23\.tv|bili2233\.cn)(?:[/?#]|$)/i.test(url)) return MediaSite.Bilibili;
  return MediaSite.Unknown;
}
export function videoId(url: string, site: MediaSite): string {
  let m: RegExpExecArray | null = null;
  if (site === MediaSite.Douyin) m = /\/(?:video|note|slides)\/([0-9]{10,24})(?:[/?#]|$)/i.exec(url) || /[?&]modal_id=([0-9]{10,24})(?:[&#]|$)/i.exec(url);
  if (site === MediaSite.Kuaishou) m = /\/(?:short-video|fw\/photo|fw\/long-video)\/([a-z0-9_-]{1,80})(?:[/?#]|$)/i.exec(url);
  if (site === MediaSite.Bilibili) m = /\/video\/(BV[0-9A-Za-z]{10}|av[0-9]{1,20})(?:[/?#]|$)/i.exec(url);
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
class KPhoto { photoId: string = ''; caption: string = ''; mainMvUrls: AddressEntry[] = []; }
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

export function mediaHostAllowed(url: string, site: MediaSite): boolean {
  if (site === MediaSite.Kuaishou) return /^https:\/\/(?:[a-z0-9-]+\.)+(?:kwai\.net|ksapisrv\.com|kuaishou\.com|gifshow\.com)(?:[/?#]|$)/i.test(url);
  if (site === MediaSite.Douyin) return /^https:\/\/(?:[a-z0-9-]+\.)+(?:douyinvod\.com|douyin\.com|iesdouyin\.com|bytecdn\.cn|byteimg\.com)(?:[/?#]|$)/i.test(url);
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
export function kuaishouMedia(html: string, id: string): string {
  if (!id) return '';
  const raw = inlineObject(html, 'window.INIT_STATE');
  if (!raw) return '';
  const state = JSON.parse(raw) as Record<string, KNode>;
  const matches: KPhoto[] = [];
  for (const key of Object.keys(state)) {
    const node = state[key];
    if (!node || !node.photo) continue;
    if (node.photo.photoId === id || key === id) return firstAddress(node.photo.mainMvUrls, MediaSite.Kuaishou);
    matches.push(node.photo);
  }
  if (matches.length === 1 && !matches[0].photoId) return firstAddress(matches[0].mainMvUrls, MediaSite.Kuaishou);
  return '';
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
