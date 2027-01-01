import { requireFeature } from './RemoteFeatures';
import { quarkResponseCookies } from '../core/QuarkCookies';
import { http } from '@kit.NetworkKit';
import { DownloadTask, TransferSpec } from '../core/Models';
import { sameShareFile } from '../core/Recovery';
import { LinkInput } from '../core/ShareText';
import { safeRelativePath, validateDirectUrl } from '../core/PathPolicy';
import { CloudProvider, CloudItem, FilePage, LinkLease } from '../providers/Provider';
import { CloudTree, CloudPicker, CloudCanceled } from '../providers/CloudScan';
import { getAccountCookie, mergeCookieStrings, UA_QUARK_PC, UA_UC_WEB } from './AccountStore';

// Normal guest share flow. No client impersonation, account pool, speed-limit evasion or cloud mutation.
const BASE: string = 'https://drive-pc.quark.cn/1/clouddrive/';
const UC_BASE: string = 'https://pc-api.uc.cn/1/clouddrive/';
class TokenData { stoken: string = ''; }
class TokenReply { status: number = 0; code: number = -1; data: TokenData = new TokenData(); }
class ShareEntry { fid: string = ''; file_name: string = ''; size: number | string = -1; dir: boolean = false; pdir_fid: string = ''; share_fid_token: string = ''; }
class ListData { list: ShareEntry[] = []; detail_info: ListDetail | undefined = undefined; }
class ListDetail { list: ShareEntry[] = []; }
class ListReply { status: number = 0; code: number = -1; data: ListData = new ListData(); }
class DownloadData { fid: string = ''; download_url: string = ''; size: number = -1; }
class DownloadReply { status: number = 0; code: number = -1; data: DownloadData[] = []; }
class CreateDirData { fid: string = ''; }
class CreateDirReply { status: number = 0; code: number = -1; data: CreateDirData = new CreateDirData(); }
class SaveTaskData { task_id: string = ''; }
class SaveTaskReply { status: number = 0; code: number = -1; data: SaveTaskData = new SaveTaskData(); }
class PollSaveAs { save_as_top_fids: string[] = []; }
class PollTaskData { status: number = 0; task_status: number = 0; finished_at: number = 0; save_as: PollSaveAs | undefined = undefined; }
class PollTaskReply { status: number = 0; code: number = -1; data: PollTaskData | undefined = undefined; }
class TokenBody { pwd_id: string = ''; passcode: string = ''; }
class UCTokenBody extends TokenBody { share_for_transfer: boolean = true; }
class UCDownloadBody { pwd_id: string = ''; stoken: string = ''; fids: string[] = []; fids_token: string[] = []; }
class DownloadBody { pwd_id: string = ''; stoken: string = ''; fids: string[] = []; fids_token: string[] = []; speedup_session: string = ''; token: string = ''; }
class DirectFidsBody { fids: string[] = []; }
class CreateDirBody { pdir_fid: string = '0'; file_name: string = ''; dir_path: string = ''; dir_init_lock: boolean = false; }
class SaveShareBody { pwd_id: string = ''; stoken: string = ''; pdir_fid: string = '0'; to_pdir_fid: string = ''; fid_list: string[] = []; fid_token_list: string[] = []; scene: string = 'link'; }
class DeleteBody { action_type: number = 2; filelist: string[] = []; exclude_fids: string[] = []; }
class HttpText { text: string = ''; cookie: string = ''; }
export class QuarkLease extends LinkLease { cookie: string = ''; cleanupDirFid: string = ''; }
class GuestFile { queued: boolean = false; session: GuestSession; entry: ShareEntry; constructor(session: GuestSession, entry: ShareEntry) { this.session = session; this.entry = entry; } }
const pending: Map<string, GuestFile> = new Map<string, GuestFile>();
const cleanupDirs: Map<string, string[]> = new Map<string, string[]>();
const QUARK_TEMP_DIR: string = 'FlowGet临时转存';

function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(() => { resolve(); }, ms); });
}

async function createQuarkFolder(name: string, parentFid: string, cookie: string): Promise<string> {
  const body = new CreateDirBody();
  body.pdir_fid = parentFid;
  body.file_name = name;
  const resp = await requestText(BASE + 'file?pr=ucpro&fr=pc', JSON.stringify(body), 'https://pan.quark.cn', cookie);
  const reply = JSON.parse(resp.text) as CreateDirReply;
  assertSuccess(reply.status, reply.code, '夸克');
  if (!reply.data || !reply.data.fid) throw new Error('夸克创建临时目录失败');
  return reply.data.fid;
}

