/*
 * FlowGet - Baidu Netdisk logged-in share resolver.
 * Ported from YunX (云析) BaiduApi.kt / BaiduResolveRepository.kt
 * Copyright (C) 2026 CYQawa ; HarmonyOS port (C) 2026 FlowGet contributors
 *
 * This file is a derivative of AGPL-3.0 code and is licensed under the
 * GNU Affero General Public License v3.0 or later (NOT CC BY-NC-SA).
 * Upstream: https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/repository/BaiduResolveRepository.kt
 */

import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { safeRelativePath, validateDirectUrl } from '../core/PathPolicy';
import { CloudProvider, CloudItem, FilePage, LinkLease } from '../providers/Provider';
import { scanCloud } from '../providers/CloudScan';
import { getAccountCookie } from './AccountStore';
import { DOUYIN_UA_DESKTOP } from './DouyinWeb';

const BAIDU_APP_ID = '250528';
const BAIDU_TEMP_DIR = '/FlowGet临时转存';
export const BAIDU_UA_WEB = DOUYIN_UA_DESKTOP;
export const BAIDU_UA_NETDISK = 'netdisk;12.24.6;piano;android-android;16;JSbridge4.4.0;jointBridge;1.1.0';

function formatFsIdArray(id: string): string {
  const t = id.trim();
  if (/^\d+$/.test(t)) return '[' + t + ']';
  return JSON.stringify([t]);
}

function normalizeBaiduSekey(raw: string): string {
  if (!raw) return '';
  try {
    return decodeURIComponent(raw);
  } catch (_) {
    return raw;
  }
}

