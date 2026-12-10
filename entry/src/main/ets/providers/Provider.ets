import { TransferSpec } from '../core/Models';
import { validateDirectUrl, urlFileName, safeRelativePath } from '../core/PathPolicy';
export enum LinkKind { Direct='direct', Quark='quark', Baidu='baidu', UC='uc', Xunlei='xunlei', OtherCloud='cloud' }
export function classifyLink(url: string): LinkKind {
  const u = validateDirectUrl(url);
  if (/^https?:\/\/pan\.quark\.cn(?:[/:?]|$)/i.test(u)) return LinkKind.Quark;
  if (/^https?:\/\/pan\.baidu\.com(?:[/:?]|$)/i.test(u)) return LinkKind.Baidu;
  if (/^https?:\/\/drive\.uc\.cn(?:[/:?]|$)/i.test(u)) return LinkKind.UC;
  if (/^https?:\/\/pan\.xunlei\.com(?:[/:?]|$)/i.test(u)) return LinkKind.Xunlei;
  if (/^https?:\/\/(?:www\.)?(?:123pan\.com|123pan\.cn|115\.com|lanzou[a-z]*\.com)(?:[/:?]|$)/i.test(u)) return LinkKind.OtherCloud;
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
  if (classifyLink(u) !== LinkKind.Direct) throw new Error('已识别网盘页面链接；该平台授权解析适配器尚未接入，请使用合法取得的文件下载地址');
  if (size !== -1 && (!Number.isSafeInteger(size) || size < 0)) throw new Error('文件大小无效');
  const s = new TransferSpec(); s.url = u; s.fileId = u; s.path = safeRelativePath(name.trim() || urlFileName(u)); s.size = size; return s;
}
// 批量输入：每行 URL，或 URL<TAB>相对路径<TAB>大小（字节）。
export function parseBatch(text: string): TransferSpec[] {
  const result: TransferSpec[] = [];
  const lines = text.split(/\r?\n/).filter((v: string) => v.trim().length > 0);
  if (lines.length > 10000) throw new Error('单批最多 10000 个文件');
  lines.forEach((line: string) => {
    const cols = line.split('\t');
    if (cols.length > 3) throw new Error('批量格式无效');
    const n = cols.length > 2 && cols[2].trim() !== '' ? Number(cols[2]) : -1;
    result.push(directSpec(cols[0], cols.length > 1 ? cols[1] : '', n));
  });
  if (result.length === 0) throw new Error('请输入至少一个下载链接');
  return result;
}