async function ensureQuarkTempRoot(cookie: string): Promise<string> {
  try {
    const resp = await requestText(BASE + 'file/sort?pr=ucpro&fr=pc&pdir_fid=0&_page=1&_size=100&_fetch_total=1', '', 'https://pan.quark.cn', cookie);
    const reply = JSON.parse(resp.text) as ListReply;
    const list = Array.isArray(reply.data?.list) ? reply.data.list : [];
    for (const item of list) {
      if (item && item.dir && item.file_name === QUARK_TEMP_DIR && item.fid) return item.fid;
    }
  } catch (_) {}
  return createQuarkFolder(QUARK_TEMP_DIR, '0', cookie);
}

async function deleteQuarkFolder(fid: string, cookie: string): Promise<void> {
  if (!fid || !cookie) return;
  try {
    const body = new DeleteBody();
    body.filelist = [fid];
    await requestText(BASE + 'file/delete?pr=ucpro&fr=pc&uc_param_str=', JSON.stringify(body), 'https://pan.quark.cn', cookie);
  } catch (_) {}
}

function assertSuccess(status: number, code: number, label: string): void {
  const number = '（错误码 ' + code.toString() + '）';
  if (code === 23018) throw new Error(label + '游客下载大小受限，请先在「账号」页登录' + label + number);
  if (code === 31001) throw new Error(label + '要求登录，请先在「账号」页登录' + label + number);
  if (code === 41008 || code === 41004) throw new Error(label + '分享已失效或被取消' + number);
  if (code === 41011 || code === 41010) throw new Error(label + '提取码错误或缺失，请核对分享提取码' + number);
  if (status !== 200 || code !== 0) throw new Error(label + '分享服务拒绝请求（code ' + code.toString() + '），请检查分享权限或重新登录');
}

async function requestText(address: string, body: string = '', origin: string = 'https://pan.quark.cn', userCookie: string = '', uc: boolean = false): Promise<HttpText> {
  const client = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Origin': origin,
      'Referer': origin + '/',
      'User-Agent': uc ? UA_UC_WEB : UA_QUARK_PC
    };
    if (userCookie) headers['Cookie'] = userCookie;
    const options: http.HttpRequestOptions = {
      method: body ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000, readTimeout: 15000, maxLimit: 4194304,
      usingCache: false
    };
    if (body) options.extraData = body;
    const response = await client.request(address, options);
    const rawText = typeof response.result === 'string' ? response.result : '';
    // 非 200 时若服务端返回 JSON 错误码（如 31001/23018/41011），交由上层 assertSuccess 精确解析。
    if (response.responseCode !== 200 && (!rawText || !rawText.trim().startsWith('{'))) {
      throw new Error((uc ? 'UC 网盘' : '夸克') + '网络请求失败（HTTP ' + response.responseCode.toString() + '）');
    }
    const out = new HttpText(); out.text = rawText;
    // 服务端新下发的 __pugs / __puus / __pus 必须排在旧 userCookie 之前，避免被旧值覆盖。
    const respCookies = quarkResponseCookies(response.header as Record<string, Object>, response.cookies || '');
    if (userCookie) respCookies.push(userCookie);
    out.cookie = mergeCookieStrings(respCookies);
    return out;
  } finally { client.destroy(); }
}

class GuestSession implements CloudProvider {
  id: string = '';
  uc: boolean = false;
  token: string = '';
  entries: Map<string, ShareEntry> = new Map<string, ShareEntry>();

