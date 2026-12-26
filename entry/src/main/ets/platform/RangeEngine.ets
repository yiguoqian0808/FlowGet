import { biliMediaUrl } from '../core/BiliQuality';
import { biliHeaders } from './BilibiliResolver';
import { validContentRange } from '../core/Scheduler';
import { ChunkProgress } from '../core/TransferSpeed';
import { rcp } from '@kit.RemoteCommunicationKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { DownloadTask, TaskState } from '../core/Models';
import { AgentSnapshot } from './AgentEngine';
import { QuarkLease, quarkLease } from './QuarkResolver';
import { getAccountCookie, UA_QUARK_PC, UA_UC_WEB } from './AccountStore';
import { DOUYIN_REFERER, DOUYIN_UA_DESKTOP, DOUYIN_UA_MEDIA } from './DouyinWeb';
import { WEIBO_REFERER } from './WeiboResolver';
import { XHS_REFERER } from './XhsResolver';
import { MediaSite, mediaHostAllowed } from '../core/VideoPage';

const MIN_MULTI_SIZE = 512 * 1024; // 小于 512 KiB 直接走单连接
const MAX_ACTIVE_WORKERS_HARD_CAP = 64; // 防止超高档位内存/socket 耗尽触发 SwapFull
const MAX_BAIDU_WORKERS = 4; // 百度服务端按账号限总带宽，过高并发会摊薄单连接速度导致超时
const MAX_CHUNK_RETRIES = 5;

function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(() => { resolve(); }, ms); });
}

function chooseChunkSize(total: number, desiredThreads: number): number {
  if (desiredThreads > 64) return 1024 * 1024;
  if (desiredThreads > 16) return 2 * 1024 * 1024;
  const byThreads = Math.ceil(total / Math.max(2, desiredThreads));
  return Math.max(1024 * 1024, Math.min(4 * 1024 * 1024, byThreads));
}

interface ResolvedTransfer {
  url: string;
  headers: Record<string, string>;
}

class ChunkRange {
  progress: ChunkProgress = new ChunkProgress();
  index: number;
  start: number;
  end: number;
  constructor(index: number, start: number, end: number) {
    this.index = index;
    this.start = start;
    this.end = end;
  }
}

class RangeJob {
  id: string;
  url: string;
  headers: Record<string, string>;
  tempPath: string;
  total: number;
  workers: number;
  chunks: ChunkRange[] = [];
  nextCursor: number = 0;
  doneSet: Set<number> = new Set<number>();
  received: number = 0;
  speedBytes: number = 0;
  status: TaskState = TaskState.Preparing;
  error: string = '';
  paused: boolean = false;
  canceled: boolean = false;
  activeSessions: Set<rcp.Session> = new Set<rcp.Session>();
  runningWorkers: number = 0;

  constructor(id: string, url: string, headers: Record<string, string>, tempPath: string, total: number, workers: number) {
    this.id = id;
    this.url = url;
    this.headers = headers;
    this.tempPath = tempPath;
    this.total = total;
    this.workers = workers;
    const chunkSize = chooseChunkSize(total, workers);
    let idx = 0;
    for (let pos = 0; pos < total; pos += chunkSize) {
      const end = Math.min(total - 1, pos + chunkSize - 1);
      this.chunks.push(new ChunkRange(idx, pos, end));
      idx++;
    }
  }
}

function parseTotalFromContentRange(headerVal: string | string[] | undefined): number {
  const raw = Array.isArray(headerVal) ? (headerVal[0] || '') : (headerVal || '');
  const m = /bytes\s+\d+-\d+\/(\d+)/i.exec(raw);
  if (!m) return -1;
  const n = Number(m[1]);
  return Number.isSafeInteger(n) && n > 0 ? n : -1;
}

async function resolveTaskHeaders(task: DownloadTask, prepared?: QuarkLease): Promise<ResolvedTransfer> {
  let url = task.sourceUrl;
  const headers: Record<string, string> = {};
  if (task.provider === 'bilibili') {
    if (!biliMediaUrl(task.sourceUrl)) throw new Error('B 站视频地址无效，请重新解析');
    return { url, headers: biliHeaders() };
  } else if (task.provider === 'douyin' && mediaHostAllowed(task.sourceUrl, MediaSite.Douyin)) {
    headers['Referer'] = DOUYIN_REFERER;
    headers['User-Agent'] = task.sourceUrl.includes('-web.douyinvod.com') ? DOUYIN_UA_DESKTOP : DOUYIN_UA_MEDIA;
  } else if (task.provider === 'kuaishou' && mediaHostAllowed(task.sourceUrl, MediaSite.Kuaishou)) {
    headers['Referer'] = 'https://v.kuaishou.com/';
    headers['User-Agent'] = DOUYIN_UA_MEDIA;
  } else if (task.provider === 'weibo' && mediaHostAllowed(task.sourceUrl, MediaSite.Weibo)) {
    headers['Referer'] = WEIBO_REFERER;
    headers['User-Agent'] = DOUYIN_UA_DESKTOP;
  } else if (task.provider === 'xhs' && mediaHostAllowed(task.sourceUrl, MediaSite.Xhs)) {
    headers['Referer'] = XHS_REFERER;
    headers['User-Agent'] = DOUYIN_UA_DESKTOP;
    const xc = getAccountCookie('xhs');
    if (xc) headers['Cookie'] = xc;
  } else if (task.provider === 'quark-guest' || task.provider === 'uc-guest') {
    const lease = prepared || await quarkLease(task.fileId, task.quarkTempUsed, task.id);
    url = lease.url;
    const isUc = task.provider === 'uc-guest';
    headers['Referer'] = isUc ? 'https://drive.uc.cn/' : 'https://pan.quark.cn/';
    headers['User-Agent'] = isUc ? UA_UC_WEB : UA_QUARK_PC;
    if (lease.cookie) headers['Cookie'] = lease.cookie;
  } else if (task.provider === 'baidu') {
    throw new Error('当前版本暂不支持百度网盘下载，请左滑删除该任务');
  }
  return { url, headers };
}

