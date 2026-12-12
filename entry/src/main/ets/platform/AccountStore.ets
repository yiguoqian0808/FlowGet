import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export class AccountOption {
  key: string = '';
  label: string = '';
  hint: string = '';
  loginUrl: string = '';
  cookieUrls: string[] = [];
  requiredCookieKeys: string[] = [];
  constructor(
    key: string,
    label: string,
    hint: string,
    loginUrl: string,
    cookieUrls: string[],
    requiredCookieKeys: string[] = []
  ) {
    this.key = key;
    this.label = label;
    this.hint = hint;
    this.loginUrl = loginUrl;
    this.cookieUrls = cookieUrls;
    this.requiredCookieKeys = requiredCookieKeys;
  }
}

export const ACCOUNT_OPTIONS: AccountOption[] = [
  new AccountOption(
    'quark',
    '夸克网盘',
    '登录 pan.quark.cn 后自动获取会话，解除游客大小限制',
    'https://pan.quark.cn/?fr=pc&platform=pc',
    ['https://pan.quark.cn/', 'https://drive-pc.quark.cn/', 'https://quark.cn/', 'https://uop.quark.cn/'],
    ['__pus', '__puus', 'b-user-id']
  ),
  new AccountOption(
    'uc',
    'UC 网盘',
    '登录 drive.uc.cn 后自动获取会话',
    'https://drive.uc.cn/',
    ['https://drive.uc.cn/', 'https://pc-api.uc.cn/', 'https://uc.cn/'],
    []
  ),
  new AccountOption(
    'baidu',
    '百度网盘',
    '登录 pan.baidu.com 后自动获取 BDUSS 会话',
    'https://pan.baidu.com/',
    ['https://pan.baidu.com/', 'https://pan.baidu.com/disk/main', 'https://yun.baidu.com/', 'https://passport.baidu.com/', 'https://baidu.com/'],
    ['BDUSS', 'BDUSS_BFESS']
  ),
  new AccountOption(
    'xhs',
    '小红书',
    '登录 xiaohongshu.com 后自动通过笔记登录墙',
    'https://www.xiaohongshu.com/explore',
    ['https://www.xiaohongshu.com/', 'https://www.xiaohongshu.com/explore', 'https://xiaohongshu.com/', 'https://edith.xiaohongshu.com/'],
    ['web_session']
  ),
  new AccountOption(
    'bilibili',
    '哔哩哔哩',
    '登录 bilibili.com 后启用登录态解析',
    'https://passport.bilibili.com/login',
    ['https://www.bilibili.com/', 'https://api.bilibili.com/', 'https://passport.bilibili.com/', 'https://bilibili.com/'],
    ['SESSDATA', 'DedeUserID']
  )
];

let store: preferences.Preferences | undefined = undefined;
const cache: Map<string, string> = new Map<string, string>();

export function findAccountOption(key: string): AccountOption | undefined {
  for (const opt of ACCOUNT_OPTIONS) {
    if (opt.key === key) return opt;
  }
  return undefined;
}

/** 合并多组 Cookie 字符串并按 key 去重（后者覆盖前者）。 */
export function mergeCookieStrings(parts: string[]): string {
  const map = new Map<string, string>();
  for (const raw of parts) {
    if (!raw) continue;
    const segments = raw.split(';');
    for (const seg of segments) {
      const trimmed = seg.trim();
      const eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      const k = trimmed.substring(0, eq).trim();
      const v = trimmed.substring(eq + 1).trim();
      if (k && v) map.set(k, v);
    }
  }
  const out: string[] = [];
  map.forEach((v: string, k: string) => { out.push(k + '=' + v); });
  return out.join('; ');
}

export async function initAccounts(context: common.UIAbilityContext): Promise<void> {
  if (store) return;
  store = await preferences.getPreferences(context, 'flowget_accounts');
  for (const opt of ACCOUNT_OPTIONS) {
    const val = await store.get(opt.key, '');
    cache.set(opt.key, typeof val === 'string' ? val.trim() : '');
  }
}

export function getAccountCookie(key: string): string {
  return cache.get(key) || '';
}

export function hasAccountCookie(key: string): boolean {
  return getAccountCookie(key).length > 0;
}

export async function setAccountCookie(key: string, rawCookie: string): Promise<void> {
  const cleaned = rawCookie.replace(/[\r\n]+/g, ' ').trim();
  if (cleaned.length > 32768) throw new Error('Cookie 内容过长');
  cache.set(key, cleaned);
  if (store) {
    await store.put(key, cleaned);
    await store.flush();
  }
}

export async function clearAccountCookie(key: string): Promise<void> {
  cache.set(key, '');
  if (store) {
    await store.delete(key);
    await store.flush();
  }
}
