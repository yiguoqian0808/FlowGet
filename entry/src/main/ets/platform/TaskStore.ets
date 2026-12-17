import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DownloadTask, HistoryEntry } from '../core/Models';

export class CloudSyncOutcome {
  cloudSynced: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  hint: string = '';
}

export class AccountSyncRow {
  updatedAt: number = 0;
  payload: string = '';
}

const ACCOUNT_SYNC_PREFIX = '__fg_acct_sync__:';

function progressCodeText(code: relationalStore.ProgressCode): string {
  if (code === relationalStore.ProgressCode.SUCCESS) return '华为云空间同步完成';
  if (code === relationalStore.ProgressCode.NETWORK_ERROR) return '网络异常，暂未能连接华为云空间';
  if (code === relationalStore.ProgressCode.CLOUD_DISABLED) return '系统「设置 → 华为账号 → 云空间」中未开启同步，当前仅本机保存';
  if (code === relationalStore.ProgressCode.LOCKED_BY_OTHERS) return '云端同步正在其他设备进行，请稍后重试';
  if (code === relationalStore.ProgressCode.RECORD_LIMIT_EXCEEDED) return '超出云空间记录上限';
  if (code === relationalStore.ProgressCode.NO_SPACE_FOR_ASSET) return '华为云空间可用容量不足';
  return '云空间同步未完成（状态码 ' + code.toString() + '）';
}

export class TaskStore {
  private db: relationalStore.RdbStore | undefined = undefined;
  private cloudReady: boolean = false;
  private cloudHint: string = '等待初始化华为云空间同步';

  async open(context: common.UIAbilityContext): Promise<void> {
    this.db = await relationalStore.getRdbStore(context, { name: 'flowget.db', securityLevel: relationalStore.SecurityLevel.S2 });
    await this.db.executeSql('CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY, created INTEGER NOT NULL, payload TEXT NOT NULL)');
    await this.db.executeSql('CREATE TABLE IF NOT EXISTS history (id TEXT PRIMARY KEY, finished INTEGER NOT NULL, payload TEXT NOT NULL)');
    await this.enableCloudHistoryTable();
  }

  private store(): relationalStore.RdbStore {
    if (!this.db) throw new Error('数据库尚未初始化');
    return this.db;
  }

  isCloudSyncReady(): boolean {
    return this.cloudReady;
  }

  cloudSyncHint(): string {
    return this.cloudHint;
  }

  async enableCloudHistoryTable(): Promise<boolean> {
    if (!this.db) return false;
    try {
      const config: relationalStore.DistributedConfig = { autoSync: true };
      await this.db.setDistributedTables(['history'], relationalStore.DistributedType.DISTRIBUTED_CLOUD, config);
      this.cloudReady = true;
      this.cloudHint = '华为云空间端云同步已就绪';
      return true;
    } catch (e) {
      const err = e as BusinessError;
      this.cloudReady = false;
      this.cloudHint = err && typeof err.code === 'number'
        ? '华为云空间同步未就绪（错误码 ' + err.code.toString() + '）'
        : '华为云空间同步未就绪（请确认已在系统设置开启云空间同步）';
      return false;
    }
  }