  async listFiles(sessionId: string, folderId: string, cursor: string): Promise<FilePage> {
    requireFeature('download', '下载');
    requireFeature(this.uc ? 'uc' : 'quark', this.uc ? 'UC 网盘' : '夸克网盘');
    if (sessionId !== this.id || !this.token) throw new Error('夸克分享会话无效');
    const page = cursor ? Number(cursor) : 1;
    if (!Number.isSafeInteger(page) || page < 1 || page > 1000) throw new Error('夸克分页异常');
    const pageSize = this.uc ? 50 : 100;
    const endpoint = this.uc ? UC_BASE + 'transfer_share/detail?entry=ft&fr=pc&pr=UCBrowser' : BASE + 'share/sharepage/detail?pr=ucpro&fr=pc';
    const extra = this.uc ? '&fetch_file_list=1&passcode=&_fetch_task=1&_fetch_share=1&_sort=' : '&ver=2&_sort=file_type:asc,file_name:asc';
    const url = endpoint + '&pwd_id=' + encodeURIComponent(this.id) + '&stoken=' + encodeURIComponent(this.token) + '&pdir_fid=' + encodeURIComponent(folderId) +
      '&_page=' + page.toString() + '&_size=' + pageSize.toString() + '&_fetch_total=1' + extra;
    const userCookie = getAccountCookie(this.uc ? 'uc' : 'quark');
    const response = await requestText(url, '', this.uc ? 'https://drive.uc.cn' : 'https://pan.quark.cn', userCookie, this.uc);
    const reply = JSON.parse(response.text) as ListReply;
    assertSuccess(reply.status, reply.code, this.uc ? 'UC 网盘' : '夸克');
    if (!reply.data) throw new Error('目录响应格式异常');
    const list = Array.isArray(reply.data.list) ? reply.data.list : reply.data.detail_info?.list;
    if (!Array.isArray(list) || list.length > pageSize) throw new Error('目录响应格式异常');
    const out = new FilePage();
    for (const f of list) {
      if (!f || typeof f.fid !== 'string' || !f.fid || typeof f.file_name !== 'string' || typeof f.dir !== 'boolean') throw new Error('夸克文件字段无效');
      const item = new CloudItem();
      item.id = f.fid; item.name = f.file_name; item.directory = f.dir;
      const parsedSize = Number(f.size);
      item.size = Number.isSafeInteger(parsedSize) && parsedSize >= 0 ? parsedSize : -1;
      if (!item.directory) {
        if (typeof f.share_fid_token !== 'string' || !f.share_fid_token) throw new Error('夸克文件缺少授权凭证');
        this.entries.set(f.fid, f);
      }
      out.entries.push(item);
    }
    if (list.length === pageSize) out.nextCursor = (page + 1).toString();
    return out;
  }

  private async resolveViaTempSave(file: ShareEntry, userCookie: string): Promise<QuarkLease> {
    const baseDir = await ensureQuarkTempRoot(userCookie);
    const subName = 'tr_' + Date.now().toString(36) + '_' + Math.floor(Math.random() * 100000).toString();
    const subDirFid = await createQuarkFolder(subName, baseDir, userCookie);
    try {
      const saveBody = new SaveShareBody();
      saveBody.pwd_id = this.id;
      saveBody.stoken = this.token;
      saveBody.pdir_fid = file.pdir_fid || '0';
      saveBody.to_pdir_fid = subDirFid;
      saveBody.fid_list = [file.fid];
      saveBody.fid_token_list = [file.share_fid_token];
      const saveResp = await requestText(BASE + 'share/sharepage/save?pr=ucpro&fr=pc', JSON.stringify(saveBody), 'https://pan.quark.cn', userCookie);
      const saveReply = JSON.parse(saveResp.text) as SaveTaskReply;
      assertSuccess(saveReply.status, saveReply.code, '夸克');
      const taskId = saveReply.data?.task_id || '';
      if (!taskId) throw new Error('夸克临时转存未返回任务 ID');

      let savedFid = '';
      for (let i = 0; i < 10; i++) {
        const pollResp = await requestText(BASE + 'task?pr=ucpro&fr=pc&task_id=' + encodeURIComponent(taskId) + '&retry_index=0', '', 'https://pan.quark.cn', userCookie);
        const pollReply = JSON.parse(pollResp.text) as PollTaskReply;
        const data = pollReply.data;
        if (pollReply.status === 200 && data && (data.finished_at > 0 || data.status === 2 || data.task_status === 2)) {
          const top = data.save_as?.save_as_top_fids;
          if (Array.isArray(top) && top.length > 0 && top[0]) { savedFid = top[0]; break; }
        }
        await sleepMs(1000);
      }
      if (!savedFid) throw new Error('夸克临时转存超时');

      const dlBody = new DirectFidsBody();
      dlBody.fids = [savedFid];
      const dlResp = await requestText(BASE + 'file/download?pr=ucpro&fr=pc&sys=win32&ve=3.23.2', JSON.stringify(dlBody), 'https://pan.quark.cn', userCookie);
      const dlReply = JSON.parse(dlResp.text) as DownloadReply;
      assertSuccess(dlReply.status, dlReply.code, '夸克个人盘');
      if (!Array.isArray(dlReply.data) || dlReply.data.length === 0 || !dlReply.data[0]?.download_url) {
        throw new Error('夸克转存后未返回下载地址');
      }
      const saved = dlReply.data[0];
      if (saved.fid !== savedFid || (Number(file.size) >= 0 && Number(saved.size) >= 0 && Number(saved.size) !== Number(file.size))) {
        throw new Error('夸克转存文件身份或大小不符');
      }
      const url = validateDirectUrl(dlReply.data[0].download_url);
      if (!/^https:\/\/(?:[a-z0-9-]+\.)+quark\.cn(?:\/|\?|$)/i.test(url)) throw new Error('未确认夸克下载域名');
      const lease = new QuarkLease();
      lease.url = url;
      lease.cookie = dlResp.cookie;
      lease.cleanupDirFid = subDirFid;
      return lease;
    } catch (e) {
      await deleteQuarkFolder(subDirFid, userCookie);
      const detail = (e as Error).message || '未知错误';
      throw new Error('夸克临时转存取链失败：' + detail);
    }
  }

