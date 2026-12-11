import { safeRelativePath } from '../core/PathPolicy';
import { releaseQuark } from '../platform/QuarkResolver';
import { common } from '@kit.AbilityKit';
import { DownloadTask, TaskState, TransferSpec, isLive } from '../core/Models';
import { nextTasks } from '../core/Scheduler';
import { planRecovery, RecoveryPlan } from '../core/Recovery';
import { TaskStore } from '../platform/TaskStore';
import { LocalStorage } from '../platform/LocalStorage';
import { AgentEngine } from '../platform/AgentEngine';
import { util } from '@kit.ArkTS';
export class WebTarget { id: string = ''; path: string = ''; }
export class DownloadService {
  private store = new TaskStore(); private files: LocalStorage; private engine: AgentEngine;
  private tasks: DownloadTask[] = []; private locked: boolean = false;
  private initialized: boolean = false;
  constructor(context: common.UIAbilityContext) { this.files = new LocalStorage(context); this.engine = new AgentEngine(context); }
  async initialize(context: common.UIAbilityContext): Promise<void> {
    if (this.initialized) return;
    await this.store.open(context); this.tasks = await this.store.load();
    // 创建系统任务之前已落库；未知状态禁止自动重建或覆盖文件。
    for (const t of this.tasks) {
      if (!t.engineId && isLive(t.status)) { t.status = TaskState.Unknown; t.error = '上次创建任务中断，请核查后再操作'; await this.store.save(t); }
    }
    this.initialized = true;
  }
  list(): DownloadTask[] { return this.tasks.map((t: DownloadTask) => { const copy = JSON.parse(JSON.stringify(t)) as DownloadTask; copy.sourceUrl = ''; copy.fileId = ''; return copy; }); }
  private async save(t: DownloadTask): Promise<void> { t.updatedAt = Date.now(); await this.store.save(t); }
  private acquire(): void { if (!this.initialized || this.locked) throw new Error('任务中心忙，请稍后再试'); this.locked = true; }
  async preview(specs: TransferSpec[]): Promise<RecoveryPlan> { this.acquire(); try { return await planRecovery(specs,this.tasks,this.files); } finally { this.locked = false; } }
  async enqueue(specs: TransferSpec[]): Promise<RecoveryPlan> {
    this.acquire();
    try {
      // 确认时重新检查，避免预检与入队之间产生重复。
      const plan = await planRecovery(specs,this.tasks,this.files);
      if (plan.conflicts.length > 0) throw new Error('存在同名或大小不符的文件，请修改目标名称；不会覆盖原文件');
      const batch = util.generateRandomUUID(); const added: DownloadTask[] = [];
      for (const spec of plan.candidates) { const t = new DownloadTask(); t.id = util.generateRandomUUID(); t.batchId = batch; t.provider = spec.provider; t.fileId = spec.fileId; t.sourceUrl = spec.url; t.relativePath = spec.path; t.expectedBytes = spec.size; t.total = spec.size; t.createdAt = Date.now(); t.updatedAt = t.createdAt; added.push(t); }
      await this.store.addBatch(added); for (const task of added) this.tasks.push(task); return plan;
    } finally { this.locked = false; }
  }
  async tick(): Promise<void> {
    if (!this.initialized || this.locked) return; this.locked = true;
    try {
      for (const t of this.tasks) {
        if (!t.engineId) continue;
        if (t.status === TaskState.Completed || t.status === TaskState.Failed) continue;
        try {
          const p = await this.engine.inspect(t.engineId);
          const before = t.status; const oldReceived = t.received; const oldTotal = t.total;
          t.received = p.received; t.total = p.total >= 0 ? p.total : t.expectedBytes; t.status = p.status; t.error = p.error;
          if (p.status === TaskState.Completed) {
            // 先验证并保存最终文件，再标记任务完成，完成前不移除系统任务。
            try {
              const n = await this.files.finish(t.id,t.relativePath,t.expectedBytes >= 0 ? t.expectedBytes : p.total);
              t.received = n; t.total = n; if (t.provider === 'quark-guest' || t.provider === 'uc-guest') releaseQuark(t.fileId); t.sourceUrl = ''; t.fileId = ''; await this.save(t);
            } catch (_) { t.status = TaskState.Unknown; t.error = '下载结束但文件保存未确认，请检查存储；不会覆盖已有文件'; await this.save(t); continue; }
            try { await this.engine.remove(t.engineId); t.engineId = ''; await this.save(t); await this.files.clearTemp(t.id); } catch (_) { /* 已完成记录保留 */ }
          } else if (before !== t.status || oldReceived !== t.received || oldTotal !== t.total) await this.save(t);
        } catch (_) { if (t.status !== TaskState.Unknown) { t.status = TaskState.Unknown; t.error = '暂时无法确认系统任务状态，不会重复创建'; await this.save(t); } }
      }
      for (const t of nextTasks(this.tasks,3)) {
        t.status = TaskState.Preparing; await this.save(t);
        try { const path = await this.files.prepare(t.id); t.engineId = await this.engine.create(t,path); await this.save(t); await this.engine.start(t.engineId); t.status = TaskState.Running; await this.save(t); }
        catch (_) { t.status = t.engineId ? TaskState.Unknown : TaskState.Failed; t.error = (t.provider === 'quark-guest' || t.provider === 'uc-guest') ? '网盘取链或下载启动失败：可能需要重新解析、登录或受服务端限制' : '创建或启动下载失败，请检查网络及存储'; await this.save(t); }
      }
    } finally { this.locked = false; }
  }
  async toggle(id: string): Promise<void> {
    this.acquire(); try { const t = this.tasks.find((x: DownloadTask) => x.id === id); if (!t) return;
      if (t.status === TaskState.Pending) t.status = TaskState.Paused;
      else if (t.status === TaskState.Paused) { if (t.engineId) { if (nextTasks(this.tasks,3).length === 0 && this.tasks.filter((x: DownloadTask) => isLive(x.status) || x.status === TaskState.Unknown).length >= 3) throw new Error('下载并发已满'); await this.engine.resume(t.engineId); t.status = TaskState.Running; } else t.status = TaskState.Pending; }
      else if ((t.status === TaskState.Running || t.status === TaskState.Waiting) && t.engineId) { await this.engine.pause(t.engineId); t.status = TaskState.Paused; }
      else throw new Error('当前任务不能执行暂停或继续');
      await this.save(t);
    } finally { this.locked = false; }
  }
  async retry(id: string): Promise<void> {
    this.acquire();
    try {
      const t = this.tasks.find((x: DownloadTask) => x.id === id);
      if (!t || t.status !== TaskState.Failed || !t.sourceUrl) throw new Error('该任务不可重试');
      const other = this.tasks.filter((x: DownloadTask) => x.id !== id);
      const spec = new TransferSpec(); spec.provider=t.provider; spec.fileId=t.fileId; spec.url=t.sourceUrl;spec.path=t.relativePath;spec.size=t.expectedBytes;
      const p = await planRecovery([spec], other, this.files);
      if (p.candidates.length !== 1 || p.conflicts.length > 0) throw new Error('目标已存在或由其他任务占用');
      if (t.engineId) { await this.engine.remove(t.engineId); t.engineId=''; await this.save(t); }
      await this.files.clearTemp(t.id);
      t.status=TaskState.Pending;t.received=0;t.total=t.expectedBytes;t.error='';await this.save(t);
    } finally { this.locked=false; }
  }

