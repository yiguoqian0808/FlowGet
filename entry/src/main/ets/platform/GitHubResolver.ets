import { http } from '@kit.NetworkKit';
import { TransferSpec } from '../core/Models';
import { LinkInput } from '../core/ShareText';
import { safeRelativePath } from '../core/PathPolicy';
import { resolvedSpec } from '../providers/Provider';

class ReleaseAsset { id: number = 0; name: string = ''; size: number = -1; browser_download_url: string = ''; state: string = ''; }
class Release { tag_name: string = ''; draft: boolean = true; assets: ReleaseAsset[] = []; }

export async function resolveGitHub(input: LinkInput): Promise<TransferSpec[]> {
  const m = /^https:\/\/github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/releases(?:\/(latest|tag\/([^?#]+?)))?\/?(?:[?#].*)?$/i.exec(input.url);
  if (!m || input.code) throw new Error('请输入公开 GitHub Release 页面');
  const base = 'https://api.github.com/repos/' + encodeURIComponent(m[1]) + '/' + encodeURIComponent(m[2]) + '/releases/';
  const api = base + (m[3] && m[3] !== 'latest' ? 'tags/' + encodeURIComponent(decodeURIComponent(m[4])) : 'latest');
  const client = http.createHttp();
  try {
    const response = await client.request(api, {
      method: http.RequestMethod.GET,
      header: { 'User-Agent': 'FlowGet', 'Accept': 'application/vnd.github+json' },
      expectDataType: http.HttpDataType.STRING, connectTimeout: 10000, readTimeout: 15000, maxLimit: 4194304
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') throw new Error('GitHub Release 不可访问或接口限流');
    const release = JSON.parse(response.result) as Release;
    if (release.draft || !Array.isArray(release.assets) || release.assets.length === 0) throw new Error('此发布版本没有可下载附件');
    if (release.assets.length > 1000 || (input.size >= 0 && release.assets.length !== 1)) throw new Error('附件数量或填写的大小不适用');
    const result: TransferSpec[] = [];
    for (const file of release.assets) {
      if (!file || file.state !== 'uploaded' || !Number.isSafeInteger(file.id) || file.id <= 0 || !Number.isSafeInteger(file.size) || file.size < 0) throw new Error('Release 附件字段异常');
      const prefix = ('https://github.com/' + m[1] + '/' + m[2] + '/releases/download/').toLowerCase();
      if (typeof file.browser_download_url !== 'string' || !file.browser_download_url.toLowerCase().startsWith(prefix)) throw new Error('附件下载域名异常');
      const name = safeRelativePath(file.name);
      if (name.includes('/')) throw new Error('附件名称异常');
      const entry = new LinkInput(); entry.size = input.size;
      const path = release.assets.length === 1 ? (input.name || name) : ((input.name || m[2]) + '/' + name);
      result.push(resolvedSpec(entry, file.browser_download_url, 'github-release', path, file.size, m[1] + '/' + m[2] + ':' + file.id.toString()));
    }
    return result;
  } finally { client.destroy(); }
}