  async resolveDownload(sessionId: string, fileId: string, useTemp: boolean = false): Promise<QuarkLease> {
    if (sessionId !== this.id || !this.token) throw new Error('夸克分享会话已失效');
    const file = this.entries.get(fileId);
    if (!file) throw new Error('请重新解析夸克分享');
    if (useTemp && !this.uc) {
      const cookie = getAccountCookie('quark');
      if (!cookie) throw new Error('夸克直链下载失败，请重新授权后重试');
      return await this.resolveViaTempSave(file, cookie);
    }
    let payload: string = '';
    if (this.uc) {
      const body = new UCDownloadBody(); body.pwd_id = this.id; body.stoken = this.token;
      body.fids = [fileId]; body.fids_token = [file.share_fid_token]; payload = JSON.stringify(body);
    } else {
      const body = new DownloadBody(); body.pwd_id = this.id; body.stoken = this.token;
      body.fids = [fileId]; body.fids_token = [file.share_fid_token]; payload = JSON.stringify(body);
    }
    const endpoint = this.uc ? UC_BASE + 'file/download?entry=ft&fr=pc&pr=UCBrowser' : BASE + 'file/download?pr=ucpro&fr=pc';
    const userCookie = getAccountCookie(this.uc ? 'uc' : 'quark');
    try {
      const response = await requestText(endpoint, payload, this.uc ? 'https://drive.uc.cn' : 'https://pan.quark.cn', userCookie, this.uc);
      const reply = JSON.parse(response.text) as DownloadReply;
      assertSuccess(reply.status, reply.code, this.uc ? 'UC 网盘' : '夸克');
      if (!Array.isArray(reply.data) || reply.data.length !== 1 || !reply.data[0] || reply.data[0].fid !== fileId) throw new Error('夸克没有返回此文件的下载地址');
      if (!reply.data[0] || typeof reply.data[0].download_url !== 'string') throw new Error('未返回有效下载地址');
      const url = validateDirectUrl(reply.data[0].download_url);
      // A guest session cookie must never be sent to an unrelated host or via HTTP.
      if (this.uc ? !/^https:\/\/(?:[a-z0-9-]+\.)+uc\.cn(?:\/|\?|$)/i.test(url) : !/^https:\/\/(?:[a-z0-9-]+\.)+quark\.cn(?:\/|\?|$)/i.test(url)) throw new Error('未确认夸克下载域名');
      const origSize = Number(file.size);
      const dlSize = Number(reply.data[0].size);
      if (Number.isSafeInteger(origSize) && origSize >= 0 && Number.isSafeInteger(dlSize) &&
        dlSize >= 0 && dlSize !== origSize) throw new Error('夸克文件大小已变化');
      const lease = new QuarkLease(); lease.url = url; lease.cookie = response.cookie;
      return lease;
    } catch (e) {
      // 登录态夸克免转存失败时，自动回退到「转存唯一临时子目录 → 取链 → 下载后清理」。
      const msg = (e as Error).message || '';
      if (!this.uc && userCookie && !msg.includes('要求登录')) {
        return await this.resolveViaTempSave(file, userCookie);
      }
      throw new Error(msg || '夸克取链失败');
    }
  }
}

