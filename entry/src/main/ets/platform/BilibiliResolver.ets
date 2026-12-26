import { PlatformAuthError } from '../core/PlatformAuth';
import { http } from '@kit.NetworkKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { resolvedSpec } from '../providers/Provider';
import { getAccountCookie } from './AccountStore';

// Independent implementation using the public Web metadata and playback interfaces.
// Do not request member-only quality, sign private requests, or retry blocked requests.
class VideoInfo {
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
  format: string = '';
  durl: StreamFile[] = [];
}
class StreamReply {
  code: number = -1;
  data: StreamInfo = new StreamInfo();
}

async function fetchText(address: string): Promise<string> {
  const client = http.createHttp();
  try {
    const headers: Record<string, string> = { 'Referer': 'https://www.bilibili.com/' };
    const cookie = getAccountCookie('bilibili');
    if (cookie) headers['Cookie'] = cookie;
    const response = await client.request(address, {
      method: http.RequestMethod.GET,
      header: headers,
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

export async function resolveBilibili(input: LinkInput): Promise<TransferSpec> {
  const id = /^https?:\/\/(?:www\.|m\.)?bilibili\.com\/video\/(BV[0-9A-Za-z]{10}|av[0-9]+)(?:[/?#]|$)/i.exec(input.url);
  if (!id) throw new Error('本版仅支持普通 B 站视频完整地址');
  const key = id[1].toLowerCase().startsWith('av') ? 'aid=' + id[1].substring(2) : 'bvid=' + id[1];
  const info = JSON.parse(await fetchText('https://api.bilibili.com/x/web-interface/view?' + key)) as InfoReply;
  if (info.code !== 0 || !info.data || !/^BV[0-9A-Za-z]{10}$/.test(info.data.bvid) ||
    !Number.isSafeInteger(info.data.cid) || info.data.cid <= 0) throw new Error('视频不可访问');
  const bvid = info.data.bvid;
  const cid = info.data.cid.toString();
  const query = 'bvid=' + bvid + '&cid=' + cid + '&qn=16&fnval=1&platform=html5';
  const reply = JSON.parse(await fetchText('https://api.bilibili.com/x/player/playurl?' + query)) as StreamReply;
  if (reply.code !== 0 || !reply.data || !Array.isArray(reply.data.durl) || reply.data.durl.length !== 1) {
    throw new Error('该视频未返回完整单文件；不下载分离流或受限内容');
  }
  const file = reply.data.durl[0];
  if (!file || typeof file.url !== 'string' || !/^https:\/\/(?:[a-z0-9-]+\.)+bilivideo\.com(?:[/:?]|$)/i.test(file.url)) {
    throw new Error('未确认视频文件来源');
  }
  const ext = /mp4/i.test(reply.data.format) ? 'mp4' : (/flv/i.test(reply.data.format) ? 'flv' : '');
  if (!ext) throw new Error('未知视频容器');
  const size = Number.isSafeInteger(file.size) && file.size > 0 ? file.size : -1;
  return resolvedSpec(input, file.url, 'bilibili', bvid + '-' + cid + '.' + ext, size, bvid + ':' + cid);
}
