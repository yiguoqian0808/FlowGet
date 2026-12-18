import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { buffer } from '@kit.ArkTS';

export const UA_QUARK_PC =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36 QuarkPC/6.0.8.649';
export const UA_BAIDU_WEB =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
export const UA_UC_WEB =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
export const UA_DESKTOP_CHROME =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

export class AccountOption {
  key: string = '';
  label: string = '';
  hint: string = '';
  loginUrl: string = '';
  userAgent: string = UA_DESKTOP_CHROME;
  /** 按优先级排序：前面的主域 Cookie 优先保留，不会被后面根域/子域的同名字段覆盖。 */
  cookieUrls: string[] = [];
  /** 自动检测时必须同时具备的关键 Cookie 字段（对齐 YunX-master）。 */
  requiredAllKeys: string[] = [];
  /** 触发自动保存前需要连续稳定采样的次数（百度要求 2 次）。 */
  stableSamples: number = 1;
  /** 是否需要排除页面刚打开时的游客基线（如小红书）。 */
  needsGuestBaseline: boolean = false;

  constructor(
    key: string,
    label: string,
    hint: string,
    loginUrl: string,
    userAgent: string,
    cookieUrls: string[],
    requiredAllKeys: string[] = [],
    stableSamples: number = 1,
    needsGuestBaseline: boolean = false
  ) {
    this.key = key;
    this.label = label;
    this.hint = hint;
    this.loginUrl = loginUrl;
    this.userAgent = userAgent;
    this.cookieUrls = cookieUrls;
    this.requiredAllKeys = requiredAllKeys;
    this.stableSamples = stableSamples;
    this.needsGuestBaseline = needsGuestBaseline;
  }
}

export const ACCOUNT_OPTIONS: AccountOption[] = [
  new AccountOption(
    'quark',
    '夸克网盘',
    '登录 pan.quark.cn 后自动捕获 __pus 与 __puus 会话',
    'https://pan.quark.cn/',
    UA_DESKTOP_CHROME,
    ['https://pan.quark.cn', 'https://pan.quark.cn/', 'https://drive-pc.quark.cn/', 'https://quark.cn'],
    ['__pus', '__puus'],
    1,
    false
  ),
  new AccountOption(
    'uc',
    'UC 网盘',
    '登录 drive.uc.cn 后自动捕获会话',
    'https://drive.uc.cn/',
    UA_UC_WEB,
    ['https://drive.uc.cn', 'https://drive.uc.cn/', 'https://pc-api.uc.cn/', 'https://fast.uc.cn/'],
    ['__pus'],
    1,
    false
  ),
  new AccountOption(
    'baidu',
    '百度网盘',
    '登录 pan.baidu.com 后自动捕获 BDUSS 与 Pan 域 STOKEN（不混入 Passport 假 STOKEN）',
    'https://pan.baidu.com/',
    UA_BAIDU_WEB,
    ['https://pan.baidu.com', 'https://pan.baidu.com/', 'https://pan.baidu.com/disk/main', 'https://baidu.com'],
    ['BDUSS', 'STOKEN'],
    2,
    false
  ),
  new AccountOption(
    'douyin',
    '抖音',
    '默认免登录解析；若遇平台登录墙或验证限制，可在此登录 douyin.com',
    'https://www.douyin.com/',
    '',
    ['https://www.douyin.com', 'https://douyin.com', 'https://www.iesdouyin.com'],
    ['sessionid'],
    1,
    true
  ),
  new AccountOption(
    'xhs',
    '小红书',
    '登录 xiaohongshu.com 后自动通过笔记登录墙',
    'https://www.xiaohongshu.com/explore',
    UA_DESKTOP_CHROME,
    ['https://www.xiaohongshu.com', 'https://www.xiaohongshu.com/explore', 'https://xiaohongshu.com'],
    ['web_session'],
    1,
    true
  ),
  new AccountOption(
    'bilibili',
    '哔哩哔哩',
    '登录 bilibili.com 后启用登录态解析',
    'https://passport.bilibili.com/login',
    UA_DESKTOP_CHROME,
    ['https://www.bilibili.com', 'https://bilibili.com', 'https://api.bilibili.com'],
    ['SESSDATA', 'DedeUserID'],
    1,
    false
  )
];

let store: preferences.Preferences | undefined = undefined;
const cache: Map<string, string> = new Map<string, string>();
let accountsUpdatedAt: number = 0;

class EncryptedCookieEnvelope {
  v: number = 1;
  iv: string = '';
  tag: string = '';
  ct: string = '';
  updatedAt: number = 0;
}