function extractBaiduSurl(url: string): string {
  const m1 = /^https?:\/\/(?:pan|yun)\.baidu\.com\/s\/1([A-Za-z0-9_-]+)(?:[/?#]|$)/i.exec(url);
  if (m1) return m1[1];
  const m2 = /^https?:\/\/(?:pan|yun)\.baidu\.com\/s\/([A-Za-z0-9_-]+)(?:[/?#]|$)/i.exec(url);
  if (m2) return m2[1];
  const m3 = /^https?:\/\/(?:pan|yun)\.baidu\.com\/share\/init\?[^#]*\bsurl=([A-Za-z0-9_-]+)/i.exec(url);
  if (m3) return m3[1];
  return '';
}

function withBaiduBdclnd(cookie: string, encodedSekey: string): string {
  if (!encodedSekey) return cookie;
  const cleaned = cookie
    .split(';')
    .map((p: string) => p.trim())
    .filter((p: string) => p.length > 0 && !p.startsWith('BDCLND='))
    .join('; ');
  return cleaned ? cleaned + '; BDCLND=' + encodedSekey : 'BDCLND=' + encodedSekey;
}

function pickBaiduMsg(showMsg?: string, errMsg?: string, errmsg?: string): string {
  const candidates: (string | undefined)[] = [showMsg, errMsg, errmsg];
  for (const c of candidates) {
    if (c && c.trim() && c.trim() !== 'null') return c.trim();
  }
  return '';
}

function formatBaiduErrno(prefix: string, errno: number, serverMsg: string): string {
  if (serverMsg) {
    return prefix + '：' + serverMsg + '（errno ' + errno.toString() + '）';
  }
  if (errno === -21 || errno === -7) {
    return prefix + '：该分享已被取消或已失效（errno ' + errno.toString() + '）';
  }
  if (errno === -9) {
    return prefix + '：提取码错误或文件不存在（errno ' + errno.toString() + '）';
  }
  if (errno === -6) {
    return prefix + '：登录态已失效，请在「账号」页重新登录百度网盘（errno -6）';
  }
  return prefix + '（errno ' + errno.toString() + '）';
}

class BdVerifyReply { errno: number = -1; randsk: string = ''; err_msg: string = ''; errmsg: string = ''; show_msg: string = ''; }
class BdShareFileItem {
  fs_id: number | string = '';
  server_filename: string = '';
  size: number | string = -1;
  isdir: number | string = '0';
  path: string = '';
}
class BdShareListReply {
  errno: number = -1;
  share_id: string = '';
  uk: string = '';
  show_msg: string = '';
  err_msg: string = '';
  errmsg: string = '';
  list: BdShareFileItem[] = [];
}
class BdTemplateResult { bdstoken: string = ''; }
class BdTemplateReply { errno: number = -1; result: BdTemplateResult | undefined = undefined; }
class BdErrnoReply { errno: number = -1; }
class BdTransferItem { to_fs_id: string = ''; to: string = ''; }
class BdTransferExtra { list: BdTransferItem[] = []; }
class BdTransferReply { errno: number = -1; show_msg: string = ''; err_msg: string = ''; errmsg: string = ''; extra: BdTransferExtra | undefined = undefined; }
class BdMetaItem { dlink: string = ''; size: number | string = -1; }
class BdMetaReply { errno: number = -1; show_msg: string = ''; err_msg: string = ''; errmsg: string = ''; info: BdMetaItem[] = []; }
class BdCloudItem { path: string = ''; isdir: number = 0; }
class BdCloudListReply { errno: number = -1; list: BdCloudItem[] = []; }

export class BaiduLease extends LinkLease { cookie: string = ''; }

class BaiduFileRef {
  session: BaiduSession;
  fsId: string;
  tempPaths: string[] = [];
  bdstoken: string = '';
  constructor(session: BaiduSession, fsId: string) {
    this.session = session;
    this.fsId = fsId;
  }
}

const pendingBaidu: Map<string, BaiduFileRef> = new Map<string, BaiduFileRef>();
let cachedBdstoken: string = '';
let cachedTokenCookie: string = '';

async function requestJson(
  url: string,
  cookie: string,
  referer: string,
  ua: string,
  postBody: string = ''
): Promise<string> {
  const client = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'User-Agent': ua,
      'Referer': referer
    };
    if (cookie) headers['Cookie'] = cookie;
    if (postBody) {
      headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=UTF-8';
      headers['Origin'] = 'https://pan.baidu.com';
    }
    const opts: http.HttpRequestOptions = {
      method: postBody ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000,
      readTimeout: 15000,
      maxLimit: 4194304,
      usingCache: false
    };
    if (postBody) opts.extraData = postBody;
    const resp = await client.request(url, opts);
    if (resp.responseCode !== 200 || typeof resp.result !== 'string') {
      throw new Error('百度网盘网络请求失败（HTTP ' + resp.responseCode.toString() + '）');
    }
    return resp.result;
  } finally { client.destroy(); }
}

async function fetchPublicShareBdclnd(surl: string, cookie: string): Promise<string> {
  const client = http.createHttp();
  try {
    const resp = await client.request('https://pan.baidu.com/s/1' + surl, {
      method: http.RequestMethod.GET,
      header: { 'User-Agent': BAIDU_UA_WEB, 'Cookie': cookie, 'Referer': 'https://pan.baidu.com/' },
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 10000,
      maxLimit: 1048576,
      usingCache: false
    });
    const rawCookies = resp.cookies || '';
    const m = /(?:^|[\s;,])BDCLND=([^;\s,]+)/i.exec(rawCookies);
    return m && m[1] ? normalizeBaiduSekey(m[1]) : '';
  } catch (_) {
    return '';
  } finally {
    client.destroy();
  }
}

class BdShareDownloadItem { dlink: string = ''; }
class BdShareDownloadReply { errno: number = -1; list: BdShareDownloadItem[] = []; }

async function tryBaiduDirectShareDlink(
  surl: string,
  shareId: string,
  uk: string,
  fsId: string,
  sekey: string,
  bdstoken: string,
  cookie: string
): Promise<string> {
  if (!surl || !shareId || !uk || !fsId) return '';
  try {
    const encodedSekey = sekey ? encodeURIComponent(sekey) : '';
    const authCookie = withBaiduBdclnd(cookie, encodedSekey);
    const pageHtml = await requestJson('https://pan.baidu.com/s/1' + surl, authCookie, 'https://pan.baidu.com/', BAIDU_UA_WEB);
    const signMatch = /"sign"\s*:\s*"([a-f0-9]{40})"/i.exec(pageHtml);
    const tsMatch = /"timestamp"\s*:\s*(\d{9,12})/.exec(pageHtml);
    if (!signMatch || !tsMatch) return '';
    const sign = signMatch[1];
    const ts = tsMatch[1];
    const url = 'https://pan.baidu.com/api/sharedownload?sign=' + encodeURIComponent(sign) +
      '&timestamp=' + encodeURIComponent(ts) + '&channel=chunlei&web=1&app_id=' + BAIDU_APP_ID +
      '&bdstoken=' + encodeURIComponent(bdstoken) + '&clienttype=0';
    let body = 'encrypt=0&product=share&uk=' + encodeURIComponent(uk) +
      '&primaryid=' + encodeURIComponent(shareId) +
      '&fid_list=' + encodeURIComponent(formatFsIdArray(fsId));
    if (sekey) {
      body += '&extra=' + encodeURIComponent('{"sekey":' + JSON.stringify(sekey) + '}');
    }
    const raw = await requestJson(url, authCookie, 'https://pan.baidu.com/s/1' + surl, BAIDU_UA_WEB, body);
    const reply = JSON.parse(raw) as BdShareDownloadReply;
    if (reply.errno !== 0 || !Array.isArray(reply.list) || reply.list.length === 0 || !reply.list[0].dlink) {
      return '';
    }
    const dlink = validateDirectUrl(reply.list[0].dlink);
    if (!/^https?:\/\/(?:[a-z0-9-]+\.)+(?:baidu\.com|baidupcs\.com)(?:[/:?]|$)/i.test(dlink)) {
      return '';
    }
    return dlink;
  } catch (_) {
    return '';
  }
}

async function resolvePcsFinalUrl(dlink: string, cookie: string): Promise<string> {
  let current = dlink;
  for (let hop = 0; hop < 4; hop++) {
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 10000 } }
      }
    });
    try {
      const req = new rcp.Request(current, 'GET');
      req.headers = {
        'User-Agent': BAIDU_UA_NETDISK,
        'Range': 'bytes=0-0',
        'Cookie': cookie
      };
      const resp = await session.fetch(req);
      const code = resp.statusCode;
      if (code === 301 || code === 302 || code === 303 || code === 307 || code === 308) {
        const rawLoc = resp.headers ? (resp.headers['location'] || resp.headers['Location']) : undefined;
        let loc = Array.isArray(rawLoc) ? (rawLoc[0] || '') : (rawLoc || '');
        if (loc.startsWith('http://')) {
          loc = 'https://' + loc.substring('http://'.length);
        }
        if (loc && /^https:\/\/(?:[a-z0-9-]+\.)+(?:baidu\.com|baidupcs\.com)(?:[/:?]|$)/i.test(loc)) {
          current = loc;
          continue;
        }
      }
      break;
    } catch (_) {
      break;
    } finally {
      session.close();
    }
  }
  return current;
}

