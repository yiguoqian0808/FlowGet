import { PlatformAuthError } from '../core/PlatformAuth';
import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { resolvedSpec } from '../providers/Provider';
import {
  BiliDashTrack,
  biliMediaUrl,
  biliPart,
  biliQn,
  biliQualityLabel,
  pickBiliDashAudio,
  pickBiliDashVideo
} from '../core/BiliQuality';
import { getAccountCookie, UA_DESKTOP_CHROME } from './AccountStore';

// Independent implementation using the public Web metadata and playback interfaces.
// Do not request member-only quality, sign private requests, or retry blocked requests.
class VideoPart {
  cid: number = 0;
}
class VideoInfo {
  pages?: VideoPart[];
  bvid: string = '';
  cid: number = 0;
}
class InfoReply {
  message?: string;
  code: number = -1;
  data: VideoInfo = new VideoInfo();
}
class StreamFile {
  url: string = '';
  size: number = -1;
}
class DashItem {
  id: number = 0;
  baseUrl?: string;
  base_url?: string;
  backupUrl?: string[];
  backup_url?: string[];
  bandwidth: number = 0;
  codecid: number = 0;
}
class DashInfo {
  video?: DashItem[];
  audio?: DashItem[];
}
class StreamInfo {
  quality: number = 0;
  format: string = '';
  durl: StreamFile[] = [];
  dash?: DashInfo;
}
class StreamReply {
  code: number = -1;
  data: StreamInfo = new StreamInfo();
}

export function biliHeaders(): Record<string, string> {
  return { 'Referer': 'https://www.bilibili.com/', 'User-Agent': UA_DESKTOP_CHROME };
}

async function fetchText(address: string): Promise<string> {
  const client = http.createHttp();
  try {
    const headers = biliHeaders();
    const cookie = getAccountCookie('bilibili');
    if (cookie) headers['Cookie'] = cookie;
    const response = await client.request(address, {
      method: http.RequestMethod.GET,
      header: headers,
      usingCache: false,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 2097152
    });
    if (response.responseCode === 401) throw new PlatformAuthError('bilibili');
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('视频服务没有返回可用数据');
    const result = JSON.parse(response.result) as InfoReply;
    if (result && (result.code === -101 ||
      (result.code !== 0 && /未登录|请先登录|登录失效|需要登录/.test(result.message || '')))) {
      throw new PlatformAuthError('bilibili');
    }
    return response.result;
  } finally {
    client.destroy();
  }
}

export async function resolveBilibili(input: LinkInput, preference: string): Promise<TransferSpec> {
  const id = /^https?:\/\/(?:www\.|m\.)?bilibili\.com\/video\/(BV[0-9A-Za-z]{10}|av[0-9]+)(?:[/?#]|$)/i.exec(input.url);
  if (!id) throw new Error('本版仅支持普通 B 站视频完整地址');
  const key = id[1].toLowerCase().startsWith('av') ? 'aid=' + id[1].substring(2) : 'bvid=' + id[1];
  const info = JSON.parse(await fetchText('https://api.bilibili.com/x/web-interface/view?' + key)) as InfoReply;
  if (info.code !== 0 || !info.data || !/^BV[0-9A-Za-z]{10}$/.test(info.data.bvid) ||
    !Number.isSafeInteger(info.data.cid) || info.data.cid <= 0) throw new Error('视频不可访问');
  const bvid = info.data.bvid;
  const pages = info.data.pages || [];
  const cid = biliPart(input.url, info.data.cid, pages.map((page: VideoPart) => page.cid));
  return await biliStream(input, bvid, cid.toString(), preference);
}

export async function refreshBiliStream(identity: string, preference: string): Promise<TransferSpec> {
  const pair = /^(BV[0-9A-Za-z]{10}):([1-9][0-9]{0,19})$/.exec(identity);
  if (!pair) throw new Error('B 站任务缺少作品标识，请重新解析');
  return await biliStream(new LinkInput(), pair[1], pair[2], preference);
}

function toDashTracks(items: DashItem[] | undefined): BiliDashTrack[] {
  const out: BiliDashTrack[] = [];
  if (!Array.isArray(items)) return out;
  for (const item of items) {
    if (!item) continue;
    const candidates: string[] = [];
    if (item.baseUrl) candidates.push(item.baseUrl);
    if (item.base_url) candidates.push(item.base_url);
    const backups = item.backupUrl || item.backup_url;
    if (Array.isArray(backups)) {
      for (const b of backups) if (b) candidates.push(b);
    }
    let chosen = '';
    for (const u of candidates) {
      if (biliMediaUrl(u)) { chosen = u; break; }
    }
    if (!chosen) continue;
    const t = new BiliDashTrack();
    t.id = Number(item.id || 0);
    t.url = chosen;
    t.bandwidth = Number(item.bandwidth || 0);
    t.codecid = Number(item.codecid || 0);
    out.push(t);
  }
  return out;
}

async function probeBiliSize(url: string): Promise<number> {
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: true, timeout: { connectMs: 4000, transferMs: 5000 } }
    }
  });
  try {
    const h = biliHeaders();
    const reqHeaders: rcp.RequestHeaders = { 'Range': 'bytes=0-1', 'Referer': h['Referer'], 'User-Agent': h['User-Agent'] };
    const ck = getAccountCookie('bilibili');
    if (ck) reqHeaders['Cookie'] = ck;
    const reply = await session.fetch(new rcp.Request(url, 'GET', reqHeaders));
    if (reply.statusCode < 200 || reply.statusCode >= 300) return -1;
    const cr = reply.headers ? (reply.headers['content-range'] || reply.headers['Content-Range']) : undefined;
    const rawCr = Array.isArray(cr) ? String(cr[0] || '') : String(cr || '');
    const m = /\/([0-9]+)\s*$/.exec(rawCr);
    const rawLen = m ? m[1] : String((reply.headers && (reply.headers['content-length'] || reply.headers['Content-Length'])) || '');
    const n = Number(rawLen);
    return rawLen && Number.isSafeInteger(n) && n > 1024 ? n : -1;
  } catch (_) {
    return -1;
  } finally {
    session.close();
  }
}

