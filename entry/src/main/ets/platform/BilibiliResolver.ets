import { PlatformAuthError } from '../core/PlatformAuth';
import { http } from '@kit.NetworkKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { resolvedSpec } from '../providers/Provider';
import { biliMediaUrl, biliPart, biliQn, biliQualityLabel } from '../core/BiliQuality';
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
class StreamInfo {
  quality: number = 0;
  format: string = '';
  durl: StreamFile[] = [];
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
  const base = 'bvid=' + bvid + '&cid=' + cid + '&qn=' + qn + '&fnver=0&fnval=1&fourk=1';
  // 同时请求 pc 单流与 html5 高画质单流（未登录/部分视频 html5+high_quality=1 可达 720P/1080P，而普通 fnval=1 常被压到 360P/480P）
  const results = await Promise.all([
    fetchBiliSingle(base + '&platform=html5&high_quality=1'),
    fetchBiliSingle(base)
  ]);
  let reply: StreamReply | undefined = undefined;
  for (const cand of results) {
    if (!cand) continue;
    if (!reply) {
      reply = cand;
    } else {
      const candSize = cand.data.durl[0]?.size || 0;
      const curSize = reply.data.durl[0]?.size || 0;
      if (cand.data.quality > reply.data.quality || (cand.data.quality === reply.data.quality && candSize > curSize)) {
        reply = cand;
      }
    }
  }
  if (!reply) {
    throw new Error('B 站未提供可下载的完整单文件，暂不合并分离流');
  }
  const file = reply.data.durl[0];
  const ext = /mp4/i.test(reply.data.format) ? 'mp4' : (/flv/i.test(reply.data.format) ? 'flv' : '');
  if (!ext) throw new Error('未知视频容器');
  const size = Number.isSafeInteger(file.size) && file.size > 0 ? file.size : -1;
  const spec = resolvedSpec(input, file.url, 'bilibili', bvid + '-' + cid + '.' + ext, size, bvid + ':' + cid);
  spec.qualityLabel = biliQualityLabel(reply.data.quality);
  return spec;
}