async function getBdstoken(cookie: string): Promise<string> {
  if (cachedBdstoken && cachedTokenCookie === cookie) return cachedBdstoken;
  const url = 'https://pan.baidu.com/api/gettemplatevariable?clienttype=0&app_id=' +
    BAIDU_APP_ID + '&web=1&fields=' + encodeURIComponent('["bdstoken"]');
  const text = await requestJson(url, cookie, 'https://pan.baidu.com/', BAIDU_UA_WEB);
  const reply = JSON.parse(text) as BdTemplateReply;
  if (reply.errno !== 0 || !reply.result || !reply.result.bdstoken) {
    throw new Error('百度网盘登录态已失效，请在「账号」页重新登录百度网盘');
  }
  cachedBdstoken = reply.result.bdstoken;
  cachedTokenCookie = cookie;
  return cachedBdstoken;
}

async function ensureBaiduTempDir(cookie: string, bdstoken: string): Promise<string> {
  try {
    const listUrl = 'https://pan.baidu.com/api/list?dir=%2F&num=100&order=name&web=1&clienttype=0&app_id=' + BAIDU_APP_ID;
    const listReply = JSON.parse(await requestJson(listUrl, cookie, 'https://pan.baidu.com/', BAIDU_UA_WEB)) as BdCloudListReply;
    if (listReply.errno === 0 && Array.isArray(listReply.list)) {
      for (const item of listReply.list) {
        if (item && item.isdir === 1 && item.path === BAIDU_TEMP_DIR) return BAIDU_TEMP_DIR;
      }
    }
  } catch (_) {}
  try {
    const createUrl = 'https://pan.baidu.com/api/create?a=commit&channel=chunlei&web=1&app_id=' +
      BAIDU_APP_ID + '&clienttype=0&bdstoken=' + encodeURIComponent(bdstoken);
    const body = 'path=' + encodeURIComponent(BAIDU_TEMP_DIR) + '&isdir=1&size&block_list=%5B%5D&method=post&dataType=json';
    const created = JSON.parse(await requestJson(createUrl, cookie, 'https://yun.baidu.com/disk/main', BAIDU_UA_NETDISK, body)) as BdErrnoReply;
    if (created.errno === 0) return BAIDU_TEMP_DIR;
  } catch (_) {}
  return '/';
}

