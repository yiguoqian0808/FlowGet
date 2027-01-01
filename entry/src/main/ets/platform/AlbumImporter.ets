import { abilityAccessCtrl, bundleManager, common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { MediaFormat, identifyMedia, albumTitle } from '../core/MediaFormat';

const WRITE_PERMISSION = 'ohos.permission.WRITE_IMAGEVIDEO';

export class AlbumImportResult {
  media: boolean = false;
  saved: boolean = false;
  uri: string = '';
}

export class AlbumImporter {
  private context: common.UIAbilityContext;
  private helper: photoAccessHelper.PhotoAccessHelper;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.helper = photoAccessHelper.getPhotoAccessHelper(context);
  }

  hasPermission(): boolean {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      return abilityAccessCtrl.createAtManager().checkAccessTokenSync(info.appInfo.accessTokenId, WRITE_PERMISSION) ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (_) { return false; }
  }

  async requestPermission(): Promise<boolean> {
    if (this.hasPermission()) return true;
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const result = await atManager.requestPermissionsFromUser(this.context, [WRITE_PERMISSION]);
      if (result.authResults.length > 0 && result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        return true;
      }
      const shown = result.dialogShownResults;
      if (!shown || shown.length === 0 || shown[0] !== true) {
        try {
          const settingsRes = await atManager.requestPermissionOnSetting(this.context, [WRITE_PERMISSION]);
          return settingsRes.length > 0 && settingsRes[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
        } catch (_) {
          return this.hasPermission();
        }
      }
      return false;
    } catch (_) { return false; }
  }

  private async signature(path: string): Promise<MediaFormat | undefined> {
    const file = await fs.open(path, fs.OpenMode.READ_ONLY);
    try {
      const bytes = new ArrayBuffer(128);
      const n = await fs.read(file.fd, bytes);
      return identifyMedia(new Uint8Array(bytes, 0, n));
    } finally { await fs.close(file); }
  }

  private async supported(format: MediaFormat): Promise<boolean> {
    const type = format.kind === 'image' ? photoAccessHelper.PhotoType.IMAGE : photoAccessHelper.PhotoType.VIDEO;
    try {
      const formats = await this.helper.getSupportedPhotoFormats(type);
      if (!Array.isArray(formats) || formats.length === 0) return true;
      return formats.some((value: string): boolean => {
        const normalized = value.toLowerCase().replace(/^.*[/.]/, '');
        return normalized === format.extension || (format.extension === 'jpg' && normalized === 'jpeg');
      });
    } catch (_) { return true; }
  }

  private async toPng(source: string, output: string): Promise<void> {
    const imageSource = image.createImageSource(source);
    const packer = image.createImagePacker();
    const dest = await fs.open(output, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      if (await imageSource.getFrameCount() !== 1) throw new Error('多帧图片无法无损转为静态图，已保留原文件');
      await packer.packToFile(imageSource, dest.fd, { format: 'image/png', quality: 100 });
    } finally {
      await fs.close(dest);
      await packer.release();
      await imageSource.release();
    }
    const stat = await fs.stat(output);
    if (!stat.isFile() || stat.size <= 0) throw new Error('图片格式转换后文件无效');
  }

  private async createAsset(source: string, format: MediaFormat, title: string): Promise<string> {
    const type = format.kind === 'image' ? photoAccessHelper.PhotoType.IMAGE : photoAccessHelper.PhotoType.VIDEO;
    const resource = format.kind === 'image' ? photoAccessHelper.ResourceType.IMAGE_RESOURCE :
      photoAccessHelper.ResourceType.VIDEO_RESOURCE;
    let request: photoAccessHelper.MediaAssetChangeRequest;
    try {
      request = photoAccessHelper.MediaAssetChangeRequest.createAssetRequest(this.context, type, format.extension, { title });
    } catch (error) {
      if (!/displayname/i.test((error as Error).message || '')) throw error as Error;
      // Only retry request construction, never a submitted library transaction.
      request = photoAccessHelper.MediaAssetChangeRequest.createAssetRequest(this.context, type, format.extension);
    }
    request.addResource(resource, fileUri.getUriFromPath(source));
    await this.helper.applyChanges(request);
    const asset = request.getAsset();
    if (!asset || !asset.uri) throw new Error('系统相册未确认保存结果');
    return asset.uri;
  }

  /** Source remains untouched. The caller removes it only after the album transaction commits. */
  async importFile(taskId: string, source: string, relativePath: string): Promise<AlbumImportResult> {
    const result = new AlbumImportResult();
    const format = await this.signature(source);
    if (!format) return result;
    result.media = true;
    if (!this.hasPermission()) throw new Error('系统相册写入权限未开启，文件仍保留在下载目录');
    const stat = await fs.stat(source);
    if (!stat.isFile() || stat.size <= 0) throw new Error('本地媒体文件无效');
    const leaf = relativePath.substring(relativePath.lastIndexOf('/') + 1);
    const title = albumTitle(leaf);
    const stageDir = this.context.cacheDir + '/FlowGetAlbum';
    if (!await fs.access(stageDir)) await fs.mkdir(stageDir, true);
    let stage = '';
    try {
      let chosen = format;
      if (!await this.supported(format)) {
        if (format.kind !== 'image' || format.animated) throw new Error('系统相册不支持该动态图片或视频格式，原文件已保留');
        chosen = new MediaFormat('image', 'png');
        stage = stageDir + '/' + taskId + '.png';
        await this.toPng(source, stage);
      } else if (source.startsWith(this.context.filesDir + '/') && source.toLowerCase().endsWith('.' + format.extension)) {
        stage = source;
      } else {
        stage = stageDir + '/' + taskId + '.' + format.extension;
        await fs.copyFile(source, stage);
        const copied = await fs.stat(stage);
        if (!copied.isFile() || copied.size !== stat.size) throw new Error('相册导入临时副本校验失败');
      }
      result.uri = await this.createAsset(stage, chosen, title);
      result.saved = true;
      return result;
    } finally {
      if (stage && stage !== source) {
        try { if (await fs.access(stage)) await fs.unlink(stage); } catch (_) {}
      }
    }
  }
}
