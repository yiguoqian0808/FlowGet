import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { LocalEntry, LocalInspector } from '../core/Recovery';
import { safeRelativePath } from '../core/PathPolicy';

const STORAGE_PREF = 'flowget_storage';
const DOWNLOAD_URI_KEY = 'system_download_uri';

export class LocalStorage implements LocalInspector {
  private context: common.UIAbilityContext;
  private systemRoot: string = '';
  private systemUri: string = '';

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  isSystemDownloadDir(): boolean {
    return this.systemRoot.length > 0;
  }

  displayRoot(): string {
    return this.systemRoot ? '系统下载目录 / Download/FlowGet' : '应用沙箱目录（未授权系统下载目录）';
  }

  root(): string {
    return this.systemRoot || (this.context.filesDir + '/FlowGet');
  }

  sandboxRoot(): string {
    return this.context.filesDir + '/FlowGet';
  }

  target(path: string): string {
    return this.root() + '/' + safeRelativePath(path);
  }

  temp(id: string): string {
    return this.context.filesDir + '/FlowGetParts/' + safeRelativePath(id) + '.part';
  }

  private async activateUri(uri: string): Promise<boolean> {
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
      };
      await fileShare.activatePermission([policy]);
    } catch (_) {
      // DOWNLOAD 模式返回的目录本身可能已具备持久权限，激活失败不直接放弃。
    }
    try {
      const resolved = new fileUri.FileUri(uri).path;
      if (resolved && await fs.access(resolved)) {
        this.systemUri = uri;
        this.systemRoot = resolved;
        return true;
      }
    } catch (_) {}
    return false;
  }

  /** 初始化系统下载目录（Download/<bundleName>/）：优先复用已持久化 URI，否则静默申请 DOWNLOAD 模式目录。 */
  async initSystemDownloads(): Promise<boolean> {
    try {
      const pref = await preferences.getPreferences(this.context, STORAGE_PREF);
      const saved = await pref.get(DOWNLOAD_URI_KEY, '');
      if (typeof saved === 'string' && saved) {
        if (await this.activateUri(saved)) return true;
      }
      return await this.requestSystemDownloads();
    } catch (_) {
      return false;
    }
  }

  async requestSystemDownloads(): Promise<boolean> {
    try {
      const options = new picker.DocumentSaveOptions();
      options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
      const view = new picker.DocumentViewPicker(this.context);
      const uris = await view.save(options);
      if (!uris || uris.length === 0 || !uris[0]) return false;
      const uri = uris[0];
      try {
        const policy: fileShare.PolicyInfo = {
          uri: uri,
          operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
        };
        await fileShare.persistPermission([policy]);
      } catch (_) {
        // 某些设备 DOWNLOAD 模式自带持久权限，persistPermission 可忽略。
      }
      const resolved = new fileUri.FileUri(uri).path;
      if (!resolved) return false;
      this.systemUri = uri;
      this.systemRoot = resolved;
      const pref = await preferences.getPreferences(this.context, STORAGE_PREF);
      await pref.put(DOWNLOAD_URI_KEY, uri);
      await pref.flush();
      return true;
    } catch (_) {
      return false;
    }
  }

  private async ensure(dir: string): Promise<void> {
    if (!await fs.access(dir)) await fs.mkdir(dir, true);
  }

  /** 从授权根目录逐级创建多级相对子目录，避免系统下载目录（fileShare）下递归 mkdir 从 / 探测触发权限拒绝。 */
  private async ensureTargetParent(relPath: string): Promise<void> {
    const clean = safeRelativePath(relPath);
    const slash = clean.lastIndexOf('/');
    const baseRoot = this.root();
    if (!await fs.access(baseRoot)) {
      await fs.mkdir(baseRoot, true);
    }
    if (slash <= 0) return;
    const parts = clean.substring(0, slash).split('/');
    let cur = baseRoot;
    for (const seg of parts) {
      if (!seg) continue;
      cur = cur + '/' + seg;
      if (!await fs.access(cur)) {
        try {
          await fs.mkdir(cur);
        } catch (_) {
          if (!await fs.access(cur)) {
            await fs.mkdir(cur, true);
          }
        }
      }
    }
  }

  async prepare(id: string): Promise<string> {
    const p = this.temp(id);
    await this.ensure(this.context.filesDir + '/FlowGetParts');
    if (await fs.access(p)) {
      try { await fs.unlink(p); } catch (_) {}
    }
    return p;
  }

  async inspect(path: string): Promise<LocalEntry> {
    const info = new LocalEntry();
    const file = this.target(path);
    if (!await fs.access(file)) return info;
    const stat = await fs.lstat(file);
    info.exists = true;
    info.regular = stat.isFile();
    info.size = stat.size;
    return info;
  }

  async finish(id: string, path: string, expected: number): Promise<number> {
    const source = this.temp(id);
    const cleanRel = safeRelativePath(path);
    const dest = this.root() + '/' + cleanRel;
    const stat = await fs.stat(source);
    if (!stat.isFile() || (expected >= 0 && stat.size !== expected)) throw new Error('下载文件大小与预期不一致');
    await this.ensureTargetParent(cleanRel);
    if (await fs.access(dest)) throw new Error('目标文件已存在，不会覆盖');
    if (this.systemRoot) {
      // 跨文件系统从应用沙箱写入系统下载目录：先复制再核验大小，确认无误后删临时文件。
      await fs.copyFile(source, dest);
      const outStat = await fs.stat(dest);
      if (!outStat.isFile() || outStat.size !== stat.size) {
        try { await fs.unlink(dest); } catch (_) {}
        throw new Error('写入系统下载目录校验失败');
      }
      try { await fs.unlink(source); } catch (_) {}
      return outStat.size;
    }
    // 沙箱降级模式：同文件系统原子移动，mode=1 目标存在时失败。
    await fs.moveFile(source, dest, 1);
    return stat.size;
  }

  async remove(path: string): Promise<boolean> {
    const clean = safeRelativePath(path);
    let deleted = false;
    const primary = this.root() + '/' + clean;
    if (await fs.access(primary)) {
      await fs.unlink(primary);
      deleted = true;
    }
    const fallback = this.sandboxRoot() + '/' + clean;
    if (fallback !== primary && await fs.access(fallback)) {
      await fs.unlink(fallback);
      deleted = true;
    }
    return deleted;
  }

  /** Identify the exact downloaded file so a later album cleanup cannot delete a new file at the same path. */
  private fingerprint(target: string, stat: fs.Stat): string {
    return JSON.stringify([target, stat.ino.toString(), stat.mtime.toString(), stat.ctime.toString()]);
  }

  async fileInode(path: string, root: string): Promise<string> {
    const target = root + '/' + safeRelativePath(path);
    const stat = await fs.lstat(target);
    return stat.isFile() ? this.fingerprint(target, stat) : '';
  }

  async findByInode(path: string, ino: string, expectedSize: number): Promise<string> {
    if (!ino || expectedSize < 0) return '';
    const clean = safeRelativePath(path);
    const candidates = [this.root() + '/' + clean, this.sandboxRoot() + '/' + clean];
    for (const candidate of candidates) {
      try {
        const stat = await fs.lstat(candidate);
        if (stat.isFile() && this.fingerprint(candidate, stat) === ino && stat.size === expectedSize) return candidate;
      } catch (_) {}
    }
    return '';
  }

  async removeByInode(path: string, ino: string, expectedSize: number): Promise<boolean> {
    const source = await this.findByInode(path, ino, expectedSize);
    if (!source) return false;
    await fs.unlink(source);
    return true;
  }

  async clearTemp(id: string): Promise<void> {
    const p = this.temp(id);
    if (await fs.access(p)) await fs.unlink(p);
  }

  async export(path: string): Promise<boolean> {
    const clean = safeRelativePath(path);
    let p = this.root() + '/' + clean;
    if (!await fs.access(p)) {
      const fb = this.sandboxRoot() + '/' + clean;
      if (await fs.access(fb)) p = fb;
      else throw new Error('本地文件不存在，可能已被移动或删除');
    }
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [path.split('/').pop() || 'download.bin'];
    const view = new picker.DocumentViewPicker(this.context);
    const uris = await view.save(options);
    if (uris.length === 0) return false;
    const dest = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try { await fs.copyFile(p, dest.fd); } finally { await fs.close(dest); }
    return true;
  }

  async writeSyncFile(fileName: string, content: string): Promise<boolean> {
    try {
      const dir = this.root();
      await this.ensure(dir);
      const target = dir + '/' + safeRelativePath(fileName);
      const file = await fs.open(target, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try { await fs.write(file.fd, content); } finally { await fs.close(file); }
      return true;
    } catch (_) {
      return false;
    }
  }

  async readSyncFile(fileName: string): Promise<string> {
    try {
      const target = this.root() + '/' + safeRelativePath(fileName);
      if (!await fs.access(target)) return '';
      return await fs.readText(target);
    } catch (_) {
      return '';
    }
  }
}
