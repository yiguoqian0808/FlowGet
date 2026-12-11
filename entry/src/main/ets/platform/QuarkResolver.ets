import { http } from '@kit.NetworkKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { safeRelativePath, validateDirectUrl } from '../core/PathPolicy';
import { CloudProvider, CloudItem, FilePage, LinkLease } from '../providers/Provider';
import { scanCloud } from '../providers/CloudScan';

// Normal guest share flow. No client impersonation, account pool, speed-limit evasion or cloud mutation.
const BASE: string = 'https://drive-pc.quark.cn/1/clouddrive/';
const PAGE_SIZE: number = 100;
class TokenData { stoken: string = ''; }
class TokenReply { status: number = 0; code: number = -1; data: TokenData = new TokenData(); }
class ShareEntry { fid: string = ''; file_name: string = ''; size: number = -1; dir: boolean = false; pdir_fid: string = ''; share_fid_token: string = ''; }
class ListData { list: ShareEntry[] = []; }
class ListReply { status: number = 0; code: number = -1; data: ListData = new ListData(); }
class DownloadData { fid: string = ''; download_url: string = ''; size: number = -1; }
class DownloadReply { status: number = 0; code: number = -1; data: DownloadData[] = []; }
class TokenBody { pwd_id: string = ''; passcode: string = ''; }
class DownloadBody { pwd_id: string = ''; stoken: string = ''; fids: string[] = []; fids_token: string[] = []; speedup_session: string = ''; token: string = ''; }
class HttpText { text: string = ''; cookie: string = ''; }
export class QuarkLease extends LinkLease { cookie: string = ''; }
class GuestFile { session: GuestSession; entry: ShareEntry; size: number; constructor(session: GuestSession, entry: ShareEntry, size: number) { this.session = session; this.entry = entry; this.size = size; } }
const pending = new Map<string, GuestFile>();

function assertSuccess(status: number, code: number): void {
  if (code === 23018) throw new Error('夸克游客下载大小受限，请使用官方登录下载');
  if (code === 31001) throw new Error('夸克要求登录，请使用官方网页');
  if (status !== 200 || code !== 0) throw new Error('夸克分享服务拒绝请求，请检查分享及访问权限');
}

