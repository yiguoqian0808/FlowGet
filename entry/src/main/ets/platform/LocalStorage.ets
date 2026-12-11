import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { LocalEntry, LocalInspector } from '../core/Recovery';
import { safeRelativePath } from '../core/PathPolicy';
export class LocalStorage implements LocalInspector {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }
  root(): string { return this.context.filesDir + '/FlowGet'; }
  target(path: string): string { return this.root() + '/' + safeRelativePath(path); }
  temp(id: string): string { return this.context.filesDir + '/FlowGetParts/' + safeRelativePath(id) + '.part'; }
  private async ensure(dir: string): Promise<void> { if (!await fs.access(dir)) await fs.mkdir(dir, true); }
  async prepare(id: string): Promise<string> { const p = this.temp(id); await this.ensure(this.context.filesDir + '/FlowGetParts'); if (await fs.access(p)) throw new Error('存在未处理的临时文件'); return p; }
  async inspect(path: string): Promise<LocalEntry> {
    const info = new LocalEntry(); const file = this.target(path);
    if (!await fs.access(file)) return info;
    const stat = await fs.lstat(file); info.exists = true; info.regular = stat.isFile(); info.size = stat.size; return info;
  }
  async finish(id: string, path: string, expected: number): Promise<number> {
    const source = this.temp(id); const dest = this.target(path);
    const stat = await fs.stat(source);
    if (!stat.isFile() || (expected >= 0 && stat.size !== expected)) throw new Error('下载文件大小与预期不一致');
    await this.ensure(dest.substring(0, dest.lastIndexOf('/')));
    // mode=1：目标存在时失败；不覆盖原文件，不生成重名副本。
    // 同一应用沙箱内移动，避免为大文件再复制一份。
    await fs.moveFile(source, dest, 1);
    return stat.size;
  }
  async clearTemp(id: string): Promise<void> { const p = this.temp(id); if (await fs.access(p)) await fs.unlink(p); }
  async export(path: string): Promise<boolean> {
    const p = this.target(path); const options = new picker.DocumentSaveOptions();
    options.newFileNames = [path.split('/').pop() || 'download.bin'];
    const view = new picker.DocumentViewPicker(this.context);
    const uris = await view.save(options); if (uris.length === 0) return false;
    const dest = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try { await fs.copyFile(p, dest.fd); } finally { await fs.close(dest); }
    return true;
  }
}
