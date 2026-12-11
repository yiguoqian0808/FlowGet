import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { MediaSite, mediaSite, videoId, douyinMedia, kuaishouMedia } from '../core/VideoPage';
import { resolveBilibili } from './BilibiliResolver';
import { resolvedSpec } from '../providers/Provider';

async function expand(url: string, site: MediaSite): Promise<string> {
  if (videoId(url, site)) return url;
  const session = rcp.createSession();
  try {
    const reply = await session.fetch(new rcp.Request(url, 'HEAD'));
    const effective = reply.effectiveUrl;
    if (!effective || typeof effective !== 'string' || mediaSite(effective) !== site ||
      reply.statusCode < 200 || reply.statusCode >= 400 || !videoId(effective, site)) {
      throw new Error('短链接未返回对应平台的作品地址');
    }
    return effective;
  } finally { session.close(); }
}
async function publicPage(address: string): Promise<string> {
  const client = http.createHttp();
  try {
    const reply = await client.request(address, {
      method: http.RequestMethod.GET, expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000, readTimeout: 15000, maxLimit: 4194304,
      usingCache: false
    });
    if (reply.responseCode !== 200 || typeof reply.result !== 'string') throw new Error('作品页面暂不可访问');
    return reply.result;
  } finally { client.destroy(); }
}
export async function resolveLocalVideo(input: LinkInput): Promise<TransferSpec> {
  const site = mediaSite(input.url);
  if (site === MediaSite.Unknown || input.code) throw new Error('不支持此视频链接');
  const url = await expand(input.url, site);
  const id = videoId(url, site);
  if (!id) throw new Error('未识别到作品 ID');
  if (site === MediaSite.Bilibili) {
    const full = new LinkInput(); full.url = 'https://www.bilibili.com/video/' + id;
    full.name = input.name; full.size = input.size;
    const part = /[?&]p=([0-9]+)(?:[&#]|$)/.exec(url);
    if (part) full.url += '?p=' + part[1];
    return resolveBilibili(full);
  }
  const html = await publicPage(url);
  const media = site === MediaSite.Douyin ? douyinMedia(html, id) : kuaishouMedia(html, id);
  if (!media) throw new Error('作品页未提供可用单文件地址，请使用网页授权下载');
  // Confirm the actual content type, not just the URL suffix.
  const session = rcp.createSession();
  try {
    const reply = await session.fetch(new rcp.Request(media, 'HEAD'));
    const type = String(reply.headers['content-type'] || '').toLowerCase();
    if (reply.statusCode < 200 || reply.statusCode >= 300 || !type.includes('video/mp4')) throw new Error('未确认完整 MP4 文件');
    const rawSize = String(reply.headers['content-length'] || '');
    const n = Number(rawSize);
    const size = rawSize && Number.isSafeInteger(n) && n > 0 ? n : -1;
    return resolvedSpec(input, media, site, site + '-' + id + '.mp4', size, site + ':' + id);
  } finally { session.close(); }
}