export class AccountSnapshot {
  updatedAt: number = 0;
  cookies: Record<string, string> = {};
}

export function findAccountOption(key: string): AccountOption | undefined {
  for (const opt of ACCOUNT_OPTIONS) {
    if (opt.key === key) return opt;
  }
  return undefined;
}

function isValidCookieName(name: string): boolean {
  if (!name) return false;
  return /^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$/.test(name);
}

function isValidCookieValue(value: string): boolean {
  if (!value) return false;
  const low = value.toLowerCase();
  if (low === 'undefined' || low === 'null') return false;
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code < 0x20 || code === 0x7f) return false;
  }
  return true;
}

/**
 * 清洗并合并多组 Cookie（对齐 YunX BaiduConstants.sanitizeCookie）：
 * 1. 先到优先（主域字段不被后续根域/子域同名字段覆盖）；
 * 2. 丢弃空值、undefined/null 脏值与控制字符；
 * 3. 按 key 排序，保证稳定采样对比一致。
 */
export function mergeCookieStrings(parts: string[]): string {
  const map = new Map<string, string>();
  for (const raw of parts) {
    if (!raw) continue;
    let body = raw.trim();
    if (/^cookie:/i.test(body)) body = body.substring(7).trim();
    const segments = body.split(/[;\r\n]+/);
    for (const seg of segments) {
      const trimmed = seg.trim();
      const eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      const k = trimmed.substring(0, eq).trim();
      const v = trimmed.substring(eq + 1).trim();
      if (!isValidCookieName(k) || !isValidCookieValue(v)) continue;
      if (!map.has(k)) {
        map.set(k, v);
      }
    }
  }
  const keys: string[] = [];
  map.forEach((_v: string, k: string) => { keys.push(k); });
  keys.sort();
  const out: string[] = [];
  for (const k of keys) {
    const v = map.get(k);
    if (v) out.push(k + '=' + v);
  }
  return out.join('; ');
}

export function hasCookieKey(cookie: string, key: string): boolean {
  if (!cookie || !key) return false;
  const prefix = key + '=';
  const parts = cookie.split(';');
  for (const p of parts) {
    const t = p.trim();
    if (t.startsWith(prefix) && t.length > prefix.length) return true;
  }
  return false;
}

export function isCookieComplete(opt: AccountOption, cookie: string): boolean {
  if (!cookie) return false;
  for (const k of opt.requiredAllKeys) {
    if (!hasCookieKey(cookie, k)) return false;
  }
  return true;
}

export async function initAccounts(context: common.UIAbilityContext): Promise<void> {
  if (store) return;
  store = await preferences.getPreferences(context, 'flowget_accounts');
  for (const opt of ACCOUNT_OPTIONS) {
    const val = await store.get(opt.key, '');
    cache.set(opt.key, typeof val === 'string' ? val.trim() : '');
  }
  const ts = await store.get('__accounts_updated_at__', 0);
  accountsUpdatedAt = typeof ts === 'number' ? ts : 0;
}

export function getAccountsUpdatedAt(): number {
  return accountsUpdatedAt;
}

export function getAccountCookie(key: string): string {
  return cache.get(key) || '';
}

export function hasAccountCookie(key: string): boolean {
  return getAccountCookie(key).length > 0;
}

export function exportAccountSnapshot(): AccountSnapshot {
  const snap = new AccountSnapshot();
  snap.updatedAt = accountsUpdatedAt > 0 ? accountsUpdatedAt : Date.now();
  const cookies: Record<string, string> = {};
  for (const opt of ACCOUNT_OPTIONS) {
    const val = cache.get(opt.key) || '';
    if (val) cookies[opt.key] = val;
  }
  snap.cookies = cookies;
  return snap;
}

export async function applyAccountSnapshot(snap: AccountSnapshot): Promise<number> {
  let applied = 0;
  for (const opt of ACCOUNT_OPTIONS) {
    const remoteVal = snap.cookies ? snap.cookies[opt.key] : '';
    if (typeof remoteVal === 'string' && remoteVal.trim()) {
      const cleaned = mergeCookieStrings([remoteVal]);
      if (cleaned && cleaned.length <= 32768) {
        cache.set(opt.key, cleaned);
        if (store) await store.put(opt.key, cleaned);
        applied++;
      }
    }
  }
  if (snap.updatedAt > accountsUpdatedAt) {
    accountsUpdatedAt = snap.updatedAt;
    if (store) await store.put('__accounts_updated_at__', accountsUpdatedAt);
  }
  if (store) await store.flush();
  return applied;
}

