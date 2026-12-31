import { Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { sharedLinkText } from '../core/SharedLinks';

export class IncomingShare {
  text: string = '';
  error: string = '';
  ready: boolean = false;
}

// Reserve a place before reading Share Kit so cold starts and consecutive shares keep their order.
const pending: IncomingShare[] = [];

export function hasIncomingShare(): boolean {
  return pending.length > 0;
}

export function takeIncomingShare(): IncomingShare | undefined {
  if (!pending.length || !pending[0].ready) return undefined;
  return pending.shift();
}

export async function receiveShare(want: Want): Promise<void> {
  const item = new IncomingShare();
  pending.push(item);
  try {
    const data = await systemShare.getSharedData(want);
    try {
      item.text = sharedLinkText(data.getRecords());
    } catch (e) {
      item.error = (e as Error).message || '分享内容中未找到下载链接';
    }
  } catch (_) {
    item.error = '无法读取系统分享内容，请复制链接后粘贴';
  } finally {
    item.ready = true;
  }
}