  // The browser owns its own authorized network session. Persist only task metadata, never its URL or cookies.
  async beginWeb(name: string, expected: number): Promise<WebTarget> {
    this.acquire();
    try {
      const basename = safeRelativePath(name);
      if (basename.includes('/')) throw new Error('网页提供的文件名不合法');
      if (this.tasks.filter((t: DownloadTask) => isLive(t.status) || t.status === TaskState.Unknown).length >= 3) throw new Error('当前下载并发已满');
      const spec = new TransferSpec(); spec.provider = 'web'; spec.path = '网页下载/' + basename;
      spec.size = Number.isSafeInteger(expected) && expected >= 0 ? expected : -1;
      const plan = await planRecovery([spec], this.tasks, this.files);
      if (plan.candidates.length !== 1 || plan.conflicts.length) throw new Error('目标已存在或正在下载，不覆盖原文件');
      const t = new DownloadTask(); t.id = util.generateRandomUUID(); t.batchId = util.generateRandomUUID();
      t.provider = 'web'; t.relativePath = spec.path; t.expectedBytes = spec.size; t.total = spec.size;
      t.status = TaskState.Running; t.createdAt = Date.now(); t.updatedAt = t.createdAt;
      const target = new WebTarget(); target.id = t.id; target.path = await this.files.prepare(t.id);
      await this.store.save(t); this.tasks.push(t); return target;
    } finally { this.locked = false; }
  }
  updateWeb(id: string, received: number, total: number): void {
    const t = this.tasks.find((x: DownloadTask) => x.id === id && x.provider === 'web');
    if (!t || t.status !== TaskState.Running) return;
    if (Number.isSafeInteger(received) && received >= 0) t.received = received;
    if (Number.isSafeInteger(total) && total >= 0) t.total = total;
    t.updatedAt = Date.now();
  }
  async finishWeb(id: string, total: number): Promise<boolean> {
    const t = this.tasks.find((x: DownloadTask) => x.id === id && x.provider === 'web');
    if (!t || t.status !== TaskState.Running) return false;
    t.status = TaskState.Preparing;
    try {
      const expected = t.expectedBytes >= 0 ? t.expectedBytes : (Number.isSafeInteger(total) && total >= 0 ? total : -1);
      const n = await this.files.finish(id, t.relativePath, expected);
      t.received = n; t.total = n; t.status = TaskState.Completed; t.error = '';
      await this.save(t); return true;
    } catch (_) {
      t.status = TaskState.Unknown; t.error = '网页下载结束，但本地文件未确认；保留文件以供核查';
      await this.save(t); return false;
    }
  }
  async failWeb(id: string): Promise<void> {
    const t = this.tasks.find((x: DownloadTask) => x.id === id && x.provider === 'web');
    if (!t || t.status !== TaskState.Running) return;
    t.status = TaskState.Failed; t.error = '网页下载取消或失败，请返回官方页面重新发起';
    // Only called on a confirmed native failure or cancellation; no other task writes this temp path.
    try { await this.files.clearTemp(id); } catch (_) { /* preserve record on cleanup failure */ }
    await this.save(t);
  }
  async export(id: string): Promise<boolean> { const t = this.tasks.find((x: DownloadTask) => x.id === id); if (!t || t.status !== TaskState.Completed) throw new Error('文件尚未完成'); return this.files.export(t.relativePath); }
}
