import { refreshBiliStream } from '../platform/BilibiliResolver';
import { muxDashAudioIntoVideo } from '../platform/DashMuxer';
import { SpeedWindow } from '../core/TransferSpeed';
import { markShareQueued, canUseQuarkTemp, quarkLease, releaseQuark, restoreShareForRetry } from '../platform/QuarkResolver';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DownloadTask, HistoryEntry, TaskState, TransferSpec, isLive } from '../core/Models';
import { quarkProtocolFailure, canFallbackQuark, nextTasks } from '../core/Scheduler';
import { detachExpiredRange, planNewDownloads, planRecovery, RecoveryPlan } from '../core/Recovery';
import { TaskStore } from '../platform/TaskStore';
import { LocalStorage } from '../platform/LocalStorage';
import { AlbumImporter } from '../platform/AlbumImporter';
import { setVideoQualityPreference, videoQualityOptions } from '../platform/VideoResolver';
import { AgentEngine } from '../platform/AgentEngine';
import { RangeEngine } from '../platform/RangeEngine';
import { LiveProgress } from '../platform/LiveProgress';
import { appLog } from '../platform/AppLog';
import { providerFeature } from '../core/FeaturePolicy';
import { requireFeature } from '../platform/RemoteFeatures';
import { Issue } from '../core/ErrorJournal';
import { getHuaweiAccount, markHuaweiSynced } from '../platform/HuaweiAccount';
import {
  isCloudConfigured,
  getCloudStatusHint,
  syncHistoryWithCloud,
  syncCookiesWithCloud
} from '../platform/CloudSync';
import { util } from '@kit.ArkTS';

const SYNC_FILE = 'flowget-history-sync.json';
const SETTINGS_PREF = 'flowget_settings';

export class HistorySyncReport {
  total: number = 0;
  cloudSynced: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  hint: string = '';
}

class SyncPayload {
  accountId: string = '';
  updatedAt: number = 0;
  entries: HistoryEntry[] = [];
}

