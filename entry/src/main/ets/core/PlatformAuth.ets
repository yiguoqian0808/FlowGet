import { mediaSite, MediaSite, isShortVideoUrl, videoId } from './VideoPage';
import { classifyLink, LinkKind } from '../providers/Provider';

export class PlatformAuthError extends Error {
  key: string;
  constructor(key: string) {
    super('该链接需用户授权');
    this.key = key;
  }
}

export function platformAccount(url: string): string {
  const kind = classifyLink(url);
  if (kind === LinkKind.Quark || kind === LinkKind.UC) return kind;
  const site = mediaSite(url);
  if (site === MediaSite.Xhs || site === MediaSite.Douyin || site === MediaSite.Bilibili) return site;
  return '';
}

export function promptBeforeParse(url: string): string {
  const key = platformAccount(url);
  if (key === 'quark' || key === 'uc') return key;
  if (key === 'bilibili' && (isShortVideoUrl(url, MediaSite.Bilibili) || videoId(url, MediaSite.Bilibili))) return key;
  return '';
}

export function authFailureKey(url: string, message: string): string {
  if (!/需先登录|要求登录|需要登录|登录墙|登录态失效|会话已失效|请先登录|游客下载大小受限|Cookie.{0,8}失效|重新登录|需用户授权|可在「账号」页登录|需要先在「账号」页登录/i.test(message)) return '';
  return platformAccount(url);
}
