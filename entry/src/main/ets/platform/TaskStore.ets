import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DownloadTask } from '../core/Models';
export class TaskStore {
  private db: relationalStore.RdbStore | undefined = undefined;
  async open(context: common.UIAbilityContext): Promise<void> {
    this.db = await relationalStore.getRdbStore(context, { name: 'flowget.db', securityLevel: relationalStore.SecurityLevel.S2 });
    await this.db.executeSql('CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY, created INTEGER NOT NULL, payload TEXT NOT NULL)');
  }
  private store(): relationalStore.RdbStore { if (!this.db) throw new Error('数据库尚未初始化'); return this.db; }
  async load(): Promise<DownloadTask[]> {
    const rs = await this.store().querySql('SELECT payload FROM tasks ORDER BY created, id');
    const result: DownloadTask[] = [];
    try { while (rs.goToNextRow()) { result.push(JSON.parse(rs.getString(0)) as DownloadTask); } } finally { rs.close(); }
    return result;
  }
  async save(task: DownloadTask): Promise<void> {
    await this.store().executeSql('INSERT OR REPLACE INTO tasks(id,created,payload) VALUES(?,?,?)', [task.id, task.createdAt, JSON.stringify(task)]);
  }
  async addBatch(tasks: DownloadTask[]): Promise<void> {
    const rows: relationalStore.ValuesBucket[] = tasks.map((t: DownloadTask): relationalStore.ValuesBucket => { return { id: t.id, created: t.createdAt, payload: JSON.stringify(t) }; });
    if (rows.length > 0) await this.store().batchInsert('tasks', rows);
  }
}