function bufToUint8(b: buffer.Buffer): Uint8Array {
  const out = new Uint8Array(b.length);
  for (let i = 0; i < b.length; i++) {
    out[i] = b[i];
  }
  return out;
}

function uint8ToBase64(data: Uint8Array): string {
  const copy = new Uint8Array(data.length);
  copy.set(data);
  return buffer.from(copy.buffer).toString('base64');
}

function uint8ToUtf8(data: Uint8Array): string {
  const copy = new Uint8Array(data.length);
  copy.set(data);
  return buffer.from(copy.buffer).toString('utf8');
}

async function deriveCookieSyncKey(unionId: string): Promise<cryptoFramework.SymKey> {
  const md = cryptoFramework.createMd('SHA256');
  const seed = buffer.from(unionId + ':FlowGetCookieSync:v1', 'utf8');
  await md.update({ data: bufToUint8(seed) });
  const digest = await md.digest();
  const gen = cryptoFramework.createSymKeyGenerator('AES256');
  return await gen.convertKey(digest);
}

export async function encryptAccountSnapshot(unionId: string, snap: AccountSnapshot): Promise<string> {
  const symKey = await deriveCookieSyncKey(unionId);
  const rand = cryptoFramework.createRandom();
  const ivBlob = rand.generateRandomSync(12);
  const aadBuf = buffer.from('fg-cookie-v1', 'utf8');
  const aadBlob: cryptoFramework.DataBlob = { data: bufToUint8(aadBuf) };
  const dummyTag: cryptoFramework.DataBlob = { data: new Uint8Array(16) };
  const params: cryptoFramework.GcmParamsSpec = {
    iv: ivBlob,
    aad: aadBlob,
    authTag: dummyTag,
    algName: 'GcmParamsSpec'
  };
  const cipher = cryptoFramework.createCipher('AES256|GCM');
  await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, params);
  const plainBuf = buffer.from(JSON.stringify(snap), 'utf8');
  const plainBlob: cryptoFramework.DataBlob = { data: bufToUint8(plainBuf) };
  const ctBlob = await cipher.update(plainBlob);
  const tagBlob = await cipher.doFinal(null);
  const env = new EncryptedCookieEnvelope();
  env.v = 1;
  env.iv = uint8ToBase64(ivBlob.data);
  env.tag = uint8ToBase64(tagBlob.data);
  env.ct = uint8ToBase64(ctBlob.data);
  env.updatedAt = snap.updatedAt;
  return JSON.stringify(env);
}

export async function decryptAccountSnapshot(unionId: string, rawEnvelope: string): Promise<AccountSnapshot | undefined> {
  try {
    const env = JSON.parse(rawEnvelope) as EncryptedCookieEnvelope;
    if (!env || env.v !== 1 || !env.iv || !env.tag || !env.ct) return undefined;
    const symKey = await deriveCookieSyncKey(unionId);
    const ivBuf = buffer.from(env.iv, 'base64');
    const tagBuf = buffer.from(env.tag, 'base64');
    const ctBuf = buffer.from(env.ct, 'base64');
    const aadBuf = buffer.from('fg-cookie-v1', 'utf8');
    const params: cryptoFramework.GcmParamsSpec = {
      iv: { data: bufToUint8(ivBuf) },
      aad: { data: bufToUint8(aadBuf) },
      authTag: { data: bufToUint8(tagBuf) },
      algName: 'GcmParamsSpec'
    };
    const decoder = cryptoFramework.createCipher('AES256|GCM');
    await decoder.init(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, params);
    const plainBlob = await decoder.update({ data: bufToUint8(ctBuf) });
    await decoder.doFinal(null);
    const jsonText = uint8ToUtf8(plainBlob.data);
    return JSON.parse(jsonText) as AccountSnapshot;
  } catch (_) {
    return undefined;
  }
}

export async function setAccountCookie(key: string, rawCookie: string): Promise<void> {
  const cleaned = mergeCookieStrings([rawCookie]);
  if (!cleaned) throw new Error('Cookie 内容为空或格式无效');
  if (cleaned.length > 32768) throw new Error('Cookie 内容过长');
  cache.set(key, cleaned);
  accountsUpdatedAt = Date.now();
  if (store) {
    await store.put(key, cleaned);
    await store.put('__accounts_updated_at__', accountsUpdatedAt);
    await store.flush();
  }
}

export async function clearAccountCookie(key: string): Promise<void> {
  cache.set(key, '');
  accountsUpdatedAt = Date.now();
  if (store) {
    await store.delete(key);
    await store.put('__accounts_updated_at__', accountsUpdatedAt);
    await store.flush();
  }
}