export class DownloadService {
  private store = new TaskStore();
  private files: LocalStorage;
  private album: AlbumImporter | undefined = undefined;
  private albumRunning: boolean = false;
  private albumFailedThisRun: Set<string> = new Set<string>();
  private autoSaveAlbum: boolean = false;
  private videoQuality: string = 'highest';
  private engine: AgentEngine;
  private rangeEngine: RangeEngine = new RangeEngine();
  private live: LiveProgress;
  private settingsPref: preferences.Preferences | undefined = undefined;
  private maxConcurrency: number = 8;
  private speedSamples: Map<string, SpeedWindow> = new Map<string, SpeedWindow>();
  private tasks: DownloadTask[] = [];
  private historyRows: HistoryEntry[] = [];
  private locked: boolean = false;
  private initialized: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.files = new LocalStorage(context);
    try { this.album = new AlbumImporter(context); } catch (_) {}
    this.engine = new AgentEngine(context);
    this.live = new LiveProgress(context, (id: string): number => this.receivedBytes(id));
  }

  async initialize(context: common.UIAbilityContext): Promise<void> {
    if (this.initialized) return;
    await this.files.initSystemDownloads();
    await this.live.initialize();
    try {
      this.settingsPref = await preferences.getPreferences(context, SETTINGS_PREF);
      const savedConc = await this.settingsPref.get('max_concurrency', 8);
      if (typeof savedConc === 'number' && Number.isSafeInteger(savedConc) && savedConc >= 1 && savedConc <= 512) {
        this.maxConcurrency = savedConc;
      }
      this.autoSaveAlbum = await this.settingsPref.get('auto_save_album', false) === true;
      const quality = await this.settingsPref.get('video_quality', 'highest');
      if (typeof quality === 'string' && videoQualityOptions.includes(quality)) this.videoQuality = quality;
      setVideoQualityPreference(this.videoQuality);
    } catch (_) {}
    await this.store.open(context);
    this.tasks = await this.store.load();
    for (const t of this.tasks) { t.speedBps = 0; }
    this.historyRows = await this.store.loadHistory();
    // 创建系统任务之前已落库；未知状态禁止自动重建或覆盖文件。
    for (const t of this.tasks) {
      if (detachExpiredRange(t)) {
        await this.save(t);
      } else if (!t.engineId && isLive(t.status)) {
        t.status = TaskState.Unknown;
        t.error = '上次创建任务中断，请核查后再操作';
        await this.store.save(t);
      }
    }
    this.initialized = true;
    this.kickAlbumQueue();
  }

  isSystemStorage(): boolean {
    return this.files.isSystemDownloadDir();
  }

  storageLabel(): string {
    return this.files.displayRoot();
  }

  async authorizeSystemDownloads(): Promise<boolean> {
    return await this.files.requestSystemDownloads();
  }

  liveProgressEnabled(): boolean {
    return this.live.isEnabled();
  }

  liveProgressStatus(): string {
    return this.live.statusText();
  }

  async setLiveProgressEnabled(on: boolean): Promise<void> {
    await this.live.setEnabled(on);
    if (on) {
      this.live.sync(this.tasks);
    }
  }

  async testCompletionNotification(): Promise<string> {
    return await this.live.sendTestNotification();
  }

  async checkLiveView(): Promise<string> {
    return await this.live.checkLiveView();
  }

  async openNotificationSettings(): Promise<string> {
    return await this.live.openSystemNotificationSettings();
  }

  async refreshNotificationState(): Promise<void> {
    await this.live.refreshPermissionState();
  }

  getMaxConcurrency(): number {
    return this.maxConcurrency;
  }

  async setMaxConcurrency(limit: number): Promise<void> {
    const clamped = Math.max(1, Math.min(512, Math.floor(limit)));
    this.maxConcurrency = clamped;
    if (this.settingsPref) {
      try {
        await this.settingsPref.put('max_concurrency', clamped);
        await this.settingsPref.flush();
      } catch (_) {}
    }
  }

  autoSaveToAlbumEnabled(): boolean { return this.autoSaveAlbum; }

  videoQualityPreference(): string { return this.videoQuality; }

  async setVideoQualityPreference(value: string): Promise<void> {
    if (!videoQualityOptions.includes(value)) throw new Error('无效的清晰度选项');
    this.videoQuality = value;
    setVideoQualityPreference(value);
    if (this.settingsPref) {
      await this.settingsPref.put('video_quality', value);
      await this.settingsPref.flush();
    }
  }

  async setAutoSaveToAlbum(on: boolean): Promise<boolean> {
    if (on && (!this.album || !await this.album.requestPermission())) return false;
    this.autoSaveAlbum = on;
    if (this.settingsPref) {
      await this.settingsPref.put('auto_save_album', on);
      await this.settingsPref.flush();
    }
    return true;
  }

  async retryAlbumSave(id: string): Promise<boolean> {
    const t = this.tasks.find((item: DownloadTask): boolean => item.id === id);
    if (!t || t.status !== TaskState.Completed || t.savedToAlbum || !this.album) return false;
    if (!await this.album.requestPermission()) return false;
    if (!await this.files.findByInode(t.relativePath, t.albumSourceIno, t.total)) {
      throw new Error('无法核实原下载文件，已停止导入');
    }
    if (t.albumPending || t.savedToAlbum || !this.tasks.includes(t)) return false;
    t.albumError = '';
    t.albumPending = true;
    this.albumFailedThisRun.delete(id);
    await this.save(t);
    this.kickAlbumQueue();
    return true;
  }

  private kickAlbumQueue(): void {
    if (!this.initialized || !this.album || this.albumRunning) return;
    if (!this.tasks.some((t: DownloadTask): boolean => !this.albumFailedThisRun.has(t.id) && t.status === TaskState.Completed &&
      (t.albumPending || t.albumCleanupPending))) return;
    this.albumRunning = true;
    this.processAlbumQueue().then((): void => { this.albumRunning = false; }, (e: Error): void => {
      this.albumRunning = false;
      appLog.report(Issue.Save, e);
    });
  }

  private async processAlbumQueue(): Promise<void> {
    if (!this.album) return;
    const pending = this.tasks.filter((t: DownloadTask): boolean => !this.albumFailedThisRun.has(t.id) && t.status === TaskState.Completed &&
      (t.albumPending || t.albumCleanupPending));
    for (const t of pending) {
      if (t.albumPending && !t.savedToAlbum) {
        try {
          const source = await this.files.findByInode(t.relativePath, t.albumSourceIno, t.total);
          if (!source) throw new Error('下载文件已移动，无法自动存入相册');
          const result = await this.album.importFile(t.id, source, t.relativePath);
          t.albumPending = false;
          if (result.saved) {
            t.savedToAlbum = true;
            t.albumCleanupPending = true;
            await this.save(t);
          } else {
            await this.save(t);
            continue;
          }
        } catch (e) {
          this.albumFailedThisRun.add(t.id);
          appLog.report(Issue.Save, e as Object);
          if (!t.savedToAlbum) {
            t.albumPending = false;
            t.albumError = (e as Error).message || '自动存入相册失败，原文件已保留';
            await this.save(t);
          }
          continue;
        }
      }
      if (t.albumCleanupPending && t.savedToAlbum) {
        try {
          const history = this.historyRows.find((row: HistoryEntry) => row.id === t.id);
          if (history && history.status === 'completed') {
            history.status = 'album';
            await this.store.saveHistory(history);
          }
          if (!await this.files.removeByInode(t.relativePath, t.albumSourceIno, t.total)) {
            throw new Error('无法确认本地副本身份，未执行删除');
          }
          t.albumCleanupPending = false;
          t.albumError = '';
          await this.save(t);
        } catch (e) {
          this.albumFailedThisRun.add(t.id);
          appLog.report(Issue.Save, e as Object);
          t.albumError = '已存入相册，但清理下载副本失败';
          await this.save(t);
        }
      }
    }
  }

  totalSpeedBps(): number {
    let sum = 0;
    for (const t of this.tasks) {
      if (t.status === TaskState.Running && t.speedBps > 0) sum += t.speedBps;
    }
    return sum;
  }

  stopWatching(): void {
    this.engine.stopWatching();
  }

  receivedBytes(engineId: string): number {
    if (this.rangeEngine.isRangeId(engineId)) {
      return this.rangeEngine.inspect(engineId).speedBytes ?? 0;
    }
    return this.engine.receivedBytes(engineId);
  }

  list(): DownloadTask[] {
    return this.tasks.map((t: DownloadTask) => {
      const copy = JSON.parse(JSON.stringify(t)) as DownloadTask;
      copy.sourceUrl = '';
      copy.audioUrl = '';
      copy.fileId = '';
      return copy;
    });
  }

  history(): HistoryEntry[] {
    return this.historyRows.slice();
  }

  private async recordHistory(t: DownloadTask, status: string, size: number): Promise<void> {
    const entry = new HistoryEntry();
    entry.id = t.id;
    entry.batchId = t.batchId;
    entry.provider = t.provider;
    entry.relativePath = t.relativePath;
    entry.size = size;
    entry.status = status;
    entry.accountId = getHuaweiAccount().unionId;
    entry.finishedAt = Date.now();
    await this.store.saveHistory(entry);
    const idx = this.historyRows.findIndex((h: HistoryEntry) => h.id === entry.id);
    if (idx >= 0) this.historyRows[idx] = entry;
    else this.historyRows.unshift(entry);
  }

  private async save(t: DownloadTask): Promise<void> {
    t.updatedAt = Date.now();
    await this.store.save(t);
  }

  private enqueueWaiters: Array<() => void> = [];

  private releaseLock(): void {
    const next = this.enqueueWaiters.shift();
    if (next) next();
    else this.locked = false;
  }

  private async acquireForQueue(): Promise<void> {
    if (!this.initialized) throw new Error('任务中心尚未初始化');
    if (!this.locked) { this.locked = true; return; }
    await new Promise<void>((resolve: () => void) => { this.enqueueWaiters.push(resolve); });
  }

  private acquire(): void {
    if (!this.initialized || this.locked) throw new Error('任务中心忙，请稍后再试');
    this.locked = true;
  }

  async preview(specs: TransferSpec[]): Promise<RecoveryPlan> {
    if (!this.initialized) throw new Error('任务中心尚未初始化');
    // 预览只读取目标索引，不与启动时的同步争锁。入队时仍在锁内重新核查。
    return await planNewDownloads(specs, this.tasks, this.files);
  }

  async enqueue(specs: TransferSpec[]): Promise<RecoveryPlan> {
    requireFeature('download', '下载');
    for (const spec of specs) requireFeature(providerFeature(spec.provider), '该平台下载');
    await this.acquireForQueue();
    try {
      const plan = await planNewDownloads(specs, this.tasks, this.files);
      if (plan.conflicts.length > 0) throw new Error('存在同名或大小不符的文件，请修改目标名称；不会覆盖原文件');
      const batch = util.generateRandomUUID();
      const added: DownloadTask[] = [];
      for (const spec of plan.candidates) {
        const t = new DownloadTask();
        t.id = util.generateRandomUUID();
        t.batchId = batch;
        t.provider = spec.provider;
        t.qualityLabel = spec.qualityLabel;
        t.fileId = spec.fileId;
        t.sourceUrl = spec.url;
        t.audioUrl = spec.audioUrl;
        t.relativePath = spec.path;
        t.sourcePath = spec.sourcePath;
        t.expectedBytes = spec.size;
        t.total = spec.size;
        t.createdAt = Date.now();
        t.updatedAt = t.createdAt;
        added.push(t);
      }
      await this.store.addBatch(added);
      for (const task of added) {
        if (task.provider === 'quark-guest' || task.provider === 'uc-guest') markShareQueued(task.fileId);
        this.tasks.push(task);
      }
      return plan;
    } finally { this.releaseLock(); }
  }

  async tick(): Promise<void> {
    if (!this.initialized || this.locked) return;
    this.locked = true;
    try {
      for (const t of this.tasks) {
        if (!t.engineId) continue;
        if (t.status === TaskState.Completed || t.status === TaskState.Failed) continue;
        try {
          const p = this.rangeEngine.isRangeId(t.engineId)
            ? this.rangeEngine.inspect(t.engineId)
            : await this.engine.inspect(t.engineId);
          const before = t.status;
          const oldReceived = t.received;
          const oldTotal = t.total;
          const now = Date.now();
          t.received = p.received;
          t.total = p.total >= 0 ? p.total : t.expectedBytes;
          t.status = p.status;
          t.error = p.error;
          // 系统任务已经明确失败且未接收数据，切换到登录用户的个人盘取链一次。
          if (quarkProtocolFailure(t) && !t.quarkTempUsed && canUseQuarkTemp(t.fileId)) {
            await this.engine.remove(t.engineId);
            t.engineId = '';
            t.quarkTempUsed = true;
            t.status = TaskState.Pending;
            t.error = '';
            t.speedBps = 0;
            this.speedSamples.delete(t.id);
            await this.save(t);
            continue;
          }
          if (canFallbackQuark(t)) {
            await this.rangeEngine.remove(t.engineId);
            t.engineId = '';
            t.singleConnection = true;
            t.status = TaskState.Pending;
            t.error = '';
            this.speedSamples.delete(t.id);
            t.speedBps = 0;
            await this.save(t);
            continue;
          }
          if (before !== t.status && t.status === TaskState.Failed) appLog.report(Issue.Transfer, p.error);
          if (before !== t.status && t.status === TaskState.Unknown) appLog.report(Issue.Inspect, p.error);
          if (p.status === TaskState.Running) {
            let win = this.speedSamples.get(t.id);
            if (!win) {
              win = new SpeedWindow();
              this.speedSamples.set(t.id, win);
            }
            t.speedBps = win.update(p.speedBytes ?? p.received, now);
          } else {
            t.speedBps = 0;
            this.speedSamples.delete(t.id);
          }
          if (p.status === TaskState.Completed) {
            try {
              const sourceRoot = this.files.root();
              let finalExpected = t.expectedBytes >= 0 ? t.expectedBytes : p.total;
              if (t.audioUrl) {
                finalExpected = await muxDashAudioIntoVideo(this.files.temp(t.id), t.audioUrl, t.provider);
                t.expectedBytes = finalExpected;
              }
              const n = await this.files.finish(t.id, t.relativePath, finalExpected);
              t.received = n;
              t.total = n;
              // Moving nested media to the flat system album would destroy the selected share tree.
              const keepTree = (t.provider === 'quark-guest' || t.provider === 'uc-guest') && t.relativePath.includes('/');
              if (this.autoSaveAlbum && this.album && !keepTree) {
                try {
                  t.albumSourceIno = await this.files.fileInode(t.relativePath, sourceRoot);
                  t.albumPending = !!t.albumSourceIno;
                } catch (_) { t.albumPending = false; }
              }
              if (t.provider === 'quark-guest' || t.provider === 'uc-guest') releaseQuark(t.fileId, t.id, this.tasks.some((other: DownloadTask) => other.id !== t.id && other.fileId === t.fileId));
              t.sourceUrl = '';
              t.audioUrl = '';
              t.fileId = '';
              await this.save(t);
              await this.recordHistory(t, 'completed', n);
              this.live.notifyFileCompleted(t.relativePath, n);
            } catch (e) {
              appLog.report(Issue.Save, e as Object);
              t.status = t.audioUrl ? TaskState.Failed : TaskState.Unknown;
              t.error = t.audioUrl
                ? ('音视频合并失败：' + ((e as Error).message || '请重试'))
                : '下载结束但文件保存未确认，请检查存储；不会覆盖已有文件';
              await this.save(t);
              continue;
            }
            try {
              if (this.rangeEngine.isRangeId(t.engineId)) {
                await this.rangeEngine.remove(t.engineId);
              } else {
                await this.engine.remove(t.engineId);
              }
              t.engineId = '';
              await this.save(t);
              await this.files.clearTemp(t.id);
            } catch (_) { /* 已完成记录保留 */ }
          } else if (before !== t.status || oldReceived !== t.received || oldTotal !== t.total) {
            await this.save(t);
          }
        } catch (e) {
          if (t.status !== TaskState.Unknown) {
            appLog.report(Issue.Inspect, e as Object);
            t.status = TaskState.Unknown;
            t.error = '暂时无法确认系统任务状态，不会重复创建';
            await this.save(t);
          }
        }
      }
      const toStart = nextTasks(this.tasks, this.maxConcurrency).slice(0, 8);
      for (const t of toStart) {
        t.status = TaskState.Preparing;
        await this.save(t);
        try {
          const path = await this.files.prepare(t.id);
          let rangeId = '';
          const lease = t.provider === 'quark-guest' || t.provider === 'uc-guest' ? await quarkLease(t.fileId, t.quarkTempUsed, t.id) : undefined;
          if (lease && lease.cleanupDirFid) t.quarkTempUsed = true;
          if (this.maxConcurrency > 1 && !t.singleConnection && !(lease && t.expectedBytes >= 0 && t.expectedBytes < 524288)) {
            rangeId = await this.rangeEngine.tryCreateAndStart(t, path, this.maxConcurrency, lease);
          }
          if (rangeId) {
            t.engineId = rangeId;
            t.status = TaskState.Running;
            await this.save(t);
          } else {
            t.engineId = await this.engine.create(t, path, lease);
            await this.save(t);
            await this.engine.start(t.engineId);
            t.status = TaskState.Running;
            await this.save(t);
          }
        } catch (e) {
          const msg = (e as Error).message || '';
          const errCode = (e as Record<string, Object>)['code'];
          // 系统托管任务队列已满（如 13400003/超过系统并发上限）时退回排队等待下一轮补位，不误标失败。
          if (!t.engineId && (errCode === 13400003 || errCode === 21900004 || msg.includes('limit') || msg.includes('queue'))) {
            t.status = TaskState.Pending;
            await this.save(t);
            break;
          }
          appLog.report(Issue.Start, e as Object);
          t.status = t.engineId ? TaskState.Unknown : TaskState.Failed;
          if (msg) {
            t.error = msg;
          } else {
            t.error = (t.provider === 'quark-guest' || t.provider === 'uc-guest' || t.provider === 'baidu')
              ? '网盘取链或下载启动失败：可能需要重新解析、登录或受服务端限制'
              : '创建或启动下载失败，请检查网络及存储';
          }
          await this.save(t);
        }
      }
      this.live.sync(this.tasks);
    } finally { this.releaseLock(); this.kickAlbumQueue(); }
  }

  async toggle(id: string): Promise<void> {
    this.acquire();
    try {
      const t = this.tasks.find((x: DownloadTask) => x.id === id);
      if (!t) return;
      if (t.status === TaskState.Pending) t.status = TaskState.Paused;
      else if (t.status === TaskState.Paused) {
        if (t.engineId) {
          if (nextTasks(this.tasks, this.maxConcurrency).length === 0 && this.tasks.filter((x: DownloadTask) => isLive(x.status) || x.status === TaskState.Unknown).length >= this.maxConcurrency) {
            throw new Error('下载并发已满');
          }
          if (this.rangeEngine.isRangeId(t.engineId)) {
            await this.rangeEngine.resume(t.engineId);
          } else {
            await this.engine.resume(t.engineId);
          }
          t.status = TaskState.Running;
        } else {
          t.status = TaskState.Pending;
        }
      } else if ((t.status === TaskState.Running || t.status === TaskState.Waiting) && t.engineId) {
        if (this.rangeEngine.isRangeId(t.engineId)) {
          await this.rangeEngine.pause(t.engineId);
        } else {
          await this.engine.pause(t.engineId);
        }
        t.speedBps = 0;
        this.speedSamples.delete(t.id);
        t.status = TaskState.Paused;
      } else {
        throw new Error('当前任务不能执行暂停或继续');
      }
      await this.save(t);
      this.live.sync(this.tasks);
    } finally { this.releaseLock(); }
  }

  async retry(id: string): Promise<void> {
    requireFeature('download', '下载');
    const original = this.tasks.find((x: DownloadTask) => x.id === id);
    if (original) requireFeature(providerFeature(original.provider), '该平台下载');
    if (original && original.status === TaskState.Failed &&
      (original.provider === 'quark-guest' || original.provider === 'uc-guest')) {
      // 网络请求不得占用任务锁。重新定位原文件成功之后才允许清理旧临时文件。
      await restoreShareForRetry(original);
    }
    let refreshed: TransferSpec | undefined = undefined;
    if (original && original.status === TaskState.Failed && original.provider === 'bilibili') {
      refreshed = await refreshBiliStream(original.fileId, this.videoQuality);
      const container = /\.(mp4|flv)$/i.exec(original.relativePath);
      if (refreshed.fileId !== original.fileId || (container && !refreshed.path.endsWith(container[0].toLowerCase()))) {
        throw new Error('B 站视频身份或容器已变化，请重新解析');
      }
    }
    this.acquire();
    try {
      const t = this.tasks.find((x: DownloadTask) => x.id === id);
      if (!t || t.status !== TaskState.Failed || !t.sourceUrl) throw new Error('该任务不可重试');
      const other = this.tasks.filter((x: DownloadTask) => x.id !== id);
      const spec = new TransferSpec();
      spec.provider = t.provider;
      spec.fileId = t.fileId;
      spec.url = t.sourceUrl;
      spec.path = t.relativePath;
      spec.size = t.expectedBytes;
      const p = await planRecovery([spec], other, this.files);
      if (p.candidates.length !== 1 || p.conflicts.length > 0) throw new Error('目标已存在或由其他任务占用');
      if (quarkProtocolFailure(t) && canUseQuarkTemp(t.fileId)) t.quarkTempUsed = true;
      if (t.engineId) {
        if (this.rangeEngine.isRangeId(t.engineId)) {
          if (t.provider === 'quark-guest') t.singleConnection = true;
          await this.rangeEngine.remove(t.engineId);
        } else {
          await this.engine.remove(t.engineId);
        }
        t.engineId = '';
        await this.save(t);
      }
      await this.files.clearTemp(t.id);
      if (refreshed) {
        t.sourceUrl = refreshed.url;
        t.audioUrl = refreshed.audioUrl;
        t.expectedBytes = refreshed.size;
        t.qualityLabel = refreshed.qualityLabel;
      }
      t.status = TaskState.Pending;
      t.speedBps = 0;
      this.speedSamples.delete(t.id);
      t.received = 0;
      t.total = t.expectedBytes;
      t.error = '';
      await this.save(t);
      this.live.sync(this.tasks);
    } finally { this.releaseLock(); }
  }

  /** 从下载列表移除任意状态的任务（自动中止活动引擎、清理临时分片与网盘临时转存；不误删已完成落盘的文件）。 */
  async removeTask(id: string): Promise<void> {
    this.acquire();
    try {
      const idx = this.tasks.findIndex((x: DownloadTask) => x.id === id);
      if (idx < 0) return;
      const t = this.tasks[idx];
      if (t.albumPending || (t.albumCleanupPending && !t.albumError)) throw new Error('相册正在处理，请稍后再试');
      if (t.engineId) {
        try {
          if (this.rangeEngine.isRangeId(t.engineId)) {
            await this.rangeEngine.remove(t.engineId);
          } else {
            await this.engine.remove(t.engineId);
          }
        } catch (_) {}
      }
      if (t.status !== TaskState.Completed) {
        try { await this.files.clearTemp(t.id); } catch (_) {}
        if (t.provider === 'quark-guest' || t.provider === 'uc-guest') releaseQuark(t.fileId, t.id, this.tasks.some((other: DownloadTask) => other.id !== t.id && other.fileId === t.fileId));
      }
      this.speedSamples.delete(t.id);
      await this.store.deleteTask(t.id);
      this.tasks.splice(idx, 1);
      this.live.sync(this.tasks);
    } finally { this.releaseLock(); }
  }

  /** 删除已下载文件（同时移除磁盘文件与任务记录，在下载历史中标记为已删除）。 */
  async deleteCompleted(id: string): Promise<void> {
    this.acquire();
    try {
      const idx = this.tasks.findIndex((x: DownloadTask) => x.id === id);
      if (idx < 0) return;
      const t = this.tasks[idx];
      if (t.status !== TaskState.Completed) throw new Error('仅支持删除已完成的文件');
      if (t.savedToAlbum || t.albumPending) throw new Error('相册正在处理或已保存，未删除本地文件');
      await this.files.remove(t.relativePath);
      await this.recordHistory(t, 'deleted', t.total);
      await this.store.deleteTask(t.id);
      this.tasks.splice(idx, 1);
    } finally { this.releaseLock(); }
  }

  async removeHistory(id: string): Promise<void> {
    this.acquire();
    try {
      await this.store.deleteHistory(id);
      this.historyRows = this.historyRows.filter((h: HistoryEntry) => h.id !== id);
    } finally { this.releaseLock(); }
  }

  async clearHistory(): Promise<void> {
    this.acquire();
    try {
      await this.store.clearHistory();
      this.historyRows = [];
    } finally { this.releaseLock(); }
  }

  isCloudSyncReady(): boolean {
    return isCloudConfigured();
  }

  cloudSyncHint(): string {
    return getCloudStatusHint();
  }

  /** 将当前平台 Cookie 经 AES-256-GCM 加密后同步至 Cloudflare Worker + D1（不占用户云空间）。 */
  async syncAccountCookies(unionId: string, _triggerCloudSync: boolean = true): Promise<number> {
    if (!unionId) return 0;
    return await syncCookiesWithCloud(unionId);
  }

  /** 将下载历史与当前华为账号关联，并与旧版本地同步文件及华为 AGC 云数据库进行无损双向合并。 */
  async syncHistoryWithAccount(unionId: string): Promise<HistorySyncReport> {
    if (!unionId) throw new Error('请先登录华为账号');
    this.acquire();
    try {
      // 1. 先把已有未绑定账号的本地历史归属到当前华为账号，并补充已完成任务。
      for (const t of this.tasks) {
        if (t.status === TaskState.Completed && !this.historyRows.some((h: HistoryEntry) => h.id === t.id)) {
          await this.recordHistory(t, 'completed', t.total);
        }
      }
      const merged = new Map<string, HistoryEntry>();
      for (const h of this.historyRows) {
        if (!h.accountId) {
          h.accountId = unionId;
          await this.store.saveHistory(h);
        }
        merged.set(h.id, h);
      }
      // 2. 合并旧版本地同步文件（确保老用户历史记录 100% 保留并迁移上云）。
      const raw = await this.files.readSyncFile(SYNC_FILE);
      if (raw) {
        try {
          const remote = JSON.parse(raw) as SyncPayload;
          if (remote && remote.accountId === unionId && Array.isArray(remote.entries)) {
            for (const item of remote.entries) {
              if (!item || !item.id || !item.relativePath) continue;
              const existing = merged.get(item.id);
              if (!existing || item.finishedAt > existing.finishedAt) {
                item.accountId = unionId;
                merged.set(item.id, item);
                await this.store.saveHistory(item);
              }
            }
          }
        } catch (_) { /* 同步文件损坏时以本地记录重建 */ }
      }
      const localMerged: HistoryEntry[] = [];
      merged.forEach((v: HistoryEntry) => { localMerged.push(v); });
      localMerged.sort((a: HistoryEntry, b: HistoryEntry) => b.finishedAt - a.finishedAt);

      // 3. 与 Cloudflare Workers + D1 云端双向同步下载历史与加密 Cookie。
      const cloudRes = await syncHistoryWithCloud(unionId, localMerged);
      for (const item of cloudRes.newFromCloud) {
        await this.store.saveHistory(item);
      }
      const finalList = cloudRes.merged;
      this.historyRows = finalList;

      // 4. 更新本地离线备份文件作为兜底。
      const out = new SyncPayload();
      out.accountId = unionId;
      out.updatedAt = Date.now();
      out.entries = finalList.slice(0, 2000);
      await this.files.writeSyncFile(SYNC_FILE, JSON.stringify(out));
      await markHuaweiSynced();

      const report = new HistorySyncReport();
      report.total = finalList.length;
      report.cloudSynced = cloudRes.cloudSynced;
      report.uploaded = cloudRes.uploaded;
      report.downloaded = cloudRes.downloaded;
      report.hint = cloudRes.hint;
      return report;
    } finally { this.releaseLock(); }
  }

  async export(id: string): Promise<boolean> {
    const t = this.tasks.find((x: DownloadTask) => x.id === id);
    if (!t || t.status !== TaskState.Completed) throw new Error('文件尚未完成');
    if (t.savedToAlbum || t.albumPending) throw new Error('相册正在处理或已保存，请在相册中查看');
    return this.files.export(t.relativePath);
  }
}
