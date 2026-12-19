import { DownloadTask, TaskState, isLive } from './Models';
import { displayBytes } from './TransferSpeed';

const LIVE_INTERVAL_MS = 12000;
const LIVE_PERCENT_STEP = 10;
const NOTIFICATION_INTERVAL_MS = 1000;

export function formatBytes(bytes: number): string {
  if (bytes < 0) return '大小未知';
  if (bytes < 1024) return Math.floor(bytes).toString() + ' B';
  if (bytes < 1048576) return (bytes / 1024).toFixed(1) + ' KB';
  if (bytes < 1073741824) return (bytes / 1048576).toFixed(1) + ' MB';
  return (bytes / 1073741824).toFixed(2) + ' GB';
}

export class AggregateState {
  active: boolean = false;
  needsTransfer: boolean = false;
  allCompleted: boolean = false;
  title: string = '下载已结束';
  detail: string = '点击查看任务';
  capsule: string = '已结束';
  badge: string = '已结束';
  percent: number = 0;
  indeterminate: boolean = false;
  completedCount: number = 0;
  totalCount: number = 0;

  signature(): string {
    return this.title + '|' + this.detail + '|' + this.badge + '|' + this.percent + '|' + this.indeterminate;
  }
}

// 只统计本轮见过的活动任务。暂停、失败和状态不明的任务不能算作完成。
export class DownloadProgress {
  private ids: Set<string> = new Set<string>();

  reset(): void {
    this.ids.clear();
  }

  snapshot(tasks: DownloadTask[], readBytes: (id: string) => number): AggregateState {
    const out = new AggregateState();
    let received = 0;
    let total = 0;
    let speed = 0;
    let running = 0;
    let waiting = 0;
    let filename = '';
    const previousCount = this.ids.size;
    const current = new Set<string>();
    for (const task of tasks) {
      const active = isLive(task.status) || task.status === TaskState.Pending;
      if (active) {
        out.active = true;
      } else if (!this.ids.has(task.id)) {
        continue;
      }
      current.add(task.id);
      out.totalCount++;
      if (out.totalCount === 1) filename = task.relativePath.substring(task.relativePath.lastIndexOf('/') + 1);
      let bytes = task.received;
      if (task.status === TaskState.Completed) {
        out.completedCount++;
        bytes = task.total;
      } else if (task.status === TaskState.Running) {
        running++;
        if (task.engineId.startsWith('rcp:')) out.needsTransfer = true;
        bytes = displayBytes(bytes, readBytes(task.engineId), task.total);
        speed += Math.max(0, task.speedBps);
      } else if (task.status === TaskState.Waiting) {
        waiting++;
      }
      if (task.total < 0 || (task.total === 0 && task.status !== TaskState.Completed)) {
        out.indeterminate = true;
      } else {
        total += task.total;
      }
      received += Math.max(0, task.total > 0 ? Math.min(bytes, task.total) : bytes);
    }

    this.ids = current;
    const count = `${out.completedCount}/${out.totalCount}`;
    if (!out.active) {
      out.allCompleted = previousCount > 0 && previousCount === out.completedCount;
      this.reset();
      if (out.allCompleted) {
        out.percent = 100;
        out.title = 'FlowGet 下载完成';
        out.detail = `已保存 ${out.completedCount} 个文件 · 点击查看`;
        out.capsule = '已完成';
        out.badge = count;
      }
      return out;
    }

    // 接收计数只决定显示，文件保存确认前进度上限为 99%。
    if (!out.indeterminate && total > 0) {
      out.percent = Math.min(99, Math.floor(received * 100 / total));
    }
    const single = out.totalCount === 1;
    if (running === 0) {
      out.capsule = waiting > 0 ? '等待中' : '下载中';
      out.title = waiting > 0 ? '正在等待下载' : '正在准备下载';
      out.badge = waiting > 0 ? '等待中' : '准备中';
      out.detail = single ? (filename || '下载文件') : `已完成 ${count} · 共 ${out.totalCount} 个文件`;
      return out;
    }
    out.capsule = '下载中';
    out.title = single && filename ? filename : 'FlowGet 正在下载';
    out.badge = out.indeterminate ? (single ? '下载中' : count) : `${out.percent}%`;
    const amount = formatBytes(received) + (out.indeterminate ? '' : ' / ' + formatBytes(total));
    const status = single ? amount : '已完成 ' + count + (out.indeterminate ? ' · ' + amount : '');
    out.detail = received === 0 && speed === 0 ? status : status + ' · ' + formatBytes(speed) + '/s';
    return out;
  }
}

export class ProgressThrottle {
  private at: number = -1;
  private percent: number = 0;
  private signature: string = '';

  reset(): void {
    this.at = -1;
  }

  mark(state: AggregateState, now: number): void {
    this.at = now;
    this.percent = state.percent;
    this.signature = state.signature();
  }

  due(state: AggregateState, now: number, live: boolean, heartbeat: boolean = false): boolean {
    if (this.at < 0 || now < this.at) return true;
    const elapsed = now - this.at;
    if (this.signature === state.signature()) return heartbeat && elapsed >= 30000;
    if (!live) return elapsed >= NOTIFICATION_INTERVAL_MS;
    return elapsed >= LIVE_INTERVAL_MS ||
      (elapsed >= NOTIFICATION_INTERVAL_MS && Math.abs(state.percent - this.percent) >= LIVE_PERCENT_STEP);
  }
}