  async syncHistoryCloud(): Promise<CloudSyncOutcome> {
    const out = new CloudSyncOutcome();
    if (!this.db) {
      out.hint = '本地数据库尚未初始化';
      return out;
    }
    if (!this.cloudReady) {
      const ok = await this.enableCloudHistoryTable();
      if (!ok) {
        out.hint = this.cloudHint;
        return out;
      }
    }
    const rdb = this.db;
    return await new Promise<CloudSyncOutcome>((resolve: (v: CloudSyncOutcome) => void) => {
      let settled = false;
      let uploaded = 0;
      let downloaded = 0;
      const finish = (synced: boolean, hint: string): void => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        out.cloudSynced = synced;
        out.uploaded = uploaded;
        out.downloaded = downloaded;
        out.hint = hint;
        if (synced) {
          this.cloudReady = true;
          this.cloudHint = '华为云空间端云同步已连接';
        }
        resolve(out);
      };
      const timer = setTimeout(() => {
        finish(false, '华为云空间同步超时，请检查网络连接或云空间同步开关');
      }, 15000);

      try {
        rdb.cloudSync(
          relationalStore.SyncMode.SYNC_MODE_TIME_FIRST,
          ['history'],
          (progress: relationalStore.ProgressDetails) => {
            try {
              const tableDetail: relationalStore.TableDetails | undefined = progress.details ? progress.details['history'] : undefined;
              if (tableDetail) {
                if (tableDetail.upload) uploaded = tableDetail.upload.successful;
                if (tableDetail.download) downloaded = tableDetail.download.successful;
              }
            } catch (_) {}
            if (progress.schedule === relationalStore.Progress.SYNC_FINISH) {
              const ok = progress.code === relationalStore.ProgressCode.SUCCESS;
              finish(ok, progressCodeText(progress.code));
            }
          },
          (err: BusinessError) => {
            if (err) {
              const msg = typeof err.code === 'number'
                ? '华为云空间同步调用失败（错误码 ' + err.code.toString() + '）'
                : '华为云空间同步调用失败';
              finish(false, msg);
            }
          }
        );
      } catch (e) {
        const err = e as BusinessError;
        const msg = err && typeof err.code === 'number'
          ? '华为云空间同步异常（错误码 ' + err.code.toString() + '）'
          : '华为云空间同步异常';
        finish(false, msg);
      }
    });
  }

  async load(): Promise<DownloadTask[]> {
    const rs = await this.store().querySql('SELECT payload FROM tasks ORDER BY created, id');
    const result: DownloadTask[] = [];
    try {
      while (rs.goToNextRow()) {
        result.push(JSON.parse(rs.getString(0)) as DownloadTask);
      }
    } finally {
      rs.close();
    }
    return result;
  }

  async save(task: DownloadTask): Promise<void> {
    await this.store().executeSql('INSERT OR REPLACE INTO tasks(id,created,payload) VALUES(?,?,?)', [task.id, task.createdAt, JSON.stringify(task)]);
  }

  async addBatch(tasks: DownloadTask[]): Promise<void> {
    const rows: relationalStore.ValuesBucket[] = tasks.map((t: DownloadTask): relationalStore.ValuesBucket => {
      return { id: t.id, created: t.createdAt, payload: JSON.stringify(t) };
    });
    if (rows.length > 0) await this.store().batchInsert('tasks', rows);
  }

  async deleteTask(id: string): Promise<void> {
    await this.store().executeSql('DELETE FROM tasks WHERE id = ?', [id]);
  }

  async loadHistory(): Promise<HistoryEntry[]> {
    const rs = await this.store().querySql("SELECT payload FROM history WHERE id NOT LIKE '__fg_acct_sync__:%' ORDER BY finished DESC, id DESC");
    const result: HistoryEntry[] = [];
    try {
      while (rs.goToNextRow()) {
        result.push(JSON.parse(rs.getString(0)) as HistoryEntry);
      }
    } finally {
      rs.close();
    }
    return result;
  }

  async saveHistory(entry: HistoryEntry): Promise<void> {
    await this.store().executeSql('INSERT OR REPLACE INTO history(id,finished,payload) VALUES(?,?,?)', [entry.id, entry.finishedAt, JSON.stringify(entry)]);
  }

  async deleteHistory(id: string): Promise<void> {
    await this.store().executeSql('DELETE FROM history WHERE id = ?', [id]);
  }

  async clearHistory(): Promise<void> {
    await this.store().executeSql("DELETE FROM history WHERE id NOT LIKE '__fg_acct_sync__:%'");
  }

  async saveAccountSyncPayload(unionId: string, updatedAt: number, encryptedPayload: string): Promise<void> {
    if (!unionId || !encryptedPayload) return;
    await this.store().executeSql(
      'INSERT OR REPLACE INTO history(id,finished,payload) VALUES(?,?,?)',
      [ACCOUNT_SYNC_PREFIX + unionId, updatedAt, encryptedPayload]
    );
  }

  async loadAccountSyncPayload(unionId: string): Promise<AccountSyncRow | undefined> {
    if (!unionId) return undefined;
    const rs = await this.store().querySql('SELECT finished, payload FROM history WHERE id = ? LIMIT 1', [ACCOUNT_SYNC_PREFIX + unionId]);
    try {
      if (rs.goToNextRow()) {
        const row = new AccountSyncRow();
        row.updatedAt = rs.getLong(0);
        row.payload = rs.getString(1);
        return row;
      }
    } finally {
      rs.close();
    }
    return undefined;
  }
}