async function deleteBaiduPath(path: string, cookie: string, bdstoken: string): Promise<void> {
  try {
    const url = 'https://pan.baidu.com/api/filemanager?async=2&onnest=fail&opera=delete&bdstoken=' +
      encodeURIComponent(bdstoken) + '&newVerify=1&clienttype=0&app_id=' + BAIDU_APP_ID + '&web=1';
    const body = 'filelist=' + encodeURIComponent(JSON.stringify([path]));
    await requestJson(url, cookie, 'https://yun.baidu.com/disk/main', BAIDU_UA_NETDISK, body);
  } catch (_) {}
}

class BaiduSession implements CloudProvider {
  surl: string = '';
  sekey: string = '';
  shareId: string = '';
  uk: string = '';

  async listFiles(sessionId: string, folderId: string, cursor: string): Promise<FilePage> {
    if (sessionId !== this.surl) throw new Error('百度网盘分享会话无效');
    const cookie = getAccountCookie('baidu');
    const page = cursor ? Number(cursor) : 1;
    if (!Number.isSafeInteger(page) || page < 1 || page > 100) throw new Error('百度网盘分页异常');
    const isRoot = !folderId || folderId === '0' || folderId === '/';
    const dir = isRoot ? '/' : folderId;
    const encodedSekey = this.sekey ? encodeURIComponent(this.sekey) : '';
    const sekeyPart = encodedSekey ? '&sekey=' + encodedSekey : '';
    const url = 'https://pan.baidu.com/rest/2.0/xpan/share?method=list&shorturl=' +
      encodeURIComponent(this.surl) + '&page=' + page.toString() + '&num=100&root=' +
      (isRoot ? '1' : '0') + '&dir=' + encodeURIComponent(dir) + sekeyPart;
    const authCookie = withBaiduBdclnd(cookie, encodedSekey);
    const text = await requestJson(url, authCookie, 'https://pan.baidu.com/s/1' + this.surl, BAIDU_UA_WEB);
    const reply = JSON.parse(text) as BdShareListReply;
    if (reply.errno !== 0) {
      const serverMsg = pickBaiduMsg(reply.show_msg, reply.err_msg, reply.errmsg);
      if (!this.sekey && !serverMsg && reply.errno !== -21 && reply.errno !== -7) {
        throw new Error(reply.errno === -6 ? '百度网盘需要提取码或登录态，请先在「账号」页登录百度网盘' : '百度网盘该分享需要提取码');
      }
      throw new Error(formatBaiduErrno('百度网盘获取文件列表失败', reply.errno, serverMsg));
    }
    if (reply.share_id) this.shareId = String(reply.share_id);
    if (reply.uk) this.uk = String(reply.uk);
    const out = new FilePage();
    if (Array.isArray(reply.list)) {
      for (const f of reply.list) {
        if (!f || !f.server_filename) continue;
        const isDir = String(f.isdir) === '1';
        const item = new CloudItem();
        item.id = isDir ? String(f.path || '') : String(f.fs_id ?? '');
        item.name = String(f.server_filename);
        item.directory = isDir;
        const parsedSize = Number(f.size);
        item.size = Number.isSafeInteger(parsedSize) && parsedSize >= 0 ? parsedSize : -1;
        if (item.id) out.entries.push(item);
      }
      if (reply.list.length === 100) out.nextCursor = (page + 1).toString();
    }
    return out;
  }