export async function resolveQuark(input: LinkInput, uc: boolean = false, retry?: DownloadTask,
  picker?: CloudPicker, label: string = '', canceled: () => boolean = () => false): Promise<TransferSpec[]> {
  const match = uc
    ? /^https?:\/\/(?:drive|fast)\.uc\.cn\/s\/([A-Za-z0-9_-]+)(?:[/?#]|$)/i.exec(input.url)
    : /^https?:\/\/pan\.quark\.cn\/s\/([A-Za-z0-9_-]+)(?:[/?#]|$)/i.exec(input.url);
  if (!match) throw new Error(uc ? '请输入 UC 网盘分享地址' : '请输入夸克分享地址');
  const code = input.code;
  let payload: string = '';
  if (uc) { const body = new UCTokenBody(); body.pwd_id = match[1]; body.passcode = code; payload = JSON.stringify(body); }
  else { const body = new TokenBody(); body.pwd_id = match[1]; body.passcode = code; payload = JSON.stringify(body); }
  const endpoint = uc ? UC_BASE + 'share/sharepage/token?pr=UCBrowser&fr=pc' : BASE + 'share/sharepage/token?pr=ucpro&fr=pc';
  const userCookie = getAccountCookie(uc ? 'uc' : 'quark');
  const response = await requestText(endpoint, payload, uc ? 'https://drive.uc.cn' : 'https://pan.quark.cn', userCookie, uc);
  const reply = JSON.parse(response.text) as TokenReply;
  assertSuccess(reply.status, reply.code, uc ? 'UC 网盘' : '夸克');
  if (!reply.data || typeof reply.data.stoken !== 'string' || !reply.data.stoken) throw new Error('夸克分享未返回访问授权');
  const session = new GuestSession(); session.id = match[1]; session.uc = uc; session.token = reply.data.stoken;
  const tree = new CloudTree(session, session.id, '0', input.name || '', canceled);
  const root = await tree.list(tree.root);
  let selected = root;
  if (!retry && (root.length > 1 || root[0]?.directory)) {
    if (!picker) throw new CloudCanceled();
    selected = await picker(tree, root, label);
    if (!selected.length) throw new CloudCanceled();
  }
  const scanned = await tree.collect(selected);
  if (!scanned.length) throw new Error('分享中没有文件');
  const result: TransferSpec[] = [];
  const leases = new Map<string, GuestFile>();
  for (const f of scanned) {
    const entry = session.entries.get(f.fileId);
    if (!entry) throw new Error('分享文件身份不一致');
    const spec = new TransferSpec();
    spec.provider = uc ? 'uc-guest' : 'quark-guest'; spec.fileId = spec.provider + ':' + session.id + ':' + f.fileId;
    // Store only a share locator, never the access code, token or signed lease in the task database.
    spec.url = (uc ? 'https://drive.uc.cn/s/' : 'https://pan.quark.cn/s/') + session.id;
    spec.path = safeRelativePath(f.path); spec.size = f.size;
    if (retry && !sameShareFile(retry, spec)) continue;
    result.push(spec);
    leases.set(spec.fileId, new GuestFile(session, entry));
  }
  // Only selected entries need to live as long as the pending transfer leases.
  session.entries.clear();
  leases.forEach((file: GuestFile) => { session.entries.set(file.entry.fid, file.entry); });
  const additions = result.filter((spec: TransferSpec) => !pending.has(spec.fileId)).length;
  if (pending.size + additions > 20000) throw new Error('本次会话的待解析文件过多，请重新打开应用');
  leases.forEach((file: GuestFile, id: string) => { pending.set(id, file); });
  return result;
}

export async function restoreShareForRetry(task: DownloadTask): Promise<void> {
  if (pending.has(task.fileId)) return;
  const uc = task.provider === 'uc-guest';
  if (!getAccountCookie(uc ? 'uc' : 'quark')) throw new Error('请先登录对应网盘，再重试下载');
  const input = new LinkInput();
  input.url = task.sourceUrl;
  const matches = await resolveQuark(input, uc, task);
  if (matches.length !== 1) throw new Error('原分享文件已变化，请重新解析并确认文件');
  markShareQueued(task.fileId);
}

export function canUseQuarkTemp(identity: string): boolean {
  return pending.has(identity) && !!getAccountCookie('quark');
}

export async function quarkLease(identity: string, useTemp: boolean, taskId: string): Promise<QuarkLease> {
  const file = pending.get(identity);
  if (!file) throw new Error('夸克临时会话已结束，请重新解析原分享');
  const lease = await file.session.resolveDownload(file.session.id, file.entry.fid, useTemp);
  if (lease.cleanupDirFid) cleanupDirs.set(taskId, (cleanupDirs.get(taskId) || []).concat([lease.cleanupDirFid]));
  return lease;
}
// 同一分享再次预览时会产生新的会话；旧任务结束不能清除尚未入队的新预览。
export function markShareQueued(identity: string): void {
  const file = pending.get(identity);
  if (file) file.queued = true;
}

export function releaseQuark(identity: string, taskId: string, shared: boolean): void {
  if (!shared && pending.get(identity)?.queued) pending.delete(identity);
  const dirFid = cleanupDirs.get(taskId);
  if (dirFid) {
    cleanupDirs.delete(taskId);
    const cookie = getAccountCookie('quark');
    if (cookie) { for (const fid of dirFid) deleteQuarkFolder(fid, cookie); }
  }
}
