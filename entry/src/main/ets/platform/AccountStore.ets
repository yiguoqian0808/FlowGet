import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export class AccountOption {
  key: string = '';
  label: string = '';
  hint: string = '';
  constructor(key: string, label: string, hint: string) {
    this.key = key;
    this.label = label;
    this.hint = hint;
  }
}

export const ACCOUNT_OPTIONS: AccountOption[] = [
  new AccountOption('quark', '夸克网盘', '粘贴 pan.quark.cn 的 Cookie（支持免转存与转存临时目录取链）'),
  new AccountOption('uc', 'UC 网盘', '粘贴 drive.uc.cn 的 Cookie'),
  new AccountOption('baidu', '百度网盘', '粘贴 pan.baidu.com 的 Cookie（需含 BDUSS 与 STOKEN）'),
  new AccountOption('xhs', '小红书', '粘贴 xiaohongshu.com 的 Cookie（用于通过登录墙）'),
  new AccountOption('bilibili', '哔哩哔哩', '粘贴 bilibili.com 的 Cookie（可选，用于登录态解析）')
];

let store: preferences.Preferences | undefined = undefined;
const cache: Map<string, string> = new Map<string, string>();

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