  async resolveDownload(sessionId: string, fileId: string, ref?: BaiduFileRef): Promise<BaiduLease> {
    if (sessionId !== this.surl || !this.shareId || !this.uk) {
      throw new Error('百度网盘分享会话已失效，请重新解析');
    }
    const cookie = getAccountCookie('baidu');
    if (!cookie || !cookie.includes('BDUSS=')) {
      throw new Error('百度网盘下载需要登录，请先在「账号」页登录百度网盘');
    }
    const bdstoken = await getBdstoken(cookie);
    // 优先尝试免转存直接取链（无验证码且服务端允许时直接下载，不占网盘空间）；失败则无感回退临时转存。
    const directDlink = await tryBaiduDirectShareDlink(this.surl, this.shareId, this.uk, fileId, this.sekey, bdstoken, cookie);
    if (directDlink) {
      const finalDirect = await resolvePcsFinalUrl(directDlink, cookie);
      const directLease = new BaiduLease();
      directLease.url = finalDirect;
      directLease.cookie = cookie;
      return directLease;
    }
    if (ref && ref.tempPaths.length > 0) {
      const stale = ref.tempPaths.slice();
      ref.tempPaths = [];
      for (const p of stale) {
        await deleteBaiduPath(p, cookie, bdstoken);
      }
    }
    const dirPath = await ensureBaiduTempDir(cookie, bdstoken);
    const encodedSekey = this.sekey ? encodeURIComponent(this.sekey) : '';
    const authCookie = withBaiduBdclnd(cookie, encodedSekey);
    const transferUrl = 'https://pan.baidu.com/share/transfer?shareid=' + encodeURIComponent(this.shareId) +
      '&from=' + encodeURIComponent(this.uk) + '&channel=chunlei&sekey=' + encodedSekey +
      '&ondup=newcopy&web=1&app_id=' + BAIDU_APP_ID + '&bdstoken=' + encodeURIComponent(bdstoken) + '&clienttype=0';
    const transferBody = 'fsidlist=' + encodeURIComponent(formatFsIdArray(fileId)) + '&path=' + encodeURIComponent(dirPath);
    const trReply = JSON.parse(await requestJson(transferUrl, authCookie, 'https://pan.baidu.com/s/1' + this.surl, BAIDU_UA_WEB, transferBody)) as BdTransferReply;
    if (trReply.errno !== 0 || !trReply.extra || !Array.isArray(trReply.extra.list) || trReply.extra.list.length === 0) {
      const trMsg = pickBaiduMsg(trReply.show_msg, trReply.err_msg, trReply.errmsg);
      throw new Error(formatBaiduErrno('百度网盘临时转存失败', trReply.errno, trMsg || '请检查网盘剩余空间'));
    }
    const transferred = trReply.extra.list[0];
    const newFsId = String(transferred.to_fs_id ?? '');
    const newPath = String(transferred.to || '');
    if (!newFsId) throw new Error('百度网盘未返回转存文件标识');
    try {
      const metaUrl = 'https://pan.baidu.com/api/filemetas?dlink=1&fsids=' +
        encodeURIComponent(formatFsIdArray(newFsId)) + '&bdstoken=' + encodeURIComponent(bdstoken) +
        '&clienttype=0&app_id=' + BAIDU_APP_ID + '&web=1';
      const metaReply = JSON.parse(await requestJson(metaUrl, cookie, 'https://pan.baidu.com/', BAIDU_UA_WEB)) as BdMetaReply;
      if (metaReply.errno !== 0 || !Array.isArray(metaReply.info) || metaReply.info.length === 0 || !metaReply.info[0].dlink) {
        const metaMsg = pickBaiduMsg(metaReply.show_msg, metaReply.err_msg, metaReply.errmsg);
        throw new Error(formatBaiduErrno('百度网盘获取直链失败', metaReply.errno, metaMsg));
      }
      const dlink = validateDirectUrl(metaReply.info[0].dlink);
      if (!/^https?:\/\/(?:[a-z0-9-]+\.)+(?:baidu\.com|baidupcs\.com)(?:[/:?]|$)/i.test(dlink)) {
        throw new Error('百度网盘下载地址域名异常，已拒绝');
      }
      const finalUrl = await resolvePcsFinalUrl(dlink, cookie);
      if (ref && newPath) {
        ref.tempPaths.push(newPath);
        ref.bdstoken = bdstoken;
      }
      const lease = new BaiduLease();
      lease.url = finalUrl;
      lease.cookie = cookie;
      return lease;
    } catch (err) {
      if (newPath) await deleteBaiduPath(newPath, cookie, bdstoken);
      const msg = err instanceof Error ? err.message : String(err);
      throw new Error(msg);
    }
  }
}

