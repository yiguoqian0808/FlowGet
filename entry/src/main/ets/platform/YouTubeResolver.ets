import { http } from '@kit.NetworkKit';
import { TransferSpec } from '../core/Models';
import { pickQualityIndex } from '../core/MediaFormat';
import { LinkInput } from '../core/ShareText';
import { resolvedSpec } from '../providers/Provider';
import { getVideoQualityPreference } from './VideoResolver';

class YouTubeFormat {
  url: string = '';
  mimeType: string = '';
  contentLength: string = '';
  height: number = 0;
}
class YouTubeStreamingData {
  formats: YouTubeFormat[] = [];
}
class YouTubePlayer {
  streamingData: YouTubeStreamingData = new YouTubeStreamingData();
}

export function youtubeVideoId(raw: string): string {
  const short = /^https:\/\/youtu\.be\/([A-Za-z0-9_-]{11})(?:[/?#]|$)/i.exec(raw);
  if (short) return short[1];
  const long = /^https:\/\/(?:www\.|m\.)?youtube\.com\/(?:shorts|live)\/([A-Za-z0-9_-]{11})(?:[/?#]|$)/i.exec(raw);
  if (long) return long[1];
  const watch = /^https:\/\/(?:www\.|m\.)?youtube\.com\/watch\?([^#]+)/i.exec(raw);
  const id = watch ? /(?:^|&)v=([A-Za-z0-9_-]{11})(?:&|$)/.exec(watch[1]) : null;
  return id ? id[1] : '';
}

function playerJson(html: string): string {
  const marker = 'ytInitialPlayerResponse';
  const pos = html.indexOf(marker);
  if (pos < 0) return '';
  const start = html.indexOf('{', pos + marker.length);
  if (start < 0 || start - pos > 100) return '';
  let depth = 0;
  let quoted = false;
  let escaped = false;
  for (let i = start; i < html.length; i++) {
    const c = html.charAt(i);
    if (quoted) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === '"') quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) return html.substring(start, i + 1);
  }
  return '';
}

export function selectYoutubeProgressive(html: string, preference?: string): YouTubeFormat | undefined {
  const json = playerJson(html);
  if (!json) return undefined;
  const player = JSON.parse(json) as YouTubePlayer;
  const formats = player.streamingData?.formats;
  if (!Array.isArray(formats)) return undefined;
  const candidates: YouTubeFormat[] = [];
  for (const format of formats) {
    if (!format || typeof format.url !== 'string' || typeof format.mimeType !== 'string' ||
      !/^video\/mp4;.*codecs="[^"]+,[^"]+"/i.test(format.mimeType) ||
      !/^https:\/\/(?:[a-z0-9-]+\.)+googlevideo\.com(?:[/:?]|$)/i.test(format.url)) continue;
    const size = Number(format.contentLength);
    if (!Number.isSafeInteger(size) || size <= 0 || size > Number.MAX_SAFE_INTEGER) continue;
    candidates.push(format);
  }
  if (candidates.length === 0) return undefined;
  const pref = preference ?? getVideoQualityPreference();
  const idx = pickQualityIndex(candidates.map((f: YouTubeFormat) => f.height), pref);
  return idx >= 0 ? candidates[idx] : candidates[0];
}

export async function resolveYouTube(input: LinkInput): Promise<TransferSpec> {
  const id = youtubeVideoId(input.url);
  if (!id) throw new Error('仅支持 YouTube 普通视频、Shorts 和直播回放的完整链接');
  const request = http.createHttp();
  try {
    const response = await request.request('https://www.youtube.com/watch?v=' + id, {
      method: http.RequestMethod.GET,
      header: { 'Accept-Language': 'en-US,en;q=0.9' },
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 4194304
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('YouTube 页面暂不可访问');
    const format = selectYoutubeProgressive(response.result);
    if (!format) throw new Error('该视频未提供免登录的完整单文件格式；不处理需登录或分离音视频的内容');
    return resolvedSpec(input, format.url, 'youtube', id + '.mp4', Number(format.contentLength), id);
  } finally { request.destroy(); }
}