async function probeRangeSupport(url: string, headers: Record<string, string>): Promise<number> {
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: { autoRedirect: true, timeout: { connectMs: 10000, transferMs: 12000 } }
    }
  });
  try {
    const req = new rcp.Request(url, 'GET');
    const reqHeaders: Record<string, string> = {};
    const keys = Object.keys(headers);
    for (const k of keys) reqHeaders[k] = headers[k];
    reqHeaders['Range'] = 'bytes=0-0';
    req.headers = reqHeaders;
    const resp = await session.fetch(req);
    if (resp.statusCode !== 206) return -1;
    const cr = resp.headers ? (resp.headers['content-range'] || resp.headers['Content-Range']) : undefined;
    return parseTotalFromContentRange(cr);
  } catch (_) {
    return -1;
  } finally {
    session.close();
  }
}

export class RangeEngine {
  private jobs: Map<string, RangeJob> = new Map<string, RangeJob>();

  isRangeId(engineId: string): boolean {
    return engineId.startsWith('rcp:');
  }

  /**
   * 尝试以标准 HTTP Range 多分片并发引擎启动任务。
   * 返回 'rcp:<id>' 表示已接管并开始分片并发；返回 '' 表示服务端不支持 Range 或文件过小，应回退系统托管引擎。
   */
  async tryCreateAndStart(task: DownloadTask, tempPath: string, desiredThreads: number, prepared?: QuarkLease): Promise<string> {
    if (desiredThreads <= 1) return '';
    const resolved = await resolveTaskHeaders(task, prepared);
    const total = await probeRangeSupport(resolved.url, resolved.headers);
    if (total < MIN_MULTI_SIZE || (task.expectedBytes > 0 && total !== task.expectedBytes)) {
      return '';
    }
    const cap = task.provider === 'quark-guest' ? 2 : task.provider === 'baidu' ? MAX_BAIDU_WORKERS : MAX_ACTIVE_WORKERS_HARD_CAP;
    const workers = Math.max(2, Math.min(cap, desiredThreads));
    const engineId = 'rcp:' + task.id;
    const job = new RangeJob(engineId, resolved.url, resolved.headers, tempPath, total, workers);
    // 预先创建空文件用于多偏移量并发写入
    const initFile = await fs.open(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    await fs.close(initFile);
    job.status = TaskState.Running;
    this.jobs.set(engineId, job);
    this.launchWorkers(job);
    return engineId;
  }

  private launchWorkers(job: RangeJob): void {
    const targetWorkers = Math.min(job.workers, job.chunks.length);
    for (let i = 0; i < targetWorkers; i++) {
      this.runWorker(job);
    }
  }

  private pickNextChunk(job: RangeJob): ChunkRange | undefined {
    while (job.nextCursor < job.chunks.length) {
      const c = job.chunks[job.nextCursor];
      job.nextCursor++;
      if (!job.doneSet.has(c.index)) return c;
    }
    return undefined;
  }

  private async runWorker(job: RangeJob): Promise<void> {
    job.runningWorkers++;
    let file: fs.File | undefined = undefined;
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: true, timeout: { connectMs: 15000, transferMs: 300000 } }
      }
    });
    job.activeSessions.add(session);
    try {
      file = await fs.open(job.tempPath, fs.OpenMode.READ_WRITE);
      while (!job.paused && !job.canceled && job.status === TaskState.Running) {
        const chunk = this.pickNextChunk(job);
        if (!chunk) break;
        const ok = await this.fetchAndWriteChunk(job, session, file, chunk);
        if (!ok) {
          if (!job.paused && !job.canceled && job.status === TaskState.Running) {
            job.status = TaskState.Failed;
            if (!job.error) job.error = '分片下载失败，请重试';
            this.abortSessions(job);
          }
          break;
        }
      }
    } catch (e) {
      if (!job.paused && !job.canceled && job.status === TaskState.Running) {
        job.status = TaskState.Failed;
        job.error = (e as Error).message || '分片写入失败';
        this.abortSessions(job);
      }
    } finally {
      job.activeSessions.delete(session);
      try { session.close(); } catch (_) {}
      if (file) {
        try { await fs.close(file); } catch (_) {}
      }
      job.runningWorkers--;
      if (job.runningWorkers === 0 && !job.paused && !job.canceled && job.status === TaskState.Running) {
        if (job.doneSet.size === job.chunks.length) {
          job.received = job.total;
          job.status = TaskState.Completed;
        } else {
          job.status = TaskState.Failed;
          if (!job.error) job.error = '分片未全部完成，请重试';
        }
      }
    }
  }

  private async fetchAndWriteChunk(job: RangeJob, session: rcp.Session, file: fs.File, chunk: ChunkRange): Promise<boolean> {
    const expectedLen = chunk.end - chunk.start + 1;
    let lastErr = '';
    for (let attempt = 0; attempt < MAX_CHUNK_RETRIES; attempt++) {
      if (job.paused || job.canceled || job.status !== TaskState.Running) return false;
      if (attempt > 0) {
        await sleepMs(Math.min(3000, attempt * 600));
        if (job.paused || job.canceled || job.status !== TaskState.Running) return false;
      }
      let listening = true;
      try {
        const req = new rcp.Request(job.url, 'GET');
        const reqHeaders: Record<string, string> = {};
        const keys = Object.keys(job.headers);
        for (const k of keys) reqHeaders[k] = job.headers[k];
        reqHeaders['Range'] = 'bytes=' + chunk.start.toString() + '-' + chunk.end.toString();
        req.headers = reqHeaders;
        req.configuration = {
          tracing: {
            httpEventsHandler: {
              onDownloadProgress: (total: number, transferred: number): void => {
                if (listening && total === expectedLen && !job.paused && !job.canceled &&
                  job.status === TaskState.Running) {
                  job.speedBytes += chunk.progress.advance(transferred, expectedLen);
                }
              }
            }
          }
        };
        const resp = await session.fetch(req);
        listening = false;
        if (resp.statusCode !== 206 || !resp.body) {
          lastErr = 'HTTP ' + resp.statusCode.toString();
          if ([200, 401, 403, 416, 429].includes(resp.statusCode)) break;
          continue;
        }
        const body = resp.body;
        const cr = resp.headers ? (resp.headers['content-range'] || resp.headers['Content-Range']) : undefined;
        if (!validContentRange(Array.isArray(cr) ? cr[0] || '' : cr || '', chunk.start, chunk.end, job.total)) {
          lastErr = '分片范围不匹配';
          break;
        }
        if (body.byteLength !== expectedLen) {
          lastErr = '分片长度不匹配';
          continue;
        }
        if (job.canceled || job.paused || job.status !== TaskState.Running) return false;
        const written = await fs.write(file.fd, body, { offset: chunk.start, length: expectedLen });
        if (written !== expectedLen) throw new Error('分片写入不完整');
        job.speedBytes += chunk.progress.advance(expectedLen, expectedLen);
        job.doneSet.add(chunk.index);
        job.received += expectedLen;
        return true;
      } catch (e) {
        lastErr = (e as Error).message || '网络波动';
      } finally {
        listening = false;
      }
    }
    if (!job.paused && !job.canceled && job.status === TaskState.Running && !job.error) {
      job.error = '分片下载失败（' + (lastErr || '连接中断') + '）';
    }
    return false;
  }

  private abortSessions(job: RangeJob): void {
    job.activeSessions.forEach((s: rcp.Session) => {
      try { s.cancel(); } catch (_) {}
      try { s.close(); } catch (_) {}
    });
    job.activeSessions.clear();
  }

  async pause(engineId: string): Promise<void> {
    const job = this.jobs.get(engineId);
    if (!job) return;
    job.paused = true;
    job.status = TaskState.Paused;
    this.abortSessions(job);
  }

  async resume(engineId: string): Promise<void> {
    const job = this.jobs.get(engineId);
    if (!job) throw new Error('分片任务会话已结束，请重试');
    job.paused = false;
    job.error = '';
    job.nextCursor = 0;
    job.status = TaskState.Running;
    if (job.runningWorkers === 0) {
      this.launchWorkers(job);
    }
  }

  async remove(engineId: string): Promise<void> {
    const job = this.jobs.get(engineId);
    if (!job) return;
    job.canceled = true;
    this.abortSessions(job);
    this.jobs.delete(engineId);
  }

  inspect(engineId: string): AgentSnapshot {
    const out = new AgentSnapshot();
    const job = this.jobs.get(engineId);
    if (!job) {
      out.status = TaskState.Failed;
      out.error = '应用重启后分片会话已重置，请点击重试';
      return out;
    }
    // 不在旧写入者退出前开放重试或单连接回退。
    out.status = job.status === TaskState.Failed && job.runningWorkers > 0 ? TaskState.Running : job.status;
    out.received = job.received;
    out.speedBytes = job.speedBytes;
    out.total = job.total;
    out.error = job.error;
    return out;
  }
}