async function fetchBiliDash(query: string): Promise<StreamReply | undefined> {
  try {
    const reply = JSON.parse(await fetchText('https://api.bilibili.com/x/player/playurl?' + query)) as StreamReply;
    if (reply.code === 0 && reply.data && reply.data.dash) return reply;
  } catch (e) {
    if (e instanceof PlatformAuthError) throw e;
  }
  return undefined;
}

async function fetchBiliSingle(query: string): Promise<StreamReply | undefined> {
  try {
    const reply = JSON.parse(await fetchText('https://api.bilibili.com/x/player/playurl?' + query)) as StreamReply;
    if (reply.code === 0 && reply.data && Array.isArray(reply.data.durl) && reply.data.durl.length === 1) {
      const file = reply.data.durl[0];
      if (file && typeof file.url === 'string' && biliMediaUrl(file.url)) return reply;
    }
  } catch (e) {
    if (e instanceof PlatformAuthError) throw e;
  }
  return undefined;
}

async function biliStream(input: LinkInput, bvid: string, cid: string, preference: string): Promise<TransferSpec> {
  const qn = biliQn(preference).toString();
  const dashQuery = 'bvid=' + bvid + '&cid=' + cid + '&qn=' + qn + '&fnver=0&fnval=4048&fourk=1&try_look=1';
  const singleBase = 'bvid=' + bvid + '&cid=' + cid + '&qn=' + qn + '&fnver=0&fnval=1&fourk=1';
  const settled = await Promise.all([
    fetchBiliDash(dashQuery),
    fetchBiliSingle(singleBase + '&platform=html5&high_quality=1'),
    fetchBiliSingle(singleBase)
  ]);
  const dashReply = settled[0];
  let singleReply: StreamReply | undefined = undefined;
  for (let i = 1; i < settled.length; i++) {
    const cand = settled[i];
    if (!cand) continue;
    if (!singleReply) {
      singleReply = cand;
    } else {
      const candSize = cand.data.durl[0]?.size || 0;
      const curSize = singleReply.data.durl[0]?.size || 0;
      if (cand.data.quality > singleReply.data.quality || (cand.data.quality === singleReply.data.quality && candSize > curSize)) {
        singleReply = cand;
      }
    }
  }

  const dashVideo = dashReply?.data?.dash ? pickBiliDashVideo(toDashTracks(dashReply.data.dash.video), preference) : undefined;
  const dashAudio = dashReply?.data?.dash ? pickBiliDashAudio(toDashTracks(dashReply.data.dash.audio)) : undefined;
  const singleQn = singleReply ? singleReply.data.quality : 0;

  // 若 DASH 音视频双轨可用且画质高于单文件流（如 1080P / 1080P+ / 1080P60 / 4K / 8K），优先使用 DASH 并下载完成后无损混流为 MP4
  if (dashVideo && dashAudio && (!singleReply || dashVideo.id > singleQn)) {
    const vSize = await probeBiliSize(dashVideo.url);
    const spec = resolvedSpec(input, dashVideo.url, 'bilibili', bvid + '-' + cid + '.mp4', vSize, bvid + ':' + cid);
    spec.audioUrl = dashAudio.url;
    spec.qualityLabel = biliQualityLabel(dashVideo.id) || '原画';
    return spec;
  }

  if (!singleReply) {
    throw new Error('B 站未提供可下载的视频流，请稍后重试或登录 B 站账号');
  }
  const file = singleReply.data.durl[0];
  const ext = /mp4/i.test(singleReply.data.format) ? 'mp4' : (/flv/i.test(singleReply.data.format) ? 'flv' : '');
  if (!ext) throw new Error('未知视频容器');
  const size = Number.isSafeInteger(file.size) && file.size > 0 ? file.size : -1;
  const spec = resolvedSpec(input, file.url, 'bilibili', bvid + '-' + cid + '.' + ext, size, bvid + ':' + cid);
  spec.qualityLabel = biliQualityLabel(singleReply.data.quality);
  return spec;
}
