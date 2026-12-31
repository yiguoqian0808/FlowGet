import { parseInputs } from './ShareText';
import { validateDirectUrl } from './PathPolicy';

export interface SharedLinkRecord {
  utd: string;
  content?: string;
}

// Only consume explicit text/link records. File URIs, titles and preview metadata are not download requests.
export function sharedLinkText(records: SharedLinkRecord[]): string {
  const lines: string[] = [];
  let length = 0;
  for (const record of records) {
    if (record.utd !== 'general.hyperlink' && record.utd !== 'general.plain-text' && record.utd !== 'general.text') continue;
    if (typeof record.content !== 'string') continue;
    const text = record.content.trim().replace(/\t/g, ' ').replace(/\r\n?/g, '\n');
    if (!text) continue;
    length += text.length;
    if (length > 204800) throw new Error('分享内容过长，请分批分享');
    lines.push(text);
  }
  const text = lines.join('\n');
  const links = parseInputs(text);
  if (links.length > 100) throw new Error('一次最多分享 100 个链接');
  for (const link of links) validateDirectUrl(link.url);
  return text;
}