export async function resolveBaidu(input: LinkInput): Promise<TransferSpec[]> {
  const surl = extractBaiduSurl(input.url);
  if (!surl) throw new Error('请输入完整的百度网盘分享链接（pan.baidu.com/s/... 或 share/init?surl=...）');
  const cookie = getAccountCookie('baidu');
  if (!cookie || !cookie.includes('BDUSS=')) {
    throw new Error('百度网盘需要登录，请先在「账号」页点击百度网盘「官方网页登录」');
  }
  const urlCode = /[?&]pwd=([A-Za-z0-9]{4})(?:[&#]|$)/i.exec(input.url);
  const pwd = urlCode ? urlCode[1] : input.code;
  let sekey = '';
  if (pwd) {
    const verifyUrl = 'https://pan.baidu.com/share/verify?surl=' + encodeURIComponent(surl);
    const body = 'pwd=' + encodeURIComponent(pwd) + '&vcode_str=&vcode=';
    const reply = JSON.parse(await requestJson(verifyUrl, cookie, 'https://pan.baidu.com/s/1' + surl, BAIDU_UA_WEB, body)) as BdVerifyReply;
    if (reply.errno !== 0 || !reply.randsk) {
      const serverMsg = pickBaiduMsg(reply.show_msg, reply.err_msg, reply.errmsg);
      throw new Error(formatBaiduErrno('百度网盘提取码校验失败', reply.errno, serverMsg));
    }
    sekey = normalizeBaiduSekey(reply.randsk);
  } else {
    sekey = await fetchPublicShareBdclnd(surl, cookie);
  }
  const session = new BaiduSession();
  session.surl = surl;
  session.sekey = sekey;
  const scanned = await scanCloud(session, surl, '/', input.name || '', () => false);
  if (!scanned.length) throw new Error('分享中没有文件');
  if (pendingBaidu.size + scanned.length > 20000) throw new Error('本次会话的待解析文件过多，请重新打开应用');
  const encodedSekeyForId = sekey ? encodeURIComponent(sekey) : '';
  const result: TransferSpec[] = [];
  for (const f of scanned) {
    const spec = new TransferSpec();
    spec.provider = 'baidu';
    spec.fileId = 'baidu:' + surl + ':' + f.fileId + ':' + session.shareId + ':' + session.uk + ':' + encodedSekeyForId;
    spec.url = 'https://pan.baidu.com/s/1' + surl;
    spec.path = safeRelativePath(f.path);
    spec.size = f.size;
    pendingBaidu.set(spec.fileId, new BaiduFileRef(session, f.fileId));
    result.push(spec);
  }
  return result;
}

export async function baiduLease(identity: string): Promise<BaiduLease> {
  let ref = pendingBaidu.get(identity);
  if (!ref && identity.startsWith('baidu:')) {
    const parts = identity.split(':');
    if (parts.length >= 3 && parts[1] && parts[2]) {
      const surl = parts[1];
      const fsId = parts[2];
      const shareId = parts.length >= 4 ? parts[3] : '';
      const uk = parts.length >= 5 ? parts[4] : '';
      const rawSekey = parts.length >= 6 ? parts.slice(5).join(':') : '';
      const session = new BaiduSession();
      session.surl = surl;
      session.shareId = shareId;
      session.uk = uk;
      session.sekey = rawSekey ? normalizeBaiduSekey(rawSekey) : '';
      if (!session.shareId || !session.uk) {
        const cookie = getAccountCookie('baidu');
        if (!session.sekey && cookie) {
          session.sekey = await fetchPublicShareBdclnd(surl, cookie);
        }
        await session.listFiles(surl, '/', '');
      }
      ref = new BaiduFileRef(session, fsId);
      pendingBaidu.set(identity, ref);
    }
  }
  if (!ref) throw new Error('百度网盘临时会话已失效，请重新粘贴分享链接解析');
  return ref.session.resolveDownload(ref.session.surl, ref.fsId, ref);
}

export function releaseBaidu(identity: string): void {
  const ref = pendingBaidu.get(identity);
  pendingBaidu.delete(identity);
  if (ref && ref.tempPaths.length > 0) {
    const paths = ref.tempPaths.slice();
    ref.tempPaths = [];
    const cookie = getAccountCookie('baidu');
    const bdstoken = ref.bdstoken;
    if (cookie && bdstoken) {
      for (const p of paths) {
        deleteBaiduPath(p, cookie, bdstoken);
      }
    }
  }
}