async function requestText(address: string, body: string = ''): Promise<HttpText> {
  const client = http.createHttp();
  try {
    const response = await client.request(address, {
      method: body ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: { 'Content-Type': 'application/json', 'Origin': 'https://pan.quark.cn', 'Referer': 'https://pan.quark.cn/' },
      extraData: body || undefined,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 10000, readTimeout: 15000, maxLimit: 4194304,
      usingCache: false
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('夸克网络请求失败或访问受限');
    const out = new HttpText(); out.text = response.result;
    // Only accept the guest cookie issued by this response, not any user account cookie.
    const m = /(?:^|[\s;,])(__pugs=[A-Za-z0-9%._~+\/=-]{1,4096})(?=[\s;,]|$)/.exec(response.cookies || '');
    if (m) out.cookie = m[1];
    return out;
  } finally { client.destroy(); }
}

class GuestSession implements CloudProvider {
  id: string = '';
  token: string = '';
  entries = new Map<string, ShareEntry>();

  async listFiles(sessionId: string, folderId: string, cursor: string): Promise<FilePage> {
    if (sessionId !== this.id || !this.token) throw new Error('夸克分享会话无效');
    const page = cursor ? Number(cursor) : 1;
    if (!Number.isSafeInteger(page) || page < 1 || page > 1000) throw new Error('夸克分页异常');
    const url = BASE + 'share/sharepage/detail?pr=ucpro&fr=pc&pwd_id=' + encodeURIComponent(this.id) +
      '&stoken=' + encodeURIComponent(this.token) + '&pdir_fid=' + encodeURIComponent(folderId) +
      '&ver=2&_page=' + page.toString() + '&_size=' + PAGE_SIZE.toString() + '&_fetch_total=1&_sort=file_type:asc,file_name:asc';
    const response = await requestText(url);
    const reply = JSON.parse(response.text) as ListReply;
    assertSuccess(reply.status, reply.code);
    if (!reply.data || !Array.isArray(reply.data.list) || reply.data.list.length > PAGE_SIZE) throw new Error('夸克目录响应格式异常');
    const out = new FilePage();
    for (const f of reply.data.list) {
      if (!f || typeof f.fid !== 'string' || !f.fid || typeof f.file_name !== 'string' || typeof f.dir !== 'boolean') throw new Error('夸克文件字段无效');
      const item = new CloudItem();
      item.id = f.fid; item.name = f.file_name; item.directory = f.dir;
      item.size = Number.isSafeInteger(f.size) && f.size >= 0 ? f.size : -1;
      if (!item.directory) {
        if (typeof f.share_fid_token !== 'string' || !f.share_fid_token) throw new Error('夸克文件缺少授权凭证');
        this.entries.set(f.fid, f);
      }
      out.entries.push(item);
    }
    if (reply.data.list.length === PAGE_SIZE) out.nextCursor = (page + 1).toString();
    return out;
  }

  async resolveDownload(sessionId: string, fileId: string): Promise<QuarkLease> {
    if (sessionId !== this.id || !this.token) throw new Error('夸克分享会话已失效');
    const file = this.entries.get(fileId);
    if (!file) throw new Error('请重新解析夸克分享');
    const body = new DownloadBody();
    body.pwd_id = this.id; body.stoken = this.token;
    body.fids = [fileId]; body.fids_token = [file.share_fid_token];
    const response = await requestText(BASE + 'file/download?pr=ucpro&fr=pc', JSON.stringify(body));
    const reply = JSON.parse(response.text) as DownloadReply;
    assertSuccess(reply.status, reply.code);
    if (!Array.isArray(reply.data) || reply.data.length !== 1 || reply.data[0].fid !== fileId) throw new Error('夸克没有返回此文件的下载地址');
    const url = validateDirectUrl(reply.data[0].download_url);
    // A guest session cookie must never be sent to an unrelated host or via HTTP.
    if (!/^https:\/\/(?:[a-z0-9-]+\.)+quark\.cn(?:\/|\?|$)/i.test(url)) throw new Error('未确认夸克下载域名');
    if (Number.isSafeInteger(file.size) && file.size >= 0 && Number.isSafeInteger(reply.data[0].size) &&
      reply.data[0].size >= 0 && reply.data[0].size !== file.size) throw new Error('夸克文件大小已变化');
    const lease = new QuarkLease(); lease.url = url; lease.cookie = response.cookie;
    return lease;
  }
}

export async function resolveQuark(input: LinkInput): Promise<TransferSpec[]> {
  const match = /^https:\/\/pan\.quark\.cn\/s\/([A-Za-z0-9_-]+)(?:[/?#]|$)/i.exec(input.url);
  if (!match) throw new Error('请输入夸克 HTTPS 分享地址');
  const urlCode = /[?&]pwd=([A-Za-z0-9]{3,8})(?:[&#]|$)/i.exec(input.url);
  const code = urlCode ? urlCode[1] : input.code;
  const body = new TokenBody(); body.pwd_id = match[1]; body.passcode = code;
  const response = await requestText(BASE + 'share/sharepage/token?pr=ucpro&fr=pc', JSON.stringify(body));
  const reply = JSON.parse(response.text) as TokenReply;
  assertSuccess(reply.status, reply.code);
  if (!reply.data || typeof reply.data.stoken !== 'string' || !reply.data.stoken) throw new Error('夸克分享未返回访问授权');
  const session = new GuestSession(); session.id = match[1]; session.token = reply.data.stoken;
  const scanned = await scanCloud(session, session.id, '0', input.name || ('夸克-' + session.id), () => false);
  if (!scanned.length) throw new Error('分享中没有文件');
  if (pending.size + scanned.length > 20000) throw new Error('本次会话的待解析文件过多，请重新打开应用');
  const result: TransferSpec[] = [];
  for (const f of scanned) {
    const entry = session.entries.get(f.fileId);
    if (!entry) throw new Error('分享文件身份不一致');
    const spec = new TransferSpec();
    spec.provider = 'quark-guest'; spec.fileId = session.id + ':' + f.fileId;
    // Store only a share locator, never the access code, token or signed lease in the task database.
    spec.url = 'https://pan.quark.cn/s/' + session.id;
    spec.path = safeRelativePath(f.path); spec.size = f.size;
    pending.set(spec.fileId, new GuestFile(session, entry, f.size));
    result.push(spec);
  }
  return result;
}

export async function quarkLease(identity: string): Promise<QuarkLease> {
  const file = pending.get(identity);
  if (!file) throw new Error('夸克临时会话已结束，请重新解析原分享');
  return file.session.resolveDownload(file.session.id, file.entry.fid);
}
export function releaseQuark(identity: string): void { pending.delete(identity); }
