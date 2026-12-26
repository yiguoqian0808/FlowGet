import { biliMediaUrl } from '../core/BiliQuality';
import { biliHeaders } from './BilibiliResolver';
import { request } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { QuarkLease, quarkLease } from './QuarkResolver';
import { getAccountCookie, UA_QUARK_PC, UA_UC_WEB } from './AccountStore';
import { DOUYIN_REFERER, DOUYIN_UA_DESKTOP, DOUYIN_UA_MEDIA } from './DouyinWeb';
import { WEIBO_REFERER } from './WeiboResolver';
import { XHS_REFERER } from './XhsResolver';
import { MediaSite, mediaHostAllowed } from '../core/VideoPage';
import { DownloadTask, TaskState } from '../core/Models';
export class AgentSnapshot { speedBytes?: number; status: TaskState = TaskState.Unknown; received: number = 0; total: number = -1; error: string = ''; }
class AgentProgress {
  bytes: number = 0;
  task: request.agent.Task;
  update = (progress: request.agent.Progress): void => {
    this.bytes = progress.processed;
  };

  constructor(task: request.agent.Task) {
    this.task = task;
    task.on('progress', this.update);
  }
}

export class AgentEngine {
  private watches: Map<string, AgentProgress> = new Map<string, AgentProgress>();

  receivedBytes(id: string): number {
    return this.watches.get(id)?.bytes ?? 0;
  }

  private watch(task: request.agent.Task): void {
    if (this.watches.has(task.tid)) return;
    try {
      this.watches.set(task.tid, new AgentProgress(task));
    } catch (_) { /* Fall back to the regular status poll. */ }
  }

  private unwatch(id: string): void {
    const watch = this.watches.get(id);
    if (!watch) return;
    this.watches.delete(id);
    try { watch.task.off('progress', watch.update); } catch (_) { /* Task already gone. */ }
  }

  stopWatching(): void {
    this.watches.forEach((watch: AgentProgress, id: string) => { this.unwatch(id); });
  }

  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }
  async create(task: DownloadTask, path: string, prepared?: QuarkLease): Promise<string> {
    const config: request.agent.Config = { action: request.agent.Action.DOWNLOAD, url: task.sourceUrl, title: 'FlowGet 文件下载', mode: request.agent.Mode.BACKGROUND, method: 'GET', saveas: path, overwrite: false, network: request.agent.Network.ANY, metered: false, roaming: false, retry: false, redirect: true, gauge: false };
    if (task.provider === 'bilibili') {
      if (!biliMediaUrl(task.sourceUrl)) throw new Error('B 站视频地址无效，请重新解析');
      config.headers = biliHeaders();
    }
    // 与安卓版 buildMediaHeaders 一致：抖音 CDN 只需 Referer + 移动端 UA，不带 Cookie。
    if (task.provider === 'douyin' && mediaHostAllowed(task.sourceUrl, MediaSite.Douyin)) {
      config.headers = {
        'Referer': DOUYIN_REFERER,
        'User-Agent': task.sourceUrl.includes('-web.douyinvod.com') ? DOUYIN_UA_DESKTOP : DOUYIN_UA_MEDIA
      };
    }
    if (task.provider === 'kuaishou' && mediaHostAllowed(task.sourceUrl, MediaSite.Kuaishou)) {
      config.headers = { 'Referer': 'https://v.kuaishou.com/', 'User-Agent': DOUYIN_UA_MEDIA };
    }
    if (task.provider === 'weibo' && mediaHostAllowed(task.sourceUrl, MediaSite.Weibo)) {
      config.headers = { 'Referer': WEIBO_REFERER, 'User-Agent': DOUYIN_UA_DESKTOP };
    }
    if (task.provider === 'xhs' && mediaHostAllowed(task.sourceUrl, MediaSite.Xhs)) {
      const xHeaders: Record<string, string> = { 'Referer': XHS_REFERER, 'User-Agent': DOUYIN_UA_DESKTOP };
      const xc = getAccountCookie('xhs');
      if (xc) xHeaders['Cookie'] = xc;
      config.headers = xHeaders;
    }
    if ((task.provider === 'quark-guest' || task.provider === 'uc-guest')) {
      const lease = prepared || await quarkLease(task.fileId, task.quarkTempUsed, task.id);
      config.url = lease.url;
      config.redirect = true;
      const isUc = task.provider === 'uc-guest';
      const headers: Record<string, string> = {
        'Referer': isUc ? 'https://drive.uc.cn/' : 'https://pan.quark.cn/',
        'User-Agent': isUc ? UA_UC_WEB : UA_QUARK_PC
      };
      if (lease.cookie) headers['Cookie'] = lease.cookie;
      config.headers = headers;
    }
    if (task.provider === 'baidu') {
      throw new Error('当前版本暂不支持百度网盘下载，请左滑删除该任务');
    }
    const native = await request.agent.create(this.context, config); return native.tid;
  }
  async start(id: string): Promise<void> { const t = await request.agent.getTask(this.context,id); await t.start(); this.watch(t); }
  async pause(id: string): Promise<void> { const t = await request.agent.getTask(this.context,id); await t.pause(); this.unwatch(id); }
  async resume(id: string): Promise<void> { const t = await request.agent.getTask(this.context,id); await t.resume(); this.watch(t); }
  async remove(id: string): Promise<void> { await request.agent.remove(id); this.unwatch(id); }
  async inspect(id: string): Promise<AgentSnapshot> {
    const info = await request.agent.show(id); const p = info.progress; const out = new AgentSnapshot();
    out.received = p.processed; out.total = p.sizes.length > 0 ? p.sizes[0] : -1;
    switch (p.state) {
      case request.agent.State.INITIALIZED: out.status = TaskState.Preparing; break;
      case request.agent.State.RUNNING: case request.agent.State.RETRYING: out.status = TaskState.Running; break;
      case request.agent.State.WAITING: out.status = TaskState.Waiting; break;
      case request.agent.State.PAUSED: out.status = TaskState.Paused; break;
      case request.agent.State.COMPLETED: out.status = TaskState.Completed; break;
      case request.agent.State.FAILED: case request.agent.State.STOPPED: case request.agent.State.REMOVED:
        out.status = TaskState.Failed;
        out.error = info.reason ? ('系统下载未完成（' + info.reason + '）') : '系统下载未完成，请检查链接、网络和账号权限';
        break;
      default: out.status = TaskState.Unknown;
    }
    if (out.status === TaskState.Running && !this.watches.has(id)) {
      try { this.watch(await request.agent.getTask(this.context, id)); } catch (_) { /* Poll only. */ }
    } else if (out.status === TaskState.Completed || out.status === TaskState.Failed) {
      this.unwatch(id);
    }
    return out;
  }
}
