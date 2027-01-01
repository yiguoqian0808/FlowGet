import { CloudProvider } from './Provider';
import { safeRelativePath } from '../core/PathPolicy';

export class ScannedFile {
  fileId: string = '';
  path: string = '';
  size: number = -1;
}

export class CloudNode extends ScannedFile {
  name: string = '';
  directory: boolean = false;
  ancestors: string[] = [];
}

export class CloudCanceled extends Error {
  constructor() { super('已取消网盘解析'); }
}

export type CloudPicker = (tree: CloudTree, entries: CloudNode[], label: string) => Promise<CloudNode[]>;

// One instance per share. The directory API never leases URLs or saves files to a drive.
export class CloudTree {
  root: CloudNode = new CloudNode();
  private provider: CloudProvider;
  private session: string;
  private cache: Map<string, CloudNode[]> = new Map<string, CloudNode[]>();
  private known: Map<string, CloudNode> = new Map<string, CloudNode>();
  private canceled: () => boolean;

  constructor(provider: CloudProvider, session: string, rootId: string, rootPath: string, canceled: () => boolean) {
    this.provider = provider;
    this.session = session;
    this.canceled = canceled;
    this.root.fileId = rootId;
    this.root.directory = true;
    this.root.path = rootPath.trim() ? safeRelativePath(rootPath) : '';
    this.known.set(rootId, this.root);
  }

  async list(folder: CloudNode): Promise<CloudNode[]> {
    if (this.canceled()) throw new CloudCanceled();
    if (!folder.directory || this.known.get(folder.fileId)?.path !== folder.path) throw new Error('目录身份异常');
    const cached = this.cache.get(folder.fileId);
    if (cached) return cached;
    let cursor = '';
    const cursors = new Set<string>();
    const rows = new Map<string, CloudNode>();
    const ancestors = folder.ancestors.concat([folder.fileId]);
    for (let page = 0; ; page++) {
      if (page >= 1000 || cursors.has(cursor)) throw new Error('目录分页异常');
      cursors.add(cursor);
      const result = await this.provider.listFiles(this.session, folder.fileId, cursor);
      if (this.canceled()) throw new CloudCanceled();
      for (const item of result.entries) {
        const name = safeRelativePath(item.name);
        if (name.includes('/') || !item.id || (item.parentId && item.parentId !== folder.fileId)) {
          throw new Error('网盘文件身份或名称异常');
        }
        const path = safeRelativePath(folder.path ? folder.path + '/' + name : name);
        const old = rows.get(item.id);
        if (old && old.path === path && old.directory === item.directory && old.size === item.size) continue;
        if (old || this.known.has(item.id)) throw new Error('重复文件身份或目录循环');
        if (item.directory && ancestors.length > 64) throw new Error('目录超过安全上限');
        const node = new CloudNode();
        node.fileId = item.id;
        node.name = name;
        node.path = path;
        node.directory = item.directory;
        node.size = item.size;
        node.ancestors = ancestors;
        rows.set(item.id, node);
        if (this.known.size + rows.size > 20000) throw new Error('目录超过安全上限');
      }
      if (!result.nextCursor) break;
      cursor = result.nextCursor;
    }
    const entries = Array.from(rows.values());
    for (const entry of entries) this.known.set(entry.fileId, entry);
    this.cache.set(folder.fileId, entries);
    return entries;
  }

  async collect(selected: CloudNode[]): Promise<ScannedFile[]> {
    const ids = new Set<string>(selected.map((node: CloudNode) => node.fileId));
    const queue: CloudNode[] = [];
    ids.forEach((id: string) => {
      const node = this.known.get(id);
      if (!node) throw new Error('选择已失效');
      if (!node.ancestors.some((parent: string) => ids.has(parent))) queue.push(node);
    });
    const files: ScannedFile[] = [];
    for (let i = 0; i < queue.length; i++) {
      if (this.canceled()) throw new CloudCanceled();
      const node = queue[i];
      if (node.directory) {
        for (const child of await this.list(node)) queue.push(child);
      } else {
        files.push(node);
        if (files.length > 10000) throw new Error('文件数超过安全上限');
      }
    }
    return files;
  }
}

export async function scanCloud(provider: CloudProvider, session: string, rootId: string,
  rootPath: string, canceled: () => boolean): Promise<ScannedFile[]> {
  const tree = new CloudTree(provider, session, rootId, rootPath, canceled);
  return tree.collect([tree.root]);
}
