import { TransferSpec } from '../core/Models';
import { LinkInput, parseInputs } from '../core/ShareText';
import { validateDirectUrl, urlFileName, safeRelativePath } from '../core/PathPolicy';
export enum LinkKind { Direct='direct', Quark='quark', Baidu='baidu', UC='uc', Xunlei='xunlei', OtherCloud='cloud', Dropbox='dropbox', PeerTube='peertube', VideoPage='video-page' }
export function classifyLink(url: string): LinkKind {
  const u = validateDirectUrl(url);
  if (/^https?:\/\/pan\.quark\.cn(?:[/:?]|$)/i.test(u)) return LinkKind.Quark;
  if (/^https?:\/\/pan\.baidu\.com(?:[/:?]|$)/i.test(u)) return LinkKind.Baidu;
  if (/^https?:\/\/drive\.uc\.cn(?:[/:?]|$)/i.test(u)) return LinkKind.UC;
  if (/^https?:\/\/pan\.xunlei\.com(?:[/:?]|$)/i.test(u)) return LinkKind.Xunlei;
  if (/^https?:\/\/(?:www\.)?(?:123pan\.com|123pan\.cn|115\.com|lanzou[a-z]*\.com)(?:[/:?]|$)/i.test(u)) return LinkKind.OtherCloud;
  if (/^https?:\/\/(?:www\.)?dropbox\.com(?:[/:?]|$)/i.test(u)) return LinkKind.Dropbox;
  if (/^https?:\/\/(?:[A-Za-z0-9-]+\.)*(?:bilibili\.com|b23\.tv|douyin\.com|iesdouyin\.com|tiktok\.com|youtube\.com|youtu\.be|vimeo\.com|kuaishou\.com|gifshow\.com|ixigua\.com|youku\.com|iqiyi\.com|mgtv\.com|qq\.com)(?:[/:?]|$)/i.test(u)) return LinkKind.VideoPage;
  if (peerTubeApi(u) !== '') return LinkKind.PeerTube;
  return LinkKind.Direct;
}
export class LinkLease { url: string = ''; expiresAt: number = 0; }
export class CloudItem { id: string = ''; name: string = ''; parentId: string = ''; directory: boolean = false; size: number = -1; }
export class FilePage { entries: CloudItem[] = []; nextCursor: string = ''; }
// 适配器需要持有授权会话；下载时按文件身份即时取链，不在扫描时获取所有链接。
export interface CloudProvider {
  listFiles(sessionId: string, folderId: string, cursor: string): Promise<FilePage>;
  resolveDownload(sessionId: string, fileId: string): Promise<LinkLease>;
}
export function directSpec(raw: string, name: string = '', size: number = -1): TransferSpec {
  const u = validateDirectUrl(raw);
  if (classifyLink(u) !== LinkKind.Direct) throw new Error('已识别平台页面，不能直接当作文件下载；请使用对应解析功能或合法下载地址');
  if (size !== -1 && (!Number.isSafeInteger(size) || size < 0)) throw new Error('文件大小无效');
  const s = new TransferSpec(); s.url = u; s.fileId = u; s.path = safeRelativePath(name.trim() || urlFileName(u)); s.size = size; return s;
}
// 只转换 Dropbox 官方支持的单文件分享；文件夹、私密页面不在此适配范围。
export function dropboxDownloadUrl(raw: string): string {
  const u = validateDirectUrl(raw);
  if (!/^https:\/\/(?:www\.)?dropbox\.com\/(?:s\/[^/?]+\/[^/?]+|scl\/fi\/[^/?]+\/[^/?]+)(?:\?|$)/i.test(u)) throw new Error('仅支持 Dropbox HTTPS 单文件分享链接，不支持文件夹');
  const split = u.indexOf('?');
  const base = split >= 0 ? u.substring(0, split) : u;
  const params = split >= 0 ? u.substring(split + 1).split('&') : [];
  const kept = params.filter((p: string) => !/^dl(?:=|$)|^raw(?:=|$)/i.test(p) && p !== '');
  kept.push('dl=1');
  return base + '?' + kept.join('&');
}

// PeerTube 公共视频观看页，依据实例自己的官方 API 查询，不猜测 CDN 地址。
export function peerTubeApi(raw: string): string {
  const m = /^(https:\/\/[A-Za-z0-9.-]+(?::[0-9]+)?)\/(?:w|videos\/watch)\/([A-Za-z0-9-]{8,64})(?:\/?(?:[?#].*)?)$/i.exec(raw);
  return m ? m[1] + '/api/v1/videos/' + m[2] : '';
}

export function resolvedSpec(input: LinkInput, url: string, provider: string, name: string, size: number, identity: string): TransferSpec {
  const s = new TransferSpec();
  s.url = validateDirectUrl(url); s.provider = provider; s.fileId = identity;
  s.path = safeRelativePath(input.name || name);
  s.size = input.size >= 0 ? input.size : size;
  if (input.size >= 0 && size >= 0 && input.size !== size) throw new Error('填写的文件大小与解析结果不一致');
  return s;
}

// 兼容原有纯逻辑 API；真实网盘和视频联网解析由平台层负责。
export function parseBatch(text: string): TransferSpec[] {
  return parseInputs(text).map((item: LinkInput) => directSpec(item.url, item.name, item.size));
}
