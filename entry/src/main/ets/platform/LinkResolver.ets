import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { resolveGitHub } from './GitHubResolver';
import { resolveQuark } from './QuarkResolver';
import { resolveBaidu } from './BaiduResolver';
import { resolveBilibili } from './BilibiliResolver';
import { resolveLocalVideo } from './VideoResolver';
import { MediaSite, mediaSite } from '../core/VideoPage';
import { TransferSpec } from '../core/Models';
import { LinkInput, parseInputs } from '../core/ShareText';
import { validateDirectUrl, safeRelativePath, urlFileName } from '../core/PathPolicy';
import { LinkKind, classifyLink, platformLabel, directSpec, dropboxDownloadUrl, peerTubeApi, resolvedSpec } from '../providers/Provider';

class VideoResolution {
  id: number = 0;
}
class PublicVideoFile {
  fileDownloadUrl: string = '';
  size: number = -1;
  resolution: VideoResolution = new VideoResolution();
}
class PublicVideoPrivacy {
  id: number = 0;
}
class PublicVideo {
  uuid: string = '';
  name: string = '';
  downloadEnabled: boolean = false;
  isLive: boolean = false;
  privacy: PublicVideoPrivacy = new PublicVideoPrivacy();
  files: PublicVideoFile[] = [];
}

async function resolveDropbox(input: LinkInput): Promise<TransferSpec> {
  if (input.code) throw new Error('此网盘链接含访问码，请先在官方页面完成授权');
  const url = dropboxDownloadUrl(input.url);
  const session = rcp.createSession();
  try {
    const response = await session.fetch(new rcp.Request(url, 'HEAD'));
    if (response.statusCode < 200 || response.statusCode >= 300) throw new Error('Dropbox 下载未获允许或链接已失效');
    const type = String(response.headers['content-type'] || '').toLowerCase();
    const disposition = String(response.headers['content-disposition'] || '').toLowerCase();
    if (!disposition.includes('attachment') || type.includes('text/html') || type.includes('application/xhtml')) {
      throw new Error('未确认此分享是可下载文件，请在官方页面检查权限');
    }
    const rawSize = String(response.headers['content-length'] || '');
    const n = Number(rawSize);
    const size = rawSize !== '' && Number.isSafeInteger(n) && n >= 0 ? n : -1;
    return resolvedSpec(input, url, 'dropbox', urlFileName(url), size, url);
  } finally {
    session.close();
  }
}

async function resolvePeerTube(input: LinkInput): Promise<TransferSpec> {
  if (input.code) throw new Error('暂不支持需要密码的视频，请使用平台授权下载');
  const api = peerTubeApi(input.url);
  if (!api) throw new Error('无法识别 PeerTube 视频地址');
  const request = http.createHttp();
  try {
    const response = await request.request(api, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 2097152
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('视频信息读取失败，请检查地址或权限');
    const video = JSON.parse(response.result) as PublicVideo;
    if (video.downloadEnabled !== true || video.isLive === true || !video.privacy || (video.privacy.id !== 1 && video.privacy.id !== 2)) {
      throw new Error('该视频未允许公开下载，或属于直播及受限内容');
    }
    if (!Array.isArray(video.files)) throw new Error('该视频没有可直接下载的完整视频文件');
    let selected: PublicVideoFile | undefined = undefined;
    for (const f of video.files) {
      if (!f || typeof f.fileDownloadUrl !== 'string' || !/^https:\/\//i.test(f.fileDownloadUrl) ||
        !Number.isSafeInteger(f.size) || f.size < 1 || !f.resolution || f.resolution.id < 1) continue;
      if (!selected || f.resolution.id > selected.resolution.id || (f.resolution.id === selected.resolution.id && f.size > selected.size)) selected = f;
    }
    if (!selected) throw new Error('该视频暂无完整的授权下载文件（本版不合并分片）');
    const url = validateDirectUrl(selected.fileDownloadUrl);
    // 使用服务端视频 ID 而不是不可信标题作为文件名，避免路径注入及重名。
    const id = typeof video.uuid === 'string' && /^[a-zA-Z0-9-]{8,64}$/.test(video.uuid) ? video.uuid : api.substring(api.lastIndexOf('/') + 1);
    const ext = /\.(mp4|webm|mkv|mov)(?:\?|$)/i.exec(url);
    if (!ext) throw new Error('未确认视频容器格式，请使用平台提供的下载地址');
    const name = safeRelativePath(id + '-' + selected.resolution.id.toString() + '.' + ext[1].toLowerCase());
    return resolvedSpec(input, url, 'peertube', name, selected.size, api + ':' + selected.resolution.id.toString());
  } finally {
    request.destroy();
  }
}

export async function resolveInputBatch(text: string): Promise<TransferSpec[]> {
  const entries = parseInputs(text);
  const result: TransferSpec[] = [];
  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    try {
      const kind = classifyLink(entry.url);
      if (kind === LinkKind.Direct) {
        result.push(directSpec(entry.url, entry.name, entry.size));
      } else if (kind === LinkKind.Quark || kind === LinkKind.UC) {
        const files = await resolveQuark(entry, kind === LinkKind.UC);
        for (const file of files) result.push(file);
      } else if (kind === LinkKind.Baidu) {
        const files = await resolveBaidu(entry);
        for (const file of files) result.push(file);
      } else if (kind === LinkKind.GitHub) {
        const files = await resolveGitHub(entry);
        for (const file of files) result.push(file);
      } else if (kind === LinkKind.Dropbox) {
        result.push(await resolveDropbox(entry));
      } else if (kind === LinkKind.PeerTube) {
        result.push(await resolvePeerTube(entry));
      } else if (/^https?:\/\/(?:www\.|m\.)?bilibili\.com\/video\//i.test(entry.url)) {
        result.push(await resolveBilibili(entry));
      } else if (mediaSite(entry.url) !== MediaSite.Unknown) {
        // 抖音 / 快手 / B 站短链：本地解析，不再跳转网页。
        const files = await resolveLocalVideo(entry);
        for (const file of files) result.push(file);
      } else if (kind === LinkKind.VideoPage) {
        throw new Error(platformLabel(entry.url) + ' 本地解析尚未接入');
      } else {
        throw new Error(platformLabel(entry.url) + (entry.code ? '（已识别提取码）' : '') + ' 本地解析尚未接入');
      }
    } catch (e) {
      // 不将服务器异常、签名地址或提取码写入日志和用户提示。
      if (kindForError(entry.url) === LinkKind.Direct) throw new Error('第 ' + (i + 1).toString() + ' 个链接或文件路径无效，请检查输入');
      if (e instanceof Error && (e.message.includes('尚未接入') || e.message.startsWith('夸克') || e.message.startsWith('UC 网盘') || e.message.startsWith('百度网盘') || e.message.startsWith('分享中没有文件') || e.message.startsWith('抖音') || e.message.startsWith('快手') || e.message.startsWith('微博') || e.message.startsWith('小红书'))) throw new Error('第 ' + (i + 1).toString() + ' 个链接：' + e.message);
      throw new Error('第 ' + (i + 1).toString() + ' 个链接解析失败，请检查链接是否有效或需要登录');
    }
  }
  if (result.length > 10000) throw new Error('单批最多 10000 个文件');
  return result;
}

function kindForError(url: string): LinkKind {
  try { return classifyLink(url); } catch (_) { return LinkKind.Direct; }
}
