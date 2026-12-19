import { common, errorManager } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { ErrorJournal, ErrorRow, Issue, issueTitle } from '../core/ErrorJournal';

class AppLog {
  private journal = new ErrorJournal();
  private store?: preferences.Preferences;
  private timer: number = -1;
  private foreground: boolean = false;
  private listener?: () => void;
  private rejection: errorManager.UnhandledRejectionObserver = (reason: Error): void => {
    this.report(Issue.Async, reason);
  };
  // 让系统照常处理致命异常，收到崩溃/冻结事件后再提示，不读取堆栈和事件参数。
  private watcher: hiAppEvent.Watcher = {
    name: 'FlowGetErrors',
    appEventFilters: [{ domain: hiAppEvent.domain.OS,
      names: [hiAppEvent.event.APP_CRASH, hiAppEvent.event.APP_FREEZE] }],
    onReceive: (_domain: string, groups: hiAppEvent.AppEventGroup[]): void => {
      for (const group of groups) {
        const kind = group.name === hiAppEvent.event.APP_CRASH ? Issue.Crash : Issue.Freeze;
        for (let i = 0; i < group.appEventInfos.length; i++) this.report(kind);
      }
    }
  };

  initialize(context: common.UIAbilityContext): void {
    try {
      this.store = preferences.getPreferencesSync(context, { name: 'flowget_errors' });
      const data = this.store.getSync('recent', '[]');
      if (typeof data === 'string') this.journal.restore(data);
    } catch (_) { hilog.warn(0, 'FlowGetLog', 'Local log storage unavailable'); }
    try { errorManager.on('unhandledRejection', this.rejection); } catch (_) {}
    try { hiAppEvent.addWatcher(this.watcher); } catch (_) {}
  }

  dispose(): void {
    this.listener = undefined;
    this.setForeground(false);
    try { errorManager.off('unhandledRejection', this.rejection); } catch (_) {}
    try { hiAppEvent.removeWatcher(this.watcher); } catch (_) {}
  }

  setForeground(visible: boolean): void {
    this.foreground = visible;
    if (visible) this.listener?.();
    else this.flush();
  }

  listen(listener?: () => void): void {
    this.listener = listener;
    if (this.foreground) this.listener?.();
  }

  report(kind: Issue, cause?: Object): void {
    try {
      const row = this.journal.add(kind, cause, Date.now());
      this.scheduleSave();
      if (row.count === 1) hilog.error(0, 'FlowGetLog', '%{public}s %{public}s', issueTitle(kind), row.code);
      if (this.foreground) this.listener?.();
    } catch (_) { /* 日志异常不得影响业务或触发递归上报。 */ }
  }

  list(unreadOnly: boolean = false): ErrorRow[] {
    return this.journal.list(unreadOnly);
  }

  acknowledge(): void {
    this.journal.acknowledge();
    this.scheduleSave();
  }

  clear(): void {
    this.journal.clear();
    this.flush();
  }

  private scheduleSave(): void {
    if (this.timer < 0) this.timer = setTimeout(() => { this.flush(); }, 300);
  }

  private flush(): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    if (!this.store) return;
    try {
      this.store.putSync('recent', this.journal.serialize());
      this.store.flush().catch(() => { hilog.warn(0, 'FlowGetLog', 'Cannot persist local log'); });
    } catch (_) { hilog.warn(0, 'FlowGetLog', 'Cannot write local log'); }
  }
}

export const appLog = new AppLog();
