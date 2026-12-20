export class VersionManifest {
  versionCode: number = 0;
  versionName: string = '';
  downloadUrl: string = '';
  notes: string = '';
  forceUpdate: boolean = false;
  minSupportedVersionCode: number = 0;
}

export function parseVersionManifest(text: string): VersionManifest {
  const raw = JSON.parse(text) as VersionManifest;
  if (!raw || typeof raw !== 'object') throw new Error('版本信息格式异常');
  const manifest = new VersionManifest();
  if (typeof raw.versionCode !== 'number' &&
    (typeof raw.versionCode !== 'string' || !/^\d+$/.test(raw.versionCode))) {
    throw new Error('版本编号无效');
  }
  manifest.versionCode = Number(raw.versionCode);
  const minimum = raw.minSupportedVersionCode === undefined ? 0 : raw.minSupportedVersionCode;
  if (!Number.isSafeInteger(manifest.versionCode) || manifest.versionCode <= 0 ||
    !Number.isSafeInteger(minimum) || minimum < 0 || minimum > manifest.versionCode ||
    (raw.forceUpdate !== undefined && typeof raw.forceUpdate !== 'boolean')) {
    throw new Error('版本编号或最低可用版本无效');
  }
  manifest.forceUpdate = raw.forceUpdate === true;
  manifest.minSupportedVersionCode = manifest.forceUpdate ? manifest.versionCode : minimum;
  manifest.versionName = typeof raw.versionName === 'string' ? raw.versionName.trim().slice(0, 80) : '';
  if (!manifest.versionName) manifest.versionName = manifest.versionCode.toString();
  const link = typeof raw.downloadUrl === 'string' ? raw.downloadUrl.trim() : '';
  manifest.downloadUrl = /^https:\/\/[^\s]+$/i.test(link) ? link : '';
  if (manifest.minSupportedVersionCode > 0 && !manifest.downloadUrl) {
    throw new Error('强制更新缺少有效的 HTTPS 更新地址');
  }
  manifest.notes = typeof raw.notes === 'string' ? raw.notes.trim().slice(0, 6000) : '';
  return manifest;
}

export function mergeUpdatePolicy(previous: VersionManifest, incoming: VersionManifest): VersionManifest {
  const result = new VersionManifest();
  result.minSupportedVersionCode = Math.max(previous.minSupportedVersionCode, incoming.minSupportedVersionCode);
  const useIncoming = incoming.versionCode >= previous.versionCode && incoming.downloadUrl.length > 0;
  const latest = useIncoming || previous.versionCode === 0 ? incoming : previous;
  result.versionCode = latest.versionCode;
  result.versionName = latest.versionName;
  result.downloadUrl = latest.downloadUrl;
  result.notes = latest.notes;
  return result;
}
